# Proves the harness works before it is used for evidence: two real sessions, one blocks the other.
. "$PSScriptRoot\..\tools\Lab.ps1"
Start-Lab 'harness-smoke-test' -Title '(row lock wait on plain SQL, no booking function needed)'
try {
    Step A 'BEGIN;'
    Step A "SELECT id FROM lab09.trips WHERE id = 'T-LAST' FOR UPDATE;"
    Step B 'BEGIN;'
    $r = Step B "SELECT id FROM lab09.trips WHERE id = 'T-LAST' FOR UPDATE;"
    if ($r -ne 'waiting') { throw 'B should have waited' }
    Step A 'ROLLBACK;'
    Await B
    Step B 'ROLLBACK;'
} finally { Stop-Lab }
