"""Independent validation of the GA4 demo marts.

Reads the built mart/session tables with google-cloud-bigquery and checks
totals and invariants in Python. It deliberately does not reuse the dbt
SQL logic; it only reads final tables and cross-checks them against each
other and against schema-discovery reference numbers.

Usage:
    pip install google-cloud-bigquery
    gcloud auth application-default login
    python validation/validate_marts.py --project YOUR_GCP_PROJECT [--dataset ga4_demo]
"""

import argparse
import sys

try:
    from google.cloud import bigquery
except ImportError:
    print("FAIL: google-cloud-bigquery is not installed (pip install google-cloud-bigquery)")
    sys.exit(2)

# Schema-discovery reference values for the public sample
# (2020-11-01..2021-01-31). Deduped revenue here was measured on a
# MAX-per-transaction basis; the dbt model uses first-event-per-transaction,
# so allow a small tolerance for the 17 transactions whose duplicate
# purchase events carry differing revenue.
EXPECTED_NAIVE_REVENUE = 362165.0
EXPECTED_DEDUPED_REVENUE_APPROX = 309360.0
DEDUPED_TOLERANCE = 5000.0
EXPECTED_ORDERS = 4452
EXPECTED_PURCHASE_EVENTS = 5692


def fetch_one(client, sql):
    rows = list(client.query(sql).result())
    assert len(rows) == 1, f"expected 1 row, got {len(rows)}: {sql}"
    return dict(rows[0])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True)
    parser.add_argument("--dataset", default="ga4_demo")
    args = parser.parse_args()

    client = bigquery.Client(project=args.project)
    base = f"`{args.project}.{args.dataset}"
    failures = []

    def check(name, condition, detail=""):
        status = "PASS" if condition else "FAIL"
        print(f"{status}: {name} {detail}".rstrip())
        if not condition:
            failures.append(name)

    daily = fetch_one(client, f"""
        SELECT COUNT(*) AS days, SUM(sessions) AS sessions,
               SUM(orders) AS orders, SUM(purchase_events) AS purchase_events,
               SUM(deduped_revenue) AS deduped_revenue,
               SUM(naive_revenue) AS naive_revenue
        FROM {base}.mart_daily_traffic`
    """)
    check("daily traffic covers 92 days", daily["days"] == 92, f"(got {daily['days']})")
    check("orders match discovery", daily["orders"] == EXPECTED_ORDERS,
          f"(got {daily['orders']}, expected {EXPECTED_ORDERS})")
    check("purchase events match discovery",
          daily["purchase_events"] == EXPECTED_PURCHASE_EVENTS,
          f"(got {daily['purchase_events']})")
    check("naive revenue matches discovery",
          abs(daily["naive_revenue"] - EXPECTED_NAIVE_REVENUE) < 0.01,
          f"(got {daily['naive_revenue']})")
    check("deduped revenue near discovery value",
          abs(daily["deduped_revenue"] - EXPECTED_DEDUPED_REVENUE_APPROX) <= DEDUPED_TOLERANCE,
          f"(got {daily['deduped_revenue']}, approx {EXPECTED_DEDUPED_REVENUE_APPROX})")
    check("deduped revenue below naive",
          daily["deduped_revenue"] < daily["naive_revenue"])

    funnel = fetch_one(client, f"SELECT * FROM {base}.mart_ecommerce_funnel`")
    steps = [funnel["view_item_sessions"], funnel["add_to_cart_sessions"],
             funnel["begin_checkout_sessions"], funnel["purchase_sessions"]]
    check("funnel monotonic", steps == sorted(steps, reverse=True), f"(steps {steps})")
    check("funnel sessions match daily sessions",
          funnel["sessions_total"] == daily["sessions"],
          f"({funnel['sessions_total']} vs {daily['sessions']})")
    if funnel["view_item_sessions"]:
        recomputed = funnel["purchase_sessions"] / funnel["view_item_sessions"]
        check("view-to-purchase rate recomputes",
              abs(recomputed - funnel["view_to_purchase_rate"]) < 1e-9)

    by_source = fetch_one(client, f"""
        SELECT SUM(sessions) AS sessions, SUM(orders) AS orders,
               SUM(deduped_revenue) AS deduped_revenue,
               COUNTIF(session_source = '(not set)') AS not_set_buckets
        FROM {base}.mart_revenue_by_source`
    """)
    check("revenue-by-source sessions reconcile",
          by_source["sessions"] == daily["sessions"])
    check("revenue-by-source orders reconcile",
          by_source["orders"] == daily["orders"])
    check("revenue-by-source revenue reconciles",
          abs(by_source["deduped_revenue"] - daily["deduped_revenue"]) < 0.01)
    check("'(not set)' bucket present", by_source["not_set_buckets"] >= 1)

    catalog = fetch_one(client, f"""
        SELECT COUNT(*) AS columns_total,
               COUNTIF(column_description IS NULL OR TRIM(column_description) = '')
                   AS undocumented
        FROM {base}.catalog__llm_index`
    """)
    check("catalog has rows", catalog["columns_total"] > 0,
          f"(got {catalog['columns_total']})")
    check("catalog zero undocumented columns", catalog["undocumented"] == 0,
          f"(got {catalog['undocumented']})")

    if failures:
        print(f"\n{len(failures)} check(s) FAILED")
        sys.exit(1)
    print("\nAll checks PASS")


if __name__ == "__main__":
    main()
