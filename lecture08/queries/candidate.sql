-- Departure search rewritten with a half-open UTC range:
--   [midnight UTC of query_day, midnight UTC of the next day)
-- The column is compared as-is (no cast per row), so an index on
-- scheduled_departure_utc can be used. Midnight of the chosen day is included,
-- midnight of the next day is excluded.
-- `<date> at time zone 'UTC'` on a plain timestamp means "this wall-clock time is UTC",
-- so the bounds do not depend on the session time zone.
select id, route_id, scheduled_departure_utc, status
from lab08.trips
where route_id = :'route_id'
  and status = 'Scheduled'
  and scheduled_departure_utc >= (:'query_day'::date)::timestamp at time zone 'UTC'
  and scheduled_departure_utc <  (:'query_day'::date + 1)::timestamp at time zone 'UTC'
order by scheduled_departure_utc, id
limit :result_limit;
