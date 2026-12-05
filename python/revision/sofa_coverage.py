"""Audit first-day SOFA measurement and standardize group means to an identical pattern mix."""
from pathlib import Path
import sys
import numpy as np
import pandas as pd
from psycopg.types.json import Jsonb
from revision_io import DBS, OUTPUTS, SUP, connection

parts=["respiration","coagulation","liver","cardiovascular","cns","renal"]
def main():
    dest=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else SUP
    dest.mkdir(parents=True, exist_ok=True)
    targets=[dest/"sofa_component_coverage.csv",dest/"sofa_coverage_comparison.csv"]
    assert not any(f.exists() for f in targets)
    s=pd.read_csv(OUTPUTS/DBS["mimic"][0]/"mimic_screening_level.csv",
                    usecols=["stay_id","first_day_sofa","has_eligible_followup"])
    assert len(s)==4934 and s.stay_id.is_unique
    with connection("mimic") as db:
        q="""with keys as (select * from jsonb_to_recordset(%s::jsonb) as c(stay_id int))
        select keys.stay_id,sofa,"""+",".join(parts)+" from keys left join mimiciv_derived.first_day_sofa using(stay_id)"
        cur=db.execute(q,(Jsonb(s[["stay_id"]].to_dict("records")),),prepare=False)
        d=s.merge(pd.DataFrame(cur.fetchall(),columns=[v.name for v in cur.description]),on="stay_id",validate="one_to_one")
    assert np.allclose(d.first_day_sofa,d.sofa,equal_nan=True)
    d["yes"]=d.has_eligible_followup.eq("t");assert d.yes.sum()==1607
    d=d[d.sofa.notna()].copy()
    assert all(d[v].dropna().between(0,4).all() for v in parts)
    assert np.array_equal(d[parts].fillna(0).sum(axis=1),d.sofa)
    available=d[parts].notna()
    d["observed"]=available.sum(axis=1)
    d["pattern"]=(available.to_numpy().astype(int)*(2**np.arange(len(parts)))).sum(axis=1)
    coverage=[]
    for yes,sub in d.groupby("yes"):
        group="with" if yes else "without"
        for part in ["any_missing","all_complete"]+parts:
            who=sub.observed.lt(6) if part=="any_missing" else (sub.observed.eq(6) if part=="all_complete" else sub[part].isna())
            count = int(who.sum())
            pct = 100 * count / len(sub)
            if part in parts:
                normal = int(sub[part].eq(0).sum())
                normal_pct = 100 * normal / len(sub)
            else: normal,normal_pct="—",None
            coverage.append((group,part,len(sub),count,pct,normal,normal_pct,sub.observed.mean()))
    def report(label,means,variances,ns):
        return (label,*[int(ns[i]) for i in (True,False)],means[True],means[False],
             means[True]-means[False],(means[True]-means[False])/np.sqrt((variances[True]+variances[False])/2))
    def raw(label,sub):
        grouped=sub.groupby("yes").sofa
        return report(label,grouped.mean(),grouped.var(),grouped.count())
    comparison=[raw("all_available_scores",d)]
    stat=d.groupby(["pattern","yes"]).sofa.agg(["mean","var","size"])
    size=stat["size"].unstack(fill_value=0);good=size.index[(size>=10).all(axis=1)]
    assert len(good)>0
    overlap=d[d.pattern.isin(good)]
    comparison.append(raw("overlap_raw",overlap))
    freq=overlap.pattern.value_counts(normalize=True)
    means={};vrs={}
    for yes in [True,False]:
        tab=stat.xs(yes,level="yes").loc[freq.index]
        mu=float((freq*tab["mean"]).sum())
        means[yes]=mu
        vrs[yes]=float((freq*(tab["var"]+(tab["mean"]-mu)**2)).sum())
    comparison.append(report("overlap_standardized_pattern",means,vrs,overlap.groupby("yes").size()))
    complete=d[d.observed==6]
    if set(complete.yes.unique())=={True,False} and complete.groupby("yes").size().min()>=10:
        comparison.append(raw("all_six_components_observed",complete))
    pd.DataFrame(coverage,columns=["group","component","valid_score_n","count","pct","observed_zero_n","observed_zero_pct","mean_measured_components"]).to_csv(targets[0],index=False,mode="x",float_format="%.4f")
    summary=pd.DataFrame(comparison,columns=["comparison","with_n","without_n","with_mean","without_mean","mean_difference","smd"])
    summary.to_csv(targets[1],index=False,mode="x",float_format="%.6f")
    print("SOFA totals and measurement-pattern comparisons verified.")
if __name__=="__main__":main()
