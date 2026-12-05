"""Integrate signed paired comparisons into copies of the designated submission tables."""
from pathlib import Path
from copy import deepcopy
from importlib.util import module_from_spec,spec_from_file_location
import re
import sys
import pandas as pd
from docx import Document
from docx.table import _Row
from docx.oxml.ns import qn
from docx.shared import Inches
from revision_io import ROOT, OUTPUTS, REV as OLD, SUP as OUT
from supplement_report import method_rows

sp=spec_from_file_location("typeset",ROOT/"python"/"71_corrected_sodium_main_tables_docx.py")
style=module_from_spec(sp);sp.loader.exec_module(style)
names={"mimic":"MIMIC-IV","eicu":"eICU-CRD"}
methods=["Uncorrected","Katz","Hillier"]
pairs=["Katz-Uncorrected","Hillier-Uncorrected","Katz-Hillier"]
def number(x):
    s=str(x).replace("..","–")
    if s.isdigit():return f"{int(s):,}"
    return "–".join(number(k) for k in s.split("–")) if "–" in s else s
def dec(x,k=3):
    value=f"{float(x):.{k}f}"
    if value.startswith("-") and float(value)==0:value=value[1:]
    return value.replace("-","−")
def interval(a,l,h,k=3):return f"{dec(a,k)} [{dec(l,k)}, {dec(h,k)}]"
def ci(r,k=3):return interval(r.estimate,r.lower,r.upper,k)
def fci(r,col,k=2):return interval(r[col],r[col+"_lo"],r[col+"_hi"],k)
def para(p,s):
    if p.runs:
        p.runs[0].text=s
        for z in p.runs[1:]:z.text=""
    else:p.add_run(s)
def setrow(row,strings):
    assert len(row.cells)==len(strings)
    for c,s in zip(row.cells,strings):
        para(c.paragraphs[0],str(s))
def table(doc,headers,rows,widths,left={0},size=8.5):
    return style.add_table(doc,headers,rows,widths,size=size,left_columns=left,separator_rows=[])
def write_doc(doc,path):
    with path.open("xb") as f:doc.save(f)
def estimation_word(match):
    words = {"predicted": "estimated", "predictions": "estimates", "prediction": "estimate"}
    word = words[match[0].lower()]
    return word.capitalize() if match[0][0].isupper() else word

