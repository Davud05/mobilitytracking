<#
  Runs the whole lecture 10 experiment series on the three-member replica set and saves every JSON answer
  in docs\output\. Predictions are written to docs\output\predictions.txt BEFORE anything is executed.

  Needs: Docker, and Git for Windows' bash (the `bash` on PATH may be a WSL stub without a distribution).
  WARNING: step 0 runs `docker compose down -v`, which deliberately erases THIS lab's data volumes
  (mobility-lecture10 only) so that the fixed operation IDs are unused. It never touches other labs.
#>
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$git = 'C:\Program Files\Git\bin\bash.exe'
$env:MSYS_NO_PATHCONV = '1'; $env:MSYS2_ARG_CONV_EXCL = '*'   # keep /lab/... paths untouched
$out = Join-Path $PSScriptRoot 'docs\output'
$utf8 = New-Object Text.UTF8Encoding($false)
if (Test-Path $out) { Remove-Item "$out\*" -Force }
New-Item -ItemType Directory -Force $out | Out-Null
$script:Log = New-Object Collections.Generic.List[string]

function Stamp { (Get-Date).ToString('HH:mm:ss.fff') }
function Say([string]$text) { $script:Log.Add("$(Stamp)  $text"); Write-Host $text }
function Save([string]$name, [string[]]$lines) { [IO.File]::WriteAllText("$out\$name", (($lines -join "`n") + "`n"), $utf8) }

# ----- predictions, fixed before the first command is run ---------------------------------------------
$predictions = @'
PREDICTIONS (written before running any experiment)

1. Majority of three voting members = 2 acknowledgements (the primary and one secondary). w:1 = the primary only.
   read BASE-MAJ primary   -> Present.
   read BASE-MAJ secondary -> Present (a majority write is on at least one secondary, replication is milliseconds).
   BASE-ONE was acknowledged by the primary alone; I expect it to be on the secondaries almost at once, but only the
   majority write guarantees at least one copy beyond the primary. A secondary read can in principle be behind.
2. Stopping the primary (graceful SIGTERM -> it steps down first): the two remaining members elect a new primary within
   about 10 s (electionTimeoutMillis default 10000 ms), usually faster after a graceful stop.
   read BASE-MAJ secondary immediately -> Present.
   write FAILOVER-01 majority immediately -> either Acknowledged (handover already done) or UnknownWriteOutcome
     (no primary yet: server selection timeout 3 s). Both are valid observations.
   write FAILOVER-02 majority after the new primary exists -> Acknowledged (2 of 3 members are enough).
   ACK-ALL w:3 with two members up -> UnknownWriteOutcome with writeConcernError (WriteConcernTimeout, code 64) after
     about 2 s (wtimeout). read ACK-ALL primary -> Present: a write concern timeout does NOT undo the insert, so it is
     not safe to treat the timeout as proof that nothing was stored. verify ACK-ALL -> PresentMatches.
3. One member left (the other two stopped): it cannot win an election and, if it was primary, steps down to SECONDARY
   after about 10 s. Then:
   read BASE-MAJ primary   -> UnknownReadFailure (no primary: server selection timeout after 3 s)
   read BASE-MAJ secondary -> Present (the surviving secondary still serves local-concern reads; may be stale in general)
   write NO-MAJ-ONE 1      -> UnknownWriteOutcome (no writable primary at all; w:1 does not help)
   write NO-MAJ-MAJ majority -> UnknownWriteOutcome (same reason)
   Changing w cannot help before the client finds a writable primary: w only says how many members must acknowledge a
   write that a primary accepted. verify BASE-MAJ (before restoring) -> UnknownReadFailure, exit code 1.
4. After recovery (verify = primary read, majority read concern):
   BASE-MAJ, BASE-ONE, FAILOVER-02, RECOVERED-01 -> PresentMatches
   ACK-ALL -> PresentMatches (error and stored notice are both real)
   FAILOVER-01 -> PresentMatches if it was acknowledged in step 2, otherwise AbsentAtVerification
   NO-MAJ-ONE, NO-MAJ-MAJ, NEVER-SENT -> AbsentAtVerification (the first two never reached a primary)
