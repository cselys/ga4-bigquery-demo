{{ config(materialized='table') }}

-- Grain: one row per session source/medium. '(not set)' sessions had no
-- attribution param on any event; '<Other>' and '(data deleted)' are
-- obfuscation placeholders in the public sample. All three are kept as
-- explicit buckets, never dropped or renamed into real channels.
select
    session_source,
    session_medium,
    count(*) as sessions,
    count(distinct user_pseudo_id) as users,
    countif(has_purchase) as purchasing_sessions,
    safe_divide(countif(has_purchase), count(*)) as purchase_conversion_rate,
    sum(orders) as orders,
    round(sum(deduped_revenue), 2) as deduped_revenue,
    round(sum(naive_revenue), 2) as naive_revenue,
    safe_divide(sum(deduped_revenue), count(*)) as deduped_revenue_per_session
from {{ ref('int_ga4__sessions') }}
group by session_source, session_medium
