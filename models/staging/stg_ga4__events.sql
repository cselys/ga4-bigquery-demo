{{ config(materialized='view') }}

-- One row per exported GA4 event. event_params are extracted with scalar
-- subqueries so rows never multiply. The wildcard scan is bounded to the
-- sample's full date range; never remove the _TABLE_SUFFIX filter.
with source as (
    select *
    from `bigquery-public-data.ga4_obfuscated_sample_ecommerce.events_*`
    where _TABLE_SUFFIX between '20201101' and '20210131'
)

select
    parse_date('%Y%m%d', event_date) as event_date,
    timestamp_micros(event_timestamp) as event_timestamp,
    event_name,
    user_pseudo_id,

    -- Session identifiers live in event_params, not top-level columns.
    (select ep.value.int_value from unnest(event_params) as ep
     where ep.key = 'ga_session_id') as ga_session_id,
    (select ep.value.int_value from unnest(event_params) as ep
     where ep.key = 'ga_session_number') as ga_session_number,

    -- session_engaged is mixed-type in this sample (string on most rows,
    -- int on others). Coalesce both representations or engaged counts
    -- will silently undercount.
    coalesce(
        (select ep.value.int_value from unnest(event_params) as ep
         where ep.key = 'session_engaged'),
        (select safe_cast(ep.value.string_value as int64)
         from unnest(event_params) as ep
         where ep.key = 'session_engaged')
    ) as session_engaged,

    (select ep.value.string_value from unnest(event_params) as ep
     where ep.key = 'page_location') as page_location,

    -- Session attribution params. Sparse: present on roughly page_view
    -- volume, not on every event, and not only on session_start.
    (select ep.value.string_value from unnest(event_params) as ep
     where ep.key = 'source') as param_source,
    (select ep.value.string_value from unnest(event_params) as ep
     where ep.key = 'medium') as param_medium,
    (select ep.value.string_value from unnest(event_params) as ep
     where ep.key = 'campaign') as param_campaign,

    device.category as device_category,
    device.operating_system as device_os,
    geo.country as geo_country,

    -- traffic_source is user-scoped first-touch acquisition in GA4 export
    -- semantics. It is NOT session source; keep the two separate.
    traffic_source.source as first_touch_source,
    traffic_source.medium as first_touch_medium,
    traffic_source.name as first_touch_campaign,

    ecommerce.transaction_id as transaction_id,
    ecommerce.purchase_revenue as purchase_revenue,
    event_value_in_usd
from source
