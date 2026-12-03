-- Own addition: what does each index candidate add to writes?
-- Every operation runs in a transaction that is rolled back, so the fixture is unchanged.
-- Driven by write_cost.ps1, which installs one index candidate before each run.
-- Rows are a fixed slice of 20,000 trips (ids 1..20000, Scheduled) so every candidate
-- does identical work. VACUUM before each operation removes dead tuples left by the
-- previous rolled-back run.

\echo OP insert
vacuum lab08.trips;
begin;
explain (analyze, wal)
insert into lab08.trips
select 1000000 + g, 'R-' || (g % 10),
       timestamptz '2026-12-01 00:00:00+00' + (g % 1440) * interval '1 minute',
       'Scheduled'
from generate_series(1, 20000) g;
rollback;

\echo OP reschedule
vacuum lab08.trips;
begin;
explain (analyze, wal)
update lab08.trips
set scheduled_departure_utc = scheduled_departure_utc + interval '1 hour'
where id <= 20000 and status = 'Scheduled';
rollback;

\echo OP cancel
vacuum lab08.trips;
begin;
explain (analyze, wal)
update lab08.trips
set status = 'Cancelled'
where id <= 20000 and status = 'Scheduled';
rollback;
