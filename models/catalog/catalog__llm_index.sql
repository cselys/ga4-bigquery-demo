{{ config(materialized='view') }}
-- depends_on: {{ ref('int_ga4__sessions') }}
-- depends_on: {{ ref('mart_daily_traffic') }}
-- depends_on: {{ ref('mart_ecommerce_funnel') }}
-- depends_on: {{ ref('mart_revenue_by_source') }}

-- LLM-readable BigQuery catalog generated from INFORMATION_SCHEMA;
-- descriptions persisted from dbt (persist_docs). One row per final
-- table/column, restricted to the session model and the three marts.
-- Current by construction: it reads live metadata, so it cannot drift
-- the way a hand-kept registry does. policy_tags surfaces real column
-- policy tags only; empty until a taxonomy/policy tag is actually
-- applied in the project. Never fake policy values.
with tables as (
    select
        table_name,
        table_type
    from `{{ target.project }}.{{ target.dataset }}.INFORMATION_SCHEMA.TABLES`
    where table_name in (
        'int_ga4__sessions',
        'mart_daily_traffic',
        'mart_ecommerce_funnel',
        'mart_revenue_by_source'
    )
),

table_descriptions as (
    select
        table_name,
        option_value as table_description
    from `{{ target.project }}.{{ target.dataset }}.INFORMATION_SCHEMA.TABLE_OPTIONS`
    where option_name = 'description'
),

columns as (
    select
        table_name,
        column_name,
        ordinal_position,
        data_type,
        is_nullable
    from `{{ target.project }}.{{ target.dataset }}.INFORMATION_SCHEMA.COLUMNS`
),

field_paths as (
    select
        table_name,
        column_name,
        description as column_description,
        policy_tags
    from `{{ target.project }}.{{ target.dataset }}.INFORMATION_SCHEMA.COLUMN_FIELD_PATHS`
    where field_path = column_name
)

select
    t.table_name,
    t.table_type,
    td.table_description,
    c.column_name,
    c.ordinal_position,
    c.data_type,
    c.is_nullable,
    fp.column_description,
    fp.policy_tags
from tables as t
left join table_descriptions as td
    on td.table_name = t.table_name
join columns as c
    on c.table_name = t.table_name
left join field_paths as fp
    on fp.table_name = c.table_name
    and fp.column_name = c.column_name
