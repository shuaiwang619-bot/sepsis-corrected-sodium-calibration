"""Locally prepare one screened row per person. No patient rows, keys or timestamps are written."""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import os
import sys
import subprocess
import numpy as np
import pandas as pd
from psycopg.types.json import Jsonb

from revision_io import DBS, OUTPUTS, R_DIR, SQL_DIR, SUP, connection, R_ENV, r_path

NAMES=["creatinine","bun","bicarbonate","lactate","ph"]

MIMIC="""
with c as materialized (
 select * from jsonb_to_recordset(%s::jsonb) as c(k int,subject_id int,hadm_id int,spec int,anchor timestamp)
), source as materialized (
 select c.k,l.itemid::text code,l.labevent_id lab_id,l.charttime tm,l.valuenum val,
 lower(trim(coalesce(l.valueuom,''))) unit,
 case when l.itemid in (50912,52546) then 'creatinine' when l.itemid in(51006,52647) then 'bun'
 when l.itemid=50882 then 'bicarbonate' when l.itemid=50820 then 'ph' else 'lactate' end analyte
 from c join mimiciv_hosp.labevents l on l.subject_id=c.subject_id and l.hadm_id=c.hadm_id
 and l.charttime between c.anchor-interval '6 hours' and c.anchor
 where l.valuenum is not null and l.storetime<=c.anchor and l.itemid in(50912,52546,51006,52647,50882,50820,50813,52442,53154)
)"""
EICU="""
with c as materialized (
 select * from jsonb_to_recordset(%s::jsonb) as c(k int,anchor int)
), source as materialized (
 select c.k,lower(trim(l.labname)) code,l.labid lab_id,l.labresultoffset tm,l.labresult val,
 lower(trim(coalesce(l.labmeasurenamesystem,''))) unit,
 case when lower(trim(l.labname)) in ('bicarbonate','hco3') then 'bicarbonate' else lower(trim(l.labname)) end analyte
 from c join eicu_crd.lab l on l.patientunitstayid=c.k and l.labresultoffset between c.anchor-360 and c.anchor
 where l.labresult is not null and l.labresultrevisedoffset<=c.anchor and lower(trim(l.labname)) in ('creatinine','bun','bicarbonate','hco3','lactate','ph')
)"""
GATE=""", reviewed as (
 select *,case when analyte in ('creatinine','bun') then unit='mg/dl'
 when analyte='ph' then unit in ('','ph','units','unit','ph units','no unit')
 when analyte='bicarbonate' then unit in ('mmol/l','meq/l')
 else unit='mmol/l' end unit_ok,
 case when analyte='bicarbonate' then val between 1 and 60 when analyte='ph' then val between 6.5 and 8.0 else val>=0 end value_ok
 from source
)"""
AUDIT=" select code,analyte,unit,unit_ok,count(*),count(distinct k) from reviewed group by 1,2,3,4 order by 2,1,3"
PICK=""", ranked as (
 select distinct on(k,analyte) k,analyte,val from reviewed where unit_ok and value_ok
 order by k,analyte,tm desc,lab_id
) select c.k,"""+",".join("max(val) filter(where analyte='"+v+"') as "+v for v in NAMES)+" from c left join ranked using(k) group by c.k"
def masked(x):return "<10" if x<10 else str(x)

def as_bool(col):
    s=col.astype(str).str.lower()
    assert s.isin(["1","0","t","f","true","false"]).all()
    return s.isin(["1","t","true"])

