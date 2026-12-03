-- Own addition (not part of the starter): what does "remove September" cost in each layout?
-- Both blocks run inside a transaction that is rolled back, so the fixture is unchanged.
-- Run: docker compose exec -T -e PGUSER=mobility -e PGDATABASE=mobility_l08 postgres-l08 \
--        psql -X -v ON_ERROR_STOP=1 -f /lab/queries/retention.sql
\timing on

\echo === Plain table: DELETE September (39,570 rows) ===
begin;
explain (analyze, wal)
delete from lab08.validations_plain
where validated_utc >= timestamptz '2026-09-01 00:00:00+00'
  and validated_utc <  timestamptz '2026-10-01 00:00:00+00';
rollback;

\echo === Monthly layout: DETACH and DROP the September partition ===
begin;
alter table lab08.validations_by_month detach partition lab08.validations_sep;
drop table lab08.validations_sep;
select count(*) as rows_left_in_monthly_table from lab08.validations_by_month;
rollback;

\echo === After rollback both tables still hold all rows ===
select (select count(*) from lab08.validations_plain)    as plain_rows,
       (select count(*) from lab08.validations_by_month) as monthly_rows;
