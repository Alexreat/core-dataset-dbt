-- Staging over the sibling net-margin model's output (the cost/revenue source).
-- In production this is another dbt project's mart, read here as a `source()`; in this
-- portfolio it is a seed. One row per article/rim/delivery line. Shape normalisation only.
select
    order_number,
    try_cast(article_id as bigint)          as product_id,
    line_category,
    cast(revenue as decimal(12,2))          as revenue,
    cast(total_cost as decimal(12,2))       as total_cost,
    cast(base_shipping_cost as decimal(12,2)) as base_shipping_cost,
    cast(supplier_delivery_fee as decimal(12,2)) as supplier_delivery_fee,
    cast(rebate_amount as decimal(12,2))    as rebate_amount
from {{ ref('raw_net_margin') }}
