-- MIMIC-IV early real-world calibration of corrected sodium equations.
-- Main unit: one first adult Sepsis-3 ICU stay per patient.
-- Baseline: closest same-specimen central chemistry Na+glucose in ICU [-6h,+6h].
-- Follow-up: first same-specimen pair >2h and <=6h after baseline.
-- Main cohort does not restrict baseline sodium or observed glucose change.
-- Diagnosis-based DKA/HHS exclusions define the primary cohort; laboratory
-- DKA/HHS flags are retained for a stricter sensitivity analysis.
-- All objects are temporary; CSV files are exported before ROLLBACK.

\set ON_ERROR_STOP on

BEGIN;
SET LOCAL statement_timeout = '0';
SET LOCAL max_parallel_workers_per_gather = 4;

-- 1. First adult Sepsis-3 ICU stay per patient.
CREATE TEMP TABLE cs59_cohort ON COMMIT DROP AS
WITH sepsis_stays AS (
    SELECT DISTINCT stay_id
    FROM mimiciv_derived.sepsis3
    WHERE sepsis3 IS TRUE
), linked AS (
    SELECT
        i.subject_id,
        i.hadm_id,
        i.stay_id,
        p.anchor_age
          + EXTRACT(YEAR FROM i.intime)::integer
          - p.anchor_year AS age,
        p.gender,
        a.admittime,
        a.dischtime,
        a.deathtime,
        a.hospital_expire_flag,
        i.first_careunit,
        i.intime,
        i.outtime
    FROM sepsis_stays AS s
    JOIN mimiciv_icu.icustays AS i USING (stay_id)
    JOIN mimiciv_hosp.patients AS p USING (subject_id)
    JOIN mimiciv_hosp.admissions AS a
      ON a.subject_id = i.subject_id
     AND a.hadm_id = i.hadm_id
), ranked AS (
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY subject_id
            ORDER BY intime, stay_id
        ) AS patient_rank
    FROM linked
    WHERE age >= 18
)
SELECT *
FROM ranked
WHERE patient_rank = 1;

CREATE UNIQUE INDEX ON cs59_cohort (stay_id);
CREATE INDEX ON cs59_cohort (subject_id, hadm_id, intime);
ANALYZE cs59_cohort;

-- 2. Candidate central chemistry pairs. The +12h limit covers a baseline
-- as late as ICU +6h followed for another 6h.
CREATE TEMP TABLE cs59_pair_raw ON COMMIT DROP AS
WITH source AS (
    SELECT
        c.subject_id,
        c.hadm_id,
        c.stay_id,
        c.intime,
        c.outtime,
        ch.specimen_id,
        ch.charttime AS pair_time,
        ch.sodium::numeric AS sodium_mmol_l,
        ch.glucose::numeric AS glucose_mg_dl,
        ch.bicarbonate::numeric AS bicarbonate_mmol_l,
        COUNT(*) OVER (
            PARTITION BY c.stay_id, ch.specimen_id
        ) AS chemistry_rows_in_specimen,
        ROW_NUMBER() OVER (
            PARTITION BY c.stay_id, ch.specimen_id
            ORDER BY ch.charttime
        ) AS source_rank
    FROM cs59_cohort AS c
    JOIN mimiciv_derived.chemistry AS ch
      ON ch.subject_id = c.subject_id
     AND ch.hadm_id = c.hadm_id
     AND ch.charttime >= c.intime - INTERVAL '6 hours'
     AND ch.charttime <= c.intime + INTERVAL '12 hours'
    WHERE ch.specimen_id IS NOT NULL
      AND ch.sodium BETWEEN 100 AND 200
      AND ch.glucose BETWEEN 10 AND 2000
)
SELECT
    subject_id,
    hadm_id,
    stay_id,
    intime,
    outtime,
    specimen_id,
    pair_time,
    sodium_mmol_l,
    glucose_mg_dl,
    bicarbonate_mmol_l,
    chemistry_rows_in_specimen
FROM source
WHERE source_rank = 1;

CREATE UNIQUE INDEX ON cs59_pair_raw (stay_id, specimen_id);
CREATE INDEX ON cs59_pair_raw (subject_id, hadm_id, pair_time);
ANALYZE cs59_pair_raw;

