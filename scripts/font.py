# Makes Resources/Archivo-AgentFTP.ttf: Archivo, weight 800, width 78. Licence: SIL Open Font License, Resources/Archivo-OFL.txt.
# Usage: uv run --no-project --with fonttools --with brotli python scripts/font.py <@fontsource-variable/archivo folder> <output folder> 78
import sys
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
from fontTools.merge import Merger
src,out,width=sys.argv[1],sys.argv[2],float(sys.argv[3])
parts=[]
for n in ("latin","latin-ext"):
    f=TTFont(f"{src}/files/archivo-{n}-wdth-normal.woff2"); print(n,[(a.axisTag,a.minValue,a.maxValue) for a in f["fvar"].axes])
    f=instantiateVariableFont(f,{"wght":800,"wdth":width}); f.flavor=None
    p=f"{out}/{n}.ttf"; f.save(p); parts.append(p)
f=Merger().merge(parts)
for i,v in {1:"Archivo AgentFTP",2:"Regular",3:"Archivo AgentFTP ExtraBold",4:"Archivo AgentFTP ExtraBold",6:"ArchivoAgentFTP-ExtraBold"}.items():
    f["name"].setName(v,i,3,1,0x409); f["name"].setName(v,i,1,0,0)
for i in (16,17,21,22,25): f["name"].removeNames(nameID=i)
f["OS/2"].usWeightClass=400; f["OS/2"].fsSelection=0x40|(f["OS/2"].fsSelection&0x80); f["head"].macStyle=0
f.save(f"{out}/Archivo-AgentFTP.ttf")
c=f.getBestCmap(); print(len(c),all(ord(x) in c for x in "ÄÖÜäöüß„“…·éłščĞı0123456789"), f["hhea"].ascent,f["hhea"].descent)
