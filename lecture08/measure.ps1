<#
  Runs the supplied `measure` command (1 warm-up + 5 EXPLAIN (ANALYZE, BUFFERS) runs),
  saves the raw plans as UTF-8 and prints median/range of "Execution Time" plus the
  top-node buffer counts of every run.

  Why a wrapper: PowerShell 5 `>` writes UTF-16, which makes plan files unreadable in git diffs.
  Usage (from anywhere):  .\lecture08\measure.ps1 -Query candidate -Route R-7 -Out docs\rewrite-r7.txt
#>
param(
    [Parameter(Mandatory)][ValidateSet('baseline', 'candidate')][string]$Query,
    [Parameter(Mandatory)][ValidateSet('R-7', 'R-0')][string]$Route,
    [Parameter(Mandatory)][string]$Out
)

$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

$lines = & docker compose exec -T postgres-l08 bash /lab/run.sh measure $Query $Route 2>&1 | ForEach-Object { "$_" }
if ($LASTEXITCODE -ne 0) { throw "measure failed:`n$($lines -join "`n")" }

$target = Join-Path $PSScriptRoot $Out
[IO.File]::WriteAllText($target, (($lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))

$times = @($lines | Where-Object { $_ -match '^\s*Execution Time: ([\d.]+) ms' } |
    ForEach-Object { [double]([regex]::Match($_, '([\d.]+) ms').Groups[1].Value) })
if ($times.Count -ne 5) { throw "Expected 5 Execution Time lines, found $($times.Count)." }
$sorted = $times | Sort-Object

# The first "Buffers:" line after a "Measured run" header belongs to the top plan node.
$top = @(); $waiting = $false
foreach ($l in $lines) {
    if ($l -match '^Measured run') { $waiting = $true; continue }
    if ($waiting -and $l -match '^\s*Buffers: (.*)$') { $top += $Matches[1]; $waiting = $false }
}

$inv = [Globalization.CultureInfo]::InvariantCulture
"{0} | {1} | {2}" -f $Query, $Route, $Out
"  times ms : {0}" -f (($times | ForEach-Object { $_.ToString('0.000', $inv) }) -join ', ')
"  median   : {0} ms   range: {1} - {2} ms" -f $sorted[2].ToString('0.000', $inv), $sorted[0].ToString('0.000', $inv), $sorted[4].ToString('0.000', $inv)
$top | Select-Object -Unique | ForEach-Object { "  top node buffers: $_" }
