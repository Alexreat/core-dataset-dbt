# Core Dataset, a layered dbt pipeline that conforms raw order lines to a wide BI contract (DuckDB)

A self-contained **dbt** project that reshapes raw sales-line data into a wide, one-row-per-line
**"core dataset"** that matches an existing BI reporting contract, the kind of table a Power BI
semantic model reads. It enriches each line with a product catalogue, folds in cost/revenue from a
**sibling net-margin model**, and records every column the upstream feed cannot yet supply as a
**typed NULL gap**.

It ships with a small **synthetic dataset** (fictional tyre order lines) and a local **DuckDB**
target, so you can clone it and run `dbt build` end-to-end with **zero credentials and no external
database**.

> This is a sanitised portfolio rebuild of a production pipeline. All data here is fabricated and all
> names/figures are generic. The point is to show the **architecture and engineering decisions**, not
> real numbers. (Companion project: a separate *net-margin* pipeline produces the cost/revenue this
> one consumes, here that input is emulated by the `raw_net_margin` seed.)

---

## What this project demonstrates

- **Conforming to a wide target contract**, the output is a fixed, ~50-column reporting shape (one
  row per sales line). Columns the source genuinely cannot fill are **typed NULLs with a reason**, so
  the contract is honoured and the gaps are visible, not hidden.
- **Layered modelling**, a clean `sources → staging → intermediate → marts` flow, one responsibility
  per layer.
- **Staging as a volatility boundary**, every raw-feed quirk (camelCase names, casing, fuzzy types)
  is absorbed in `stg_*`, so business logic never moves when a file is reshaped.
- **Fan-out-safe enrichment**, order-level amounts (fitting cost, and the net-margin financials) are
  **pre-aggregated to one row per order, then split across the order's product lines by units**. The
  catalogue is **deduped to one row per product** before its join. Result: the grain stays exactly one
  row per sales line, and the grand totals stay honest.
- **Gating economics to product lines**, cost/revenue/fitting/rebate land **only** on ARTICLE/RIM
  rows, never smeared across an order's ecotax/fitting/delivery lines.
- **Cross-project boundary**, the cost columns come from a sibling net-margin model, read as a source.
- **Lifecycle & sentinels**, `Active`/`Cancelled` from status, `Original`/`Reload` from
  `original_order_number`, an empty-date sentinel nulled out, a cancellation `+1 / -1` pair.
- **Config over code**, the economics gate, the fitting line type and the cancelled status are
  `dbt_project.yml` vars, so a policy change is a one-file edit.

---

## Architecture

```
 seeds (raw_*)              staging (views)            intermediate (view)                 marts (table)
 ───────────────           ──────────────────         ────────────────────────────        ──────────────

 raw_sales ───────────────► stg_sales ──────────┐
                                                 │
 raw_catalogue ───────────► stg_catalogue ───────┤──►  int_core_sales  ───────────────────► core_dataset
   (one row per language)   (dedup -> 1/product)  │    one row per sales line,
                                                  │    conformed to the wide contract
 raw_net_margin ──────────► stg_net_margin ───────┘
   (sibling model output)
```

Inside `int_core_sales` three folds happen, each fan-out-safe:

| Fold | Source | How it stays safe |
|---|---|---|
| Catalogue attributes | `stg_catalogue` | deduped to **one row per product_id** in staging |
| Fitting cost | FITTING lines | summed to **one row per order**, then split across product lines by units |
| Cost / revenue / rebate | `stg_net_margin` | summed to **one row per order**, then split across product lines by units |

### The four layers

| Layer | Prefix | Materialised as | Responsibility |
|---|---|---|---|
| Raw (sources) | `raw_*` (seeds) | seed tables | Emulate the landed feeds. In production these are warehouse `source()` tables; here they are CSV seeds so the project runs offline. |
| Staging | `stg_*` | views | Rename, cast, dedup. **The only layer that knows the raw shape.** No business logic. |
| Intermediate | `int_*` | view | All business logic: the contract, the gate, the unit-splits, the joins, the gaps. |
| Marts | `core_dataset` | table | The published, BI-ready core dataset. |

---

## Quick start

Requires Python **3.9 to 3.13** (dbt's supported range).

```bash
# 1. install dbt + the DuckDB adapter (a virtualenv is recommended)
pip install -r requirements.txt

# 2. build everything: seeds -> models -> tests, into a local DuckDB file
dbt build --profiles-dir .

# 3. (optional) inspect the result
dbt show --profiles-dir . --inline "select product_type, count(*) from core_dataset group by 1 order by 1"
```

`dbt build` loads the seeds, builds the views/table into `core_dataset.duckdb`, and runs every test.
The DuckDB file is disposable, rebuilt from the seeds on each run and git-ignored.

Prove the unit-split keeps totals honest (the model total must equal the raw net-margin total):

```bash
duckdb core_dataset.duckdb "
  select (select round(sum(revenue),2)      from core_dataset)   as model_revenue,
         (select round(sum(revenue),2)      from raw_net_margin) as source_revenue,
         (select round(sum(total_cost),2)   from raw_net_margin) as source_cost,
         (select round(sum(invoice_total_cost),2) from core_dataset) as model_cost;"
```

---

## Project structure

```
.
├── dbt_project.yml          # project config + tunable vars
├── profiles.yml             # local DuckDB target (no credentials)
├── requirements.txt         # dbt-core + dbt-duckdb
├── seeds/                   # synthetic raw feeds (CSV) + docs
├── models/
│   ├── staging/             # stg_*  (rename/cast/dedup only)
│   ├── intermediate/        # int_core_sales (all business logic)
│   └── marts/               # core_dataset (published table)
└── docs/
    ├── DESIGN_NOTES.md       # decision register + ownership model
    └── column_contract.md    # the wide contract: column -> meaning -> source / gap
```

## The synthetic dataset

The seeds are tiny and hand-built to exercise **every branch** of the pipeline:

- a single-product order whose economics land cleanly on one tyre row;
- a **multi-product order** (3 + 1 units, one fitting line) so the **unit-split** for fitting and
  cost has something to divide;
- a non-product **ECOTAXE** line that must stay **NULL** on the economics (the gate);
- a **cancellation pair** (`+1 / -1`, both `CANCELLED`) and a `CANCEL_*` delete reason;
- a **reload chain**, an Original order that was cancelled and a later Reload that is Active, sharing
  one `original_order_number`;
- a **pre-cutoff order** with no net-margin match (cost/revenue land NULL);
- a catalogue with **duplicate per-language rows** (to prove the dedup) and a sold article **missing**
  from the catalogue (null attributes);
- an **empty-date sentinel** (`1900-01-01`) that is nulled out.

See [`docs/DESIGN_NOTES.md`](docs/DESIGN_NOTES.md) for the decision register (gate, unit-split,
refresh strategy and their ownership) and [`docs/column_contract.md`](docs/column_contract.md) for the
full column contract and where each value comes from.