-- 3. Unit hard gate from raw labevents.
CREATE TEMP TABLE cs59_lab_unit_rows ON COMMIT DROP AS
SELECT
    p.subject_id,
    p.hadm_id,
    p.stay_id,
    p.specimen_id,
    l.itemid,
    d.label,
    d.fluid,
    d.category,
    l.valuenum::numeric AS lab_value,
    COALESCE(NULLIF(trim(l.valueuom), ''), '[NULL/BLANK]') AS unit,
    CASE
        WHEN l.itemid IN (50931, 52569) THEN 'glucose'
        WHEN l.itemid IN (50983, 52623) THEN 'sodium'
    END AS analyte,
    CASE
        WHEN l.itemid IN (50931, 52569)
            THEN lower(trim(COALESCE(l.valueuom, ''))) = 'mg/dl'
        WHEN l.itemid IN (50983, 52623)
            THEN lower(trim(COALESCE(l.valueuom, '')))
                 IN ('meq/l', 'mmol/l')
        ELSE FALSE
    END AS unit_ok
FROM cs59_pair_raw AS p
JOIN mimiciv_hosp.labevents AS l
  ON l.subject_id = p.subject_id
 AND l.hadm_id = p.hadm_id
 AND l.specimen_id = p.specimen_id
JOIN mimiciv_hosp.d_labitems AS d USING (itemid)
WHERE l.itemid IN (50931, 52569, 50983, 52623)
  AND l.valuenum IS NOT NULL;

CREATE INDEX ON cs59_lab_unit_rows (stay_id, specimen_id, analyte);

CREATE TEMP TABLE cs59_unit_audit ON COMMIT DROP AS
SELECT
    analyte,
    itemid,
    label,
    fluid,
    category,
    unit,
    COUNT(*)::bigint AS rows_n,
    COUNT(DISTINCT stay_id)::bigint AS stays_n,
    COUNT(*) FILTER (WHERE NOT unit_ok)::bigint AS bad_unit_rows_n,
    MIN(lab_value) AS min_value,
    percentile_cont(0.01) WITHIN GROUP (ORDER BY lab_value) AS p01,
    percentile_cont(0.50) WITHIN GROUP (ORDER BY lab_value) AS median_value,
    percentile_cont(0.99) WITHIN GROUP (ORDER BY lab_value) AS p99,
    MAX(lab_value) AS max_value
FROM cs59_lab_unit_rows
GROUP BY analyte, itemid, label, fluid, category, unit;

CREATE TEMP TABLE cs59_valid_specimen ON COMMIT DROP AS
SELECT
    stay_id,
    specimen_id
FROM cs59_lab_unit_rows
GROUP BY stay_id, specimen_id
HAVING COUNT(DISTINCT analyte) = 2
   AND BOOL_AND(unit_ok);

CREATE UNIQUE INDEX ON cs59_valid_specimen (stay_id, specimen_id);

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM cs59_lab_unit_rows
        WHERE NOT unit_ok
    ) THEN
        RAISE EXCEPTION
            'Na/glucose unit hard gate failed; inspect cs59_unit_audit';
    END IF;
END
$$;

CREATE TEMP TABLE cs59_pair ON COMMIT DROP AS
SELECT p.*
FROM cs59_pair_raw AS p
JOIN cs59_valid_specimen AS v USING (stay_id, specimen_id);

CREATE UNIQUE INDEX ON cs59_pair (stay_id, specimen_id);
CREATE INDEX ON cs59_pair (stay_id, pair_time);
ANALYZE cs59_pair;

-- 4. Baseline is closest to ICU admission; ties prefer pre-ICU specimens.
CREATE TEMP TABLE cs59_baseline ON COMMIT DROP AS
SELECT DISTINCT ON (p.stay_id)
    p.*,
    ABS(EXTRACT(EPOCH FROM (p.pair_time - p.intime))) / 60.0
        AS distance_to_icu_min
FROM cs59_pair AS p
WHERE p.pair_time BETWEEN p.intime - INTERVAL '6 hours'
                      AND p.intime + INTERVAL '6 hours'
ORDER BY
    p.stay_id,
    ABS(EXTRACT(EPOCH FROM (p.pair_time - p.intime))),
    CASE WHEN p.pair_time <= p.intime THEN 0 ELSE 1 END,
    p.pair_time,
    p.specimen_id;

CREATE UNIQUE INDEX ON cs59_baseline (stay_id);

