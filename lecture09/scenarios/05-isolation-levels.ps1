# Task 5: REPEATABLE READ and SERIALIZABLE.
. "$PSScriptRoot\..\tools\Lab.ps1"
$final = 'sql/variants/06-final-idempotent-conditional.sql'

function Set-Vars([string]$who, [string]$request, [string]$passenger) {
    Go $who '\set trip_id T-LAST'
    Go $who "\set request_id $request"
    Go $who "\set passenger_id $passenger"
}

# --- 5.1 - 5.3: the original unsafe read-then-write sequence at each level --------------------
foreach ($level in @('REPEATABLE READ', 'SERIALIZABLE')) {
    $tag = $level.Replace(' ', '-').ToLower()
    $n = if ($level -eq 'REPEATABLE READ') { '05a' } else { '05b' }
    Start-Lab "$n-unsafe-sequence-$tag" -Title "task 5: supplied unsafe sequence at $level"
    try {
        Note "PREDICTION: both snapshots are taken at their first statement (the unsafe read, can_book = t for both). A writes and commits.`nB's UPDATE targets the row that A changed and committed AFTER B's snapshot. Under $level PostgreSQL does not re-read the new`nversion as READ COMMITTED does: it raises 40001 'could not serialize access due to concurrent update'. B's INSERT is never executed`n(25P02). After ROLLBACK, a NEW transaction reads reserved_seats = 1 / can_book = f and writes nothing. Final: 1 booking, counter 1."
        Set-Vars A 'unsafe-A' 'passenger-A'
        Go A "BEGIN ISOLATION LEVEL $level;"
        Go A '\i /lab/sql/unsafe-read.sql'
        Set-Vars B 'unsafe-B' 'passenger-B'
        Go B "BEGIN ISOLATION LEVEL $level;"
        Go B '\i /lab/sql/unsafe-read.sql'
        Go A '\i /lab/sql/unsafe-write.sql'
        Go A 'COMMIT;'
        Go B '\i /lab/sql/unsafe-write.sql'
        Go B 'COMMIT;'
        Note 'Retrying only the failed statement is useless: the transaction is aborted. Roll back and start again from the availability check.'
        Go B 'ROLLBACK;'
        Go B "BEGIN ISOLATION LEVEL $level;"
        Go B '\i /lab/sql/unsafe-read.sql'
        Go B '\i /lab/sql/unsafe-write.sql'
        Go B 'COMMIT;'
        Inspect 'after the retry'
    } finally { Stop-Lab }
}

# --- 5.4: an anomaly that REPEATABLE READ still allows: write skew ---------------------------
# Business rule (not enforced by any constraint): a passenger holds at most ONE booking in total.
# Each session checks the rule, then books a DIFFERENT trip, so no row is written by both.
foreach ($level in @('REPEATABLE READ', 'SERIALIZABLE')) {
    $tag = $level.Replace(' ', '-').ToLower()
    $n = if ($level -eq 'REPEATABLE READ') { '05c' } else { '05d' }
    Start-Lab "$n-write-skew-$tag" -Variant $final -Title "task 5: write skew, rule 'one booking per passenger', $level"
    try {
        if ($level -eq 'REPEATABLE READ') {
            Note "PREDICTION: both sessions count passenger-W's bookings = 0 in their snapshot, then A books T-TWO and B books T-OTHER. They write`ndifferent rows, so there is no write-write conflict and REPEATABLE READ lets both commit: passenger-W ends with TWO bookings and the rule`nis broken, although every trip counter is correct."
        } else {
            Note "PREDICTION: same schedule at SERIALIZABLE. A reads the bookings of passenger-W and B inserts into them (and vice versa): a read/write`ncycle that SSI detects. One of the two transactions is aborted with 40001 'could not serialize access due to read/write dependencies`namong transactions'; passenger-W ends with ONE booking."
        }
        Go A "BEGIN ISOLATION LEVEL $level;"
        Go A "SELECT count(*) AS existing_bookings FROM lab09.bookings WHERE passenger_id = 'passenger-W';"
        Go B "BEGIN ISOLATION LEVEL $level;"
        Go B "SELECT count(*) AS existing_bookings FROM lab09.bookings WHERE passenger_id = 'passenger-W';"
        Go A "SELECT lab09.book('skew-A', 'passenger-W', 'T-TWO');"
        Go B "SELECT lab09.book('skew-B', 'passenger-W', 'T-OTHER');"
        Go A 'COMMIT;'
        Go B 'COMMIT;'
        Inspect 'after the write-skew race'
    } finally { Stop-Lab }
}

# --- 5.2/5.3 with the real function: client-side retry loop (max 3 attempts) ------------------
foreach ($level in @('REPEATABLE READ', 'SERIALIZABLE')) {
    $tag = $level.Replace(' ', '-').ToLower()
    $n = if ($level -eq 'REPEATABLE READ') { '05e' } else { '05f' }
    Start-Lab "$n-retry-loop-$tag" -Variant $final -Title "task 5: lab09.book with a client retry loop at $level"
    try {
        Note "PREDICTION: A books T-LAST and holds its transaction open; B's call waits on the row lock. A commits. B's conditional UPDATE meets a row`nchanged after its snapshot -> 40001. The application rolls back and repeats the WHOLE transaction (new snapshot, same request ID):`nattempt 2 finds the trip full -> ZB003, which is a business answer, not a retryable error. The passenger sees 'sold out' after 2 attempts.`nFinal: 1 booking (A), counter 1."
        Go A "BEGIN ISOLATION LEVEL $level;"
        Go A "SELECT lab09.book('request-A', 'passenger-A', 'T-LAST');"
        $attempt = 0
        $max = 3
        $outcome = 'gave up'
        while ($attempt -lt $max) {
            $attempt++
            Note "B attempt $attempt of $max"
            Go B "BEGIN ISOLATION LEVEL $level;"
            $r = Step B "SELECT lab09.book('request-B', 'passenger-B', 'T-LAST');"
            if ($attempt -eq 1) { Go A 'COMMIT;' }
            if ($r -eq 'waiting') { Done B }
            if (Test-LastOutput B '40001') { Go B 'ROLLBACK;'; Note "attempt $attempt failed with 40001: roll back, repeat the whole transaction"; continue }
            if (Test-LastOutput B 'ERROR') { Go B 'ROLLBACK;'; $outcome = "rejected for a business reason after $attempt attempt(s): the passenger sees 'sold out'"; break }
            Go B 'COMMIT;'; $outcome = "booked after $attempt attempt(s)"; break
        }
        Note "Outcome for the passenger: $outcome"
        Inspect 'after the retry loop'
    } finally { Stop-Lab }
}
