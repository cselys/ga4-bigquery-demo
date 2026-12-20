# GA4-in-BigQuery dbt demo

Agency-style GA4 reporting built the way production GA4 exports demand:
nested `event_params` flattened without row multiplication, sessions modeled
at the right grain, an ordered session funnel, revenue deduplicated by
transaction, and an LLM-readable metadata catalog generated from
`INFORMATION_SCHEMA` so descriptions can never drift from the warehouse.

**Honesty label:** this runs on Google's public, obfuscated GA4 BigQuery
sample (`bigquery-public-data.ga4_obfuscated_sample_ecommerce`,
2020-11-01–2021-01-31, 92 days, 4,295,584 events). It is a public-sample
demo, not a client production case. Dataplex/Knowledge Catalog was compared,
not used.

## Architecture

```
bigquery-public-data...events_*   (bounded _TABLE_SUFFIX scan)
  └─ stg_ga4__events        view   one row per event, params flattened
      └─ int_ga4__sessions  table  one row per user_pseudo_id + ga_session_id
          ├─ mart_daily_traffic        table  one row per session_date
          ├─ mart_ecommerce_funnel     table  one-row ordered session funnel
          └─ mart_revenue_by_source    table  one row per session source/medium
  catalog__llm_index        view   INFORMATION_SCHEMA over sessions + marts
```

## Definitions (settled by schema discovery, not assumed)

- **Session grain** is `user_pseudo_id + ga_session_id` (both live in
  `event_params`). Session date is the first event's date.
- **Session source/medium/campaign** = first non-null attribution param in
  the session by `event_timestamp`, `'(not set)'` when no event carries one.
  On 2020-11-01, 801 of 2,625 sessions (30.5%) had no source param and 463
  carried more than one source/medium — the rule and the coverage are stated,
  not hidden. First-touch `traffic_source` is a separate user-acquisition
  dimension and is never substituted for missing session source.
- **Engaged sessions:** `session_engaged` is mixed-type in this sample
  (26,732 string + 2,218 int values on day one). Staging coalesces both
  representations; reading only the int value silently undercounts.
- **Orders and revenue:** 5,692 purchase events but only 4,452 distinct
  non-null `transaction_id`s (328 duplicated transactions, 1 null-id event,
  17 duplicate groups with differing revenue). Orders = distinct non-null
  transaction ids. Revenue counts each transaction once, using its first
  purchase event by timestamp. Naive `SUM(purchase_revenue)` over all
  purchase events is **362,165**; deduplicated on a first-event-per-transaction basis it is **307,707** (309,360 on a MAX-per-transaction basis; the difference is the 17 transactions whose duplicate events carry differing revenue)
  (schema-discovery measurement on a MAX-per-transaction basis; first-event
  basis may differ slightly on the 17 differing-revenue transactions). The
  naive sum overstates revenue by roughly 52,805 (14.6%) — the trap this
  demo exists to avoid. Both numbers are carried in the marts.
- **Funnel** is session-level and ordered
  (`view_item -> add_to_cart -> begin_checkout -> purchase`): a step counts
  only at or after the previous step in the same session, so counts are
  monotonic by construction. Gap columns report sessions reaching
  checkout/purchase without a prior `add_to_cart` — on 2020-11-01 there were
  127 `begin_checkout` events vs 4 `add_to_cart`, an internal inconsistency
  of the obfuscated sample that is quantified, not hidden.
- **Obfuscation placeholders** `'<Other>'` and `'(data deleted)'` are kept as
  explicit source/medium buckets. They are not dropped or renamed into real
  channels.

## Catalog layer

LLM-readable BigQuery catalog generated from `INFORMATION_SCHEMA`;
descriptions persisted from dbt. `persist_docs` writes relation and column
descriptions from schema YAML into BigQuery on every build; git stays the
source of truth. `catalog__llm_index` joins `INFORMATION_SCHEMA.TABLES`,
`TABLE_OPTIONS`, `COLUMNS`, and `COLUMN_FIELD_PATHS`, restricted to
`int_ga4__sessions` and the three marts, one row per column with type,
nullability, descriptions, and real `policy_tags`. It is current by
construction — it reads live metadata, unlike a hand-kept registry. A
singular dbt test fails the build if any final column lacks a description.

`policy_tags` surfaces real column policy tags only and stays empty until a
taxonomy/policy tag is actually applied in the project (e.g. tagging
`user_pseudo_id`); values are never faked. Note: `data_policies` is not
selected because its presence in `COLUMN_FIELD_PATHS` could not be verified
without project access — check your project's `INFORMATION_SCHEMA` and add
it if available. Reading only `catalog__llm_index`, an LLM can answer which
table/columns serve a business question (e.g. revenue by channel →
`mart_revenue_by_source.deduped_revenue` by `session_source`/`session_medium`).

## Setup

```bash
python -m venv .venv
source .venv/bin/activate        # Windows: .venv\Scripts\activate
pip install dbt-bigquery google-cloud-bigquery
gcloud auth application-default login
cp profiles.yml.example profiles.yml   # set your GCP project id
dbt build
python validation/validate_marts.py --project YOUR_GCP_PROJECT
```

The target dataset (`ga4_demo`) must exist in location `US` (same location
as the public sample) or dbt will create it there. No service-account keys;
auth is Application Default Credentials only. `profiles.yml` is gitignored.

## Cost controls

- Staging scan is bounded with `_TABLE_SUFFIX BETWEEN '20201101' AND
  '20210131'` and selects named columns only. Full-range discovery queries
  dry-ran at ~61 MB.
- `maximum_bytes_billed` in the profile refuses any single query over 5 GiB.
- Set a billing budget alert on the project before the first build, and
  dry-run exploratory queries (`dbt compile`, BigQuery validator) before
  running them.

## Limitations

- Public obfuscated sample: placeholders (`<Other>`, `(data deleted)`,
  all-null `all_data`/`dclid`/`gclid` params), limited internal consistency
  (funnel gaps above), 2020–2021 export shape with no newer
  collected/session attribution structs.
- Session attribution coverage is partial by construction (see `'(not set)'`
  share); revenue-by-source inherits that limit.
- First-event revenue dedupe is a stated rule, not ground truth, for the 17
  transactions whose duplicate events disagree on revenue.


## Verified results (2026-12-20)

- `dbt build`: **21/21 PASS** (6 models, 15 data tests).
- Independent Python validation (`validation/validate_marts.py`): **15/15 PASS**.
- Sessions: **360,129** over 92 days; orders **4,452**; purchase events **5,692**.
- Revenue: naive **362,165** vs deduplicated **307,707** (first-event basis).
- Ordered session funnel: view_item **77,020** -> add_to_cart **15,146** -> begin_checkout **5,293** -> purchase **2,751**.
- Catalog: **64** table/column rows, **0** undocumented columns.