-- 5. Diagnosis-based DKA/HHS and ESRD/chronic dialysis exclusions.
CREATE TEMP TABLE cs59_dx_flags ON COMMIT DROP AS
WITH codes AS (
    SELECT
        c.stay_id,
        d.icd_version,
        upper(replace(trim(d.icd_code), '.', '')) AS code
    FROM cs59_cohort AS c
    LEFT JOIN mimiciv_hosp.diagnoses_icd AS d
      ON d.subject_id = c.subject_id
     AND d.hadm_id = c.hadm_id
)
SELECT
    stay_id,
    COUNT(*) FILTER (
        WHERE (icd_version = 9 AND code ~ '^(2491|2501)')
           OR (icd_version = 10 AND code ~ '^E(08|09|10|11|13)1')
    ) > 0 AS dka_diagnosis,
    COUNT(*) FILTER (
        WHERE (icd_version = 9 AND code ~ '^(2492|2502)')
           OR (icd_version = 10 AND code ~ '^E(08|09|10|11|13)0')
    ) > 0 AS hhs_diagnosis,
    COUNT(*) FILTER (
        WHERE (icd_version = 9
               AND code IN ('5856', 'V4511', 'V560', 'V568'))
           OR (icd_version = 10
               AND code IN ('N186', 'Z992', 'Z4901', 'Z4902'))
    ) > 0 AS esrd_or_chronic_dialysis
FROM codes
GROUP BY stay_id;

CREATE UNIQUE INDEX ON cs59_dx_flags (stay_id);

-- Closest valid blood-gas pH within 6h of the baseline chemistry pair.
CREATE TEMP TABLE cs59_baseline_ph ON COMMIT DROP AS
SELECT DISTINCT ON (b.stay_id)
    b.stay_id,
    g.charttime AS ph_time,
    g.specimen AS ph_specimen,
    g.ph::numeric AS baseline_ph
FROM cs59_baseline AS b
JOIN mimiciv_derived.bg AS g
  ON g.subject_id = b.subject_id
 AND g.hadm_id = b.hadm_id
 AND g.charttime BETWEEN b.pair_time - INTERVAL '6 hours'
                     AND b.pair_time + INTERVAL '6 hours'
WHERE g.ph BETWEEN 6.5 AND 8.0
ORDER BY
    b.stay_id,
    ABS(EXTRACT(EPOCH FROM (g.charttime - b.pair_time))),
    CASE WHEN g.charttime <= b.pair_time THEN 0 ELSE 1 END,
    g.charttime;

CREATE UNIQUE INDEX ON cs59_baseline_ph (stay_id);

CREATE TEMP TABLE cs59_baseline_eligible ON COMMIT DROP AS
SELECT
    c.subject_id,
    c.hadm_id,
    c.stay_id,
    c.age,
    c.gender,
    c.hospital_expire_flag,
    c.first_careunit,
    c.intime,
    c.outtime,
    b.specimen_id AS baseline_specimen_id,
    b.pair_time AS baseline_time,
    b.distance_to_icu_min,
    b.sodium_mmol_l AS baseline_na,
    b.glucose_mg_dl AS baseline_glucose,
    b.bicarbonate_mmol_l AS baseline_bicarbonate,
    p.baseline_ph,
    p.ph_time,
    p.ph_specimen,
    2.0 * b.sodium_mmol_l + b.glucose_mg_dl / 18.0
        AS baseline_effective_osmolality,
    COALESCE((
        b.glucose_mg_dl >= 250
        AND b.bicarbonate_mmol_l < 18
        AND p.baseline_ph < 7.30
    ), FALSE) AS lab_dka,
    (
        b.glucose_mg_dl >= 600
        AND 2.0 * b.sodium_mmol_l + b.glucose_mg_dl / 18.0 >= 320
    ) AS lab_hhs,
    s.sofa AS first_day_sofa,
    COALESCE(d.dka_diagnosis, FALSE) AS dka_diagnosis,
    COALESCE(d.hhs_diagnosis, FALSE) AS hhs_diagnosis,
    COALESCE(d.esrd_or_chronic_dialysis, FALSE)
        AS esrd_or_chronic_dialysis
FROM cs59_cohort AS c
JOIN cs59_baseline AS b USING (stay_id)
LEFT JOIN cs59_dx_flags AS d USING (stay_id)
LEFT JOIN cs59_baseline_ph AS p USING (stay_id)
LEFT JOIN mimiciv_derived.first_day_sofa AS s USING (stay_id)
WHERE b.glucose_mg_dl >= 180;

CREATE UNIQUE INDEX ON cs59_baseline_eligible (stay_id);

CREATE TEMP TABLE cs59_pre_followup ON COMMIT DROP AS
SELECT *
FROM cs59_baseline_eligible
WHERE NOT dka_diagnosis
  AND NOT hhs_diagnosis
  AND NOT esrd_or_chronic_dialysis;

CREATE UNIQUE INDEX ON cs59_pre_followup (stay_id);

