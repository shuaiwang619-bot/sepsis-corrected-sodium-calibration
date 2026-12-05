"""Rebuild S1 Panel A and the sequential flow from frozen screening exports."""
from pathlib import Path
import sys
import numpy as np
import pandas as pd

from revision_io import DBS, OUTPUTS, REV

def boolean(v):
    s = v.astype("string").str.strip().str.lower()
    assert s.isna().sum() == 0 and s.isin(["0","1","t","f","true","false"]).all()
    return s.isin(["1","t","true"])

def count(n):
    return str(n)

def label(x, binary):
    if binary:
        return f"{x.mean()*100:.1f}%"
    q = x.quantile([.25,.5,.75])
    return f"{q[.5]:g} [{q[.25]:g}, {q[.75]:g}]"

def selection(db, screen, orig):
    flag = boolean(screen.has_eligible_followup)
    group = [screen[flag],screen[~flag]]
    score = "first_day_sofa" if db == "mimic" else "apache_score"
    death = "hospital_expire_flag" if db == "mimic" else "hospital_death"
    rows = []
    for name, field, ref, binary in [
        ("age","age","age_median",False), ("male","gender","male_pct",True),
        ("sodium","baseline_na","baseline_na_median",False), ("glucose","baseline_glucose","baseline_glucose_median",False),
        ("severity",score,score+"_median",False), ("mortality",death,"hospital_death_pct",True)]:
        observed = []
        for i, g in enumerate(group):
            raw = g[field]
            if name == "male":
                # Original S1 counted recorded male versus other recorded responses (including "Unknown").
                x = raw.dropna().str.upper().eq("M" if db == "mimic" else "MALE").astype(float)
            elif name == "mortality":
                x = boolean(raw).astype(float)
            else:
                x = pd.to_numeric(raw, errors="raise").dropna()
            historical = x.mean() if binary else x.median()
            assert np.isclose(historical,orig.iloc[i][ref])
            observed.append(x)
        a,b = observed
        v = ((a.mean()*(1-a.mean()) + b.mean()*(1-b.mean()))/2 if binary else (a.var(ddof=1)+b.var(ddof=1))/2)
        assert v>0 and min(len(a),len(b)) >= 10
        rows.append(dict(database=db,variable=name,with_n=len(group[0]),without_n=len(group[1]),
                         with_followup=label(a,binary),without_followup=label(b,binary),
                         missing_with=count(len(group[0])-len(a)),missing_without=count(len(group[1])-len(b)),
                         smd=round((a.mean()-b.mean())/np.sqrt(v),4)))
    return rows

def flow(db, screen, baseline_flow, orig, n):
    pair = boolean(screen.has_eligible_followup)
    final = boolean(screen.in_final_analysis)
    if db=="mimic":
        early=(pd.to_datetime(screen.outtime,errors="raise")<=pd.to_datetime(screen.baseline_time,errors="raise")+pd.Timedelta(hours=2))
    else:
        early=screen.unitdischargeoffset.le(screen.baseline_offset+120) | screen.unitdischargeoffset.isna()
    assert not (early & pair).any()
    rrt_after_pair = boolean(screen.loc[pair,"rrt_in_exclusion_window"])
    assert (final[pair]==(~rrt_after_pair)).all() and not final[~pair].any()
    counts=baseline_flow.n.astype(int).tolist()
    assert baseline_flow.step.tolist()==list(range(1,9)) and counts[-2:]==[n,n]
    assert counts[4:7] == [len(screen),int(pair.sum()),int(final.sum())]
    assert int(orig.iloc[0].n)==int(pair.sum()) and int(orig.iloc[1].n)==int((~pair).sum())
    stages = ["start","baseline_pair","hyperglycaemia","diagnosis_crisis","chronic_dialysis",
              "followup_window","followup_pair","rrt"]
    after = counts[:5]+[int((~early).sum()),int(pair.sum()),n]
    rows = []
    for i,stage in enumerate(stages):
        rows.append(dict(database=db,stage=stage,remaining=count(after[i]),
                         excluded="—" if i==0 else count(after[i-1]-after[i])))
    assert int(early.sum()) + int((~early & ~pair).sum()) == int((~pair).sum())
    return rows

def main():
    dest=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else REV
    dest.mkdir(parents=True, exist_ok=True)
    targets=[dest/"s1_selection_smd.csv",dest/"cohort_flow.csv"]
    assert not any(p.exists() for p in targets)
    s1,chart=[],[]
    for db,(folder,_,n) in DBS.items():
        src=OUTPUTS/folder
        extra=["first_day_sofa","hospital_expire_flag","outtime","baseline_time"] if db=="mimic" else [
                    "apache_score","hospital_death","unitdischargeoffset","baseline_offset"]
        common=["gender","age","baseline_na","baseline_glucose","has_eligible_followup","in_final_analysis","rrt_in_exclusion_window"]
        screen=pd.read_csv(src/(db+"_screening_level.csv"),usecols=common+extra)
        frozen=pd.read_csv(src/"table_followup_selection.csv").set_index("group").loc[
                         ["eligible_2_to_6h_followup","no_eligible_2_to_6h_followup"]]
        s1.extend(selection(db,screen,frozen))
        chart.extend(flow(db,screen,pd.read_csv(src/(db+"_flow.csv")),frozen,n))
    for data,path in zip([s1,chart],targets):
        pd.DataFrame(data).to_csv(path,index=False,encoding="utf-8-sig",mode="x")
    print("S1 and sequential flow reconciled with both frozen cohorts.")

if __name__=="__main__":
    main()
