"""Export Figure 1 using the approved revised flow and the typography of the submission TIFF."""
import csv
import pymupdf as fitz
from PIL import Image

from figure_style import STAGES, REASONS, figure_font, flow_notes
from revision_io import REV

with (REV / "cohort_flow.csv").open(encoding="utf-8-sig") as source:
    flow = list(csv.DictReader(source))
notes = flow_notes(flow)
width, height = 4488, 4189
dpi = (600, 600)
W,H=width*72/float(dpi[0]),height*72/float(dpi[1])
doc=fitz.open();pg=doc.new_page(width=W,height=H)
fonts={}
for name,path in [('AR', figure_font()), ('AB', figure_font(bold=True))]:
    pg.insert_font(fontname=name,fontfile=path);fonts[name]=fitz.Font(fontfile=path)
regular=(.09,.15,.19);muted=(.23,.28,.31)
def txt(x,y,msg,size=8,bold=False,color=regular):
    face='AB' if bold else 'AR'
    assert x>=0 and x+fonts[face].text_length(msg,fontsize=size)<=W-3 and 0<y<H-3
    pg.insert_text((x,y),msg,fontname=face,fontsize=size,color=color)
def fmt(v):
    return '–'.join(f'{int(k):,}' if k.isdigit() else k for k in v.split('–'))
def wrap(s,size,room):
    lines=['']
    for word in s.split():
        v=(lines[-1]+' '+word).strip()
        if fonts['AR'].text_length(v,fontsize=size)>room and lines[-1]:lines.append(word)
        else:lines[-1]=v
    return lines
txt(11,13,'Participant selection',bold=True);txt(11,24,'First eligible adult ICU stay per patient',color=muted)
left_margin=11;gap=12;col=(W-2*left_margin-gap)/2
for j,(db,head,desc,color,fill) in enumerate([('mimic','MIMIC-IV','First adult Sepsis-3 ICU stay',(.09,.31,.45),(.93,.96,.98)),('eicu','eICU-CRD','Admission-time sepsis or APACHE diagnosis',(.12,.38,.32),(.92,.96,.94))]):
    data=[row for row in flow if row['database']==db]; assert list(STAGES)==[v['stage'] for v in data]
    x=left_margin+j*(col+gap)
    txt(x,38,head,bold=True,color=color);txt(x,49,desc,color=muted)
    for i,row in enumerate(data):
        top=56+i*38;bottom=top+17
        pg.draw_rect(fitz.Rect(x,top,x+col,bottom),color=color,fill=fill if i in (0,7) else (1,1,1),width=.6)
        label=STAGES[row['stage']];n=fmt(row['remaining'])
        nx=x+col-5-fonts['AB'].text_length(n,fontsize=8)
        assert x+5+fonts['AB' if i==7 else 'AR'].text_length(label,fontsize=8)<nx-3
        txt(x+5,top+11.4,label,bold=i==7);txt(nx,top+11.4,n,bold=True,color=color)
        if i:
            ax=x+7;pg.draw_line((ax,top-21),(ax,top-2),color=color,width=.6)
            pg.draw_polyline([(ax-2,top-5),(ax,top-2),(ax+2,top-5)],color=color,width=.6)
            msg=f"Excluded {fmt(row['excluded'])}  ·  {REASONS[i]}"
            assert fonts['AR'].text_length(msg,fontsize=8)<col-18
            txt(x+14,top-8,msg,color=muted)
pg.draw_line((left_margin,350),(W-left_margin,350),width=.55,color=(.71,.75,.77))
y=363
for note in notes:
    for line in wrap(note,8,W-2*left_margin-1):
        txt(left_margin,y,line,color=muted);y+=9.9
    y+=2
assert y<H-3
target = REV / "figures"
target.mkdir(parents=True, exist_ok=True)
proof = target / "Figure 1.pdf"
tiff = target / "Figure 1.tiff"
if proof.exists() or tiff.exists():
    raise FileExistsError("Choose a fresh revision output directory.")
doc.save(proof, deflate=True)
doc.close()
with fitz.open(proof) as check:
    pixels = check[0].get_pixmap(dpi=600, alpha=False)
    image = Image.frombytes("RGB", (pixels.width, pixels.height), pixels.samples)
    assert width <= image.width <= width + 1 and height <= image.height <= height + 1
    with tiff.open("xb") as stream:
        image.crop((0, 0, width, height)).save(stream, format="TIFF", compression="tiff_lzw", dpi=dpi)