-- 6. First eligible follow-up >2h and <=6h after baseline.
CREATE TEMP TABLE cs59_followup ON COMMIT DROP AS
SELECT DISTINCT ON (e.stay_id)
    e.stay_id,
    p.specimen_id AS followup_specimen_id,
    p.pair_time AS followup_time,
    p.sodium_mmol_l AS followup_na,
    p.glucose_mg_dl AS followup_glucose,
    EXTRACT(EPOCH FROM (p.pair_time - e.baseline_time)) / 3600.0
        AS followup_hours
FROM cs59_pre_followup AS e
JOIN cs59_pair AS p
  ON p.stay_id = e.stay_id
 AND p.specimen_id <> e.baseline_specimen_id
 AND p.pair_time > e.baseline_time + INTERVAL '2 hours'
 AND p.pair_time <= e.baseline_time + INTERVAL '6 hours'
 AND p.pair_time <= COALESCE(e.outtime, e.baseline_time + INTERVAL '6 hours')
ORDER BY e.stay_id, p.pair_time, p.specimen_id;

CREATE UNIQUE INDEX ON cs59_followup (stay_id);

-- 7. Any RRT from 24h before baseline through follow-up, including another
-- ICU stay in the same hospital admission.
CREATE TEMP TABLE cs59_rrt_flag ON COMMIT DROP AS
SELECT
    e.stay_id,
    COUNT(r.stay_id) > 0 AS rrt_in_exclusion_window,
    MIN(r.charttime) AS first_rrt_time
FROM cs59_pre_followup AS e
JOIN cs59_followup AS f USING (stay_id)
LEFT JOIN mimiciv_icu.icustays AS ri
  ON ri.hadm_id = e.hadm_id
LEFT JOIN mimiciv_derived.rrt AS r
  ON r.stay_id = ri.stay_id
 AND r.charttime > e.baseline_time - INTERVAL '24 hours'
 AND r.charttime <= f.followup_time
 AND (
      COALESCE(r.dialysis_present, 0) = 1
      OR COALESCE(r.dialysis_active, 0) = 1
 )
GROUP BY e.stay_id;

CREATE UNIQUE INDEX ON cs59_rrt_flag (stay_id);

CREATE TEMP TABLE cs59_analysis_base ON COMMIT DROP AS
SELECT
    e.*,
    f.followup_specimen_id,
    f.followup_time,
    f.followup_na,
    f.followup_glucose,
    f.followup_hours,
    COALESCE(r.rrt_in_exclusion_window, FALSE)
        AS rrt_in_exclusion_window,
    r.first_rrt_time
FROM cs59_pre_followup AS e
JOIN cs59_followup AS f USING (stay_id)
LEFT JOIN cs59_rrt_flag AS r USING (stay_id)
WHERE NOT COALESCE(r.rrt_in_exclusion_window, FALSE);

CREATE UNIQUE INDEX ON cs59_analysis_base (stay_id);
ANALYZE cs59_analysis_base;

-- 8. Audited mapped fluids and strong sodium/osmotic interventions during
-- the baseline-to-follow-up interval.
CREATE TEMP TABLE cs59_fluid_map (
    itemid integer PRIMARY KEY,
    expected_label text NOT NULL,
    fluid_class text NOT NULL,
    nominal_sodium_meq_per_ml numeric
) ON COMMIT DROP;

INSERT INTO cs59_fluid_map VALUES
    (225158, 'NaCl 0.9%',                     'isotonic',       0.1540),
    (225825, 'D5NS',                          'isotonic',       0.1540),
    (225827, 'D5LR',                          'isotonic',       0.1300),
    (225828, 'LR',                            'isotonic',       0.1300),
    (225159, 'NaCl 0.45%',                    'hypotonic',      0.0770),
    (225823, 'D5 1/2NS',                      'hypotonic',      0.0770),
    (225941, 'D5 1/4NS',                      'hypotonic',      0.0385),
    (220949, 'Dextrose 5%',                   'sodium_free',    0.0000),
    (220950, 'Dextrose 10%',                  'sodium_free',    0.0000),
    (220952, 'Dextrose 50%',                  'sodium_free',    0.0000),
    (228140, 'Dextrose 20%',                  'sodium_free',    0.0000),
    (228141, 'Dextrose 30%',                  'sodium_free',    0.0000),
    (228142, 'Dextrose 40%',                  'sodium_free',    0.0000),
    (225797, 'Free Water',                    'sodium_free',    0.0000),
    (225944, 'Sterile Water',                 'sodium_free',    0.0000),
    (225161, 'NaCl 3% (Hypertonic Saline)',   'concentrated',   0.5130),
    (228341, 'NaCl 23.4%',                    'concentrated',   4.0000),
    (227533, 'Sodium Bicarbonate 8.4% (Amp)', 'bicarbonate',    1.0000);

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM cs59_fluid_map AS m
        LEFT JOIN mimiciv_icu.d_items AS d USING (itemid)
        WHERE d.itemid IS NULL
           OR d.label <> m.expected_label
           OR lower(COALESCE(d.unitname, '')) <> 'ml'
    ) THEN
        RAISE EXCEPTION
            'Fluid map hard gate failed; inspect d_items labels/units';
    END IF;
