-- Experimental indexes for lab08.trips. Exactly one candidate is installed at a time.
-- Pick it with the L8_INDEX environment variable of `run.sh indexes`:
--   (unset) or none  -> only the primary key
--   route            -> step 4 of the lab: index on route_id alone
--   chosen           -> step 5: my own index (partial, route + departure order)
--   full             -> rejected alternative: same columns, but not partial
--   ai               -> second-opinion suggestion (covering variant), see docs/evidence.md
-- Example:
--   docker compose exec -T -e L8_INDEX=chosen postgres-l08 bash /lab/run.sh indexes
-- The primary key (trips_pkey) is never touched.

\set candidate none
\getenv candidate L8_INDEX

-- Remove every experimental index first, so candidates never accumulate.
drop index if exists lab08.trips_route_idx;
drop index if exists lab08.trips_route_departure_scheduled_idx;
drop index if exists lab08.trips_route_departure_all_idx;
drop index if exists lab08.trips_ai_idx;

select :'candidate' = 'route'  as pick_route,
       :'candidate' = 'chosen' as pick_chosen,
       :'candidate' = 'full'   as pick_full,
       :'candidate' = 'ai'     as pick_ai
\gset

\if :pick_route
    create index trips_route_idx on lab08.trips (route_id);
\endif

-- Equality on route_id, then the ORDER BY columns in order (departure, id), so the
-- index delivers rows already sorted and LIMIT 20 can stop after 20 entries.
-- Partial: only Scheduled trips are indexed, matching the query's status filter,
-- which keeps the index small and means cancelled trips cost nothing here.
\if :pick_chosen
    create index trips_route_departure_scheduled_idx
        on lab08.trips (route_id, scheduled_departure_utc, id)
        where status = 'Scheduled';
\endif

-- Same key, but every trip is indexed and status is filtered on the heap row.
\if :pick_full
    create index trips_route_departure_all_idx
        on lab08.trips (route_id, scheduled_departure_utc, id);
\endif

-- Suggestion from the AI second opinion (prompt: docs/ai-prompt.txt, decision: docs/evidence.md):
-- my partial index plus INCLUDE (status), hoping for index-only scans.
\if :pick_ai
    create index trips_ai_idx
        on lab08.trips (route_id, scheduled_departure_utc, id)
        include (status)
        where status = 'Scheduled';
\endif
