-- Task 3, version 3: transaction-level advisory lock, namespace 9009, one numeric key per fixture trip
-- (T-LAST=1, T-TWO=2, T-CANCELLED=3, T-OTHER=4). Every cooperating booking path must use the same
-- mapping. The lock is released automatically at COMMIT or ROLLBACK. It protects nothing by itself:
-- code that does not ask for the lock (for example the unsafe scripts) is not stopped.
-- An unmapped trip cannot be locked, so it is rejected as unknown (ZB001) before anything is read.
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
    v_key        integer;
    v_trip       lab09.trips%ROWTYPE;
    v_booking_id bigint;
BEGIN
    v_key := CASE p_trip_id
        WHEN 'T-LAST'      THEN 1
        WHEN 'T-TWO'       THEN 2
        WHEN 'T-CANCELLED' THEN 3
        WHEN 'T-OTHER'     THEN 4
    END;
    IF v_key IS NULL THEN
        RAISE EXCEPTION 'Trip % does not exist', p_trip_id USING ERRCODE = 'ZB001';
    END IF;

    PERFORM pg_advisory_xact_lock(9009, v_key);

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