END
$$;

CREATE TEMP TABLE cs59_fluid_interval ON COMMIT DROP AS
WITH source AS (
    SELECT
        e.stay_id,
        e.baseline_time,
        e.followup_time,
        ie.itemid,
        d.label,
        m.fluid_class,
        m.nominal_sodium_meq_per_ml,
        ie.starttime,
        ie.endtime,
        ie.amount,
        ie.amountuom,
        ie.statusdescription,
        CASE
            WHEN lower(ie.amountuom) = 'ml' THEN ie.amount::numeric
            WHEN lower(ie.amountuom) = 'l' THEN 1000.0 * ie.amount::numeric
        END AS full_amount_ml
    FROM cs59_analysis_base AS e
    JOIN mimiciv_icu.inputevents AS ie
      ON ie.stay_id = e.stay_id
     AND (
          (
              ie.endtime > ie.starttime
              AND ie.starttime < e.followup_time
              AND ie.endtime > e.baseline_time
          )
          OR (
              ie.endtime = ie.starttime
              AND ie.starttime > e.baseline_time
              AND ie.starttime <= e.followup_time
          )
     )
    JOIN cs59_fluid_map AS m USING (itemid)
    JOIN mimiciv_icu.d_items AS d USING (itemid)
    WHERE ie.amount > 0
      AND lower(ie.amountuom) IN ('ml', 'l')
      AND COALESCE(ie.statusdescription, '') <> 'Rewritten'
)
SELECT
    source.*,
    (
        full_amount_ml
        * CASE
            WHEN endtime > starttime THEN
                EXTRACT(EPOCH FROM (
                    LEAST(endtime, followup_time)
                    - GREATEST(starttime, baseline_time)
                ))
                / NULLIF(EXTRACT(EPOCH FROM (endtime - starttime)), 0)
            ELSE 1.0
          END
    )::numeric AS amount_ml_in_window
FROM source;

CREATE INDEX ON cs59_fluid_interval (stay_id, fluid_class);

CREATE TEMP TABLE cs59_mannitol_flag ON COMMIT DROP AS
SELECT
    e.stay_id,
    COUNT(*)::integer AS mannitol_rows_n
FROM cs59_analysis_base AS e
JOIN mimiciv_icu.inputevents AS ie
  ON ie.stay_id = e.stay_id
 AND ie.itemid = 227531
 AND ie.amount > 0
 AND COALESCE(ie.statusdescription, '') <> 'Rewritten'
 AND (
      (
          ie.endtime > ie.starttime
          AND ie.starttime < e.followup_time
          AND ie.endtime > e.baseline_time
      )
      OR (
          ie.endtime = ie.starttime
          AND ie.starttime > e.baseline_time
          AND ie.starttime <= e.followup_time
      )
 )
GROUP BY e.stay_id;

CREATE UNIQUE INDEX ON cs59_mannitol_flag (stay_id);

CREATE TEMP TABLE cs59_fluid_summary ON COMMIT DROP AS
SELECT
    e.stay_id,
    COUNT(f.itemid)::integer AS mapped_fluid_rows_n,
    COALESCE(SUM(f.amount_ml_in_window) FILTER (
        WHERE f.fluid_class = 'isotonic'
    ), 0)::numeric AS isotonic_ml,
    COALESCE(SUM(f.amount_ml_in_window) FILTER (
        WHERE f.fluid_class = 'hypotonic'
    ), 0)::numeric AS hypotonic_ml,
    COALESCE(SUM(f.amount_ml_in_window) FILTER (
        WHERE f.fluid_class = 'sodium_free'
    ), 0)::numeric AS sodium_free_ml,
    COALESCE(SUM(f.amount_ml_in_window) FILTER (
        WHERE f.fluid_class = 'concentrated'
    ), 0)::numeric AS concentrated_sodium_ml,
    COALESCE(SUM(f.amount_ml_in_window) FILTER (
        WHERE f.fluid_class = 'bicarbonate'
    ), 0)::numeric AS bicarbonate_ml,
    COALESCE(SUM(
        f.amount_ml_in_window * f.nominal_sodium_meq_per_ml
    ), 0)::numeric AS nominal_sodium_input_meq
FROM cs59_analysis_base AS e
LEFT JOIN cs59_fluid_interval AS f USING (stay_id)
GROUP BY e.stay_id;

