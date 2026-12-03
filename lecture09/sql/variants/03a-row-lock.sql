-- Task 3, version 1: row lock. SELECT ... FOR UPDATE on the trip BEFORE reading availability,
-- then check, then change the counter and insert the booking in the same transaction.
-- Other bookings of the SAME trip wait at the SELECT until this transaction ends; other trips do not.
-- SQLSTATEs raised: ZB001 trip missing, ZB002 trip cancelled, ZB003 trip full.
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
    v_booking_id bigint;
BEGIN
    SELECT * INTO v_trip FROM lab09.trips WHERE id = p_trip_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Trip % does not exist', p_trip_id USING ERRCODE = 'ZB001';
    ELSIF v_trip.status <> 'Scheduled' THEN
        RAISE EXCEPTION 'Trip % is %', p_trip_id, v_trip.status USING ERRCODE = 'ZB002';
    ELSIF v_trip.reserved_seats >= v_trip.capacity THEN
        RAISE EXCEPTION 'Trip % is full', p_trip_id USING ERRCODE = 'ZB003';
    END IF;

    UPDATE lab09.trips SET reserved_seats = reserved_seats + 1 WHERE id = p_trip_id;

    INSERT INTO lab09.bookings (request_id, passenger_id, trip_id)
    VALUES (p_request_id, p_passenger_id, p_trip_id)
    RETURNING id INTO v_booking_id;

    RETURN v_booking_id;
END;
$$;
