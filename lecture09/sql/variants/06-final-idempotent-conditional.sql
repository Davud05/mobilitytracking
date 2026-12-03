-- FINAL implementation (identical to sql/book.sql): conditional update + request-ID handling.
--
-- 1. The UNIQUE constraint on request_id is the arbiter of repeated requests. The booking row is
--    inserted first with ON CONFLICT (request_id) DO NOTHING. If another transaction has the same
--    request ID but has not finished, this INSERT waits for it. Afterwards either our row exists
--    (we are the first) or the conflict is a committed booking: then it is a replay (same passenger
--    and trip: return the original ID, no new seat, even if the trip is now full or cancelled) or a
--    reuse of the ID for something else (rejected, ZB004).
-- 2. Capacity is decided by ONE conditional UPDATE ... WHERE status = 'Scheduled' AND
--    reserved_seats < capacity. It locks the trip row, so overlapping bookings of the same trip queue
--    up, and after the wait PostgreSQL re-checks the WHERE clause against the committed row, so the
--    last seat can be given away only once.
-- 3. Any rejection raises an exception. That aborts the statement and with it the booking row
--    inserted in step 1 (and the caller's transaction, which must ROLLBACK or use a savepoint), so a
--    rejected request leaves neither a booking nor a counter change behind.
-- The function never COMMITs; it runs inside the caller's transaction.
--
-- SQLSTATEs: 22023 missing argument, ZB001 trip does not exist, ZB002 trip cancelled, ZB003 trip full,
--            ZB004 request ID already used for a different passenger or trip.
-- Under REPEATABLE READ / SERIALIZABLE PostgreSQL may raise 40001; the caller must retry the whole
-- transaction (see docs/evidence.md, task 5).
CREATE OR REPLACE FUNCTION lab09.book(
    p_request_id text,
    p_passenger_id text,
    p_trip_id text
)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    v_booking_id bigint;
    v_existing   lab09.bookings%ROWTYPE;
    v_status     text;
BEGIN
    IF coalesce(p_request_id, '') = '' OR coalesce(p_passenger_id, '') = '' OR p_trip_id IS NULL THEN
        RAISE EXCEPTION 'Request ID, passenger and trip are required' USING ERRCODE = '22023';
    END IF;

    -- A replay can only name a trip that exists (foreign key), so this is safe before the claim.
    IF NOT EXISTS (SELECT FROM lab09.trips WHERE id = p_trip_id) THEN
        RAISE EXCEPTION 'Trip % does not exist', p_trip_id USING ERRCODE = 'ZB001';
    END IF;

    INSERT INTO lab09.bookings (request_id, passenger_id, trip_id)
    VALUES (p_request_id, p_passenger_id, p_trip_id)
    ON CONFLICT (request_id) DO NOTHING
    RETURNING id INTO v_booking_id;

    IF v_booking_id IS NULL THEN
        SELECT * INTO v_existing FROM lab09.bookings WHERE request_id = p_request_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Request % vanished while being checked; retry', p_request_id
                USING ERRCODE = '40001';
        END IF;
        IF v_existing.passenger_id = p_passenger_id AND v_existing.trip_id = p_trip_id THEN
            RETURN v_existing.id;
        END IF;
        RAISE EXCEPTION 'Request % was already used for a different booking', p_request_id
            USING ERRCODE = 'ZB004';
    END IF;

    UPDATE lab09.trips
    SET reserved_seats = reserved_seats + 1
    WHERE id = p_trip_id
      AND status = 'Scheduled'
      AND reserved_seats < capacity;

    IF NOT FOUND THEN
        SELECT status INTO v_status FROM lab09.trips WHERE id = p_trip_id;
        IF v_status <> 'Scheduled' THEN
            RAISE EXCEPTION 'Trip % is %', p_trip_id, v_status USING ERRCODE = 'ZB002';
        END IF;
        RAISE EXCEPTION 'Trip % is full', p_trip_id USING ERRCODE = 'ZB003';
    END IF;

    RETURN v_booking_id;
END;
$$;
