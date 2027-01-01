#!/usr/bin/env python3
# usage: features.py font.xtype   (needs .build/release/xtype)
# Same feature file through feaLib and XType; compare shaping of every test string with HarfBuzz.
import json,subprocess,itertools,sys,os,tempfile
from fontTools.ttLib import TTFont
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
import uharfbuzz as hb
FEA='''
languagesystem DFLT dflt; languagesystem latn dflt; languagesystem latn TRK;
@lc=[a-z]; @uc=[A-Z]; @vow=[a e i o u];
valueRecordDef 15 foo;
feature aalt { feature salt; feature smcp; sub a from [b c]; } aalt;
feature ccmp { sub i' [acute grave] by dotlessi; sub germandbls by s s; } ccmp;
lookup CH { sub a by A; sub b by B; } CH;
feature calt { ignore sub x a' , a' x; sub [c d]' lookup CH a' lookup CH b; sub e' f by E; sub g' h' i by G; rsub n' m by N; } calt;
feature liga { sub f i by fi; sub f l by fl; sub f f i by A; sub [o p] q by Q; } liga;
feature smcp { sub @lc by @uc; } smcp;
feature salt { sub z from [x y w]; } salt;
feature locl { script latn; language TRK exclude_dflt; sub i by dotlessi; } locl;
feature ss01 { featureNames { name "Single \\0041"; }; sub r by R; } ss01;
feature sups { sub one by A; sub two by B; } sups;
feature kern { lookup K { pos A V -80; pos A W <-60 0 -60 0>; enum pos [T Y] a -50; pos [T Y] @vow -40; pos @uc [comma period] -30; subtable; pos [A B C] [v w] -11; } K; pos period' 20 quotedblright; pos [L P]' -9 @uc' 4 x; pos q <foo>; } kern;
markClass [acute grave] <anchor 120 500> @T; markClass [cedilla] <anchor 100 0> @B;
feature mark { lookup m1 { pos base [a e o] <anchor 250 510> mark @T <anchor 240 0> mark @B; } m1; pos ligature fi <anchor 100 700> mark @T ligComponent <anchor 400 720> mark @T; } mark;
feature mkmk { lookup mm { lookupflag UseMarkFilteringSet @T; pos mark acute <anchor 125 650> mark @T; } mm; } mkmk;
feature curs { pos cursive s <anchor 0 10> <anchor 300 60>; pos cursive t <anchor 5 5> <anchor 200 90>; } curs;
'''
ROOT=os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); src=os.path.abspath(sys.argv[1]); os.chdir(tempfile.mkdtemp())
f=json.load(open(src)); f['kerning']={}; f['features']=[]; f['prefix']=FEA.replace('dflt; languagesystem latn TRK;\n','dflt; languagesystem latn TRK;\n'); f['classes']=[]
ren={'FB01':'fi','FB02':'fl'}
for g in f['glyphs']:
    if g['name'] in ('zcaron','zacute'): g['unicodes']=[['FB01'],['FB02']][g['name']=='zacute']; g['name']={'zcaron':'fi','zacute':'fl'}[g['name']]
    if g['name'] in('acute','grave','cedilla'): g['category']='mark'
    for l in g['layers']: l.pop('anchors',None)
json.dump(f,open('feat.xtype','w')); subprocess.run([ROOT+'/.build/release/xtype','export','feat.xtype','feat','--no-hint'],check=True)
import glob; mine=glob.glob('feat/*.ttf')[0]; t=TTFont(mine)
for k in('GSUB','GPOS','GDEF'):
    if k in t: del t[k]
addOpenTypeFeaturesFromString(t,FEA.replace(" by fi;"," by uniFB01;").replace(" by fl;"," by uniFB02;").replace("ligature fi","ligature uniFB01")); t.save('feat/ref.ttf')
def sh(p,c=[{}]):
    F=hb.Font(hb.Face(hb.Blob.from_file_path(p)))
    def go(s,feats,lang=None):
        b=hb.Buffer(); b.add_str(s); b.guess_segment_properties()
        if lang: b.language=lang
        hb.shape(F,b,feats); return [(i.codepoint,p.x_advance,p.x_offset,p.y_offset) for i,p in zip(b.glyph_infos,b.glyph_positions)]
    return go
A,B=sh(mine),sh('feat/ref.ttf'); bad=[];n=0
ch='abefgiomnqrstvxzABLPTVWY.,ß´¨`1”ﬁ¸'
words=[''.join(p) for p in itertools.product(ch,repeat=2)]+['ffi','affix','cab','dab','ghi','gha','xa','ax','LAx','PBx','sts','nmnm','nm','a´`','e´´','a¸','ﬁ´','i´','fi´','ABC','oq','TaTeTo']+[''.join(p) for p in itertools.product('acdbeghifx',repeat=3)]
for fe in ({},{'smcp':True},{'salt':2},{'aalt':1},{'aalt':3},{'ss01':True,'sups':True},{'liga':False,'calt':False}):
    for w in words:
        for lang in ((None,'tr') if not fe else (None,)):
            n+=1; x,y=A(w,fe,lang),B(w,fe,lang)
            if x!=y: bad.append((w,fe,lang,x,y))
print(n,'strings',len(bad),'differ'); [print(b) for b in bad[:6]]
nm=[x.toUnicode() for x in TTFont(mine)['name'].names if x.nameID>=256]; print(nm)
import ots; print('OTS',ots.sanitize(mine,capture_output=True).returncode)
