# Runs the lecture 6 experiments and saves what they print in docs/evidence/lecture06/.
#
#   .\database\redis\lecture06\run_lab.ps1                 # every section
#   .\database\redis\lecture06\run_lab.ps1 -Section 4,5    # chosen sections
#
# Needs Docker Desktop and a .NET SDK. Sections 6 and 9 stop and start containers.
# Only LAB06 keys are touched. FLUSHALL / FLUSHDB are never used.
param([string[]]$Section = @('all'))

Set-Location (Resolve-Path (Join-Path $PSScriptRoot '..\..\..'))
$evidence = 'docs\evidence\lecture06'
$dll = 'database\redis\lecture06\CacheLab\bin\Release\net8.0\CacheLab.dll'
$morningKey = 'search:LAB06:v2:CPH:STOP-NORREPORT:STOP-AIRPORT:2026-10-02T06:00:00.0000000Z:2026-10-02T07:00:00.0000000Z'
$eveningKey = 'search:LAB06:v2:CPH:STOP-NORREPORT:STOP-AIRPORT:2026-10-02T18:00:00.0000000Z:2026-10-02T19:00:00.0000000Z'
$buffer = New-Object System.Collections.Generic.List[string]

function Say([string]$text = '') { $buffer.Add($text); Write-Host $text }
function Start-Evidence([string]$title) { $buffer.Clear(); Say "# $title"; Say '' }
function Save-Evidence([string]$name) {
    [IO.File]::WriteAllLines((Join-Path (Get-Location) "$evidence\$name"), $buffer)
}

# One redis-cli command, printed like an interactive session.
function Redis([string]$line) {
    Say "127.0.0.1:6379> $line"
    $reply = $line | docker compose exec -T redis redis-cli --no-raw 2>&1 | ForEach-Object { "$_" }
    foreach ($r in $reply) { Say $r }
}

# SET with a quoted value and an expiry in seconds.
function RedisSet([string]$key, [string]$value, [int]$seconds = 20) {
    Redis ('SET {0} "{1}" EX {2}' -f $key, ($value -replace '"', '\"'), $seconds)
}

function RedisEval([string]$key) {
    Say "> redis-cli --eval decrement_if_positive.lua $key"
    $reply = docker compose exec -T redis redis-cli --no-raw --eval /scripts/lecture06/decrement_if_positive.lua $key 2>&1 | ForEach-Object { "$_" }
    foreach ($r in $reply) { Say "  $r" }
}

# One run of the C# helper. Prints its output and exit code.
function Lab {
    Say "> CacheLab $($args -join ' ')"
    $output = dotnet $dll @args 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
    foreach ($l in $output) { Say "  $l" }
    Say "  (exit code $code)"
}

function Mongo([string]$script) {
    docker compose exec -T mongo mongosh --quiet --file $script 2>&1 | ForEach-Object { "$_" }
}

function ResetMongo {
    Say '> reset.js: MongoDB test data back to the fixture'
    Mongo '/scripts/lecture05/reset.js' | Out-Null
}

function CancelTrip {
    Say '> cancel_trip.js: cancel every copy of LAB05-T-OK in MongoDB'
    $lines = Mongo '/scripts/lecture06/cancel_trip.js'
    foreach ($l in $lines) { Say "  $l" }
    # Never record evidence from a cancellation that did not happen.
    if (-not ($lines -match 'modifiedCount')) { throw 'cancel_trip.js did not run' }
}

function Postgres([string]$sql) {
    $sql | docker compose exec -T postgres psql -U mobility -d mobility -At 2>&1 | ForEach-Object { "$_" }
}

function WaitForServices {
    for ($i = 0; $i -lt 30; $i++) {
        $pong = docker compose exec -T redis redis-cli PING 2>$null
        if ($pong -eq 'PONG') { return }
        Start-Sleep -Seconds 1
    }
}

function Wants([string]$n) { ($Section -contains 'all') -or ($Section -contains $n) }

