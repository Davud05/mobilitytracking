# Task 1: reproduce the double booking with the supplied unsafe scripts (READ COMMITTED),
# then the constraint experiment (reserved_seats + 1, no capacity condition).
. "$PSScriptRoot\..\tools\Lab.ps1"

function Set-Vars([string]$who, [string]$request, [string]$passenger) {
    Go $who '\set trip_id T-LAST'
    Go $who "\set request_id $request"
    Go $who "\set passenger_id $passenger"
}

# --- 1a: the supplied unsafe sequence ------------------------------------------------------
Start-Lab '01a-unsafe-read-committed' -Title 'task 1: supplied unsafe sequence, READ COMMITTED'
try {
    Note "PREDICTION (written before running): both sessions read reserved_seats=0 / can_book=t. A writes and commits (counter 1,`nbooking unsafe-A). B's UPDATE sets reserved_seats = 0 + 1 = 1 from its stale variable, which is a legal value`n(1 <= capacity 1), so the CHECK passes and B's INSERT adds a second booking: 2 bookings, counter 1."
    Set-Vars A 'unsafe-A' 'passenger-A'
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A '\i /lab/sql/unsafe-read.sql'
    Set-Vars B 'unsafe-B' 'passenger-B'
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B '\i /lab/sql/unsafe-read.sql'
    Note 'Both sessions have read before either writes. Now A writes and commits, then B.'
    Go A '\i /lab/sql/unsafe-write.sql'
    Go A 'COMMIT;'
    Go B '\i /lab/sql/unsafe-write.sql'
    Go B 'COMMIT;'
    Inspect 'after the race'
} finally { Stop-Lab }

# --- 1b: constraint experiment, both transactions ------------------------------------------
Start-Lab '01b-unsafe-increment-constraint' -Title 'task 1: SET reserved_seats = reserved_seats + 1, one transaction per session'
try {
    Note "PREDICTION: A commits counter 1 + booking. B's UPDATE now computes 1 + 1 = 2 > capacity 1 and the table CHECK fails`n(23514) before B's INSERT is reached. B's transaction is aborted; after ROLLBACK there is 1 booking and counter 1."
    Set-Vars A 'unsafe-A' 'passenger-A'
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A '\i /lab/sql/unsafe-read.sql'
    Set-Vars B 'unsafe-B' 'passenger-B'
    Go B 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go B '\i /lab/sql/unsafe-read.sql'
    Go A '\i /lab/sql/variants/01-unsafe-increment-write.sql'
    Go A 'COMMIT;'
    Go B '\i /lab/sql/variants/01-unsafe-increment-write.sql'
    Note 'B is in an aborted transaction: the INSERT above was refused (25P02). Roll back, then inspect.'
    Go B 'ROLLBACK;'
    Inspect 'after rollback of B'
} finally { Stop-Lab }

# --- 1c: the same race, but B does not use a transaction (each statement commits alone) ----
Start-Lab '01c-unsafe-increment-separate-commit' -Title 'task 1: same race, B runs without BEGIN (the INSERT commits separately)'
try {
    Note "PREDICTION: B's UPDATE fails exactly as before (23514), but because B has no transaction around the two statements,`nits INSERT is a statement of its own and commits. Result: 2 bookings, counter 1. The CHECK protected the counter's`nrange, not the agreement between counter and booking rows."
    Set-Vars A 'unsafe-A' 'passenger-A'
    Go A 'BEGIN ISOLATION LEVEL READ COMMITTED;'
    Go A '\i /lab/sql/unsafe-read.sql'
    Set-Vars B 'unsafe-B' 'passenger-B'
    Go B '\i /lab/sql/unsafe-read.sql'
    Go A '\i /lab/sql/variants/01-unsafe-increment-write.sql'
    Go A 'COMMIT;'
    Go B '\i /lab/sql/variants/01-unsafe-increment-write.sql'
    Inspect 'B had no transaction'
} finally { Stop-Lab }
