-- Product catalogue staging.
-- The raw feed carries a `locale` column, so every product appears once PER language
-- (en_CA / fr_CA). We DEDUP to one row per product_id here, otherwise each tyre would
-- match two catalogue rows and the downstream join would fan out (double the rows).
-- We also normalise the boolean/season fields into the 'Yes'/'No' text the contract uses.
-- This feed has no variant column, so `variant` is a typed NULL (a documented gap).

with deduped as (

    -- one row per product; English locale wins (attributes are language-independent)
    select
        *,
        row_number() over (partition by articleId order by locale) as rn
    from {{ ref('raw_catalogue') }}

)

select
    try_cast(articleId as bigint)   as product_id,      -- join key (= sales product_id)
    vehicleType                     as tyre_use,
    cast(null as varchar)           as variant,          -- not provided by this feed

    case
        when lower(cast(reinforced as varchar)) in ('1','true','yes','y') then 'Yes'
        when lower(cast(reinforced as varchar)) in ('0','false','no','n') then 'No'
        else null
    end                             as reinforced,
    case
        when season is null then null
        when lower(season) like '%winter%' then 'Yes'
        else 'No'
    end                             as winter,
    case
        when season is null then null
        when lower(season) like '%season%' or lower(season) like '%saison%' then 'Yes'
        else 'No'
    end                             as all_season
from deduped
where rn = 1
