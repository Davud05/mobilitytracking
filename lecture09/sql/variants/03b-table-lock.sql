-- Task 3, version 2: table lock. LOCK TABLE ... IN EXCLUSIVE MODE before reading availability.
-- EXCLUSIVE allows plain reads (ACCESS SHARE) but blocks every other writer to lab09.trips, and
-- also every statement that takes ROW SHARE on it (SELECT ... FOR UPDATE, foreign-key checks).
-- Correct, but all passengers queue up, even for different trips.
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
    LOCK TABLE lab09.trips IN EXCLUSIVE MODE;

    SELECT * INTO v_trip FROM lab09.trips WHERE id = p_trip_id;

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