5. (own extra, added after seeing that the graceful stop in step 2 handed over at once.) Hard failure of the primary with
   `docker compose kill` (SIGKILL, no stepdown): nobody tells the others, so they wait for the election timeout (about
   10 s) before one of them calls an election.
   write HARD-01 majority immediately -> UnknownWriteOutcome (no primary for about 10 s, 3 s server selection timeout)
   the roles show NO primary for roughly 8-12 s, then one secondary becomes PRIMARY
   write HARD-02 majority after that -> Acknowledged
   verify HARD-01 HARD-02 -> HARD-01 AbsentAtVerification (never reached a primary), HARD-02 PresentMatches
6. (own extra, added after the status poll of step 3 showed the survivor still reporting PRIMARY for about 10 s.)
   Right after stopping the other two members, before the survivor steps down:
   write STALE-ONE 1        -> Acknowledged: the survivor still believes it is primary and w:1 needs only itself,
                               although no majority exists. So here changing w DOES change the outcome.
   write STALE-MAJ majority -> UnknownWriteOutcome (WriteConcernFailed after the 2 s wtimeout) but the notice is stored
                               on the survivor.
   After the stepdown a primary read fails; after restoring the members verify -> both PresentMatches (nothing was
   rolled back here because no other member became primary meanwhile; a rollback of w:1 data is possible in other
   failure sequences and is NOT tested).
'@
Save 'predictions.txt' ($predictions -split "`n")

# ----- helpers -----------------------------------------------------------------------------------------
function Run-Lab([string]$name, [string[]]$labArgs, [string]$comment = '') {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $lines = & $git run.sh @labArgs 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
    $ErrorActionPreference = $old
    $json = @($lines | Where-Object { $_ -like '{*' })
    Save "$name.json" $json
    $summary = ($json | ForEach-Object {
        try { $o = $_ | ConvertFrom-Json; $id = if ($o.operationId) { $o.operationId } else { $o.contactedMember }; "$id=$($o.outcome)($($o.durationMs) ms)" } catch { $_ }
    }) -join '; '
    Say ("bash run.sh {0}  [exit {1}, {2} ms wall]  {3}  {4}" -f ($labArgs -join ' '), $code, $sw.ElapsedMilliseconds, $summary, $comment)
    [pscustomobject]@{ Name = $name; ExitCode = $code; Json = $json; Raw = $lines }
}

function Run-Docker([string[]]$dockerArgs) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $lines = & docker compose @dockerArgs 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
    $ErrorActionPreference = $old
    Say ("docker compose {0}  [exit {1}, {2} ms]" -f ($dockerArgs -join ' '), $code, $sw.ElapsedMilliseconds)
    $lines
}

function Get-Roles([string]$member) {
    $r = Run-LabQuiet @('status', $member)
    if (-not $r) { return $null }
    $r.members | ForEach-Object { "{0}={1}" -f ($_.name -replace ':27017', ''), $_.state }
}
function Run-LabQuiet([string[]]$labArgs) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $lines = & $git run.sh @labArgs 2>&1 | ForEach-Object { "$_" }
    $ErrorActionPreference = $old
    $j = $lines | Where-Object { $_ -like '{*' } | Select-Object -First 1
    if ($j) { try { return ($j | ConvertFrom-Json) } catch { return $null } }
    return $null
}
function Primary-Of($status) { ($status.members | Where-Object { $_.state -eq 'PRIMARY' } | Select-Object -First 1).name -replace ':27017', '' }