CREATE UNIQUE INDEX ON cs59_fluid_summary (stay_id);

CREATE TEMP TABLE cs59_fluid_audit ON COMMIT DROP AS
SELECT
    f.itemid,
    f.label,
    f.fluid_class,
    f.amountuom,
    COUNT(*)::bigint AS rows_n,
    COUNT(DISTINCT f.stay_id)::bigint AS stays_n,
    MIN(f.amount_ml_in_window) AS min_amount_ml,
    percentile_cont(0.01) WITHIN GROUP (
        ORDER BY f.amount_ml_in_window
    ) AS p01_amount_ml,
    percentile_cont(0.50) WITHIN GROUP (
        ORDER BY f.amount_ml_in_window
    ) AS median_amount_ml,
    percentile_cont(0.99) WITHIN GROUP (
        ORDER BY f.amount_ml_in_window
    ) AS p99_amount_ml,
    MAX(f.amount_ml_in_window) AS max_amount_ml
FROM cs59_fluid_interval AS f
GROUP BY f.itemid, f.label, f.fluid_class, f.amountuom;

-- 9. Final event-level dataset.
CREATE TEMP TABLE cs59_event ON COMMIT DROP AS
SELECT
    e.*,
    (e.followup_glucose - e.baseline_glucose)::numeric AS delta_glucose,
    (e.baseline_glucose - e.followup_glucose)::numeric AS glucose_drop,
    (e.followup_na - e.baseline_na)::numeric AS delta_na,
    (
        e.baseline_na
        + 1.6 * (e.baseline_glucose - e.followup_glucose) / 100.0
    )::numeric AS predicted_followup_na_katz,
    (
        e.baseline_na
        + 2.4 * (e.baseline_glucose - e.followup_glucose) / 100.0
    )::numeric AS predicted_followup_na_hillier,
    CASE
        WHEN e.baseline_glucose < 300 THEN '180-299'
        WHEN e.baseline_glucose < 400 THEN '300-399'
        ELSE '>=400'
    END AS baseline_glucose_stratum,
    CASE
        WHEN e.followup_hours <= 4 THEN '>2-4h'
        ELSE '>4-6h'
    END AS interval_stratum,
    CASE
        WHEN e.baseline_na < 135 THEN '<135'
        WHEN e.baseline_na <= 145 THEN '135-145'
        ELSE '>145'
    END AS baseline_na_stratum,
    CASE
        WHEN e.followup_glucose < e.baseline_glucose THEN 'decrease'
        WHEN e.followup_glucose > e.baseline_glucose THEN 'increase'
        ELSE 'unchanged'
    END AS glucose_direction,
    f.mapped_fluid_rows_n,
    f.isotonic_ml,
    f.hypotonic_ml,
    f.sodium_free_ml,
    f.concentrated_sodium_ml,
    f.bicarbonate_ml,
    f.nominal_sodium_input_meq,
    f.mapped_fluid_rows_n > 0 AS any_mapped_fluid_record,
    (
        f.concentrated_sodium_ml > 0
        OR f.bicarbonate_ml > 0
        OR COALESCE(m.mannitol_rows_n, 0) > 0
    ) AS strong_sodium_or_osmotic_therapy,
    COALESCE(m.mannitol_rows_n, 0)::integer AS mannitol_rows_n
FROM cs59_analysis_base AS e
JOIN cs59_fluid_summary AS f USING (stay_id)
LEFT JOIN cs59_mannitol_flag AS m USING (stay_id);

CREATE UNIQUE INDEX ON cs59_event (stay_id);

-- 10. Screening export for follow-up selection diagnostics.
CREATE TEMP TABLE cs59_screening ON COMMIT DROP AS
SELECT
    e.subject_id,
    e.hadm_id,
    e.stay_id,
    e.age,
    e.gender,
    e.hospital_expire_flag,
    e.first_careunit,
    e.intime,
    e.outtime,
    e.baseline_specimen_id,
    e.baseline_time,
    e.distance_to_icu_min,
    e.baseline_na,
    e.baseline_glucose,
    e.baseline_bicarbonate,
    e.baseline_ph,
    e.baseline_effective_osmolality,
    e.lab_dka,
    e.lab_hhs,
    e.first_day_sofa,
    f.followup_specimen_id,
    f.followup_time,
    f.followup_na,
    f.followup_glucose,
    f.followup_hours,
    f.stay_id IS NOT NULL AS has_eligible_followup,
    COALESCE(r.rrt_in_exclusion_window, FALSE)
        AS rrt_in_exclusion_window,
    (
        f.stay_id IS NOT NULL
        AND NOT COALESCE(r.rrt_in_exclusion_window, FALSE)
    ) AS in_final_analysis
