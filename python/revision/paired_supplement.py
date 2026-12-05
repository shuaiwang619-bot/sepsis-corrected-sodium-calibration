"""Reuse frozen crisis intervals and generate the five exposure-specific sets of paired CIs."""
from pathlib import Path
import os
import subprocess
import sys
import pandas as pd
import numpy as np
from revision_io import REV, R_DIR, SUP, R_ENV, r_path
from run_revision import dataset

def main(dest):
    dest.mkdir(parents=True, exist_ok=True)
    targets=[dest/"crisis_contrasts.csv",dest/"treatment_contrasts.csv"]
    assert not any(x.exists() for x in targets)
    met=pd.read_csv(REV/"crisis_formula_metrics.csv",dtype={"n":str})
    pair=pd.read_csv(REV/"crisis_paired.csv",dtype={"n":str})
    rows=[]
    for row in pair.itertuples():
        group=met[(met.database==row.database)&(met.scenario==row.scenario)].set_index("formula")
        assert group.n.eq(row.n).all()
        for method in ["Katz","Hillier"]:
            m=group.loc[method]
            rows.append((row.database,row.scenario,row.n,method+"-Uncorrected",m.delta_vs_uncorrected,
                         m.delta_vs_uncorrected_lo,m.delta_vs_uncorrected_hi,"crisis_formula_metrics.csv"))
        assert abs(group.loc["Katz","mae"]-group.loc["Hillier","mae"]-row.estimate)<.00016
        rows.append((row.database,row.scenario,row.n,"Katz-Hillier",row.estimate,row.lower,row.upper,"crisis_paired.csv"))
    table=pd.DataFrame(rows,columns=["database","scenario","n","contrast","estimate","lower","upper","source"])
    # The frozen MIMIC dataset already contains the exact interval-anchored administered-insulin and fluid mapping.
    d=dataset("mimic")
    x=pd.DataFrame({"given":d.given.astype(int),"fluid":d.isotonic_ml})
    for name,col in [("Uncorrected","baseline_na"),("Katz","predicted_followup_na_katz"),("Hillier","predicted_followup_na_hillier")]:
        x[name]=(d[col]-d.followup_na).abs()
    r=os.environ.get("RSCRIPT","Rscript")
    p=subprocess.run([r,"--vanilla","--encoding=UTF-8","exposure_pairs.R",r_path(dest),r_path(REV)],
                     input=x.to_csv(index=False).encode("ascii"),cwd=R_DIR,
                     env=R_ENV,capture_output=True)
    if p.returncode: raise RuntimeError("R paired calculation or frozen-CI check failed")
    t=pd.read_csv(targets[1]);assert len(t)==15 and (t.lower<=t.estimate).all() and (t.estimate<=t.upper).all()
    frozen=pd.read_csv(REV/"mimic_treatment.csv")
    for k,z in t.groupby("level"):
        dim,level=k.split("_",1)
        m=frozen[(frozen.dimension==dim)&(frozen.level==level)].set_index("formula")
        assert np.allclose(z.estimate,[m.loc["Katz","mae"]-m.loc["Uncorrected","mae"],
                m.loc["Hillier","mae"]-m.loc["Uncorrected","mae"],m.loc["Katz","mae"]-m.loc["Hillier","mae"]],atol=.00011)
    table.to_csv(targets[0],index=False,mode="x")
    print("Crisis and treatment contrasts verified.")
if __name__=="__main__":
    main(Path(sys.argv[1]).resolve() if len(sys.argv)>1 else SUP)
