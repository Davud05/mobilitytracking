# Records the lecture 7 evidence in docs/evidence/lecture07/:
#   sequence.txt  the lab's acceptance sequence on the 4 routes / 9 trips fixture
#   scale.txt     baseline, live board and published plan on 200 routes / 100,000 trips
#   tests.txt     every test with its outcome, read from the test results
#   logs/         SQL and JSON of each measured read
#
#   .\lecture07\run_evidence.ps1
#
# Needs Docker Desktop. Resets lab07 and mobility_l07_test.
Set-Location (Resolve-Path (Join-Path $PSScriptRoot '..'))
$evidence = 'docs\evidence\lecture07'
$buffer = New-Object System.Collections.Generic.List[string]

function Say([string]$text = '') { $buffer.Add($text); Write-Host $text }
function Save([string]$name) { [IO.File]::WriteAllLines((Join-Path (Get-Location) "$evidence\$name"), $buffer); $buffer.Clear() }

# Runs one app command. Measured reads print as a table plus the three counters.
function App {
    $shown = ($args | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
    Say "> docker compose run --rm app $shown"
    $lines = @(docker compose run --rm app @args 2>&1 | ForEach-Object { "$_" } |
        Where-Object { $_ -notmatch '^\s*Container ' -and $_ -notmatch 'RemoteException' })
    $code = $LASTEXITCODE
    $sqlLine = $lines | Where-Object { $_ -like 'SQL:*' } | Select-Object -First 1
    if ($sqlLine) {
        # A measured read: the JSON run is summarised, the full JSON and SQL are in logs/.
        $start = [array]::IndexOf($lines, '{')
        $end = [array]::IndexOf($lines, $sqlLine)
        if ($start -gt 0) { foreach ($l in $lines[0..($start - 1)]) { if ($l) { Say "  $l" } } }
        $run = ($lines[$start..($end - 1)] -join "`n") | ConvertFrom-Json
        Say "  strategy: $($run.Strategy), window $($run.FromUtc) to $($run.ToUtc)"
        $rows = @($run.Rows)
        foreach ($r in $rows | Select-Object -First 5) {
            Say ("  {0} | {1} | {2} | {3}" -f $r.RouteId, $r.RouteName, $r.ScheduledTripCount, $(if ($null -eq $r.NextDepartureUtc) { 'null' } else { $r.NextDepartureUtc }))
        }
        if ($rows.Count -gt 5) { Say "  ... $($rows.Count) rows in total" }
        Say "  executed reads: $($run.ExecutedReadCommands), Route entities: $($run.MaterializedRoutes), Trip entities: $($run.MaterializedTrips)"
        Say "  $sqlLine"
    }
    else {
        foreach ($l in $lines) { if ($l) { Say "  $l" } }
    }
    Say "  (exit code $code)"
}

Remove-Item "$evidence\logs\*" -Exclude '.gitkeep' -Force -ErrorAction SilentlyContinue
Remove-Item "$evidence\tests" -Recurse -Force -ErrorAction SilentlyContinue

# 1. The lab's sequence on the small fixture.
Say '# Lecture 7: acceptance sequence on 4 routes / 9 trips'; Say ''
App reset
Say ''; Say '## Baseline: lazy loading'
App baseline
Say ''; Say '## Live board after reset'
App overview
Say ''; Say '## Publish the plan "morning"'
App publish morning
Say ''; Say '## Book T201 twice with the same request ID: same receipt, one booking'
App book T201 campus-1
App book T201 campus-1
Say ''; Say '## Cancel T102 and rename R1'
App cancel T102
App rename R1 'City Ring'
Say ''; Say '## Booking the cancelled trip with a fresh request ID is rejected (exit code 2)'
App book T102 cancelled-1
Say ''; Say '## Live board now shows the cancellation and the new name'
App overview
Say ''; Say '## The saved plan "morning" still shows the original values'
App snapshot morning
Say ''; Say '## A new plan "revised" records the changed values'
App publish revised
App snapshot revised
Say ''; Say '## Reusing a plan ID for another window is a conflict, repeating it is not'
App publish revised 2026-10-23T07:00:00Z 2026-10-23T08:00:00Z
App publish revised
Save 'sequence.txt'

# 2. The same reads on the large fixture.
Say '# Lecture 7: reads on 200 routes / 100,000 trips'; Say ''
App reset
App scale
Say ''; Say '## Baseline: lazy loading'
App baseline
Say ''; Say '## Live board'
App overview
Say ''; Say '## Publish a plan, then read it'
App publish scale-plan
App snapshot scale-plan
Save 'scale.txt'

# 2b. How PostgreSQL runs the live board at this size (lab07 still holds the large fixture).
Say '# EXPLAIN ANALYZE of the live board SQL on 200 routes / 100,000 trips'
Say '# One local run. The data was just loaded, so PostgreSQL has not yet marked all rows visible.'; Say ''
$explain = @"
analyze lab07.trips; analyze lab07.routes;
explain (analyze, buffers, costs off, timing off)
SELECT r.id, r.short_name, (
    SELECT count(*)::int FROM lab07.trips AS t
    WHERE r.id = t.route_id AND t.status = 'Scheduled' AND t.scheduled_departure_utc >= '2026-10-23T06:00:00Z' AND t.scheduled_departure_utc < '2026-10-23T07:00:00Z'), (
    SELECT min(t0.scheduled_departure_utc) FROM lab07.trips AS t0
    WHERE r.id = t0.route_id AND t0.status = 'Scheduled' AND t0.scheduled_departure_utc >= '2026-10-23T06:00:00Z' AND t0.scheduled_departure_utc < '2026-10-23T07:00:00Z')
FROM lab07.routes AS r ORDER BY r.id;
"@
$explain | docker compose exec -T postgres-l07 psql -U mobility -d mobility_l07 2>&1 | ForEach-Object { Say ("$_").TrimEnd() }
Save 'live-board-explain.txt'

# 3. All tests, listed from the results file.
docker compose run --rm tests 2>&1 | Where-Object { $_ -match 'Passed!|Failed!' } | ForEach-Object { Say "$_" }
$trx = Get-ChildItem "$evidence\tests" -Filter *.trx | Sort-Object LastWriteTime | Select-Object -Last 1
[xml]$results = Get-Content $trx.FullName
$defs = @{}
foreach ($d in $results.TestRun.TestDefinitions.UnitTest) { $defs[$d.id] = $d.TestMethod.className.Split('.')[-1] }
Say ''
foreach ($r in $results.TestRun.Results.UnitTestResult | Sort-Object { $defs[$_.testId] }, testName) {
    Say ("{0,-7} {1}.{2}" -f $r.outcome, $defs[$r.testId], ($r.testName -replace '^.*\.', ''))
}
Save 'tests.txt'
