-- Drift check: every final table/column in the catalog must carry a
-- description persisted from dbt. Acceptance is zero rows, verified
-- through INFORMATION_SCHEMA, not just the YAML.
select
    table_name,
    column_name,
    table_description,
    column_description
from {{ ref('catalog__llm_index') }}
where table_description is null
   or trim(table_description) = ''
   or column_description is null
   or trim(column_description) = ''
