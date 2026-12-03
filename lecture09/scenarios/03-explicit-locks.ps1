# Task 3: explicit locks: row lock, table lock, advisory lock (all READ COMMITTED), then deadlocks.
. "$PSScriptRoot\..\tools\Lab.ps1"

function Book([string]$who, [string]$req, [string]$passenger, [string]$trip) {
    Go $who "SELECT lab09.book('$req', '$passenger', '$trip');"
}

# Same four experiments for each version: A commits / A rolls back / other trip / (version-specific).
function Run-LockVersion([string]$id, [string]$variant, [string]$title, [string]$otherTripPrediction) {

    Start-Lab "$id-a-commits" -Variant $variant -Title "${title}: A books T-LAST, B books T-LAST, A commits"
    try {
        Note "PREDICTION: B waits as long as A's transaction is open (the lock is taken before the capacity is read). After A's COMMIT`nB reads reserved_seats = 1 = capacity and is rejected with ZB003. Final: 1 booking (A), counter 1."
        Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
        Book A 'request-A' 'passenger-A' 'T-LAST'
        Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
        Book B 'request-B' 'passenger-B' 'T-LAST'
        Go A 'COMMIT;'
        Done B
        Go B 'ROLLBACK;'
        Inspect 'A committed, B rejected'
    } finally { Stop-Lab }

    Start-Lab "$id-b-a-rolls-back" -Variant $variant -Title "${title}: A books T-LAST, B books T-LAST, A rolls back"
    try {
        Note "PREDICTION: B waits; after A's ROLLBACK the counter is 0 again, so B succeeds (booking ID 2, A's ID 1 was consumed).`nFinal: 1 booking (B), counter 1."
        Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
        Book A 'request-A' 'passenger-A' 'T-LAST'
        Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
        Book B 'request-B' 'passenger-B' 'T-LAST'
        Go A 'ROLLBACK;'
        Done B
        Go B 'COMMIT;'
        Inspect 'A rolled back, B committed'
    } finally { Stop-Lab }

    Start-Lab "$id-c-other-trip" -Variant $variant -Title "${title}: A holds T-LAST open, B books T-OTHER"
    try {
        Note $otherTripPrediction
        Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
        Book A 'request-A' 'passenger-A' 'T-LAST'
        Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
        $r = Step B "SELECT lab09.book('request-B', 'passenger-B', 'T-OTHER');"
        Note "B on T-OTHER: $r"
        Go A 'COMMIT;'
        if ($r -eq 'waiting') { Done B }
        Go B 'COMMIT;'
        Inspect 'both committed'
    } finally { Stop-Lab }
}

Run-LockVersion '03a-row-lock' 'sql/variants/03a-row-lock.sql' 'row lock (SELECT ... FOR UPDATE)' `
    "PREDICTION: B does NOT wait. A's FOR UPDATE locks only the T-LAST row; T-OTHER is a different row. Both commit,`nT-LAST counter 1 and T-OTHER counter 1."
Run-LockVersion '03b-table-lock' 'sql/variants/03b-table-lock.sql' 'table lock (LOCK TABLE ... EXCLUSIVE)' `
    "PREDICTION: B DOES wait although the trips differ: A's EXCLUSIVE lock on the whole table conflicts with the ROW EXCLUSIVE /`nROW SHARE B needs. B proceeds only after A commits, then succeeds for T-OTHER."
Run-LockVersion '03c-advisory-lock' 'sql/variants/03c-advisory-lock.sql' 'advisory lock (pg_advisory_xact_lock(9009, key))' `
    "PREDICTION: B does NOT wait: the advisory key of T-OTHER (4) differs from T-LAST (1), and no row lock on T-OTHER is held."

# --- 3c-d: advisory lock is only a convention: B takes the unsafe path without the lock -------
Start-Lab '03c-d-advisory-unsafe-path' -Variant 'sql/variants/03c-advisory-lock.sql' -Title 'advisory lock: B ignores the convention (supplied unsafe scripts)'
try {
    Note "PREDICTION: A books T-LAST through the function (advisory lock + row update, transaction open). B runs the unsafe read: it is NOT`nblocked (plain reads never wait) and sees reserved_seats = 0 (A uncommitted). B's unsafe UPDATE has no advisory lock to wait for, but it`nmust update the same ROW, which A has locked by its own UPDATE: B waits on a ROW lock (transactionid), not on the advisory lock.`nAfter A commits B writes 0 + 1 = 1 and inserts a second booking: the advisory lock did not protect against code that ignores it."
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Book A 'request-A' 'passenger-A' 'T-LAST'
    Go B '\set trip_id T-LAST'
    Go B '\set request_id unsafe-B'
    Go B '\set passenger_id passenger-B'
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B '\i /lab/sql/unsafe-read.sql'
    $r = Step B '\i /lab/sql/unsafe-write.sql'
    Go A 'COMMIT;'
    if ($r -eq 'waiting') { Done B }
    Go B 'COMMIT;'
    Inspect 'B ignored the advisory-lock convention'
} finally { Stop-Lab }

