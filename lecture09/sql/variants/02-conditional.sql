-- Task 2: conditional UPDATE ... WHERE ... RETURNING decides capacity, then the booking is inserted.
-- The UPDATE is the only statement that decides: it succeeds only if the trip is Scheduled and has
-- a free seat at the moment the row is locked. Zero rows -> raise, so no booking is left behind.
-- No request-ID handling here (task 6): a repeated request ID ends in unique_violation 23505.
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
    v_reserved   integer;
    v_status     text;
    v_booking_id bigint;
BEGIN
    UPDATE lab09.trips
    SET reserved_seats = reserved_seats + 1
    WHERE id = p_trip_id
      AND status = 'Scheduled'
      AND reserved_seats < capacity
    RETURNING reserved_seats INTO v_reserved;

    IF NOT FOUND THEN
        -- Zero rows does not say why. Look again only to give a precise error.
        SELECT status INTO v_status FROM lab09.trips WHERE id = p_trip_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Trip % does not exist', p_trip_id USING ERRCODE = 'ZB001';
        ELSIF v_status <> 'Scheduled' THEN
            RAISE EXCEPTION 'Trip % is %', p_trip_id, v_status USING ERRCODE = 'ZB002';
        ELSE
            RAISE EXCEPTION 'Trip % is full', p_trip_id USING ERRCODE = 'ZB003';
        END IF;
    END IF;

    INSERT INTO lab09.bookings (request_id, passenger_id, trip_id)
    VALUES (p_request_id, p_passenger_id, p_trip_id)
    RETURNING id INTO v_booking_id;

    RETURN v_booking_id;
END;
$$;