FROM cs59_pre_followup AS e
LEFT JOIN cs59_followup AS f USING (stay_id)
LEFT JOIN cs59_rrt_flag AS r USING (stay_id);

CREATE UNIQUE INDEX ON cs59_screening (stay_id);

CREATE TEMP TABLE cs59_flow ON COMMIT DROP AS
SELECT 1 AS step,
       'adult_first_sepsis3_icu_stay'::text AS criterion,
       COUNT(*)::bigint AS n
FROM cs59_cohort
UNION ALL
SELECT 2, 'valid_same_specimen_baseline_in_icu_minus6_plus6h', COUNT(*)
FROM cs59_baseline
UNION ALL
SELECT 3, 'baseline_glucose_ge_180', COUNT(*)
FROM cs59_baseline_eligible
UNION ALL
SELECT 4, 'exclude_dka_hhs_diagnosis', COUNT(*)
FROM cs59_baseline_eligible
WHERE NOT dka_diagnosis AND NOT hhs_diagnosis
UNION ALL
SELECT 5, 'exclude_esrd_or_chronic_dialysis', COUNT(*)
FROM cs59_pre_followup
UNION ALL
SELECT 6, 'eligible_followup_gt2_to_le6h', COUNT(*)
FROM cs59_followup
UNION ALL
SELECT 7, 'exclude_rrt_baseline_minus24h_through_followup', COUNT(*)
FROM cs59_analysis_base
UNION ALL
SELECT 8, 'final_analysis_cohort', COUNT(*)
FROM cs59_event;

CREATE TEMP TABLE cs59_exclusion_summary ON COMMIT DROP AS
SELECT
    COUNT(*) FILTER (WHERE dka_diagnosis)::bigint AS dka_n,
    COUNT(*) FILTER (WHERE hhs_diagnosis)::bigint AS hhs_n,
    COUNT(*) FILTER (WHERE lab_dka)::bigint AS lab_dka_n,
    COUNT(*) FILTER (WHERE lab_hhs)::bigint AS lab_hhs_n,
    COUNT(*) FILTER (
        WHERE (lab_dka OR lab_hhs)
          AND NOT (dka_diagnosis OR hhs_diagnosis)
    )::bigint AS lab_only_dka_hhs_n,
    COUNT(*) FILTER (WHERE esrd_or_chronic_dialysis)::bigint
        AS esrd_or_chronic_dialysis_n
FROM cs59_baseline_eligible;

CREATE TEMP TABLE cs59_crisis_lab_audit ON COMMIT DROP AS
SELECT
    COUNT(*)::bigint AS hyperglycemic_baseline_n,
    COUNT(baseline_bicarbonate)::bigint AS bicarbonate_available_n,
    COUNT(baseline_ph)::bigint AS ph_available_n,
    COUNT(*) FILTER (
        WHERE baseline_bicarbonate IS NOT NULL
          AND baseline_ph IS NOT NULL
    )::bigint AS both_available_n,
    MIN(baseline_bicarbonate) AS bicarbonate_min,
    percentile_cont(0.5) WITHIN GROUP (
        ORDER BY baseline_bicarbonate
    ) AS bicarbonate_median,
    MAX(baseline_bicarbonate) AS bicarbonate_max,
    MIN(baseline_ph) AS ph_min,
    percentile_cont(0.5) WITHIN GROUP (
        ORDER BY baseline_ph
    ) AS ph_median,
    MAX(baseline_ph) AS ph_max
FROM cs59_baseline_eligible;

CREATE TEMP TABLE cs59_metadata ON COMMIT DROP AS
SELECT
    CURRENT_DATE::text AS run_date,
    current_database()::text AS database_name,
    current_setting('server_version')::text AS postgresql_version,
    'mimiciv_derived.sepsis3'::text AS sepsis_source,
    'first adult Sepsis-3 ICU stay per patient'::text AS denominator,
    'closest valid same-specimen central chemistry pair in ICU [-6h,+6h]'::text
        AS baseline_definition,
    'first valid same-specimen pair >2h and <=6h after baseline'::text
        AS followup_definition,
    'primary: diagnosis-based DKA/HHS; ESRD/chronic dialysis; any RRT baseline-24h through follow-up'::text
        AS main_exclusions,
    'exclude laboratory DKA (glucose>=250, bicarbonate<18, pH<7.30) or HHS (glucose>=600, effective osmolality>=320)'::text
        AS crisis_sensitivity,
    'no baseline sodium restriction; no delta-glucose restriction'::text
        AS main_inclusion_note,
    'absence of a mapped inputevent is not proof of no fluid administration'::text
        AS fluid_caveat;

