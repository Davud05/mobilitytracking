-- Task 6, REJECTED variant: repeated-request handling by "look first, then insert".
-- Capacity is protected by the conditional UPDATE of 02-conditional.sql, and a repeated request ID is
-- answered if it is already stored. The weakness: two overlapping calls with the SAME request ID both
-- pass the look-up (neither sees the other's uncommitted booking). The loser is stopped only by the
-- UNIQUE constraint, with unique_violation 23505, instead of getting the original booking ID back.
-- The existence check cannot replace the constraint; it only makes the common sequential replay cheap.
CREATE OR REPLACE FUNCTION lab09.book(
    p_request_id text,
    p_passenger_id text,
    p_trip_id text
)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    v_existing   lab09.bookings%ROWTYPE;
    v_status     text;
    v_booking_id bigint;
BEGIN
    SELECT * INTO v_existing FROM lab09.bookings WHERE request_id = p_request_id;
    IF FOUND THEN
        IF v_existing.passenger_id = p_passenger_id AND v_existing.trip_id = p_trip_id THEN
            RETURN v_existing.id;
        END IF;
        RAISE EXCEPTION 'Request % was used for a different booking', p_request_id USING ERRCODE = 'ZB004';
    END IF;

    UPDATE lab09.trips
    SET reserved_seats = reserved_seats + 1
    WHERE id = p_trip_id AND status = 'Scheduled' AND reserved_seats < capacity;

    IF NOT FOUND THEN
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
