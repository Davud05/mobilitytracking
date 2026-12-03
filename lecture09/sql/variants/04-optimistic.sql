-- Task 4: optimistic check. Read the counter WITHOUT locking, then update only if it still equals
-- the value that was read (and the trip is still Scheduled with spare capacity). Zero rows means
-- "someone changed it in between", NOT "the trip is full": it raises ZB005 so the CALLER can read
-- again and retry in a new transaction. The booking insert is in the same transaction, so a failed
-- check leaves no booking behind.
-- The window between the read and the update inside one function call is microseconds wide, so the
-- stale-read experiments use 04-optimistic-read.sql / 04-optimistic-write.sql, which let A and B
-- be stepped by hand.
-- SQLSTATEs raised: ZB001 trip missing, ZB002 trip cancelled, ZB003 trip full, ZB005 stale read.
CREATE OR REPLACE FUNCTION lab09.book(
    p_request_id text,
    p_passenger_id text,
    p_trip_id text
)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    v_trip       lab09.trips%ROWTYPE;
    v_rows       bigint;
    v_booking_id bigint;
BEGIN
    SELECT * INTO v_trip FROM lab09.trips WHERE id = p_trip_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Trip % does not exist', p_trip_id USING ERRCODE = 'ZB001';
    ELSIF v_trip.status <> 'Scheduled' THEN
        RAISE EXCEPTION 'Trip % is %', p_trip_id, v_trip.status USING ERRCODE = 'ZB002';
    ELSIF v_trip.reserved_seats >= v_trip.capacity THEN
        RAISE EXCEPTION 'Trip % is full', p_trip_id USING ERRCODE = 'ZB003';
    END IF;

    UPDATE lab09.trips
    SET reserved_seats = v_trip.reserved_seats + 1
    WHERE id = p_trip_id
      AND status = 'Scheduled'
      AND reserved_seats = v_trip.reserved_seats
      AND reserved_seats < capacity;
    GET DIAGNOSTICS v_rows = ROW_COUNT;

    IF v_rows = 0 THEN
        RAISE EXCEPTION 'Trip % changed after it was read; read again and retry', p_trip_id
            USING ERRCODE = 'ZB005';
    END IF;

    INSERT INTO lab09.bookings (request_id, passenger_id, trip_id)
    VALUES (p_request_id, p_passenger_id, p_trip_id)
    RETURNING id INTO v_booking_id;

    RETURN v_booking_id;
END;
$$;
