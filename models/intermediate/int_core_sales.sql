{%- set product_lines = var('product_line_categories') -%}
{%- set product_lines_sql = "'" ~ product_lines | join("','") ~ "'" -%}

-- int_core_sales
-- The reporting "core dataset": one row per sales line, reshaped to a wide BI reporting
-- contract. All business logic lives in this layer (staging stays shape-only).
--
-- Grain: one row per sales line (no filter, no aggregation). One order_number spans many
-- lines (ARTICLE, RIM, ECOTAXE, FITTING, ...). Verified: row count == stg_sales row count.
--
-- Key engineering decisions (see docs/DESIGN_NOTES.md):
--   * Product economics (cost / revenue / fitting / rebate) are GATED to product lines
--     (ARTICLE/RIM), so money never smears across an order's other line types.
--   * Fitting cost and the net-margin financials sit at the ORDER level. We pre-aggregate
--     each to one row per order, then SPLIT it across the order's product lines BY UNITS.
--     That preserves the grain (no fan-out) and keeps grand totals honest.
--   * The catalogue is unique per product_id (deduped in staging), so its LEFT JOIN
--     cannot fan out either.

with sales as (

    select * from {{ ref('stg_sales') }}

),

flagged as (

    select
        *,
        case when upper(coalesce(line_category, '')) in ({{ product_lines_sql }}) then 1 else 0 end as is_product_line,
        -- total product units in the order = denominator for splitting order-level
        -- amounts fairly across the order's product lines (prevents double-counting).
        sum(case when upper(coalesce(line_category, '')) in ({{ product_lines_sql }})
                 then abs(units) else 0 end) over (partition by order_number) as order_product_units
    from sales

),

catalogue as (

    select * from {{ ref('stg_catalogue') }}

),

-- fitting cost lives only on FITTING lines; pre-aggregate to one row per order
fittings as (

    select
        order_number,
        sum(fitting_sellin_price) as fitting_cost
    from {{ ref('stg_sales') }}
    where upper(coalesce(line_category, '')) = '{{ var("fitting_line_category") }}'
    group by order_number

),

-- net-margin financials, summed to one row per order (the source fact is per line)
net_margin as (

    select
        order_number,
        sum(revenue)                                                              as order_revenue,
        sum(total_cost)                                                           as order_total_cost,
        sum(coalesce(base_shipping_cost, 0) + coalesce(supplier_delivery_fee, 0)) as order_delivery_cost,
        sum(rebate_amount)                                                        as order_rebate
    from {{ ref('stg_net_margin') }}
    group by order_number

)