function Up-Lab { $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'; $l = & $git run.sh up 2>&1 | ForEach-Object { "$_" }; $c = $LASTEXITCODE; $ErrorActionPreference = $old; Say ("bash run.sh up  [exit $c]  " + ($l | Select-Object -Last 1)); if ($c -ne 0) { throw 'run.sh up failed' } }

# ----- 0. clean start ---------------------------------------------------------------------------------
Say '== 0. clean start (down -v erases only this lab''s volumes)'
$null = Run-Docker @('down', '-v')
Up-Lab
Say 'run.sh up finished'
$ErrorActionPreference = 'Continue'; $config = & docker compose exec -T client mongosh --quiet 'mongodb://mongo1:27017/?directConnection=true' --eval 'EJSON.stringify({conf: rs.conf(), defaultRWConcern: db.adminCommand({getDefaultRWConcern: 1})})' 2>&1 | ForEach-Object { "$_" }
Save '00-config.json' $config
$s0 = Run-Lab '00-status' @('status')
$status0 = $s0.Json[0] | ConvertFrom-Json
$p0 = Primary-Of $status0
$secondaries = @($status0.members | Where-Object { $_.state -eq 'SECONDARY' } | ForEach-Object { $_.name -replace ':27017', '' })
Say "primary = $p0, secondaries = $($secondaries -join ', ')"

# ----- 1. read from the primary and from a secondary ------------------------------------------------
Say '== 1. read the cancellation from another member'
$null = Run-Lab '01a-write-BASE-MAJ-majority' @('write', 'BASE-MAJ', 'majority')
$null = Run-Lab '01b-write-BASE-ONE-1' @('write', 'BASE-ONE', '1')
$null = Run-Lab '01c-read-BASE-MAJ-primary' @('read', 'BASE-MAJ', 'primary')
$null = Run-Lab '01d-read-BASE-MAJ-secondary' @('read', 'BASE-MAJ', 'secondary')
$null = Run-Lab '01e-read-BASE-ONE-primary' @('read', 'BASE-ONE', 'primary')
$null = Run-Lab '01f-read-BASE-ONE-secondary' @('read', 'BASE-ONE', 'secondary')

# ----- 2. stop the primary ----------------------------------------------------------------------------
Say "== 2. stop the primary ($p0)"
$sw = [Diagnostics.Stopwatch]::StartNew()
$null = Run-Docker @('stop', $p0)
$running = @('mongo1', 'mongo2', 'mongo3') | Where-Object { $_ -ne $p0 }
$null = Run-Lab '02a-read-BASE-MAJ-secondary-after-stop' @('read', 'BASE-MAJ', 'secondary') 'immediately after the stop'
$null = Run-Lab '02b-write-FAILOVER-01-majority' @('write', 'FAILOVER-01', 'majority') 'first attempt right after the stop'
$poll = New-Object Collections.Generic.List[string]
$newPrimary = $null
$deadline = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $deadline) {
    $m = $running[0]
    $st = Run-LabQuiet @('status', $m)
    $roles = if ($st) { ($st.members | ForEach-Object { "{0}={1}(health {2})" -f ($_.name -replace ':27017', ''), $_.state, $_.health }) -join '  ' } else { "status of $m failed" }
    $poll.Add("$(Stamp)  via $m  $roles")
    if ($st -and (Primary-Of $st) -and (Primary-Of $st) -ne $p0) { $newPrimary = Primary-Of $st; break }
    Start-Sleep -Milliseconds 700
}
Save '02c-status-poll-after-stop.txt' $poll
Say "new primary = $newPrimary after $([int]$sw.Elapsed.TotalSeconds) s counted from the start of the stop"
$null = Run-Lab '02d-status-two-members' @('status', $running[0])
$null = Run-Lab '02e-write-FAILOVER-02-majority' @('write', 'FAILOVER-02', 'majority')
$null = Run-Lab '02f-write-ACK-ALL-3' @('write', 'ACK-ALL', '3') 'only two members up'
$null = Run-Lab '02g-read-ACK-ALL-primary' @('read', 'ACK-ALL', 'primary')
$null = Run-Lab '02h-verify-ACK-ALL' @('verify', 'ACK-ALL')
Say "restart the stopped member ($p0)"
$null = Run-Docker @('start', $p0)
Up-Lab
$null = Run-Lab '02i-status-recovered' @('status', $running[0]) 'after run.sh up'

