<#
  Reproduces every file in lecture08\docs from a freshly reset fixture:
  baseline, rewrite, the four index candidates, partition plans, retention test,
  write cost and the index-only-scan test. Takes about a minute.
  Requires: docker compose up -d --wait postgres-l08   (profile lecture08 is implied by the service name)
  The AI second opinion itself is manual: see docs\ai-prompt.txt and docs\evidence.md.
#>
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$docs = Join-Path $PSScriptRoot 'docs'
$utf8 = New-Object Text.UTF8Encoding($false)

function Lab([string[]]$extra, [string[]]$cmd) {
    $ErrorActionPreference = 'Continue'
    $out = & docker compose exec -T @extra postgres-l08 @cmd 2>&1 | ForEach-Object { "$_" }
    if ($LASTEXITCODE -ne 0) { throw ($out -join "`n") }
    $out
}
function RunSh([string[]]$a, [string[]]$extra = @()) { Lab $extra (@('bash', '/lab/run.sh') + $a) }
function Save([string]$name, $lines) { [IO.File]::WriteAllText((Join-Path $docs $name), (($lines -join "`n") + "`n"), $utf8) }
$psql = @('-e', 'PGUSER=mobility', '-e', 'PGDATABASE=mobility_l08', '-e', 'PGOPTIONS=-c timezone=UTC')

$timings = New-Object Collections.Generic.List[string]
$checks = New-Object Collections.Generic.List[string]
$sizes = New-Object Collections.Generic.List[string]

$null = RunSh @('reset')
function Step([string]$label, [string]$index, [string]$query, [string]$file) {
    $ix = RunSh @('indexes') @('-e', "L8_INDEX=$index")
    $sizes.Add("== $label"); $sizes.AddRange([string[]]($ix | Where-Object { $_ -match '\|' -or $_ -match '^-+\+' }))
    $checks.Add("== $label"); $checks.AddRange([string[]](RunSh @('check')))
    foreach ($route in 'R-7', 'R-0') {
        $r = $route.ToLower().Replace('-', '')
        $timings.Add("== $label")
        $timings.AddRange([string[]](& (Join-Path $PSScriptRoot 'measure.ps1') -Query $query -Route $route -Out "docs\$file-$r.txt"))
    }
}
Step 'Baseline / primary key only'            'none'   'baseline'  'baseline'
Step 'Rewrite / primary key only'             'none'   'candidate' 'rewrite'
Step 'Rewrite / route-only index'             'route'  'candidate' 'index-route'
Step 'Rewrite / chosen partial index'         'chosen' 'candidate' 'index-chosen'
Step 'Rewrite / rejected: non-partial index'  'full'   'candidate' 'index-full'
Step 'Rewrite / AI suggestion (INCLUDE)'      'ai'     'candidate' 'index-ai'
Save 'timings.txt' $timings
Save 'checks.txt' $checks
Save 'index-sizes.txt' $sizes

Save 'partition-plans.txt' (RunSh @('partitions'))
Save 'retention.txt' (Lab $psql @('psql', '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/lab/queries/retention.sql'))
# The plain table's October count can switch to an Index Only Scan once the visibility map is set.
$null = Lab $psql @('psql', '-X', '-c', 'vacuum lab08.validations_plain', '-c', 'vacuum lab08.validations_by_month')
Save 'partition-plans-after-vacuum.txt' (RunSh @('partitions'))
& (Join-Path $PSScriptRoot 'write_cost.ps1') | Out-Null

$null = RunSh @('indexes') @('-e', 'L8_INDEX=ai')
Save 'index-only-fragility.txt' (Lab $psql @('psql', '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/lab/queries/index_only_fragility.sql'))

# Leave the database in the state I recommend: fresh fixture + chosen index.
$null = RunSh @('reset')
$null = RunSh @('indexes') @('-e', 'L8_INDEX=chosen')
Write-Host 'Done. See lecture08\docs.'
$timings
