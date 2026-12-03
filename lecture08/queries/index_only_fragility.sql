-- Own addition: does the AI-suggested covering index keep its Index Only Scan after writes?
-- Requires: L8_INDEX=ai installed. Same query as candidate.sql with R-7, 2026-10-23, limit 20.
-- Step 2 COMMITS a harmless update (status = status) on the 39 R-7 trips of that day
-- (38 Scheduled + 1 Cancelled); PostgreSQL still writes new row versions and clears the
-- visibility-map bits of those pages.
-- Run `run.sh reset` afterwards to restore the fixture.

\echo === 1. after VACUUM (visibility map is up to date)
vacuum lab08.trips;
explain (analyze, buffers, costs off, timing off, summary off)
select id, route_id, scheduled_departure_utc, status from lab08.trips
where route_id = 'R-7' and status = 'Scheduled'
  and scheduled_departure_utc >= timestamptz '2026-10-23 00:00:00+00'
  and scheduled_departure_utc <  timestamptz '2026-10-24 00:00:00+00'
order by scheduled_departure_utc, id limit 20;

\echo === 2. after rewriting the rows of that day (no value changes)
update lab08.trips set status = status
where route_id = 'R-7'
  and scheduled_departure_utc >= timestamptz '2026-10-23 00:00:00+00'
  and scheduled_departure_utc <  timestamptz '2026-10-24 00:00:00+00';
explain (analyze, buffers, costs off, timing off, summary off)
select id, route_id, scheduled_departure_utc, status from lab08.trips
where route_id = 'R-7' and status = 'Scheduled'
  and scheduled_departure_utc >= timestamptz '2026-10-23 00:00:00+00'
  and scheduled_departure_utc <  timestamptz '2026-10-24 00:00:00+00'
order by scheduled_departure_utc, id limit 20;

\echo === 3. after VACUUM again
vacuum lab08.trips;
explain (analyze, buffers, costs off, timing off, summary off)
select id, route_id, scheduled_departure_utc, status from lab08.trips
where route_id = 'R-7' and status = 'Scheduled'
  and scheduled_departure_utc >= timestamptz '2026-10-23 00:00:00+00'
  and scheduled_departure_utc <  timestamptz '2026-10-24 00:00:00+00'
order by scheduled_departure_utc, id limit 20;