def prepare(db):
    folder,_,n=DBS[db]
    key="stay_id" if db=="mimic" else "patientunitstayid"
    person="subject_id" if db=="mimic" else "uniquepid"
    common=["age","gender","baseline_glucose","baseline_na","followup_glucose","followup_na","has_eligible_followup","in_final_analysis"]
    extra=["stay_id","subject_id","hadm_id","baseline_time","baseline_specimen_id","intime","first_day_sofa"] if db=="mimic" else [
        "patientunitstayid","uniquepid","hospitalid","baseline_offset","apache_score"]
    d=pd.read_csv(OUTPUTS/folder/(db+"_screening_level.csv"),usecols=common+extra)
    assert len(d)==(4934 if db=="mimic" else 4164) and d[person].is_unique and d[key].is_unique
    if db=="mimic":
        contact=d[[key,person,"hadm_id","baseline_specimen_id","baseline_time"]].set_axis(["k","subject_id","hadm_id","spec","anchor"],axis=1)
        anchor=(pd.to_datetime(d.baseline_time)-pd.to_datetime(d.intime)).dt.total_seconds()/3600
    else:
        contact=d[[key,"baseline_offset"]].set_axis(["k","anchor"],axis=1)
        anchor=d.baseline_offset/60
    assert anchor.between(-6,6).all()
    query=(MIMIC if db=="mimic" else EICU)+GATE
    param=(Jsonb(contact.to_dict("records")),)
    with connection(db) as conn:
        audit=conn.execute(query+AUDIT,param,prepare=False).fetchall()
        assert set(NAMES).issubset({a[1] for a in audit if a[3]})
        cur=conn.execute(query+PICK,param,prepare=False)
        lab=pd.DataFrame(cur.fetchall(),columns=[c.name for c in cur.description]).set_index("k")
        clinical_query=(SQL_DIR/("baseline_"+db+".sql")).read_text("utf-8")
        cur=conn.execute(clinical_query,param,prepare=False)
        clinical=pd.DataFrame(cur.fetchall(),columns=[c.name for c in cur.description]).set_index("k")
    assert clinical.index.is_unique and len(clinical)==len(d) and set(clinical.index)==set(lab.index)
    lab=lab.join(clinical,validate="one_to_one")
    assert lab.index.is_unique and len(lab)==len(d) and d[key].isin(lab.index).all()
    sel=as_bool(d.has_eligible_followup)
    final=as_bool(d.in_final_analysis)
    assert final.sum()==n and sel.sum()==(1607 if db=="mimic" else 656) and not (final&~sel).any()
    z=pd.DataFrame({"db":db,"cluster":np.arange(1,len(d)+1) if db=="mimic" else pd.factorize(d.hospitalid,sort=True)[0]+1,
       "follow":sel.astype(int),"final":final.astype(int),"age":d.age,"male":d.gender.str.upper().eq("M" if db=="mimic" else "MALE").astype(int),
       "glucose":d.baseline_glucose,"sodium":d.baseline_na,"anchor_hours":anchor,
       "score":d["first_day_sofa" if db=="mimic" else "apache_score"]})
    for k in NAMES+["hr","map","rr","vaso"]:z[k]=pd.to_numeric(d[key].map(lab[k]))
    for name,coef in [("Uncorrected",0.),("Katz",1.6),("Hillier",2.4)]:
        z[name]=(d.baseline_na+coef*(d.baseline_glucose-d.followup_glucose)/100-d.followup_na).abs().where(final)
    assert z.loc[final,["Uncorrected","Katz","Hillier"]].notna().all().all()
    assert not z.loc[~final,["Uncorrected","Katz","Hillier"]].notna().any().any()
    stats=[(db,str(a),b,c or "(empty)",v,masked(r),masked(k)) for a,b,c,v,r,k in audit]
    return z,stats