select
    -- identity & status
    f.order_date                                  as "date",
    case when f.order_datetime is null then null
         else cast(extract(hour from f.order_datetime) as varchar) || ' - '
              || cast(extract(hour from f.order_datetime) + 1 as varchar) end as "hour",
    f.product_id                                  as product_id,
    cast(null as bigint)                          as actual_product_id,        -- GAP: substitution, not provided
    f.order_number                                as order_number,
    f.original_order_number                       as original_order_number,
    case when upper(coalesce(f.source_status,'')) = '{{ var("cancelled_status") }}'
         then 'Cancelled' else 'Active' end       as order_status,
    case when f.order_number = f.original_order_number then 'Original' else 'Reload' end as order_type,
    cast(null as varchar)                         as exception_type,           -- GAP
    -- dates
    f.order_date                                  as order_date,
    f.order_date                                  as buyin_date,               -- first pass: order date
    case when f.appointment_date = DATE '{{ var("empty_date_sentinel") }}' then null
         else f.appointment_date end              as fitting_date,             -- empty-date sentinel nulled out
    -- fulfilment / vehicle
    f.supplier                                    as supplier,
    cast(null as varchar)                         as courier_code,             -- GAP: raw delivery_type is a delivery METHOD, not a courier
    f.car_make                                    as car_make,
    f.car_model                                   as car_model,
    f.car_make || ' ' || f.car_model              as car_make_model,
    f.car_make || ' ' || f.car_model || ' '
        || coalesce(cast(f.tire_width as varchar), '') || '/'
        || coalesce(cast(f.tire_ratio as varchar), '') || 'R'
        || coalesce(cast(f.tire_diameter as varchar), '') as car_make_model_size,
    cast(null as varchar)                         as takeover_name,            -- GAP
    nullif(f.garage_id, '')                       as garage_code,
    case when nullif(f.garage_id, '') is not null then 'Fully Fitted' else 'Mail Order' end as fitting_type,
    coalesce(nullif(f.promo_general_code, ''), nullif(f.promo_product_code, '')) as promotion_code,
    cast(null as varchar)                         as search_type,              -- GAP
    coalesce(nullif(f.tyre_vehicle_type, ''), c.tyre_use) as tyre_use,
    -- tyre attributes
    cast(f.tire_width as varchar)                 as width,
    cast(f.tire_ratio as varchar)                 as profile,
    cast(f.tire_diameter as varchar)              as rim,
    f.tire_speed_index                            as speed,
    c.variant                                     as variant,                  -- GAP: feed has no variant column
    try_cast(f.tire_load_index as integer)        as load_index,
    case when lower(cast(f.is_runflat as varchar)) in ('1','true','yes','y') then 'Yes'
         when lower(cast(f.is_runflat as varchar)) in ('0','false','no','n') then 'No'
         else null end                            as run_flat,
    c.reinforced                                  as reinforced,
    coalesce(c.winter,
        case when f.tire_season is null then null
             when lower(cast(f.tire_season as varchar)) like '%winter%' then 'Yes'
             else 'No' end)                        as winter,
    coalesce(c.all_season,
        case when f.tire_season is null then null
             when lower(cast(f.tire_season as varchar)) like '%season%'
               or lower(cast(f.tire_season as varchar)) like '%weather%' then 'Yes'
             else 'No' end)                        as all_season,
    f.tire_manufacturer                           as manufacturer,
    f.tire_profile                                as model,
    -- units
    f.units                                       as units,
    abs(f.units)                                  as abs_units,
    -- product economics (ARTICLE & RIM only)
    case when f.is_product_line = 1 then f.total_buying_price end as invoice_total_buy,
    case when f.is_product_line = 1 and f.order_product_units > 0
         then cast(nm.order_total_cost * abs(f.units) / f.order_product_units as decimal(12,2)) end as invoice_total_cost,
    case when f.is_product_line = 1 then f.total_buying_price end as gross_total_buy,
    case when f.is_product_line = 1 and f.order_product_units > 0
         then cast(nm.order_total_cost * abs(f.units) / f.order_product_units as decimal(12,2)) end as gross_total_cost,
    case when f.is_product_line = 1 then f.total_sellout_price end as rubber_revenue,
    case when f.is_product_line = 1 and f.order_product_units > 0
         then cast(nm.order_delivery_cost * abs(f.units) / f.order_product_units as decimal(12,2)) end as delivery_cost,
    case when f.is_product_line = 1 and f.order_product_units > 0
         then cast(fit.fitting_cost * abs(f.units) / f.order_product_units as decimal(12,2)) end as fitting_cost,
    f.fitting_fee_total                           as total_fitting_fee,
    cast(f.delivery_fee_per_tire * abs(f.units) as decimal(12,2)) as total_delivery_fee,
    case when f.is_product_line = 1 and f.order_product_units > 0
         then cast(nm.order_revenue * abs(f.units) / f.order_product_units as decimal(12,2)) end as revenue,
    f.line_total_discount                         as total_discount_1,
    case when f.is_product_line = 1 and f.order_product_units > 0
         then cast(nm.order_rebate * abs(f.units) / f.order_product_units as decimal(12,2)) end as backdated_total_rebate,
    -- type & order-admin
    case upper(coalesce(f.line_category, ''))
        when 'ARTICLE' then 'Tyres'
        when 'RIM' then 'Rims'
        when 'ECOTAXE' then 'Ecotaxe'
        when 'SERVICE' then 'Service'
        when 'FITTING' then 'Fitting'
        when 'DELIVERY' then 'Delivery'
        else f.line_category
    end                                           as product_type,
    case when upper(coalesce(f.source_status,'')) = '{{ var("cancelled_status") }}'
         then nullif(f.cancellation_reason, '') end as delete_reason,          -- from sales on cancelled rows
    cast(null as varchar)                         as deletion_agent,           -- GAP
    cast(null as varchar)                         as order_channel,            -- GAP
    cast(null as varchar)                         as speed_to_serve,           -- GAP
    cast(null as decimal(12,2))                   as kbprice_per_unit,         -- GAP
    cast(null as varchar)                         as order_reloaded            -- derive later (window)

from flagged f
left join catalogue c   on c.product_id = f.product_id
left join fittings fit  on fit.order_number = f.order_number
left join net_margin nm on nm.order_number = f.order_number
