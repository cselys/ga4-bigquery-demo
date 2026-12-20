-- Session grain must be unique (no dbt_utils dependency).
select
    user_pseudo_id,
    ga_session_id,
    count(*) as rows_per_session
from {{ ref('int_ga4__sessions') }}
group by user_pseudo_id, ga_session_id
having count(*) > 1