# ----- 3. lose the majority ---------------------------------------------------------------------------
Say '== 3. lose the majority'
$st3 = Run-LabQuiet @('status', 'mongo1')
if (-not $st3) { $st3 = Run-LabQuiet @('status', 'mongo2') }
$q = Primary-Of $st3
$others = @('mongo1', 'mongo2', 'mongo3') | Where-Object { $_ -ne $q }
Say "survivor will be the current primary: $q; stopping $($others -join ', ')"
$null = Run-Docker (@('stop') + $others)
$poll3 = New-Object Collections.Generic.List[string]
$t0 = Get-Date
$stepped = $false
while (((Get-Date) - $t0).TotalSeconds -lt 60) {
    $st = Run-LabQuiet @('status', $q)
    $roles = if ($st) { ($st.members | ForEach-Object { "{0}={1}(health {2}{3})" -f ($_.name -replace ':27017', ''), $_.state, $_.health, $(if ($_.self) { ', self' } else { '' }) }) -join '  ' } else { "status of $q failed" }
    $poll3.Add("$(Stamp)  +{0,5:0.0}s via $q  $roles" -f ((Get-Date) - $t0).TotalSeconds)
    if ($st -and ($st.members | Where-Object { $_.self -and $_.state -ne 'PRIMARY' })) { $stepped = $true; break }
    Start-Sleep -Milliseconds 1000
}
Save '03-status-poll-lost-majority.txt' $poll3
$null = Run-Lab '03-status-survivor' @('status', $q) 'survivor no longer PRIMARY'
$null = Run-Lab '03a-read-BASE-MAJ-primary' @('read', 'BASE-MAJ', 'primary')
$null = Run-Lab '03b-read-BASE-MAJ-secondary' @('read', 'BASE-MAJ', 'secondary')
$null = Run-Lab '03c-write-NO-MAJ-ONE-1' @('write', 'NO-MAJ-ONE', '1')
$null = Run-Lab '03d-write-NO-MAJ-MAJ-majority' @('write', 'NO-MAJ-MAJ', 'majority')
$null = Run-Lab '03e-verify-BASE-MAJ-without-primary' @('verify', 'BASE-MAJ') 'before restoring the members'
Say 'restore the stopped members'
$null = Run-Docker (@('start') + $others)
Up-Lab
$null = Run-Lab '03f-status-restored' @('status', 'mongo1') 'after run.sh up'

# ----- 4. check what survived -------------------------------------------------------------------------
Say '== 4. check what survived'
$chk = Run-Lab '04a-check' @('check')
$null = Run-Lab '04b-write-RECOVERED-01-majority' @('write', 'RECOVERED-01', 'majority')
$ids = @('BASE-MAJ', 'BASE-ONE', 'FAILOVER-01', 'FAILOVER-02', 'ACK-ALL', 'NO-MAJ-ONE', 'NO-MAJ-MAJ', 'RECOVERED-01', 'NEVER-SENT')
$null = Run-Lab '04c-verify-all' (@('verify') + $ids)
foreach ($id in 'ACK-ALL', 'FAILOVER-01') { $null = Run-Lab "04d-read-$id-secondary" @('read', $id, 'secondary') }

