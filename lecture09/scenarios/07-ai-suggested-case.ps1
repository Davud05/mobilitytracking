# Task 7: the case proposed by the AI review (prompt: docs/ai-prompt.txt, answer: docs/evidence.md).
# Proposed schedule: same request ID from A and B at REPEATABLE READ, A takes the last seat and commits.
. "$PSScriptRoot\..\tools\Lab.ps1"

foreach ($level in @('REPEATABLE READ', 'SERIALIZABLE')) {
    $tag = $level.Replace(' ', '-').ToLower()
    $n = if ($level -eq 'REPEATABLE READ') { '07a' } else { '07b' }
    Start-Lab "$n-ai-same-request-$tag" -Title "task 7: AI case, same request 'repeat-last' from A and B at $level"
    try {
        Note "MY PREDICTION (written before running, independent of the AI's): the sequence is runnable as proposed. B's first statement is the`nfunction call, so its snapshot is taken before A commits and cannot see A's booking row. B's INSERT ... ON CONFLICT waits for A.`nAfter A's COMMIT the conflicting row exists but is invisible to B's snapshot, so PostgreSQL does not run DO NOTHING; it raises 40001`n'could not serialize access due to concurrent update'. Roll back, retry in a new transaction: the INSERT conflicts with a now-visible row,`nDO NOTHING, same passenger and trip -> returns ID 1 although T-LAST is full. Final: 1 booking (ID 1), T-LAST counter 1, others 0.`nAt SERIALIZABLE I expect the same 40001 at the same place."
        Go A "BEGIN ISOLATION LEVEL $level;"
        Go A "SELECT lab09.book('repeat-last', 'passenger-A', 'T-LAST');"
        Go B "BEGIN ISOLATION LEVEL $level;"
        $r = Step B "SELECT lab09.book('repeat-last', 'passenger-A', 'T-LAST');"
        Note "B after step 4: $r"
        Go A 'COMMIT;'
        if ($r -eq 'waiting') { Done B }
        Go B 'ROLLBACK;'
        Go B "BEGIN ISOLATION LEVEL $level;"
        Go B "SELECT lab09.book('repeat-last', 'passenger-A', 'T-LAST');"
        Go B 'COMMIT;'
        Inspect 'after the retry'
    } finally { Stop-Lab }
}
