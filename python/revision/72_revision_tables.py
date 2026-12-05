"""Build the revised Table 2, S1 and S3 panels from local aggregate outputs."""
from pathlib import Path
from importlib.util import spec_from_file_location, module_from_spec
import sys
import pandas as pd
from docx import Document
from revision_io import ROOT, REV

out = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else REV
def data(name):
    return pd.read_csv(out / (name + ".csv"))

cr = data("crisis_formula_metrics")
overall = data("table2_paired")
s1 = data("s1_selection_smd")
dbs = {"mimic": "MIMIC-IV", "eicu": "eICU-CRD"}

def count(x):
    s=str(x).replace("..","–").replace("<U+2013>","–")
    if s.isdigit(): return f"{int(s):,}"
    return "–".join(count(v) for v in s.split("–")) if "–" in s else s
def fmt(x,k):
    if pd.isna(x): return "—"
    t=f"{float(x):.{k}f}"
    return t[1:] if float(t)==0 and t.startswith("-") else t
def ci(p,l,h,k=3):
    return f"{fmt(p,k)} [{fmt(l,k)}, {fmt(h,k)}]"
def pci(r,k=3):
    return ci(r.estimate,r.lower,r.upper,k)
def mci(r,key,k=2):
    return ci(r[key],r[key+"_lo"],r[key+"_hi"],k)
def document():
    path=ROOT/"python"/"71_corrected_sodium_main_tables_docx.py"
    spec=spec_from_file_location("sodium_table_styles",path)
    style=module_from_spec(spec);spec.loader.exec_module(style)
    doc=Document()
    style.configure_document(doc,landscape=True,body_size=10)
    def tab(head,rows,widths,left={0},sep=None,size=9.0):
        return style.add_table(doc,head,rows,widths,size=size,left_columns=left,separator_rows=sep)
    style.add_title(doc,"Table 2  Paired differences in mean absolute error")
    style.add_panel_heading(doc,"Overall comparisons within each database")
    rows=[]
    labels={"Katz-Uncorrected":"Katz − no correction","Hillier-Uncorrected":"Hillier − no correction","Katz-Hillier":"Katz − Hillier"}
    for _,r in overall.iterrows():
        rows.append([dbs[r.database],labels[r.contrast],count(r.n),fmt(r.estimate,3),f"{fmt(r.lower,3)} to {fmt(r.upper,3)}"])
    tab(["Database","Paired contrast","Patients","ΔMAE, mmol/L","95% CI, mmol/L"],rows,[2400,3700,1830,2910,3200],{0,1},[4],10)
    style.add_note(doc,"ΔMAE is the mean within-patient difference in absolute sodium error for the first method minus the second. A negative difference favors the first method. Each method estimated concurrent sodium conditional on the observed follow-up glucose.")
    style.add_note(doc,"Percentile 95% confidence intervals used 2,000 bootstrap samples of patients in MIMIC-IV and hospitals in eICU-CRD, with all eligible patients at each sampled hospital retained. Random seed 2025.")
    doc.add_page_break()
    style.add_title(doc,"Supplementary Table S1  Follow-up evaluability")
    style.add_panel_heading(doc,"Panel A. Characteristics by availability of eligible follow-up testing")
    ns=s1.drop_duplicates("database").set_index("database")
    rows=[["Patients, n",str(ns.loc["mimic","with_n"]),str(ns.loc["mimic","without_n"]),"—",str(ns.loc["eicu","with_n"]),str(ns.loc["eicu","without_n"]),"—"]]
    eng={"age":"Age, years","male":"Male, %","sodium":"Baseline sodium, mmol/L","glucose":"Baseline glucose, mg/dL",
         "severity":"Severity score","mortality":"In-hospital mortality, %"}
    for k,label in eng.items():
        r=[label]
        for db in dbs:
            v=s1[(s1.database==db)&(s1.variable==k)].iloc[0]
            r.extend([v.with_followup,v.without_followup,f"{v.smd:+.3f}"])
        rows.append(r)
    tab(["Characteristic","MIMIC-IV\nWith follow-up","MIMIC-IV\nWithout follow-up","SMD",
        "eICU-CRD\nWith follow-up","eICU-CRD\nWithout follow-up","SMD"],rows,[2480,2400,2450,1080,2370,2460,800],sep=[7])
    style.add_note(doc,"Median [interquartile range] or percentage. Groups were formed before the RRT exclusion. Continuous SMDs use the difference in means (with minus without follow-up) divided by the square root of the mean group variances. Binary SMDs use the corresponding Bernoulli variances.")
    sev = s1[(s1.database=="eicu") & (s1.variable=="severity")].iloc[0]
    style.add_note(doc,f"Severity is first-day SOFA in MIMIC-IV and APACHE IVa in eICU-CRD. APACHE IVa scores were missing for {int(sev.missing_with)} patients with and {int(sev.missing_without)} without follow-up. Estimates use observed values. The male indicator follows the original recorded-sex coding. Mortality is reported as an outcome.")
    style.add_note(doc,"RRT during the analysis window subsequently excluded 68 MIMIC-IV and 13 eICU-CRD patients from the groups with a follow-up pair.")
    for db in dbs:
        doc.add_page_break()
        style.add_title(doc,"Supplementary Table S3  Sensitivity to laboratory-defined hyperglycaemic crises")
        style.add_panel_heading(doc,"Panel C. "+dbs[db])
        rows=[]
        sc={"main":"Main","strict":"Strict","broad":"Broad"}
        for _,r in cr[cr.database==db].iterrows():
            rows.append([sc[r.scenario],count(r.n),"No correction" if r.formula=="Uncorrected" else r.formula,
                 mci(r,"bias"),mci(r,"mae"),"Reference" if r.formula=="Uncorrected" else mci(r,"delta_vs_uncorrected",3),mci(r,"rmse")])
        tab(["Analysis set","Patients","Method","Bias [95% CI]","MAE [95% CI]","ΔMAE vs no correction [95% CI]","RMSE [95% CI]"],
            rows,[1250,1550,1630,2360,2360,2740,2150],{0,2},[4,7],9)
        style.add_note(doc,"Sodium errors are in mmol/L. Bias is estimated minus observed sodium. The main cohort used diagnosis-based exclusions. The strict set additionally excluded laboratory-confirmed DKA or HHS. The broad set also excluded patients with glucose ≥200 mg/dL and acidosis but no blood or urine ketone result in the baseline window.")
        style.add_note(doc,"DKA required glucose ≥200 mg/dL or documented prior diabetes, significant ketosis (blood β-hydroxybutyrate ≥3.0 mmol/L or urine ketones ≥2+), and pH <7.30 or bicarbonate <18 mmol/L. A discordant pair of gradable ketone results was indeterminate. A recorded but ungradable or nonspecific ketone result did not meet the missing-result condition.")
        style.add_note(doc,"HHS required glucose ≥600 mg/dL, effective osmolality >300 or calculated total osmolality >320 mOsm/kg, a gradable result supporting absence of significant ketosis, pH ≥7.30 and bicarbonate ≥15 mmol/L. Effective osmolality = 2 × sodium + glucose/18. Calculated total osmolality also includes BUN/2.8, with glucose and BUN in mg/dL.")
        style.add_note(doc,"Percentile intervals used 2,000 bootstrap samples with seed 2025.")
    target=out/"Table_2_S1_S3_revision_panels.docx"
    with target.open("xb") as f: doc.save(f)
    check=Document(target)
    assert [len(t.rows) for t in check.tables]==[7,8,10,10]
document()