# 1. A value with an expiry.
if (Wants '1') {
    Start-Evidence 'Section 1: a Redis value with an expiry'
    $k = 'stop:LAB06:STOP-NORREPORT'
    Redis "DEL $k"
    Redis "SET $k ""Norreport"" EX 20"
    Redis "GET $k"
    Redis "TTL $k"
    Say '... waiting 6 seconds'; Start-Sleep -Seconds 6
    Redis "TTL $k"
    Say '... waiting 15 more seconds (more than 20 seconds after SET)'; Start-Sleep -Seconds 15
    Redis "GET $k"
    Redis "TTL $k"
    Save-Evidence '01-expiry-basics.txt'
}

# 2. Last week's uncached search.
if (Wants '2') {
    Start-Evidence 'Section 2: last weeks search without a cache'
    ResetMongo
    Lab search morning --uncached
    Lab search evening --uncached
    Save-Evidence '02-uncached-search.txt'
}

# 3. Cache keys.
if (Wants '3') {
    Start-Evidence 'Section 3: cache keys'
    Say '## The key function and its checks'
    Lab key-tests
    Say ''
    Say '## An incomplete key: no start, no end, no version'
    $incomplete = 'search:LAB06:CPH:STOP-NORREPORT:STOP-AIRPORT'
    Redis "DEL $incomplete"
    ResetMongo
    Lab incomplete-key
    Redis "GET $incomplete"
    Redis "TTL $incomplete"
    Redis "DEL $incomplete"
    Redis "GET $incomplete"
    Save-Evidence '03-cache-keys.txt'
}

# 4. Cache-aside tests.
if (Wants '4') {
    Start-Evidence 'Section 4: cache-aside tests (20 second expiry)'
    ResetMongo
    Redis "DEL $morningKey"
    Redis "DEL $eveningKey"

    Say ''; Say '## Test A: first search, empty cache'
    Lab search morning
    Redis "TTL $morningKey"
    Redis "GET $morningKey"

    Say ''; Say '## Test B: same search again, inside the 20 seconds'
    Lab search morning
    Redis "TTL $morningKey"

    Say ''; Say '## Test C: same search after the entry has expired'
    Say '... waiting 20 seconds'; Start-Sleep -Seconds 20
    Redis "TTL $morningKey"
    Lab search morning

    Say ''; Say '## An empty result is cached too (evening search, twice)'
    Lab search evening
    Lab search evening
    Redis "GET $eveningKey"

    Say ''; Say '## Test D: bad values under the key'
    $stamp = '2026-10-02T06:00:00Z'
    $cases = @(
        @('not JSON at all', 'this is not json'),
        @('old schema version', ('{{"schemaVersion":1,"cachedAtUtc":"{0}","items":[]}}' -f $stamp)),
        @('no items field', ('{{"schemaVersion":2,"cachedAtUtc":"{0}"}}' -f $stamp)),
        @('no timestamp', '{"schemaVersion":2,"items":[]}'),
        @('item with missing fields', ('{{"schemaVersion":2,"cachedAtUtc":"{0}","items":[{{"tripId":"LAB05-T-OK"}}]}}' -f $stamp))
    )
    foreach ($case in $cases) {
        Say ''; Say "### $($case[0])"
        RedisSet $morningKey $case[1]
        Lab search morning
    }
    Say ''; Say '### after the last repair the entry is valid again'
    Redis "GET $morningKey"
    Lab search morning

    Say ''; Say '### what validation cannot catch: a well-formed entry with wrong content'
    RedisSet $morningKey ('{{"schemaVersion":2,"cachedAtUtc":"{0}","items":[]}}' -f $stamp)
    Lab search morning

    Redis "DEL $morningKey"
    Redis "DEL $eveningKey"
    Save-Evidence '04-cache-aside-tests.txt'
}

