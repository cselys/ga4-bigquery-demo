{{ config(materialized='table') }}

-- Grain: one row per session_date (date of the session's first event).
select
    session_date,
    count(distinct user_pseudo_id) as users,
    count(*) as sessions,
    countif(is_engaged) as engaged_sessions,
    safe_divide(countif(is_engaged), count(*)) as engagement_rate,
    sum(page_view_count) as page_views,
    countif(has_purchase) as purchasing_sessions,
    sum(purchase_events) as purchase_events,
    sum(orders) as orders,
    round(sum(deduped_revenue), 2) as deduped_revenue,
    round(sum(naive_revenue), 2) as naive_revenue
from {{ ref('int_ga4__sessions') }}
group by session_date
