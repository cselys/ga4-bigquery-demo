{{ config(materialized='table') }}

-- Grain: one row, session-level ordered funnel over the full sample range.
-- A step counts only when it occurs at or after the previous step in the
-- same session, so counts are monotonic by construction. The gap columns
-- quantify the sample's internal inconsistency instead of hiding it:
-- sessions that reach checkout/purchase without a prior add_to_cart
-- (on 2020-11-01 there were 127 begin_checkout events vs 4 add_to_cart).
with sessions as (
    select * from {{ ref('int_ga4__sessions') }}
),

steps as (
    select
        count(*) as sessions_total,
        countif(first_view_item_at is not null) as view_item_sessions,
        countif(
            first_view_item_at is not null
            and first_add_to_cart_at >= first_view_item_at
        ) as add_to_cart_sessions,
        countif(
            first_view_item_at is not null
            and first_add_to_cart_at >= first_view_item_at
            and first_begin_checkout_at >= first_add_to_cart_at
        ) as begin_checkout_sessions,
        countif(
            first_view_item_at is not null
            and first_add_to_cart_at >= first_view_item_at
            and first_begin_checkout_at >= first_add_to_cart_at
            and first_purchase_at >= first_begin_checkout_at
        ) as purchase_sessions,
        countif(
            first_begin_checkout_at is not null
            and (first_add_to_cart_at is null
                 or first_add_to_cart_at > first_begin_checkout_at)
        ) as checkout_without_prior_add_to_cart_sessions,
        countif(
            first_purchase_at is not null
            and (first_add_to_cart_at is null
                 or first_add_to_cart_at > first_purchase_at)
        ) as purchase_without_prior_add_to_cart_sessions,
        countif(
            first_purchase_at is not null
            and (first_begin_checkout_at is null
                 or first_begin_checkout_at > first_purchase_at)
        ) as purchase_without_prior_checkout_sessions
    from sessions
)

select
    sessions_total,
    view_item_sessions,
    add_to_cart_sessions,
    begin_checkout_sessions,
    purchase_sessions,
    safe_divide(add_to_cart_sessions, view_item_sessions) as view_to_cart_rate,
    safe_divide(begin_checkout_sessions, add_to_cart_sessions) as cart_to_checkout_rate,
    safe_divide(purchase_sessions, begin_checkout_sessions) as checkout_to_purchase_rate,
    safe_divide(purchase_sessions, view_item_sessions) as view_to_purchase_rate,
    checkout_without_prior_add_to_cart_sessions,
    purchase_without_prior_add_to_cart_sessions,
    purchase_without_prior_checkout_sessions
from steps