-- 11. Small executable checks.
CREATE TEMP TABLE cs59_validation ON COMMIT DROP AS
SELECT 'duplicate_cohort_stay'::text AS check_name,
       COUNT(*) - COUNT(DISTINCT stay_id) AS error_n
FROM cs59_cohort
UNION ALL
SELECT 'duplicate_baseline_stay',
       COUNT(*) - COUNT(DISTINCT stay_id)
FROM cs59_baseline
UNION ALL
SELECT 'duplicate_final_stay',
       COUNT(*) - COUNT(DISTINCT stay_id)
FROM cs59_event
UNION ALL
SELECT 'baseline_glucose_below_180', COUNT(*)
FROM cs59_event
WHERE baseline_glucose < 180
UNION ALL
SELECT 'baseline_or_followup_specimen_reused', COUNT(*)
FROM cs59_event
WHERE baseline_specimen_id = followup_specimen_id
UNION ALL
SELECT 'followup_outside_gt2_to_le6h', COUNT(*)
FROM cs59_event
WHERE followup_hours <= 2 OR followup_hours > 6
UNION ALL
SELECT 'followup_after_icu_outtime', COUNT(*)
FROM cs59_event
WHERE outtime IS NOT NULL AND followup_time > outtime
UNION ALL
SELECT 'excluded_diagnosis_in_final', COUNT(*)
FROM cs59_event
WHERE dka_diagnosis OR hhs_diagnosis OR esrd_or_chronic_dialysis
UNION ALL
SELECT 'rrt_in_final', COUNT(*)
FROM cs59_event
WHERE rrt_in_exclusion_window
UNION ALL
SELECT 'invalid_mapped_fluid_amount', COUNT(*)
FROM cs59_fluid_interval
WHERE amount_ml_in_window IS NULL OR amount_ml_in_window <= 0
UNION ALL
SELECT 'final_missing_core_measurement', COUNT(*)
FROM cs59_event
WHERE baseline_na IS NULL
   OR baseline_glucose IS NULL
   OR followup_na IS NULL
   OR followup_glucose IS NULL
UNION ALL
SELECT 'invalid_lab_crisis_flag', COUNT(*)
FROM cs59_event
WHERE lab_dka IS NULL OR lab_hhs IS NULL;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM cs59_validation
        WHERE error_n <> 0
    ) THEN
        RAISE EXCEPTION
            'Calibration extraction self-check failed; inspect cs59_validation';
    END IF;
END
$$;

SELECT * FROM cs59_flow ORDER BY step;
SELECT * FROM cs59_exclusion_summary;
SELECT * FROM cs59_validation ORDER BY check_name;

\copy (SELECT * FROM cs59_metadata) TO 'outputs/mimic_corrected_sodium_calibration_final_20260730/mimic_metadata.csv' CSV HEADER
\copy (SELECT * FROM cs59_unit_audit ORDER BY analyte,itemid,unit) TO 'outputs/mimic_corrected_sodium_calibration_final_20260730/mimic_unit_audit.csv' CSV HEADER
\copy (SELECT * FROM cs59_flow ORDER BY step) TO 'outputs/mimic_corrected_sodium_calibration_final_20260730/mimic_flow.csv' CSV HEADER
\copy (SELECT * FROM cs59_exclusion_summary) TO 'outputs/mimic_corrected_sodium_calibration_final_20260730/mimic_exclusion_summary.csv' CSV HEADER
\copy (SELECT * FROM cs59_crisis_lab_audit) TO 'outputs/mimic_corrected_sodium_calibration_final_20260730/mimic_crisis_lab_audit.csv' CSV HEADER
\copy (SELECT * FROM cs59_fluid_audit ORDER BY fluid_class,itemid) TO 'outputs/mimic_corrected_sodium_calibration_final_20260730/mimic_fluid_item_audit.csv' CSV HEADER
\copy (SELECT * FROM cs59_screening ORDER BY subject_id,stay_id) TO 'outputs/mimic_corrected_sodium_calibration_final_20260730/mimic_screening_level.csv' CSV HEADER
\copy (SELECT * FROM cs59_event ORDER BY subject_id,stay_id) TO 'outputs/mimic_corrected_sodium_calibration_final_20260730/mimic_event_level.csv' CSV HEADER
\copy (SELECT * FROM cs59_validation ORDER BY check_name) TO 'outputs/mimic_corrected_sodium_calibration_final_20260730/mimic_validation.csv' CSV HEADER

ROLLBACK;
