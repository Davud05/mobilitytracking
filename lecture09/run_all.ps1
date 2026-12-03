<#
  Re-runs every experiment of lecture 9 against a fresh fixture and rewrites docs\transcripts\*.txt.
  Requires: docker compose up -d --wait postgres-l09
  The AI review (task 7) is manual: the prompt is docs\ai-prompt.txt; scenarios\07 runs the case it proposed.
#>
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
Remove-Item (Join-Path $PSScriptRoot 'docs\transcripts\*.txt') -ErrorAction SilentlyContinue
foreach ($s in '01-reproduce-double-booking', '02-conditional-update', '03-explicit-locks', '04-optimistic-check',
               '05-isolation-levels', '06-repeated-requests', '07-ai-suggested-case') {
    Write-Host "== $s"
    & (Join-Path $PSScriptRoot "scenarios\$s.ps1") | Out-Null
}
# Leave the database in the state of the final implementation.
$ErrorActionPreference = 'Continue'   # psql NOTICEs arrive on stderr
docker compose exec -T postgres-l09 bash /lab/run.sh reset 2>&1 | Out-Null
docker compose exec -T postgres-l09 bash /lab/run.sh check 2>&1 | ForEach-Object { "$_" }
Write-Host 'Done: lecture09\docs\transcripts'
