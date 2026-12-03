-- Task 4 (manual stepping): keep the value read by this session in psql variables.
-- Set trip_id first. Run inside the session's transaction.
SELECT reserved_seats AS observed
FROM lab09.trips WHERE id = :'trip_id'
\gset
\echo Read reserved_seats = :observed
