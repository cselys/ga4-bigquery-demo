-- Deduplicated revenue can never exceed naive all-events revenue.
-- Sample reference: naive 362,165 vs deduped 309,360 (MAX-per-transaction
-- basis in schema discovery; first-event basis may differ slightly on the
-- 17 transactions whose duplicate events carry differing revenue).
with totals as (
    select
        sum(deduped_revenue) as deduped_revenue,
        sum(naive_revenue) as naive_revenue
    from {{ ref('int_ga4__sessions') }}
)
select *
from totals
where deduped_revenue > naive_revenue
