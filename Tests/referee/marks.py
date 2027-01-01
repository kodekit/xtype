#!/usr/bin/env python3
"""Compares mark attachment of two builds with HarfBuzz. usage: marks.py original.ttf new.ttf"""
import sys,uharfbuzz as hb
from fontTools.ttLib import TTFont
def L(p):
    F=hb.Font(hb.Face(hb.Blob.from_file_path(p)))
    def s(t):
        b=hb.Buffer(); b.add_str(t); b.guess_segment_properties(); hb.shape(F,b,{'ccmp':False,'locl':False,'calt':False,'kern':False}); return [(q.x_offset+0,q.y_offset,q.x_advance) for q in b.glyph_positions]
    return s
c=TTFont(sys.argv[1]).getBestCmap(); ms=[chr(u) for u in range(0x300,0x370) if u in c]; bs=[chr(u) for u in c if chr(u).isalpha()][:400]
a,b=L(sys.argv[1]),L(sys.argv[2]); n=bad=add=0; ex=[]
for m in ms:
    for x in bs:
        n+=1; p,q=a(x+m),b(x+m)
        if len(p)!=len(q) or any(abs(i-j)>1 for u,v in zip(p,q) for i,j in zip(u,v)):
            if p[-1][:2]==(0,0) and len(p)==len(q): add+=1; continue
            bad+=1; ex.append((x,hex(ord(m)),p,q))
print(n,'mark pairs',bad,'differ,',add,'newly attached',ex[:5])