# Advisory-lock wait vs row-lock wait, side by side (read-only; no booking function needed).
Start-Lab '03c-e-advisory-wait-vs-row-wait' -Variant 'sql/variants/03c-advisory-lock.sql' -Title 'what an advisory wait looks like compared with a row-lock wait'
try {
    Note "PREDICTION: B's wait for the advisory lock shows wait_event 'advisory' and a not-granted lock of type advisory; B's wait for a row`nlock held by an updating transaction shows 'transactionid' (and a not-granted transactionid lock)."
    Go A 'BEGIN;'
    Go A 'SELECT pg_advisory_xact_lock(9009, 1);'
    Go B 'BEGIN;'
    Go B 'SELECT pg_advisory_xact_lock(9009, 1);'
    Go A 'ROLLBACK;'
    Done B
    Go B 'ROLLBACK;'
    Go A 'BEGIN;'
    Go A "UPDATE lab09.trips SET reserved_seats = reserved_seats WHERE id = 'T-LAST';"
    Go B 'BEGIN;'
    Go B "UPDATE lab09.trips SET reserved_seats = reserved_seats WHERE id = 'T-LAST';"
    Go A 'ROLLBACK;'
    Done B
    Go B 'ROLLBACK;'
} finally { Stop-Lab }

# --- Deadlocks with row locks ----------------------------------------------------------------
Start-Lab '03d-deadlock-opposite-order' -Title 'deadlock: A locks T-LAST then T-OTHER, B locks T-OTHER then T-LAST'
try {
    Note "PREDICTION: A holds T-LAST, B holds T-OTHER. A asks for T-OTHER and waits for B; B asks for T-LAST and would wait for A: a cycle.`nAfter deadlock_timeout (1 s) PostgreSQL aborts ONE of them with 40P01 and the other continues once the victim rolled back."
    Go A 'BEGIN;'
    Go A "SELECT id FROM lab09.trips WHERE id = 'T-LAST' FOR UPDATE;"
    Go B 'BEGIN;'
    Go B "SELECT id FROM lab09.trips WHERE id = 'T-OTHER' FOR UPDATE;"
    Go A "SELECT id FROM lab09.trips WHERE id = 'T-OTHER' FOR UPDATE;" -WaitMs 400
    Go B "SELECT id FROM lab09.trips WHERE id = 'T-LAST' FOR UPDATE;" -WaitMs 3000
    $null = Poll A 500
    $null = Poll B 500
    $victim = @('A', 'B') | Where-Object { Test-LastOutput $_ '40P01' }
    Note "Deadlock victim: $victim"
    Note "CORRECTION to the prediction above: the survivor did not have to wait for the victim's ROLLBACK. The error aborts the victim's`ntransaction at once and releases its locks; ROLLBACK is only the formal end of the aborted block. The victim is the session whose`ndeadlock_timeout expired first (the one that had waited longest), not necessarily the one that closed the cycle."
    foreach ($v in $victim) { Go $v 'ROLLBACK;' }
    foreach ($s in 'A', 'B') { if (-not ($victim -contains $s)) { Done $s } }
    foreach ($s in 'A', 'B') { if (-not ($victim -contains $s)) { Go $s 'ROLLBACK;' } }
} finally { Stop-Lab }

Start-Lab '03e-no-deadlock-same-order' -Title 'same two rows, both sessions lock T-LAST first, then T-OTHER'
try {
    Note "PREDICTION: B waits at its first statement (T-LAST held by A) and never holds a row A needs, so there is no cycle: A finishes,`nB continues. No error."
    Go A 'BEGIN;'
    Go A "SELECT id FROM lab09.trips WHERE id = 'T-LAST' FOR UPDATE;"
    Go B 'BEGIN;'
    Go B "SELECT id FROM lab09.trips WHERE id = 'T-LAST' FOR UPDATE;"
    Go A "SELECT id FROM lab09.trips WHERE id = 'T-OTHER' FOR UPDATE;"
    Go A 'COMMIT;'
    Done B
    Go B "SELECT id FROM lab09.trips WHERE id = 'T-OTHER' FOR UPDATE;"
    Go B 'COMMIT;'
} finally { Stop-Lab }
