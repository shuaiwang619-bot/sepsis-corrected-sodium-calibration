"""Paths and read-only PostgreSQL connections for the revision scripts."""
from pathlib import Path
import csv
import os

ROOT = Path(__file__).resolve().parents[2]
OUTPUTS = Path(os.environ.get("SODIUM_OUTPUTS", ROOT / "outputs")).resolve()
REV = OUTPUTS / "revision_analysis_20261130"
SUP = REV / "supplement_20261203"
SQL_DIR = ROOT / "sql" / "revision"
R_DIR = ROOT / "R" / "revision"
R_ENV = {**os.environ, "LC_ALL": ".UTF-8" if os.name == "nt" else "C", "LANGUAGE": "en"}
DBS = {
    "mimic": ("mimic_corrected_sodium_calibration_final_20260730", "mimic_event_level.csv", 1539),
    "eicu": ("eicu_corrected_sodium_calibration_20260730", "eicu_event_level.csv", 643),
}


def r_path(path):
    # R on Windows can lose non-ASCII characters in absolute paths under the C locale.
    try:
        return os.path.relpath(path, R_DIR)
    except ValueError:  # Separate Windows volumes have no relative path.
        return str(path)


def connection(database):
    import psycopg

    config = {"mimic": "MIMIC_DSN", "eicu": "EICU_DSN"}[database]
    if not os.environ.get(config):
        raise ValueError(f"Configure {config} with a local PostgreSQL connection or service name.")
    return psycopg.connect(os.environ[config], options="-c default_transaction_read_only=on")


def cohort(database):
    """Bind only the columns declared by the matching revision SQL query."""
    from psycopg.types.json import Jsonb

    folder, filename, expected = DBS[database]
    key = "stay_id" if database == "mimic" else "patientunitstayid"
    shared = ["baseline_glucose", "baseline_na", "baseline_ph", "baseline_bicarbonate", "lab_dka", "lab_hhs"]
    fields = (
        ["subject_id", "hadm_id", key, "baseline_specimen_id", "baseline_time", "followup_time",
         "isotonic_ml", "any_mapped_fluid_record", "strong_sodium_or_osmotic_therapy"]
        if database == "mimic" else [key, "hospitalid", "baseline_offset", "followup_offset"]
    )
    with (OUTPUTS / folder / filename).open(encoding="utf-8-sig", newline="") as stream:
        rows = [{k: (row[k] if row[k] not in ("", "NA", "NULL") else None)
                 for k in fields + shared} for row in csv.DictReader(stream)]
    assert len(rows) == expected and len({row[key] for row in rows}) == expected
    return Jsonb(rows)
