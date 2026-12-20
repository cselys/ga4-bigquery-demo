-- Ordered funnel counts must be non-increasing step to step.
select *
from {{ ref('mart_ecommerce_funnel') }}
where view_item_sessions < add_to_cart_sessions
   or add_to_cart_sessions < begin_checkout_sessions
   or begin_checkout_sessions < purchase_sessions
