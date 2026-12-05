-- Bind the frozen screening keys and anchors locally. Event and documentation time must precede or equal the baseline draw.
with c as materialized (select * from jsonb_to_recordset(%s::jsonb) as z(k int,subject_id int,hadm_id int,spec int,anchor timestamp)),
v as (
 select c.k, v.itemid, v.charttime, v.storetime, v.valuenum val,
 case when v.itemid=220045 then 'hr' when v.itemid in(220052,220181,225312) then 'map' else 'rr' end kind,
 case when v.itemid in(220052,225312) then 0 when v.itemid=220210 then 0 else 1 end priority
 from c join mimiciv_icu.chartevents v on v.stay_id=c.k and v.subject_id=c.subject_id and v.hadm_id=c.hadm_id
 where v.charttime between c.anchor-interval '6 hours' and c.anchor and v.storetime<=c.anchor
 and coalesce(v.warning,0)=0 and v.valuenum>0 and
 ((v.itemid=220045 and lower(trim(v.valueuom))='bpm' and v.valuenum<300)
 or (v.itemid in(220052,220181,225312) and lower(trim(v.valueuom))='mmhg' and v.valuenum<300)
 or (v.itemid in(220210,224690) and lower(trim(v.valueuom)) in ('insp/min','breaths/min') and v.valuenum<70))
), pick as (
 select distinct on(k,kind) k,kind,val from v order by k,kind,charttime desc,priority,storetime desc,itemid,val
), drug as (
 select distinct c.k from c join mimiciv_icu.inputevents x on x.stay_id=c.k and x.hadm_id=c.hadm_id and x.subject_id=c.subject_id
 where x.itemid in(221289,221653,221662,221749,221906,221986,222315)
 and x.rate>0 and x.amount>0 and x.starttime<=c.anchor and x.endtime>c.anchor-interval '6 hours'
 and x.endtime>x.starttime and x.storetime<=c.anchor and coalesce(x.statusdescription,'')!~*'rewritten|cancel'
)
select c.k, max(val) filter(where kind='hr') hr, max(val) filter(where kind='map') map,
 max(val) filter(where kind='rr') rr, (drug.k is not null)::int vaso
from c left join pick using(k) left join drug using(k) group by c.k,drug.k
