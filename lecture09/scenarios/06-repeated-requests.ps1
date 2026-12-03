# Task 6: repeated requests, final lab09.book (sql/variants/06-final-idempotent-conditional.sql == sql/book.sql).
. "$PSScriptRoot\..\tools\Lab.ps1"
$final = 'sql/variants/06-final-idempotent-conditional.sql'

# --- 6.1: replay after the trip is full --------------------------------------------------------
Start-Lab '06a-replay-after-full' -Variant $final -Title 'task 6.1: commit a booking for T-LAST, repeat the same request'
try {
    Note "PREDICTION: first call returns booking ID 1. Second call, same request ID / passenger / trip, although T-LAST is now full: returns ID 1 again`n(no exception, no new seat). A different request ID for the full trip is still rejected (ZB003). Final: 1 booking, counter 1."
    Go A "SELECT lab09.book('repeat-1', 'passenger-A', 'T-LAST');"
    Go A "SELECT lab09.book('repeat-1', 'passenger-A', 'T-LAST');"
    Go A "SELECT lab09.book('other-request', 'passenger-B', 'T-LAST');"
    Inspect 'after replay'
} finally { Stop-Lab }

# --- 6.2: the same request concurrently from both sessions, A commits ------------------------
Start-Lab '06b-concurrent-same-request-a-commits' -Variant $final -Title 'task 6.2: same request on T-TWO from A and B, A commits'
try {
    Note "PREDICTION: A inserts booking row 'repeat-A' and takes the trip row lock (transaction open). B's INSERT ... ON CONFLICT hits the unique`nindex entry of A's uncommitted row and WAITS for A (Lock/transactionid). After A's COMMIT the conflict is real: DO NOTHING, B reads A's`nbooking and returns A's ID. One booking, counter 1 (not 2)."
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A "SELECT lab09.book('repeat-A', 'passenger-A', 'T-TWO');"
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B "SELECT lab09.book('repeat-A', 'passenger-A', 'T-TWO');"
    Go A 'COMMIT;'
    Done B
    Go B 'COMMIT;'
    Inspect 'A committed, B replayed'
} finally { Stop-Lab }

# --- 6.2: ... and A rolls back --------------------------------------------------------------
Start-Lab '06c-concurrent-same-request-a-rolls-back' -Variant $final -Title 'task 6.2: same request on T-TWO from A and B, A rolls back'
try {
    Note "PREDICTION: B waits as before. A's ROLLBACK removes A's row, so there is no conflict: B's INSERT goes through, B takes the seat and`nreturns its own new ID (2: ID 1 was consumed by A's rolled-back insert). A returned ID is only real if its transaction commits.`nFinal: 1 booking, counter 1."
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A "SELECT lab09.book('repeat-A', 'passenger-A', 'T-TWO');"
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B "SELECT lab09.book('repeat-A', 'passenger-A', 'T-TWO');"
    Go A 'ROLLBACK;'
    Done B
    Go B 'COMMIT;'
    Inspect 'A rolled back, B booked'
} finally { Stop-Lab }

# --- 6.3: reuse of a request ID for something else -----------------------------------------
Start-Lab '06d-request-id-reuse' -Variant $final -Title 'task 6.3: reuse a successful request ID with another passenger, then another trip'
try {
    Note "PREDICTION: both attempts raise ZB004 and change nothing: the original booking (repeat-1 / passenger-A / T-TWO) and both counters stay."
    Go A "SELECT lab09.book('repeat-1', 'passenger-A', 'T-TWO');"
    Go A "SELECT lab09.book('repeat-1', 'passenger-B', 'T-TWO');"
    Go A "SELECT lab09.book('repeat-1', 'passenger-A', 'T-OTHER');"
    Inspect 'only the original booking exists'
} finally { Stop-Lab }

# --- why a unique request ID is not capacity protection -----------------------------------
Start-Lab '06e-different-requests-last-seat' -Variant $final -Title 'task 6: two DIFFERENT request IDs for the last seat'
try {
    Note "PREDICTION: the unique constraint does not interfere (request IDs differ). Only the conditional UPDATE decides: B waits for A, then ZB003.`nFinal: 1 booking (A), counter 1."
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A "SELECT lab09.book('req-1', 'passenger-A', 'T-LAST');"
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B "SELECT lab09.book('req-2', 'passenger-B', 'T-LAST');"
    Go A 'COMMIT;'
    Done B
    Go B 'ROLLBACK;'
    Inspect 'last seat given once'
} finally { Stop-Lab }

# --- rejected variant: look first, then insert ---------------------------------------------
Start-Lab '06f-rejected-check-then-insert' -Variant 'sql/variants/06a-check-then-insert.sql' -Title 'task 6 (rejected variant): look-up before insert, same request from A and B'
try {
    Note "PREDICTION: B's look-up finds nothing (A uncommitted), so it goes on to the conditional UPDATE and waits for A's row lock. After A's`nCOMMIT the UPDATE succeeds (1 < 2) and then B's INSERT collides with A's committed booking: unique_violation 23505. B gets an ERROR`ninstead of the original ID (and must roll back, which also undoes its counter increment). Capacity stays correct, but the replay is not idempotent`nunder overlap: only the constraint prevented a duplicate."
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A "SELECT lab09.book('repeat-A', 'passenger-A', 'T-TWO');"
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B "SELECT lab09.book('repeat-A', 'passenger-A', 'T-TWO');"
    Go A 'COMMIT;'
    Done B
    Go B 'ROLLBACK;'
    Inspect 'rejected variant: B got an error, not the original ID'
} finally { Stop-Lab }

# --- own extra: the same request twice inside ONE transaction -------------------------------
Start-Lab '06h-replay-within-one-transaction' -Variant $final -Title 'own extra: the same request twice in one open transaction'
try {
    Note "PREDICTION: the second call conflicts with the first call's own uncommitted row (visible to its own transaction), so it returns the same ID`nwithout taking a second seat: counter 1 after COMMIT, one booking."
    Go A 'BEGIN;'
    Go A "SELECT lab09.book('twice', 'passenger-A', 'T-TWO');"
    Go A "SELECT lab09.book('twice', 'passenger-A', 'T-TWO');"
    Go A 'COMMIT;'
    Inspect 'replay inside one transaction'
} finally { Stop-Lab }
# --- 6.4: the supplied checks, with the final function installed ----------------------------
$out = Invoke-Docker @('bash', '/lab/run.sh', 'reset')
$out = Invoke-Docker @('bash', '/lab/run.sh', 'check')
$dir = Join-Path $script:RepoRoot 'lecture09\docs\transcripts'
[IO.File]::WriteAllText((Join-Path $dir '06g-supplied-check.txt'), (("docker compose exec -T postgres-l09 bash /lab/run.sh reset ; ... check`n" + ($out -join "`n")) + "`n"), (New-Object Text.UTF8Encoding($false)))
$out
