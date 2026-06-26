-- core_dataset
-- THE published table that BI consumes. A thin pass-through over int_core_sales (which
-- holds all the logic), materialised as a TABLE (per dbt_project.yml) so dashboards read
-- a pre-computed table instead of re-running the whole join on every query.
--
-- Refresh strategy: full rebuild every run. At this volume a full refresh recomputes all
-- history, so any late change (a corrected status, a late rebate) is picked up everywhere,
-- not just a recent window. An incremental "rolling window" would only be worth it at much
-- larger scale, or if historical figures had to be frozen. See docs/DESIGN_NOTES.md.

select * from {{ ref('int_core_sales') }}
