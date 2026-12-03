-- Task 4 (manual stepping): optimistic write using the value from 04-optimistic-read.sql.
-- Needs trip_id, request_id, passenger_id and observed. One statement: the booking is inserted
-- only from the rows the UPDATE returned, so a zero-row UPDATE ("INSERT 0 0") leaves no booking.
WITH reserved AS (
    UPDATE lab09.trips
    SET reserved_seats = :observed + 1
    WHERE id = :'trip_id'
      AND status = 'Scheduled'
      AND reserved_seats = :observed
      AND reserved_seats < capacity
    RETURNING id
)
INSERT INTO lab09.bookings (request_id, passenger_id, trip_id)
SELECT :'request_id', :'passenger_id', id FROM reserved
RETURNING id AS booking_id;
