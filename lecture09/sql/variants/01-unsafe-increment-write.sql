-- Task 1, constraint experiment. Copy of sql/unsafe-write.sql (which stays unchanged) where the
-- counter is incremented relative to the CURRENT row value, with no capacity condition in WHERE:
--     SET reserved_seats = reserved_seats + 1
-- Run it after sql/unsafe-read.sql in the same session (needs :can_book, :trip_id, :request_id,
-- :passenger_id). It does not begin or end a transaction.
\if :can_book
UPDATE lab09.trips
SET reserved_seats = reserved_seats + 1
WHERE id = :'trip_id';

INSERT INTO lab09.bookings (request_id, passenger_id, trip_id)
VALUES (:'request_id', :'passenger_id', :'trip_id')
RETURNING id;
\else
\echo The read found no available seat. No booking was written.
\endif