def build(dest,inputs=OUT):
    dest.mkdir(parents=True, exist_ok=True)
    def rd(n,src=None):return pd.read_csv((src or inputs)/(n+".csv"),dtype={"n":str},keep_default_na=False)
    ov=rd("table2_paired",OLD);cr=rd("crisis_formula_metrics",OLD);cc=rd("crisis_contrasts")
    tx=rd("treatment_contrasts");pv=rd("ipw_performance");b=rd("ipw_balance");wg=rd("ipw_weights")
    sf=rd("sofa_coverage_comparison");coverage=rd("sofa_component_coverage");fg=rd("paired_strata",OLD)
    t2=Document(OUTPUTS/"corrected_sodium_tables_final_20260806"/"Table_2_Formula_Performance.docx")
    su=Document(OUTPUTS/"corrected_sodium_supplementary_tables_work_20260806"/"Supplementary_Tables_S1-S5_candidate.docx")
    prev=Document(OLD/"Table_2_S1_S3_revision_panels.docx")
    T=t2.tables[0];ps=t2.paragraphs
    para(ps[0],"Table 2. Formula performance for estimating concurrent sodium from a known glucose change")
    para(ps[4],"Estimation error was estimated minus measured follow-up sodium. No correction used baseline sodium. Katz and Hillier used coefficients of 1.6 and 2.4 mmol/L per 100 mg/dL glucose change, respectively.")
    para(ps[5],ps[5].text.replace("Paired differences compare each correction method with no correction in the same patients.",
        "Formula rows compare the named method with no correction. The additional Panel A contrast is Katz minus Hillier MAE, calculated within each patient. Negative values favor Katz in that contrast."))
    para(T.rows[0].cells[5].paragraphs[0],"Paired ΔMAE (95% CI)")
    for db,j in [("eicu",6),("mimic",3)]:
        rr=ov[(ov.database==db)&(ov.contrast=="Katz-Hillier")].iloc[0]
        old=T.rows[j];nr=deepcopy(old._tr);old._tr.addnext(nr)
        setrow(_Row(nr,T),[names[db],"Katz − Hillier",number(rr.n),"—","—",ci(rr),"—","—"])
    for st in t2.sections:
        st.top_margin=Inches(.4);st.bottom_margin=Inches(.4)
    for tt in t2.tables:
        for rr in tt.rows:
            for cell in rr.cells:
                mar=style.ensure_child(cell._tc.get_or_add_tcPr(),"w:tcMar")
                for side in ("top","bottom"):
                    elem=style.ensure_child(mar,"w:"+side);elem.set(qn("w:type"),"dxa");elem.set(qn("w:w"),"9")
    sup_p=su.paragraphs
    su.tables[0]._tbl.getparent().replace(su.tables[0]._tbl,deepcopy(prev.tables[1]._tbl))
    selection=rd("s1_selection_smd", OLD)
    severity=selection[(selection.database=="eicu") & (selection.variable=="severity")].iloc[0]
    para(sup_p[2],f"Median [interquartile range] or percentage. SMD is the signed standardized mean difference (with minus without follow-up). Continuous SMDs use the square root of the mean group variances. Binary SMDs use the corresponding Bernoulli variances. Severity is first-day SOFA in MIMIC-IV and APACHE IVa in eICU-CRD. APACHE IVa was missing for {int(severity.missing_with)} patients with and {int(severity.missing_without)} without follow-up. Mortality is an outcome.")
    setnames={"strict":"Strict crisis exclusion","broad":"Broad crisis exclusion"}
    labrows=[]
    for db in names:
        for k,lab in setnames.items():
            g=cr[(cr.database==db)&(cr.scenario==k)].set_index("formula")
            for m in methods:
                a=g.loc[m]
                delta="Reference" if m=="Uncorrected" else ci(cc[(cc.database==db)&(cc.scenario==k)&(cc.contrast==m+"-Uncorrected")].iloc[0])
                labrows.append([names[db],k.title(),"No correction" if m=="Uncorrected" else m,number(a.n),fci(a,"bias"),fci(a,"mae"),delta,fci(a,"rmse")])
    t=su.tables[7];assert len(t.rows)==len(labrows)+1
    for row,values in zip(t.rows[1:],labrows):setrow(row,values)
    style.apply_table_geometry(t,[1200,920,1460,1530,1990,1990,2660,1940])
    para(sup_p[25],"Panel C. Strict and broad laboratory crisis exclusions")
    para(sup_p[26],"Strict exclusions required confirmed DKA or HHS. DKA required hyperglycemia (glucose ≥200 mg/dL) or prior diabetes, significant ketosis (β-hydroxybutyrate ≥3.0 mmol/L or urine ketones ≥2+), and acidosis (pH <7.30 or bicarbonate <18 mmol/L). HHS required glucose ≥600 mg/dL, effective osmolality >300 or calculated total osmolality >320 mOsm/kg, gradable evidence of absent significant ketosis, pH ≥7.30 and bicarbonate ≥15 mmol/L.")
    ascertain=rd("crisis_ascertainment", OLD).set_index("database")
    m,e=ascertain.loc["mimic"],ascertain.loc["eicu"]
    para(sup_p[27],f"Broad exclusions also removed patients with glucose ≥200 mg/dL, acidosis and no reported ketone result. Ungradable or conflicting results counted as recorded. Gradable ketones were available for {int(m.graded_ketones):,}/{int(m.n):,} MIMIC-IV patients and {int(e.graded_ketones):,}/{int(e.n):,} eICU-CRD patients. Supplementary Table S7 reports the three paired contrasts. Supplementary Table S8 specifies the laboratory time windows.")
    single=pd.read_csv(OUTPUTS/"eicu_corrected_sodium_calibration_20260730"/"table_single_row_offset_paired_comparison.csv")
    z=single[single.contrast=="Hillier 2.4 MAE minus Katz 1.6 MAE"].iloc[0]
    single_signed=interval(-z.mean_difference,-z.ci_upper_95,-z.ci_lower_95)
    assert "Hillier minus Katz" in sup_p[29].text
    para(sup_p[29],f"This sensitivity analysis retained one sodium and one glucose row at both offsets (N={int(z.n)}). Katz minus Hillier ΔMAE was {single_signed} mmol/L. Confidence intervals used 2,000 hospital-cluster bootstrap replicates with seed 2025.")
    def title(s):
        su.add_page_break();style.add_title(su,s)
    def note(s):style.add_note(su,s)
    title("Supplementary Table S6. Inverse probability of eligible follow-up")
    style.add_panel_heading(su,"Panel A. Weighted absolute sodium error and paired contrasts")
    order=[(d,k) for d in names for k in ["strict","score"]]
    tag={"strict":"Pre-baseline","score":"+ first-day score"}
    rows=[]
    for db,k in order:
        sub=pv[(pv.database==db)&(pv.model==k)].set_index("estimand")
        rows.append([names[db],tag[k]]+[ci(sub.loc[a],2 if a in methods else 3) for a in methods+pairs])
    table(su,["Database","Weight model","No correction MAE","Katz MAE","Hillier MAE","Katz − no correction","Hillier − no correction","Katz − Hillier"],rows,[1350,1650,1780,1740,1760,2020,2020,1920],{0,1},8)
    note("All estimates and percentile 95% CIs are in mmol/L. Each of 2,000 bootstrap samples refitted the logistic model, stabilization numerator and 1st/99th percentile cutoffs among patients with a pair. Resampling used eligible patients in MIMIC-IV and eligible hospitals in eICU-CRD. Errors were evaluated in the final cohort after the RRT exclusion.")
    style.add_panel_heading(su,"Weight distribution in the final cohort")
    wr=[]
    for db,k in order:
        for typ in ["raw","truncated"]:
            a=wg[(wg.database==db)&(wg.model==k)&(wg.cohort=="final")&(wg.type==typ)].iloc[0]
            wr.append([names[db],tag[k],typ]+[dec(a[v],2) for v in ["min","p01","p25","median","p75","p99","max","mean"]]+[dec(a.ess,1)])
    table(su,["Database","Model","Weights","Min","P1","P25","Median","P75","P99","Max","Mean","ESS"],wr,[1450,1720,1250,950,950,950,1100,950,950,950,1000,1070],{0,1,2},8)
    note("The primary model included age, recorded male sex, baseline glucose and sodium, time from ICU admission to baseline, and measurements documented by baseline: pH, bicarbonate, lactate, heart rate, mean arterial pressure, respiratory rate, creatinine, BUN and vasoactive infusion. The sensitivity model added first-day SOFA or APACHE IVa, which may include information after follow-up. Missingness indicators retained the full eligible cohort.")
    note("Stabilized weights were P(follow-up)/P(follow-up | covariates). The cutoff population included patients subsequently excluded for RRT. ESS = (sum of weights)² / sum of squared weights.")
    title("Supplementary Table S6. Covariate balance")
    style.add_panel_heading(su,"Panel B. Final cohort minus all baseline-eligible patients")
    labels={"age":"Age","male":"Recorded male","glucose":"Baseline glucose","sodium":"Baseline sodium","anchor_hours":"Time from ICU admission","ph":"pH","bicarbonate":"Bicarbonate","lactate":"Lactate","hr":"Heart rate","map":"Mean arterial pressure","rr":"Respiratory rate","creatinine":"Creatinine","bun":"Blood urea nitrogen","vaso":"Vasoactive infusion record","score":"First-day SOFA / APACHE IVa"}
    sub=b[b.design=="final_vs_eligible"]
    rows=[]
    for variable in sub.variable.drop_duplicates():
        k=variable.removesuffix("_missing")
        label=labels[k]+(" missing" if variable.endswith("_missing") else "")
        row=[label]
        for db in names:
            gg=sub[(sub.database==db)&(sub.variable==variable)].set_index("model")
            row.extend(["—"]*3 if gg.empty else [dec(gg.loc["strict","smd_before"]),dec(gg.loc["strict","smd_after"]),dec(gg.loc["score","smd_after"])])
        rows.append(row)
    table(su,["Covariate","MIMIC-IV before","MIMIC-IV after, baseline","MIMIC-IV after, + score","eICU-CRD before","eICU-CRD after, baseline","eICU-CRD after, + score"],rows,[3160,1720,2000,1940,1660,2000,1820],size=8)
    note("Signed SMDs use a fixed, unweighted pooled SD from the comparison populations before weighting. Continuous variables use observed values, and missingness is evaluated separately. The first-day score is a diagnostic in both models. A dash denotes no estimable variability. The treatment indicator describes a record of infusion.")
    title("Supplementary Table S6. First-day SOFA ascertainment in MIMIC-IV")
    style.add_panel_heading(su,"Panel C. Measurement patterns in patients with versus without eligible follow-up, before RRT exclusion")
    rows=[]
    for k in ["any_missing","respiration","coagulation","liver","cardiovascular","cns","renal"]:
        row=[k.replace("_"," ").capitalize()]
        for yes in ["with","without"]:
            a=coverage[(coverage.group==yes)&(coverage.component==k)].iloc[0]
            row.append(f"{int(a['count']):,} ({100*int(a['count'])/int(a.valid_score_n):.1f}%)")
        rows.append(row)
    table(su,["Missing component",f"With follow-up (n={int(coverage.loc[coverage.group=='with','valid_score_n'].iloc[0]):,})",f"Without follow-up (n={int(coverage.loc[coverage.group=='without','valid_score_n'].iloc[0]):,})"],rows,[4850,4700,4650],size=9)
    labels2={"all_available_scores":"Whole eligible cohort","overlap_raw":"Common patterns, unstandardized","overlap_standardized_pattern":"Common patterns, standardized","all_six_components_observed":"All six components observed"}
    rows=[[labels2[a.comparison],number(a.with_n),number(a.without_n),dec(a.with_mean,2),dec(a.without_mean,2),dec(a.mean_difference,2),dec(a.smd)] for a in sf.itertuples()]
    table(su,["Comparison","With follow-up n","Without follow-up n","With mean","Without mean","Mean difference","SMD"],rows,[3500,2040,2070,1690,1670,1780,1490],size=8.5)
    note("The total treats a missing component as zero. An observed zero and a missing component were distinguished using the six stored component fields. Common patterns required ≥10 patients in each follow-up group. Pattern-standardized means use pooled measurement-pattern frequencies on those same patients. This descriptive comparison cannot identify the unmeasured component scores.")
    title("Supplementary Table S7. Paired differences in mean absolute error")
    style.add_panel_heading(su,"Panel A. Crisis and documented-treatment strata")
    categories={"insulin_documented":"Insulin administration documented","insulin_no_record":"No administration record",
        "fluid_no_record":"No matched isotonic-fluid record","fluid_0_to_999":"Isotonic fluid >0 to <1,000 mL","fluid_1000_plus":"Isotonic fluid ≥1,000 mL"}
    rows=[]
    for db in names:
        for k in setnames:
            g=cc[(cc.database==db)&(cc.scenario==k)].set_index("contrast")
            rows.append([names[db],setnames[k],number(g.iloc[0].n)]+[ci(g.loc[v]) for v in pairs])
    for level,label in categories.items():
        g=tx[tx.level==level].set_index("contrast")
        rows.append(["MIMIC-IV",label,number(g.iloc[0].n)]+[ci(g.loc[v]) for v in pairs])
    table(su,["Database","Analysis set or stratum","Patients","Katz − no correction","Hillier − no correction","Katz − Hillier"],rows,[1540,3300,1500,2680,2680,2540],{0,1},8.5)
    note("Values are mean within-patient paired differences [95% CI] in mmol/L. Negative values favor the first method. MIMIC-IV used patient-level bootstrap and eICU-CRD used hospital-cluster bootstrap, 2,000 replicates, seed 2025. Strict and broad exclusions are defined in S3 and S8. Treatment groups reflect documentation between baseline and follow-up. When glucose is unchanged, the estimates are identical and the paired difference is zero in every resample.")
    style.add_panel_heading(su,"Panel B. Katz minus Hillier across glucose and MIMIC-IV treatment-sensitivity strata")
    groups=[("direction","decrease","Glucose decreased"),("direction","increase","Glucose increased"),("direction","unchanged","Glucose unchanged"),("baseline","180-299","Baseline 180 to <300 mg/dL"),("baseline","300-399","Baseline 300 to <400 mg/dL"),("baseline",">=400","Baseline ≥400 mg/dL"),("strong","excluded","Strong sodium/osmotic therapy excluded")]
    rows=[]
    for dim,k,label in groups:
        r=[label]
        for db in names:
            sub=fg[(fg.database==db)&(fg.dimension==dim)&(fg.level==k)]
            r.extend(["—","—"] if sub.empty else [number(sub.iloc[0].n),ci(sub.iloc[0]) if int(sub.iloc[0].n)>0 else "—"])
        rows.append(r)
    table(su,["Stratum","MIMIC-IV n","MIMIC-IV Katz − Hillier","eICU-CRD n","eICU-CRD Katz − Hillier"],rows,[3570,2000,3340,2000,3290],size=8.2)
    title("Supplementary Table S8. Cohort and measurement definitions")
    table(su,["Item","MIMIC-IV","eICU-CRD"],method_rows(),[2540,5910,5750],{0,1,2},8.5)
    for doc in (t2,su):
        for paragraph in [*doc.paragraphs, *(p for table in doc.tables for row in table.rows for cell in row.cells for p in cell.paragraphs)]:
            before=paragraph.text
            after = re.sub(r"prediction[- ]error", lambda m: "Estimation error" if m[0][0].isupper() else "estimation error", before, flags=re.I)
            after = re.sub(r"\b(predicted|predictions|prediction)\b", estimation_word, after, flags=re.I)
            after = after.replace("constrained estimate equation", "constrained estimation equation")
            after = after.replace("observed categories use sodium measured >2 to ≤6 hours later",
                                  "observed categories use sodium measured at the same follow-up draw (>2 to ≤6 hours after baseline)")
            after = after.replace("favour", "favor").replace("hyperglycaemia", "hyperglycemia")
            if before!=after:para(paragraph,after)
    t2.core_properties.title=t2.paragraphs[0].text
    su.core_properties.title="Supplementary Tables S1–S8"
    write_doc(t2,dest/"Table_2_revised.docx")
    write_doc(su,dest/"Supplementary_Tables_S1-S8_revised.docx")


if __name__=="__main__":
    build(Path(sys.argv[1]).resolve() if len(sys.argv)>1 else OUT)