def main():
    dest=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else SUP
    mode=sys.argv[2] if len(sys.argv)>2 else "both"
    assert mode in ("strict","score","both")
    dest.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(max_workers=2) as pool: groups=list(pool.map(prepare,["mimic","eicu"]))
    audit=pd.DataFrame([x for _,v in groups for x in v],columns=["db","code","analyte","unit","accepted_unit","lab_rows","patients"])
    target=dest/"ipw_lab_units.csv"
    if not target.exists():audit.to_csv(target,index=False,mode="x")
    else:assert audit.to_csv(index=False).splitlines()==target.read_text("utf-8-sig").splitlines()
    d=pd.concat([g[0] for g in groups],ignore_index=True)
    timing=[]
    for db,g in d.groupby("db"):
        labels=["[-6,-4]","(-4,-2]","(-2,0]","(0,2]","(2,4]","(4,6]"]
        cats=pd.cut(g.anchor_hours,[-6,-4,-2,0,2,4,6],include_lowest=True,labels=labels)
        a=g.assign(window=cats).groupby("window",observed=False).follow.agg(["size","sum"])
        ns=a["size"].to_numpy(); counts=a["sum"].to_numpy()
        shown=[masked(int(x)) for x in counts]
        if sum(counts<10)==1:
            hidden=int(np.flatnonzero(counts<10)[0]);other=int(np.argmax(counts))
            combined=int(counts[hidden]+counts[other]);shown[other]=str(combined-9)+".."+str(combined)
        for i,window in enumerate(labels):
            timing.append((db,window,masked(int(ns[i])),shown[i],round(100*counts[i]/ns[i],1) if shown[i].isdigit() and ns[i]-counts[i]>=10 else None))
    support=pd.DataFrame(timing,columns=["database","hours_from_ICU_admission","eligible","with_followup","pct"])
    target=dest/"ipw_time_support.csv"
    if not target.exists():support.to_csv(target,index=False,mode="x")
    else:assert support.to_csv(index=False).splitlines()==target.read_text("utf-8-sig").splitlines()
    hospitals=d.loc[d.db.eq("eicu")].groupby("cluster").follow.agg(["size","sum"])
    site_support=pd.DataFrame([{"database":"eicu","baseline_hospitals":len(hospitals),
        "baseline_eligible":int(hospitals["size"].sum()),
        "eligible_in_hospitals_without_followup":masked(int(hospitals.loc[hospitals["sum"].eq(0),"size"].sum()))}])
    target=dest/"ipw_site_support.csv"
    if not target.exists():site_support.to_csv(target,index=False,mode="x")
    else:assert site_support.to_csv(index=False).splitlines()==target.read_text("utf-8-sig").splitlines()
    for db,g in d.groupby("db"):
        print(db,"baseline-variable coverage",[(k,masked(int(g[k].notna().sum()))) for k in NAMES+["hr","map","rr"]],flush=True)
    if os.environ.get("IPW_MAPPING_ONLY")=="1":return
    r=os.environ.get("RSCRIPT","Rscript")
    specs=["strict","score"] if mode=="both" else [mode]
    jobs=[(db,spec) for db in ["mimic","eicu"] for spec in specs]
    kinds=["performance","balance","weights","diagnostics"]
    assert not any((dest/("ipw_"+k+".csv")).exists() for k in kinds)
    def worker(job):
        db,spec=job
        sub=dest/"qa"/("ipw_"+db+"_"+spec)
        sub.mkdir(parents=True,exist_ok=True)
        assert not any((sub/(k+".csv")).exists() for k in kinds)
        payload=d[d.db==db].to_csv(index=False,na_rep="NA").encode("ascii")
        p=subprocess.run([r,"--vanilla","--encoding=UTF-8","followup_ipw.R",r_path(sub),db,spec],
             cwd=R_DIR,input=payload,capture_output=True,env={**R_ENV, "OPENBLAS_NUM_THREADS":"1", "OMP_NUM_THREADS":"1"})
        if p.returncode:
            for line in p.stderr.decode("utf-8",errors="replace").splitlines():
                if "IPW_CHECK" in line:print(db,spec,line[line.index("IPW_CHECK"):][:120],flush=True)
            raise RuntimeError("IPW worker failed")
        return sub
    with ThreadPoolExecutor(max_workers=4) as pool:results=list(pool.map(worker,jobs))
    for k in kinds:
        tab=pd.concat([pd.read_csv(sub/(k+".csv")) for sub in results],ignore_index=True)
        tab.to_csv(dest/("ipw_"+k+".csv"),index=False,mode="x")
    print("IPW fits, full refits and aggregate checks passed.")
if __name__=="__main__":
    try:main()
    except Exception as e:
        print("LOCAL_FAILURE",type(e).__name__,getattr(e,"sqlstate","") or "")
        sys.exit(1)
