# Task 4: detect a stale read with an optimistic check (manual stepping, READ COMMITTED).
. "$PSScriptRoot\..\tools\Lab.ps1"

function Set-Vars([string]$who, [string]$trip, [string]$request, [string]$passenger) {
    Go $who "\set trip_id $trip"
    Go $who "\set request_id $request"
    Go $who "\set passenger_id $passenger"
}
$read = '\i /lab/sql/variants/04-optimistic-read.sql'
$write = '\i /lab/sql/variants/04-optimistic-write.sql'

# --- 4a: T-TWO, A commits, B's check fails although a seat is left; B retries -----------------
Start-Lab '04a-optimistic-t-two' -Title 'task 4: T-TWO (capacity 2): both read 0, A commits, B fails, B retries'
try {
    Note "PREDICTION: both read reserved_seats = 0. A updates 0 -> 1 and commits. B's UPDATE needs reserved_seats = 0 but the row has 1, so it`nreturns zero rows and (single statement) inserts no booking: 'INSERT 0 0'. The trip is NOT full (1 of 2): the check failed because the`nvalue moved, not because capacity ran out. B rolls back, reads again (1) and the retry succeeds: 2 bookings, counter 2."
    Set-Vars A 'T-TWO' 'request-A' 'passenger-A'
    Set-Vars B 'T-TWO' 'request-B' 'passenger-B'
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A $read
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B $read
    Go A $write
    Go A 'COMMIT;'
    Go B $write
    Note 'B affected zero rows. Is the trip full? Look at the committed state before deciding anything:'
    Inspect 'after B failed (capacity 2)'
    Go B 'ROLLBACK;'
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B $read
    Go B $write
    Go B 'COMMIT;'
    Inspect 'after B retried'
} finally { Stop-Lab }

# --- 4b: T-LAST, A commits: the retry finds the trip really full ------------------------------
Start-Lab '04b-optimistic-t-last-a-commits' -Title 'task 4: T-LAST (capacity 1): both read 0, A commits, B fails, B retries and is told "full"'
try {
    Note "PREDICTION: same failure for B (zero rows), but on retry B reads reserved_seats = 1 = capacity: nothing to retry, the trip is full.`nFinal: 1 booking (A), counter 1."
    Set-Vars A 'T-LAST' 'request-A' 'passenger-A'
    Set-Vars B 'T-LAST' 'request-B' 'passenger-B'
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A $read
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B $read
    Go A $write
    Go A 'COMMIT;'
    Go B $write
    Go B 'ROLLBACK;'
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B $read
    Note 'Retry read shows observed = 1 = capacity: the trip is full, B must not write.'
    Go B 'ROLLBACK;'
    Inspect 'final'
} finally { Stop-Lab }

# --- 4c: T-LAST, A ROLLS BACK: does an optimistic check mean no locks? ---------------------
Start-Lab '04c-optimistic-t-last-a-rolls-back' -Title 'task 4: T-LAST: both read 0, A writes and rolls back, B writes'
try {
    Note "PREDICTION: optimistic does NOT mean lock-free. A's UPDATE locks the row until A ends, so B's UPDATE waits (transactionid).`nA rolls back -> row is 0 again -> B's condition reserved_seats = 0 holds -> B's UPDATE succeeds and B books the seat.`nFinal: 1 booking (B), counter 1."
    Set-Vars A 'T-LAST' 'request-A' 'passenger-A'
    Set-Vars B 'T-LAST' 'request-B' 'passenger-B'
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A $read
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B $read
    Go A $write
    Go B $write
    Go A 'ROLLBACK;'
    Done B
    Go B 'COMMIT;'
    Inspect 'A rolled back, B committed'
} finally { Stop-Lab }

# --- 4d: the same race through the function variant, with a client retry ---------------------
Start-Lab '04d-optimistic-function' -Variant 'sql/variants/04-optimistic.sql' -Title 'task 4: function variant 04-optimistic.sql, T-TWO overlap'
try {
    Note "PREDICTION: the read-to-update gap inside the function is microseconds wide, so two overlapping calls do not hit the stale window`nby chance. A holds its row lock after its call; B reads (sees A's uncommitted 0 -> still 0), then its UPDATE waits for A;`nafter A commits, B's WHERE (reserved_seats = 0) no longer matches: zero rows -> ZB005 'changed after it was read'. That IS the stale-read`ncase and it is reached deterministically because B read before A committed."
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A "SELECT lab09.book('request-A', 'passenger-A', 'T-TWO');"
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B "SELECT lab09.book('request-B', 'passenger-B', 'T-TWO');"
    Go A 'COMMIT;'
    Done B
    Go B 'ROLLBACK;'
    Note 'Retry in a new transaction:'
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B "SELECT lab09.book('request-B', 'passenger-B', 'T-TWO');"
    Go B 'COMMIT;'
    Inspect 'after retry'
} finally { Stop-Lab }

# --- 4e: what an equality check cannot see (ABA) -------------------------------------------
Start-Lab '04e-optimistic-aba' -Title 'task 4: the value goes 0 -> 1 -> 0 between B reading and B writing'
try {
    Note "PREDICTION: B read 0. Meanwhile one booking is made and then cancelled (counter 0 -> 1 -> 0, both committed). B's check 'reserved_seats = 0'`nstill matches and its UPDATE succeeds although the row changed twice. An equality check on the counter detects only a net change; a version`ncolumn incremented on every change (0 -> 1 -> 2) would have made B's write fail and forced a new read."
    Set-Vars B 'T-LAST' 'request-B' 'passenger-B'
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B $read
    Go A "UPDATE lab09.trips SET reserved_seats = 1 WHERE id = 'T-LAST';"
    Go A "UPDATE lab09.trips SET reserved_seats = 0 WHERE id = 'T-LAST';"
    Go B $write
    Go B 'COMMIT;'
    Inspect 'B succeeded after an ABA change'
} finally { Stop-Lab }
