"""Run both read-only SQL queries locally. Send analysis columns to R via an anonymous pipe."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os
import subprocess
import sys
import pandas as pd

from revision_io import DBS, OUTPUTS, REV, R_DIR, SQL_DIR, cohort, connection, R_ENV, r_path

def dataset(db):
    folder, filename, expected = DBS[db]
    key = "stay_id" if db == "mimic" else "patientunitstayid"
    fields = [key, "baseline_glucose", "baseline_na", "baseline_ph", "baseline_bicarbonate",
              "followup_na", "followup_glucose", "followup_hours", "predicted_followup_na_katz",
              "predicted_followup_na_hillier", "baseline_glucose_stratum", "glucose_direction"]
    if db == "mimic":
        fields += ["subject_id", "isotonic_ml", "strong_sodium_or_osmotic_therapy"]
    else:
        fields += ["uniquepid", "hospitalid"]
    data = pd.read_csv(OUTPUTS / folder / filename, usecols=fields)
    person = "subject_id" if db == "mimic" else "uniquepid"
    assert len(data) == expected and data[person].notna().all() and data[person].is_unique
    sql = (SQL_DIR / (("59" if db == "mimic" else "60") + "_" + db + "_v3.sql")).read_text("utf-8")
    param = cohort(db)
    with connection(db) as conn:
        cur = conn.execute(sql, (param,), prepare=False)
        flags = pd.DataFrame(cur.fetchall(), columns=[x.name for x in cur.description])
    assert len(flags) == expected and flags[key].is_unique
    data = data.merge(flags, on=key, how="left", validate="one_to_one", sort=False, indicator=True)
    assert (data["_merge"] == "both").all() and data.followup_hours.gt(2).all() and data.followup_hours.le(6).all()
    data["cluster"] = range(1, expected + 1) if db == "mimic" else pd.factorize(data.hospitalid, sort=True)[0] + 1
    if db == "eicu":
        assert data.hospitalid.notna().all()
    data["database"] = db
    return data.drop(columns=[key, person, "_merge", "hospitalid"], errors="ignore")

def main():
    output = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else REV
    output.mkdir(parents=True, exist_ok=True)
    targets = ["crisis_formula_metrics.csv", "crisis_paired.csv", "paired_strata.csv",
               "table2_paired.csv", "mimic_treatment.csv", "eicu_infusion_coverage.csv", "crisis_ascertainment.csv"]
    assert all(not (output / name).exists() for name in targets), "Use an empty destination for a rerun"
    with ThreadPoolExecutor(max_workers=2) as pool:
        data = pd.concat(list(pool.map(dataset, ["mimic", "eicu"])), ignore_index=True)
    rscript = os.environ.get("RSCRIPT", "Rscript")
    result = subprocess.run([rscript, "--vanilla", "--encoding=UTF-8", "73_revision_analysis.R", r_path(output), r_path(OUTPUTS)],
                            cwd=R_DIR, env=R_ENV,
                            input=data.to_csv(index=False, na_rep="NA").encode("utf-8"), capture_output=True)
    if result.returncode:
        # Only fixed code / assertion messages are emitted, never bound parameters or source rows.
        for line in result.stderr.decode("utf-8", errors="replace").splitlines():
            if "REVISION_CHECK" in line:
                print(line[line.index("REVISION_CHECK"):][:160])
        raise RuntimeError("R aggregate validation failed")
    assert all((output / name).is_file() for name in targets)
    print("Cohort and formula checks passed. Aggregate outputs written.")

if __name__ == "__main__":
    try:
        main()
    except Exception as err:
        print("Revision analysis failed", type(err).__name__, getattr(err, "sqlstate", "") or "")
        if isinstance(err, AssertionError) and str(err) == "Use an empty destination for a rerun":
            print(str(err))
        sys.exit(1)
