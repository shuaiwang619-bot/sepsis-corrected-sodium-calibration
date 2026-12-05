-- Read-only revision of SQL 60. One frozen cohort as a bound JSON array.
-- Executed locally using psycopg, with default_transaction_read_only=on.
with c as materialized (
 select * from jsonb_to_recordset(%s::jsonb) as x(
  patientunitstayid int,
  hospitalid int,
  baseline_offset int,
  followup_offset int,
  baseline_glucose numeric,
  baseline_na numeric,
  baseline_ph numeric,
  baseline_bicarbonate numeric,
  lab_dka boolean,
  lab_hhs boolean))

, lab as materialized (
 select c.patientunitstayid,l.labid,trim(lower(l.labname)) nm,l.labresult v,lower(trim(coalesce(l.labresulttext,''))) txt,lower(trim(coalesce(l.labmeasurenamesystem,''))) unit,
  l.labresultoffset=c.baseline_offset atbase
 from c join eicu_crd.lab l using(patientunitstayid) where l.labresultoffset between c.baseline_offset-360 and c.baseline_offset+360
 and lower(trim(l.labname)) in ('bun','serum osmolality','serum ketones')
), lx as (
 select patientunitstayid,(array_agg(v order by labid) filter(where nm='bun' and atbase and unit='mg/dl' and v>=0))[1] bun,
 bool_or(nm='serum osmolality' and unit in ('mosm/kg h2o','mosm/kg','mosmol/kg') and v>0) measured,
 bool_or(nm='serum ketones' and (v is not null or (txt<>'' and txt!~'^(cancel|unable|insufficien|not performed|not done|specimen|test not|error|qns|void|pending)'))) nonspecific from lab group by patientunitstayid
), cx as materialized (
 select c.patientunitstayid,lower(trim(l.labothername)) nm,
 case when coalesce(l.labotherresult,l.labothervaluetext) ~ '^\s*[0-9]+(\.[0-9]+)?(\s|$)' then
 substring(trim(coalesce(l.labotherresult,l.labothervaluetext)) from '^[0-9]+(?:\.[0-9]+)?')::numeric end v,
 lower(concat_ws(' ',l.labotherresult,l.labothervaluetext)) unittext,lower(btrim(regexp_replace(coalesce(nullif(btrim(l.labothervaluetext),''),l.labotherresult,''),'[.]$','','g'))) as token,
 abs(l.labotheroffset-c.baseline_offset) dist,l.labotheroffset,l.customlabid
 from c join eicu_crd.customlab l using(patientunitstayid)
 where l.labotheroffset between c.baseline_offset-360 and c.baseline_offset+360 and
 trim(lower(l.labothername)) in ('b-hydroxybutyrate','b-hydroxybutyratew','urine ketones')
), cr as (
 select *,case when token ~ '^(neg(ative)?|none|not detected|trace|tr)([[:space:].]|$)' or token ~ '^(1[+]|[+]1|[+])([[:space:]]|$)' or token~'^0([.]0+)?$' then false
    when token ~ '^([234][+]|[+][234]|[+]{2,4})([[:space:]]|$)' then true
    else null end as utest from cx
), cy as (
 select patientunitstayid,
 bool_or(nm like 'b-hydroxybutyrate%%' and (v is not null or (token<>'' and token!~'^(cancel|unable|insufficien|not performed|not done|specimen|test not|error|qns|void|pending)'))) any_bhb,
 (array_agg(v order by dist,labotheroffset,customlabid) filter(where nm like 'b-hydroxybutyrate%%' and unittext~'mmol[ /]*l' and v>=0))[1] bhb,
 (array_agg(utest order by dist,labotheroffset,customlabid) filter(where nm='urine ketones' and utest is not null))[1] utest,
 bool_or(nm='urine ketones' and (v is not null or (token<>'' and token!~'^(cancel|unable|insufficien|not performed|not done|specimen|qns)'))) urine_rec
 from cr group by patientunitstayid
), phist as (
 select c.patientunitstayid,p.pasthistoryenteredoffset at, lower(concat_ws(' ',p.pasthistorypath,p.pasthistoryvalue,p.pasthistoryvaluetext)) txt,
 p.pasthistoryenteredoffset<=c.baseline_offset in_time
 from c join eicu_crd.pasthistory p using(patientunitstayid)
 where lower(concat_ws(' ',p.pasthistorypath,p.pasthistoryvalue,p.pasthistoryvaluetext))~'diabet|(^|[^a-z])dm[12]?([^a-z]|$)'
), dmrec as (
 select patientunitstayid,in_time,case when txt~'(no history of diabetes|no diabetes|denies diabetes|no dm|negative for diabetes)' then false
 when txt!~'insipidus|family history|gestational' then true end flag from phist
 union all
 select c.patientunitstayid,d.diagnosisoffset<=c.baseline_offset,true from c join eicu_crd.diagnosis d using(patientunitstayid)
 where ((lower(d.diagnosisstring) ~ 'diabetes mellitus|type (i{1,2}|[12]) diabetes|insulin dependent diabetes|diabetic (neuropathy|nephropathy|retinopathy|ketoacidosis)' or
 upper(coalesce(d.icd9code,'')) ~ '(^|[^A-Z0-9])(249|250|E08|E09|E10|E11|E13)([.0-9]|$)') and
 lower(coalesce(d.diagnosisstring,'')) !~'insipidus|family history|gestational|rule out|suspect')
), di as (
 select patientunitstayid, case when bool_or(flag) filter(where in_time) then true
 when bool_or(not flag) filter(where in_time) then false end dm,
 bool_or(flag) dm_index from dmrec group by patientunitstayid
), base as (
 select c.*,cy.bhb,cy.utest,coalesce(cy.urine_rec,false) urine_rec,coalesce(lx.measured,false) measured,lx.bun,
 di.dm,coalesce(di.dm_index,false) dm_index,(coalesce(lx.nonspecific,false) or coalesce(cy.any_bhb,false)) blood_result
 from c left join lx using(patientunitstayid) left join cy using(patientunitstayid) left join di using(patientunitstayid)
)
, v as (
 select *, (baseline_glucose>=200 or dm) diabetic,
 CASE when bhb is not null and utest is not null and (bhb>=3)<>utest then null
 else coalesce(bhb>=3,utest) end ket,
 (baseline_ph<7.30 or baseline_bicarbonate<18) acid,
 (baseline_ph>=7.30 and baseline_bicarbonate>=15) noacid,
 (2*baseline_na+baseline_glucose/18.0>300 or 2*baseline_na+baseline_glucose/18.0+bun/2.8>320) hyperosm,
 ((bhb>=3)<>utest) conflict
 from base
), diagnosed as (
 select *, (diabetic and ket and acid) dka_v3,
 (baseline_glucose>=600 and hyperosm and not ket and noacid) hhs_v3,
 (blood_result or urine_rec or bhb is not null or utest is not null) ketone_result
 from v
), flags as (
 select *, (dka_v3 is true or hhs_v3 is true) strict_exclude,
 (baseline_glucose>=200 and acid is true and not ketone_result) possible_dka
 from diagnosed
)
, drip as (
 select distinct c.patientunitstayid from c join eicu_crd.infusiondrug i using(patientunitstayid)
 where i.infusionoffset between c.baseline_offset and c.followup_offset and i.drugname~*'(^|[^a-z])(insulin|humulin|novolin|humalog|novolog|lantus|levemir|apidra|glargine|lispro|aspart|detemir|glulisine|degludec|tresiba|toujeo|basaglar|admelog|fiasp|afrezza)([^a-z]|$)' and i.drugname!~*'pen needle|syringe only|insulin syringe|pump supply|order set|insulin protocol only|placebo|insulin.like growth|insulin antibody|insulin level|insulin assay'
 and ((case when (i.drugrate)::text ~ '^[[:space:]]*[0-9]+([.][0-9]+)?[[:space:]]*$' then (i.drugrate)::numeric>0 else false end) or (nullif(trim(i.drugrate),'') is null and (case when (i.infusionrate)::text ~ '^[[:space:]]*[0-9]+([.][0-9]+)?[[:space:]]*$' then (i.infusionrate)::numeric>0 else false end)))
)
select f.patientunitstayid, f.bhb,f.utest,f.dm,f.bun,f.ketone_result,f.ket,f.acid,f.hyperosm,
 f.dka_v3,f.hhs_v3,f.strict_exclude,f.possible_dka,
 (f.strict_exclude or f.possible_dka) broad_exclude,
 (drip.patientunitstayid is not null) as drip
 from flags f left join drip using(patientunitstayid)