# ----- 5. own extra: hard failure (SIGKILL) of the primary -----------------------------------------------
Say '== 5. hard failure of the primary (docker compose kill)'
$st5 = Run-LabQuiet @('status', 'mongo1')
$h = Primary-Of $st5
$alive = @('mongo1', 'mongo2', 'mongo3') | Where-Object { $_ -ne $h }
Say "killing the primary: $h"
$killedAt = Get-Date
$null = Run-Docker @('kill', $h)
$null = Run-Lab '05a-write-HARD-01-majority' @('write', 'HARD-01', 'majority') 'immediately after SIGKILL'
$poll5 = New-Object Collections.Generic.List[string]
$hardPrimary = $null
while (((Get-Date) - $killedAt).TotalSeconds -lt 60) {
    $st = Run-LabQuiet @('status', $alive[0])
    $roles = if ($st) { ($st.members | ForEach-Object { "{0}={1}(health {2})" -f ($_.name -replace ':27017', ''), $_.state, $_.health }) -join '  ' } else { "status of $($alive[0]) failed" }
    $poll5.Add("$(Stamp)  +{0,5:0.0}s after kill  via $($alive[0])  $roles" -f ((Get-Date) - $killedAt).TotalSeconds)
    if ($st -and (Primary-Of $st) -and (Primary-Of $st) -ne $h) { $hardPrimary = Primary-Of $st; break }
    Start-Sleep -Milliseconds 700
}
Save '05b-status-poll-after-kill.txt' $poll5
Say ("new primary after SIGKILL = {0}, seen {1:0.0} s after the kill" -f $hardPrimary, ((Get-Date) - $killedAt).TotalSeconds)
$null = Run-Lab '05c-write-HARD-02-majority' @('write', 'HARD-02', 'majority')
$null = Run-Lab '05d-verify-HARD' @('verify', 'HARD-01', 'HARD-02')
$null = Run-Docker @('start', $h)
Up-Lab
$null = Run-Lab '05e-status-recovered' @('status', 'mongo1') 'after run.sh up'

# ----- 6. own extra: writes while the survivor still believes it is primary --------------------------------
Say '== 6. writes during the stale-primary window'
$st6 = Run-LabQuiet @('status', 'mongo1')
if (-not $st6) { $st6 = Run-LabQuiet @('status', 'mongo2') }
$s6 = Primary-Of $st6
$gone = @('mongo1', 'mongo2', 'mongo3') | Where-Object { $_ -ne $s6 }
Say "survivor = $s6 (current primary), stopping $($gone -join ', ')"
$null = Run-Docker (@('stop') + $gone)
$stoppedAt = Get-Date
$null = Run-Lab '06a-write-STALE-ONE-1' @('write', 'STALE-ONE', '1') ("{0:0.0} s after the stop returned" -f ((Get-Date) - $stoppedAt).TotalSeconds)
$null = Run-Lab '06b-write-STALE-MAJ-majority' @('write', 'STALE-MAJ', 'majority') ("{0:0.0} s after the stop returned" -f ((Get-Date) - $stoppedAt).TotalSeconds)
$null = Run-Lab '06c-status-survivor' @('status', $s6) ("{0:0.0} s after the stop returned" -f ((Get-Date) - $stoppedAt).TotalSeconds)
while (((Get-Date) - $stoppedAt).TotalSeconds -lt 40) {
    $st = Run-LabQuiet @('status', $s6)
    if ($st -and ($st.members | Where-Object { $_.self -and $_.state -ne 'PRIMARY' })) { break }
    Start-Sleep -Milliseconds 1000
}
Say ("survivor no longer primary {0:0.0} s after the stop returned" -f ((Get-Date) - $stoppedAt).TotalSeconds)
$null = Run-Lab '06d-read-STALE-ONE-primary' @('read', 'STALE-ONE', 'primary')
$null = Run-Lab '06e-read-STALE-ONE-secondary' @('read', 'STALE-ONE', 'secondary')
$null = Run-Docker (@('start') + $gone)
Up-Lab
$null = Run-Lab '06f-verify-STALE' @('verify', 'STALE-ONE', 'STALE-MAJ')

Save 'run-log.txt' $script:Log
Say "done; outputs in docs\output (primary at start: $p0; new primary: $newPrimary; survivor in step 3: $q)"
