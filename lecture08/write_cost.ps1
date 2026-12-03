<#
  Measures the write cost of every index candidate (insert / reschedule / cancel of ~20,000 trips,
  rolled back) and writes docs\write-cost.txt. Three repetitions per cell; the median is reported.
  Leaves the "none" (primary key only) state installed.
#>
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$culture = [Globalization.CultureInfo]::InvariantCulture

function Invoke-Lab([string[]]$extra, [string[]]$cmd) {
    $ErrorActionPreference = 'Continue'   # psql NOTICEs go to stderr; the exit code decides
    $out = & docker compose exec -T @extra postgres-l08 @cmd 2>&1 | ForEach-Object { "$_" }
    if ($LASTEXITCODE -ne 0) { throw ($out -join "`n") }
    $out
}
function Median($values) { $s = @($values | Sort-Object); $s[[int][math]::Floor(($s.Count - 1) / 2)] }

$result = New-Object Collections.Generic.List[string]
$result.Add('Write cost of each index candidate: ~20,000 trips per operation, rolled back, median of 3.')
$result.Add(('{0,-8} {1,-11} {2,10} {3,14} {4,12}' -f 'index', 'operation', 'time ms', 'WAL bytes', 'WAL records'))

foreach ($candidate in 'none', 'route', 'chosen', 'full', 'ai') {
    $null = Invoke-Lab @('-e', "L8_INDEX=$candidate") @('bash', '/lab/run.sh', 'indexes')
    $samples = @{}
    foreach ($rep in 1..3) {
        $out = Invoke-Lab @('-e', 'PGUSER=mobility', '-e', 'PGDATABASE=mobility_l08') `
            @('psql', '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/lab/queries/write_cost.sql')
        $op = $null
        foreach ($l in $out) {
            if ($l -match '^OP (\w+)') { $op = $Matches[1]; continue }
            if ($op -and $l -match 'WAL: records=(\d+)(?: fpi=\d+)? bytes=(\d+)') {
                $samples["$op.records"] += , [double]$Matches[1]; $samples["$op.bytes"] += , [double]$Matches[2]
            }
            if ($op -and $l -match 'Execution Time: ([\d.]+) ms') { $samples["$op.ms"] += , [double]$Matches[1] }
        }
    }
    foreach ($op in 'insert', 'reschedule', 'cancel') {
        $result.Add(('{0,-8} {1,-11} {2,10} {3,14} {4,12}' -f $candidate, $op,
                (Median $samples["$op.ms"]).ToString('0.0', $culture),
                (Median $samples["$op.bytes"]).ToString('0', $culture),
                (Median $samples["$op.records"]).ToString('0', $culture)))
    }
}
$null = Invoke-Lab @('-e', 'L8_INDEX=none') @('bash', '/lab/run.sh', 'indexes')
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'docs\write-cost.txt'), (($result -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
$result
