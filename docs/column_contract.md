# The column contract

The core dataset conforms to a fixed, wide reporting contract (one row per sales line). This is the
column-by-column map of what each column means and where its value comes from. Columns the source
cannot fill are kept as **typed NULL gaps** so the contract is honoured and the gaps stay visible.

**Source legend:** `Sales` = the order-line feed · `Catalogue` = product catalogue · `Net margin` =
the sibling net-margin model · `Derived` = built from other columns.

## Populated columns

### Identity, status & dates
| Column | Meaning | Source |
|---|---|---|
| date | Order date | Derived (sales) |
| hour | Hour bucket (e.g. `9 - 10`) | Derived (sales) |
| product_id | Product id | Sales |
| order_number | Order id | Sales |
| original_order_number | Original order in a reload chain | Sales |
| order_status | Active / Cancelled | Derived (sales status) |
| order_type | Original / Reload | Derived (order vs original) |
| order_date | Order placed date | Sales |
| buyin_date | Supplier buy-in date (order date for now) | Sales |
| fitting_date | Appointment date (sentinel nulled) | Sales |
| product_type | Row type (Tyres, Rims, Ecotaxe, ...) | Derived (line_category) |
| delete_reason | Cancellation reason (cancelled rows) | Sales |

### Vehicle, fulfilment & tyre attributes
| Column | Meaning | Source |
|---|---|---|
| supplier | Supplier name | Sales |
| car_make / car_model | Vehicle make / model | Sales |
| car_make_model / car_make_model_size | Concatenations | Derived |
| garage_code | Fitting garage id | Sales |
| fitting_type | Fully Fitted / Mail Order | Derived (garage presence) |
| promotion_code | Promo code | Sales |
| tyre_use | Vehicle class | Sales, then Catalogue |
| width / profile / rim / speed | Tyre dimensions | Sales |
| load_index / run_flat | Load index / Yes-No | Sales |
| reinforced | Yes / No | Catalogue |
| winter / all_season | Yes / No (from season) | Catalogue, then Sales |
| manufacturer / model | Tyre brand / pattern | Sales |

### Units & money
| Column | Meaning | Source |
|---|---|---|
| units / abs_units | Net / absolute units | Sales / Derived |
| invoice_total_buy / gross_total_buy | Buy total | Sales |
| rubber_revenue | Tyre revenue (sell-out) | Sales |
| total_fitting_fee | Fitting fee charged | Sales |
| total_delivery_fee | Delivery fee charged | Derived (sales) |
| total_discount_1 | Line discount | Sales |
| fitting_cost | Fitting cost, split across the order's tyre lines by units | Sales (fitting line) |
| invoice_total_cost / gross_total_cost | Total cost (identical; no invoice/gross split) | Net margin |
| delivery_cost | Base shipping + supplier delivery (a breakout of total cost) | Net margin |
| revenue | Net-margin revenue | Net margin |
| backdated_total_rebate | Supplier rebate (partial, from the net-margin model) | Net margin |

> The four net-margin columns are populated only for the orders the net-margin model covers (recent,
> invoiced). Pre-cutoff and cancelled orders carry NULL there by design.

## Gap columns (typed NULLs)

| Column | Meaning | Why it's a gap |
|---|---|---|
| courier_code | Courier code | The raw `delivery_type` is a delivery *method*, not a courier. Upstream ask. |
| variant | Tyre variant marking | The catalogue feed has no variant column. Upstream ask. |
| actual_product_id | Substituted product | Not provided. Upstream ask. |
| exception_type | Exception flag | Not provided. Upstream ask. |
| takeover_name | Takeover partner | Not provided. Upstream ask. |
| search_type | How the customer searched | Website data, not in the sales feed. |
| order_channel | Sales channel | Order-admin field, not provided. Upstream ask. |
| speed_to_serve | Speed to serve | Order-admin field, not provided. Upstream ask. |
| deletion_agent | Who cancelled | Order-admin field, not provided. Upstream ask. |
| kbprice_per_unit | Key billing price | No equivalent in the source. |
| order_reloaded | Was this line superseded by a later reload | Derive-later (window logic). |
