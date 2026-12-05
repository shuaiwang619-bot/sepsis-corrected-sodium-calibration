"""Figure 1 review proof, drawn from reconciled aggregate counts."""
import sys
from pathlib import Path
import pandas as pd
import pymupdf as pdf

from figure_style import STAGES, REASONS, figure_font, flow_notes
from revision_io import REV

root = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else REV
png, target = root/"Figure_1_cohort_flow.png", root/"Figure_1_cohort_flow.pdf"
assert not target.exists() and not png.exists()
flow = pd.read_csv(root/"cohort_flow.csv", dtype=str)
doc = pdf.open()
page = doc.new_page(width=740,height=759)
regular, bold = figure_font(), figure_font(bold=True)
page.insert_font(fontname="ArialR",fontfile=regular)
page.insert_font(fontname="ArialB",fontfile=bold)
f_regular, f_bold = pdf.Font(fontfile=regular),pdf.Font(fontfile=bold)
text_color=(.09,.15,.19)
muted=(.27,.32,.35)
def text(x,y,message,size=9,colour=text_color,weight=False):
    page.insert_text((x,y),message,fontsize=size,fontname="ArialB" if weight else "ArialR",color=colour)
def fmt(x):
    if x.isdigit(): return f"{int(x):,}"
    if "–" in x: return "–".join(fmt(i) for i in x.split("–"))
    return x
text(27,34,"Participant selection",18,weight=True)
text(28,53,"First eligible adult ICU stay per patient",10,muted)
for db,left,name,sub,accent in [
    ("mimic",27,"MIMIC-IV","First adult Sepsis-3 ICU stay",(.09,.31,.45)),
    ("eicu",381,"eICU-CRD","Admission-time sepsis or APACHE diagnosis",(.12,.38,.32))]:
    data=flow[flow.database==db].reset_index(drop=True)
    assert data.stage.tolist()==list(STAGES)
    text(left,84,name,13,accent,True)
    text(left,101,sub,8.7,muted)
    w=331
    for i,row in data.iterrows():
        y=116+65*i
        fill=(.93,.96,.97) if i in [0,7] else (1,1,1)
        page.draw_rect(pdf.Rect(left,y,left+w,y+30),color=accent,fill=fill,width=.75)
        label=STAGES[row.stage]
        num=fmt(row.remaining)
        xnum=left+w-10-f_bold.text_length(num,fontsize=10.5)
        assert left+9+f_regular.text_length(label,fontsize=10)<xnum-5
        text(left+9,y+19,label,10,weight=i==7)
        text(xnum,y+19,num,10.5,accent,True)
        if i:
            cx=left+11
            page.draw_line((cx,y-35),(cx,y-4),color=accent,width=.8)
            page.draw_polyline([(cx-2.5,y-8),(cx,y-4),(cx+2.5,y-8)],color=accent,width=.8)
            line=f"Excluded {fmt(row.excluded)}  ·  {REASONS[i]}"
            assert f_regular.text_length(line,fontsize=8.8)<w-25
            text(left+22,y-12,line,8.8,muted)
page.draw_line((27,619),(712,619),color=(.75,.79,.80),width=.75)
notes = flow_notes(flow.to_dict('records'))
for i,line in enumerate(notes):
    assert f_regular.text_length(line,fontsize=8.4)<685
    text(28,640+i*17,line,8.4,muted)
doc.save(target,deflate=True)
page.get_pixmap(matrix=pdf.Matrix(1.6,1.6),alpha=False).save(png)
doc.close()
with pdf.open(target) as fig:
    result=" ".join(fig[0].get_text().split())
    for token in ["Participant selection", "RRT", *[fmt(v) for v in flow.loc[flow.stage=="rrt","remaining"]]]: assert token in result
print("Flow figure reconciled and rendered.")
