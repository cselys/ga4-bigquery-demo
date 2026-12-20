{{ config(materialized='table') }}

-- Grain: one row per session (user_pseudo_id + ga_session_id).
-- Session source/medium/campaign = first non-null param value in the
-- session by event_timestamp, '(not set)' when no event carries one
-- (30.5% of sessions on 2020-11-01). First-touch traffic_source is kept
-- as a separate acquisition dimension and never substituted silently.
-- Revenue is deduplicated by transaction_id: the first purchase event
-- per transaction (by timestamp) counts once, attributed to its session.
with events as (
    select * from {{ ref('stg_ga4__events') }}
    where ga_session_id is not null
),

ranked_purchases as (
    select
        *,
        row_number() over (
            partition by transaction_id
            order by event_timestamp
        ) as purchase_rank
    from events
    where event_name = 'purchase'
      and transaction_id is not null
),

deduped_purchases as (
    select
        user_pseudo_id,
        ga_session_id,
        count(*) as orders,
        sum(purchase_revenue) as deduped_revenue
    from ranked_purchases
    where purchase_rank = 1
    group by user_pseudo_id, ga_session_id
),

sessions as (
    select
        user_pseudo_id,
        ga_session_id,
        min(event_date) as session_date,
        min(event_timestamp) as session_start_at,
        max(event_timestamp) as session_end_at,
        count(*) as event_count,
        countif(event_name = 'page_view') as page_view_count,
        coalesce(max(session_engaged), 0) = 1 as is_engaged,

        coalesce(
            array_agg(param_source ignore nulls order by event_timestamp limit 1)[safe_offset(0)],
            '(not set)'
        ) as session_source,
        coalesce(
            array_agg(param_medium ignore nulls order by event_timestamp limit 1)[safe_offset(0)],
            '(not set)'
        ) as session_medium,
        coalesce(
            array_agg(param_campaign ignore nulls order by event_timestamp limit 1)[safe_offset(0)],
            '(not set)'
        ) as session_campaign,

        array_agg(first_touch_source order by event_timestamp limit 1)[safe_offset(0)] as first_touch_source,
        array_agg(first_touch_medium order by event_timestamp limit 1)[safe_offset(0)] as first_touch_medium,
        array_agg(first_touch_campaign order by event_timestamp limit 1)[safe_offset(0)] as first_touch_campaign,
        array_agg(device_category order by event_timestamp limit 1)[safe_offset(0)] as device_category,
        array_agg(device_os order by event_timestamp limit 1)[safe_offset(0)] as device_os,
        array_agg(geo_country order by event_timestamp limit 1)[safe_offset(0)] as geo_country,
        array_agg(page_location ignore nulls order by event_timestamp limit 1)[safe_offset(0)] as landing_page,

        min(if(event_name = 'view_item', event_timestamp, null)) as first_view_item_at,
        min(if(event_name = 'add_to_cart', event_timestamp, null)) as first_add_to_cart_at,
        min(if(event_name = 'begin_checkout', event_timestamp, null)) as first_begin_checkout_at,
        min(if(event_name = 'purchase', event_timestamp, null)) as first_purchase_at,

        countif(event_name = 'purchase') as purchase_events,
        countif(event_name = 'purchase' and transaction_id is null) as purchase_events_null_transaction,
        sum(if(event_name = 'purchase', purchase_revenue, 0)) as naive_revenue
    from events
    group by user_pseudo_id, ga_session_id
)

select
    s.*,
    s.first_view_item_at is not null as has_view_item,
    s.first_add_to_cart_at is not null as has_add_to_cart,
    s.first_begin_checkout_at is not null as has_begin_checkout,
    s.first_purchase_at is not null as has_purchase,
    coalesce(d.orders, 0) as orders,
    coalesce(d.deduped_revenue, 0) as deduped_revenue
from sessions as s
left join deduped_purchases as d
    on d.user_pseudo_id = s.user_pseudo_id
    and d.ga_session_id = s.ga_session_id
