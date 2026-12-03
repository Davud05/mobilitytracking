# Task 2: conditional UPDATE ... RETURNING (sql/variants/02-conditional.sql), READ COMMITTED.
. "$PSScriptRoot\..\tools\Lab.ps1"
$variant = 'sql/variants/02-conditional.sql'

# --- 2a: A books T-LAST and COMMITS while B waits ------------------------------------------
Start-Lab '02a-conditional-a-commits' -Variant $variant -Title 'task 2: A books T-LAST, B books T-LAST, A commits'
try {
    Note "PREDICTION (before running): B does not return at once. A's UPDATE holds the row lock on T-LAST until A ends, so B's`nUPDATE waits (Lock/transactionid, blocked by A). When A commits, PostgreSQL re-evaluates B's WHERE clause on the new row`nversion: reserved_seats = 1 is no longer < capacity 1, so B's UPDATE returns zero rows and the function raises ZB003.`nFinal: one booking (A), counter 1."
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A "SELECT lab09.book('request-A', 'passenger-A', 'T-LAST');"
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B "SELECT lab09.book('request-B', 'passenger-B', 'T-LAST');"
    Note 'B is waiting. Commit A.'
    Go A 'COMMIT;'
    Done B
    Go B 'ROLLBACK;'
    Inspect 'A committed, B rejected'
} finally { Stop-Lab }

# --- 2b: A books T-LAST and ROLLS BACK while B waits ---------------------------------------
Start-Lab '02b-conditional-a-rolls-back' -Variant $variant -Title 'task 2: A books T-LAST, B books T-LAST, A rolls back'
try {
    Note "PREDICTION: same wait. When A rolls back, the row is back to reserved_seats = 0, so B's re-checked WHERE clause matches,`nB's UPDATE returns one row, the booking insert runs and B gets booking ID 1 (A's insert was rolled back, but the identity`nsequence is not rolled back: B gets ID 2). Final: one booking (B), counter 1."
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A "SELECT lab09.book('request-A', 'passenger-A', 'T-LAST');"
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B "SELECT lab09.book('request-B', 'passenger-B', 'T-LAST');"
    Note 'B is waiting. Roll back A.'
    Go A 'ROLLBACK;'
    Done B
    Go B 'COMMIT;'
    Inspect 'A rolled back, B committed'
} finally { Stop-Lab }

# --- 2c: a zero-row result must leave nothing behind (also for missing / cancelled trips) ---
Start-Lab '02c-conditional-zero-rows' -Variant $variant -Title 'task 2: zero-row UPDATE: cancelled, missing and full trip, single session'
try {
    Note "PREDICTION: cancelled trip -> ZB002, missing trip -> ZB001, second booking of the 1-seat trip -> ZB003. Every failure aborts`nthe transaction, so ROLLBACK leaves 0 bookings and counters 0 (T-LAST counter 1 + booking only from the first success)."
    Go A 'BEGIN;'
    Go A "SELECT lab09.book('r-cancelled', 'passenger-A', 'T-CANCELLED');"
    Go A 'ROLLBACK;'
    Go A 'BEGIN;'
    Go A "SELECT lab09.book('r-missing', 'passenger-A', 'T-MISSING');"
    Go A 'ROLLBACK;'
    Go A "SELECT lab09.book('r-first', 'passenger-A', 'T-LAST');"
    Go A 'BEGIN;'
    Go A "SELECT lab09.book('r-full', 'passenger-B', 'T-LAST');"
    Go A 'ROLLBACK;'
    Inspect 'only the first booking exists'
} finally { Stop-Lab }

# --- 2d: the UPDATE on its own (the lab's example), to see RETURNING with zero rows -------------
Start-Lab '02d-update-returning-alone' -Variant $variant -Title 'task 2: the UPDATE ... RETURNING fragment on its own'
try {
    Go A 'BEGIN;'
    Go A "UPDATE lab09.trips SET reserved_seats = reserved_seats + 1 WHERE id = 'T-LAST' AND status = 'Scheduled' AND reserved_seats < capacity RETURNING id, reserved_seats;"
    Go A "UPDATE lab09.trips SET reserved_seats = reserved_seats + 1 WHERE id = 'T-LAST' AND status = 'Scheduled' AND reserved_seats < capacity RETURNING id, reserved_seats;"
    Note 'Second statement: zero rows (the seat taken by the first one is visible to its own transaction).'
    Go A "UPDATE lab09.trips SET reserved_seats = reserved_seats + 1 WHERE id = 'T-MISSING' AND status = 'Scheduled' AND reserved_seats < capacity RETURNING id, reserved_seats;"
    Note 'Zero rows for a missing trip too: the same result cannot tell "full" from "cancelled" from "missing".'
    Go A 'ROLLBACK;'
} finally { Stop-Lab }