# 5. Invalidation after a cancellation, and the race that survives it.
if (Wants '5') {
    Start-Evidence 'Section 5: cancelling a cached departure'
    ResetMongo
    Redis "DEL $morningKey"

    Say ''; Say '## Cache the morning search for 5 minutes'
    Lab search morning --ttl 300
    Redis "TTL $morningKey"

    Say ''; Say '## Cancel the trip in MongoDB. The cache entry is untouched.'
    CancelTrip
    Lab search morning --uncached
    Say ''; Say '## What the passenger sees now: the cache still holds the old answer'
    Lab search morning --ttl 300

    Say ''; Say '## Delete the key, then search again'
    Redis "DEL $morningKey"
    Lab search morning --ttl 300

    Say ''; Say '## A search that is already running when the cancellation happens'
    Say 'The search reads MongoDB, then waits 8 seconds before writing to Redis.'
    ResetMongo
    Redis "DEL $morningKey"
    $out = [IO.Path]::GetTempFileName(); $err = [IO.Path]::GetTempFileName()
    $p = Start-Process dotnet -ArgumentList @($dll, 'search', 'morning', '--ttl', '300', '--write-delay', '8000') `
        -RedirectStandardOutput $out -RedirectStandardError $err -PassThru -NoNewWindow
    Start-Sleep -Seconds 3
    Say '... meanwhile: the cancellation and the invalidation both happen'
    CancelTrip
    Redis "DEL $morningKey"
    $p.WaitForExit()
    Say '> the slow search finished:'
    foreach ($l in (Get-Content $out)) { Say "  $l" }
    foreach ($l in (Get-Content $err)) { Say "  $l" }
    Remove-Item $out, $err
    Say ''; Say '## The old answer is back in Redis after the DEL'
    Redis "TTL $morningKey"
    Lab search morning --uncached
    Lab search morning --ttl 300

    Say ''; Say '## Clean up'
    Redis "DEL $morningKey"
    ResetMongo
    Save-Evidence '05-invalidation.txt'
}

# 6. Outages.
if (Wants '6') {
    Start-Evidence 'Section 6: Redis and MongoDB outages'
    ResetMongo
    Redis "DEL $morningKey"

    Say ''; Say '## Redis stopped, MongoDB running'
    Say '> docker compose stop redis'; docker compose stop redis 2>&1 | Out-Null
    Lab search morning
    Lab search morning

    Say ''; Say '## Redis and MongoDB both stopped'
    Say '> docker compose stop mongo'; docker compose stop mongo 2>&1 | Out-Null
    Lab search morning
    Say ''; Say '### input checks need neither service'
    Lab search end-equals-start
    Lab search empty-origin

    Say ''; Say '## Both started again. Redis starts empty because persistence is off.'
    Say '> docker compose up -d --wait mongo redis'; docker compose up -d --wait mongo redis 2>&1 | Out-Null
    WaitForServices
    ResetMongo
    Lab search morning
    Lab search morning

    Say ''; Say '## MongoDB stopped, Redis running with a cached result'
    Say '> docker compose stop mongo'; docker compose stop mongo 2>&1 | Out-Null
    Lab search morning
    Lab search evening

    Say ''; Say '## Restore'
    Say '> docker compose up -d --wait mongo redis'; docker compose up -d --wait mongo redis 2>&1 | Out-Null
    WaitForServices
    ResetMongo
    Redis "DEL $morningKey"
    Save-Evidence '06-outages.txt'
}

# 7. Concurrent searches.
if (Wants '7') {
    Start-Evidence 'Section 7: ten searches at the same time'
    ResetMongo
    Redis "DEL $morningKey"

    Say ''; Say '## No protection: 10 requests, 200 ms delay before each MongoDB query'
    Lab concurrent --requests 10 --delay 200
    Redis "DEL $morningKey"

    Say ''; Say '## Concurrent misses share one MongoDB query (inside this process)'
    Lab concurrent --requests 10 --delay 200 --coalesce
    Redis "DEL $morningKey"
    Save-Evidence '07-concurrent-searches.txt'
}

# 8. Seat counter.
if (Wants '8') {
    Start-Evidence 'Section 8: a seat counter in Redis'
    $ids = 'TRIP-M2-20260429-0800', 'TRIP-M2-20260429-1200'
    $inList = "'$($ids -join "','")'"
    $stateBefore = @(Postgres "select id, capacity, reserved_seats from trips where id in ($inList) order by id;") + @("tickets rows: $(Postgres 'select count(*) from tickets;')")
    Say '## Seats left according to PostgreSQL: capacity - reserved_seats'
    $rows = Postgres "select id, capacity - reserved_seats from trips where id in ($inList) order by id;"
    foreach ($r in $rows) { Say "  $r" }
    Say ''; Say '## Load the counters into Redis'
    foreach ($r in $rows) {
        $id, $left = $r -split '\|'
        Redis "SET availability:LAB06:$id $left EX 300"
    }

    Say ''; Say '## A stored zero is not a missing key'
    Redis 'SET availability:LAB06:SOLD-OUT 0 EX 300'
    Redis 'GET availability:LAB06:SOLD-OUT'
    Redis 'GET availability:LAB06:NEVER-LOADED'
    Redis 'EXISTS availability:LAB06:SOLD-OUT'
    Redis 'EXISTS availability:LAB06:NEVER-LOADED'

    Say ''; Say '## The Lua script on a counter with one seat left'
    Redis 'SET availability:LAB06:LAST-SEAT 1 EX 300'
    RedisEval 'availability:LAB06:LAST-SEAT'
    RedisEval 'availability:LAB06:LAST-SEAT'
    Redis 'GET availability:LAB06:LAST-SEAT'

    Say ''; Say '## The script on a stored zero and on a missing key'
    RedisEval 'availability:LAB06:SOLD-OUT'
    RedisEval 'availability:LAB06:NEVER-LOADED'
    Redis 'EXISTS availability:LAB06:NEVER-LOADED'

    Say ''; Say '## PostgreSQL before and after: the Redis counters changed nothing there'
    $stateAfter = @(Postgres "select id, capacity, reserved_seats from trips where id in ($inList) order by id;") + @("tickets rows: $(Postgres 'select count(*) from tickets;')")
    Say '  before:'; foreach ($r in $stateBefore) { Say "    $r" }
    Say '  after:';  foreach ($r in $stateAfter)  { Say "    $r" }
    Say "  identical: $((($stateBefore -join ';') -eq ($stateAfter -join ';')))"

    Say ''; Say '## Clean up'
    foreach ($id in $ids) { Redis "DEL availability:LAB06:$id" }
    Redis 'DEL availability:LAB06:SOLD-OUT'
    Redis 'DEL availability:LAB06:LAST-SEAT'
    Save-Evidence '08-seat-counter.txt'
}

# 9. What lives in Redis.
if (Wants '9') {
    Start-Evidence 'Section 9: one value of each kind, copied from the real source'

    Say '## Route information, from PostgreSQL routes (kept 24 hours)'
    $route = (Postgres "select json_build_object('routeId', id, 'operatorId', operator_id, 'cityId', city_id, 'mode', mode, 'shortName', short_name) from routes where id = 'LINE-M2';") | Select-Object -First 1
    Say "  source row as JSON: $route"
    RedisSet 'route:LAB06:CPH:LINE-M2' $route 86400
    Redis 'GET route:LAB06:CPH:LINE-M2'
    Redis 'TTL route:LAB06:CPH:LINE-M2'
    Redis 'DEL route:LAB06:CPH:LINE-M2'
    Redis 'GET route:LAB06:CPH:LINE-M2'

    Say ''; Say '## Stop name, from PostgreSQL stops (kept 24 hours)'
    $name = (Postgres "select name from stops where id = 'STOP-AIRPORT';") | Select-Object -First 1
    Say "  source value: $name"
    RedisSet 'stop:LAB06:STOP-AIRPORT' $name 86400
    Redis 'GET stop:LAB06:STOP-AIRPORT'
    Redis 'TTL stop:LAB06:STOP-AIRPORT'
    Redis 'DEL stop:LAB06:STOP-AIRPORT'
    Redis 'GET stop:LAB06:STOP-AIRPORT'

    Say ''; Say '## Trip availability, from PostgreSQL trips (kept 60 seconds)'
    $left = (Postgres "select capacity - reserved_seats from trips where id = 'TRIP-M2-20260429-0800';") | Select-Object -First 1
    Say "  source value (capacity - reserved_seats): $left"
    Redis "SET availability:LAB06:TRIP-M2-20260429-0800 $left EX 60"
    Redis 'GET availability:LAB06:TRIP-M2-20260429-0800'
    Redis 'TTL availability:LAB06:TRIP-M2-20260429-0800'
    Redis 'DEL availability:LAB06:TRIP-M2-20260429-0800'

    Say ''; Say '## Journey search result, from MongoDB journey_search (kept 60 seconds)'
    ResetMongo
    Redis "DEL $morningKey"
    Lab search morning --ttl 60
    Redis "GET $morningKey"
    Redis "TTL $morningKey"
    Redis "DEL $morningKey"
    Save-Evidence '09-redis-contents.txt'
}
