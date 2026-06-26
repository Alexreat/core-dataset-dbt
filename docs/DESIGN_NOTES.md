# Design notes & decision register

This pipeline conforms raw sales-line data to a wide BI reporting contract: one row per sales line,
enriched with a product catalogue and the cost/revenue from a sibling net-margin model, with every
unavailable column kept as a typed NULL gap.

## Golden rule (why the layering exists)

Upstream feeds change shape often. **A source reshape is a staging-model edit, never a downstream
rewrite.** Keep raw-feed quirks (column names, casing, fuzzy types) inside the matching `stg_*` model
so the intermediate/mart logic stays stable. If you find yourself editing business math because a
*file format* changed, stop and fix it in staging instead.

## How to read the ownership tags

Every decision is tagged by **who owns it**, the line between what an engineer may change alone and
what needs a business owner's call.

- **[BIZ]**, Business decision. The *what* is not the engineer's to change.
- **[ENG]**, Engineering decision. Change freely as long as outputs still reconcile.
- **[ENG?]**, An engineering *default* not yet business-ratified: works today, but surface it for
  sign-off rather than treating it as settled.

## Decision register

- **Grain**, **[ENG]** one row per sales line; no filter, no aggregation. Verified by
  `count(*) == stg_sales count`. Everything else must preserve this.
- **Economics gate**, **[BIZ]** product economics (cost, revenue, fitting, rebate) appear **only** on
  product lines (`product_line_categories` = ARTICLE/RIM). All other line types (ecotax, fitting,
  delivery, ...) carry NULL there, so a `SUM()` over the column is not multiplied by an order's other
  lines. Which categories count is the **[BIZ]** value; the gating *mechanism* is **[ENG]**.
- **Unit-split (the core fan-out defence)**, **[ENG]** order-level amounts (fitting cost; the
  net-margin revenue/cost/delivery/rebate) are **pre-aggregated to one row per order**, then **split
  across the order's product lines in proportion to units** (`amount × abs(units) / order_product_units`).
  This keeps the grain intact (no fan-out) *and* makes the column total reconcile to the source total.
  **Hard rule:** never join a per-line or per-order feed straight onto the line spine without first
  collapsing it to one row per join key.
- **Catalogue dedup**, **[ENG]** the catalogue arrives one row per product **per language**, so it is
  deduped to one row per `product_id` in staging (`row_number`). Without this, every tyre matches 2
  catalogue rows and the join doubles the spine.
- **Fitting cost**, **[ENG?]** taken from the FITTING line's sell-in price (it does not sit on the
  tyre line), folded onto the order's product lines by units. The net-margin model deliberately counts
  fitting as $0, so fitting cost is surfaced here as its own column rather than buried in total cost,
  the two do **not** overlap.
- **Cost / revenue source**, **[BIZ]** `invoice_total_cost`, `gross_total_cost`, `delivery_cost` and
  `revenue` come from the sibling net-margin model (the `raw_net_margin` seed here). That model covers
  only recent INVOICED orders, so **pre-cutoff and cancelled orders land NULL** on those columns by
  design (not a bug).
- **Invoice vs Gross cost**, **[ENG?]** identical values; the source has no invoice/gross split.
- **Delivery_Cost**, **[BIZ]** = base shipping + supplier delivery (the net-margin C + D). It is a
  **breakout of** total cost, not an amount to add on top of it.
- **OrderStatus**, **[BIZ]** `CANCELLED` (raw) → `Cancelled`, everything else → `Active`
  (`cancelled_status` var). Status is order-level, so all of an order's lines share it.
- **OrderType**, **[ENG]** `order_number == original_order_number` → `Original`, else `Reload`. The
  lifecycle (ordered → cancelled → reordered → active) is traced across the order_numbers that share an
  `original_order_number`.
- **Empty-date sentinel**, **[ENG]** a `1900-01-01` placeholder date is nulled out
  (`empty_date_sentinel` var).
- **Gaps as typed NULLs**, **[ENG]** columns the source cannot supply are typed NULLs, each tagged in
  the SQL with *why*. Three flavours: an **upstream ask** (`courier_code`, the raw delivery_type is a
  delivery *method*, not a courier; `variant`; the order-admin fields), a **derive-later**
  (`order_reloaded` needs window logic), and a **not-applicable** field. See `column_contract.md`.
- **Refresh strategy**, **[ENG]** the mart is a **full rebuild** every run, not an incremental
  rolling window. At this scale a full refresh recomputes all history, so a late change (corrected
  status, late rebate) is picked up **everywhere**, not just a recent window. An incremental window is
  only worth its extra state when the rebuild gets slow at scale, or when historical figures must be
  frozen.
- **Defensive engineering**, **[ENG]** dedup every multi-row feed to one row per key before joining;
  `LEFT JOIN` so non-matching lines survive with NULLs (≈8% of tyres have no catalogue match, that is
  fine); `try_cast` fuzzy numerics to NULL on bad values.

## Tunable vars (`dbt_project.yml`)

- `product_line_categories`, which line types carry product economics, **[BIZ]** value.
- `fitting_line_category`, the line type that holds the fitting cost, **[BIZ]** value.
- `cancelled_status`, the raw status that maps to `Cancelled`, **[BIZ]** value.
- `empty_date_sentinel`, the placeholder date to null out, **[ENG]** value.

The var **mechanism** (exposing these instead of hard-coding literals) is **[ENG]**; the **values**
carry the ownership tagged above.
