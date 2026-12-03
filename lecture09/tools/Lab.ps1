<#
  Two-session test harness for the lecture 9 lab (works on Windows PowerShell 5 and later).

  It opens two REAL psql sessions, A and B, inside the postgres-l09 container and feeds them
  statements one step at a time, exactly like two terminals. A third connection (W) is used only
  to ask pg_stat_activity whether a session is waiting and for whom. Everything is written to a
  transcript with the order of the statements, who waited, how long, and every error (with the
  SQLSTATE, because the sessions run with VERBOSITY=verbose).

  Dot-source it, then:
    Start-Lab 'name' [-Variant sql/variants/02-conditional.sql]   # reset fixture, load function
    Step A 'BEGIN ISOLATION LEVEL READ COMMITTED;'                 # returns 'done' or 'waiting'
    Step B "SELECT lab09.book('r-B','passenger-B','T-LAST');"      # 'waiting' if B is blocked
    Await B                                                        # wait until B's step finished
    Inspect                                                        # committed state, fresh connection
    Note 'text'                                                    # comment line in the transcript
    Stop-Lab                                                       # closes sessions, writes the transcript
#>
$script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$script:Container = 'postgres-l09'

if (-not ('PsqlSession' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Threading;

public class PsqlSession {
    public string Name;
    Process p;
    List<string> lines = new List<string>();
    object lk = new object();

    public PsqlSession(string name, string workdir, string container) {
        Name = name;
        ProcessStartInfo psi = new ProcessStartInfo("docker",
            "compose exec -T " + container + " bash -c \"exec psql -X -U mobility -d mobility_l09 -v VERBOSITY=verbose 2>&1\"");
        psi.WorkingDirectory = workdir;
        psi.UseShellExecute = false;
        psi.RedirectStandardInput = true;
        psi.RedirectStandardOutput = true;
        psi.CreateNoWindow = true;
        p = Process.Start(psi);
        p.OutputDataReceived += delegate(object s, DataReceivedEventArgs e) {
            if (e.Data != null) { lock (lk) { lines.Add(e.Data); } }
        };
        p.BeginOutputReadLine();
    }
    public void Send(string text) { p.StandardInput.WriteLine(text); p.StandardInput.Flush(); }
    public int Count() { lock (lk) { return lines.Count; } }
    public string[] Range(int from, int to) { lock (lk) { return lines.GetRange(from, to - from).ToArray(); } }
    public bool WaitFor(string token, int from, int timeoutMs) {
        Stopwatch sw = Stopwatch.StartNew();
        while (sw.ElapsedMilliseconds < timeoutMs) {
            lock (lk) { for (int i = from; i < lines.Count; i++) { if (lines[i].Contains(token)) return true; } }
            Thread.Sleep(10);
        }
        return false;
    }
    public void Close() {
        try { p.StandardInput.WriteLine("\\q"); p.StandardInput.Flush(); p.WaitForExit(3000); } catch (Exception) { }
        try { if (!p.HasExited) p.Kill(); } catch (Exception) { }
    }
}
'@
}

function Invoke-Docker([string[]]$Arguments) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $out = & docker compose exec -T $script:Container @Arguments 2>&1 | ForEach-Object { "$_" }
        if ($LASTEXITCODE -ne 0) { throw "docker exec failed ($LASTEXITCODE): $($out -join "`n")" }
        return $out
    } finally { $ErrorActionPreference = $old }
}

function Log([string]$tag, [string]$text) {
    $script:Transcript.Add(('{0,-3} {1}' -f $tag, $text))
    if ($env:LAB_VERBOSE -eq '1') { Write-Host ('{0,-3} {1}' -f $tag, $text) }
}
function Note([string]$text) { foreach ($l in ($text -split "`n")) { Log '#' $l } }

function Reset-Fixture([string]$Variant) {
    $null = Invoke-Docker @('bash', '/lab/run.sh', 'reset')
    if ($Variant) {
        $null = Invoke-Docker @('psql', '-X', '-U', 'mobility', '-d', 'mobility_l09', '-v', 'ON_ERROR_STOP=1', '-f', "/lab/$Variant")
    }
}

function Start-Lab([string]$Name, [string]$Variant = '', [string]$Title = '') {
    $script:Transcript = New-Object Collections.Generic.List[string]
    $script:LabName = $Name
    $script:Seq = 0
    $script:Sessions = @{}
    $script:Pending = @{}
    $script:Logged = @{}
    $script:LastOutput = @{}
    $script:Pids = @{}
    Reset-Fixture $Variant
    Log '#' "=== $Name $Title"
    Log '#' ("function under test: " + $(if ($Variant) { $Variant } else { 'sql/book.sql as committed' }))
    foreach ($n in 'A', 'B', 'W') {
        $s = New-Object PsqlSession $n, $script:RepoRoot, $script:Container
        $script:Sessions[$n] = $s
        $script:Logged[$n] = 0
        $s.Send("select pg_backend_pid() as pid \gset`n\echo @@PID=:pid@@`n\pset pager off")
        if (-not $s.WaitFor('@@PID=', 0, 20000)) { throw "session $n did not start" }
        $line = ($s.Range(0, $s.Count()) | Where-Object { $_ -match '@@PID=(\d+)@@' } | Select-Object -First 1)
        $script:Pids[$n] = [regex]::Match($line, '@@PID=(\d+)@@').Groups[1].Value
        $script:Logged[$n] = $s.Count()
    }
    $script:Sessions['W'].Send("\pset format unaligned`n\pset tuples_only on`n\echo @@W-READY@@")
    $null = $script:Sessions['W'].WaitFor('@@W-READY@@', 0, 5000)
    $script:Logged['W'] = $script:Sessions['W'].Count()
    Log '#' ("backend pids: A=$($script:Pids['A']) B=$($script:Pids['B'])")
}

function Get-WaitInfo([string]$who) {
    $w = $script:Sessions['W']
    $from = $w.Count()
    $pid_ = $script:Pids[$who]
    $sql = "select format('%s/%s blocked_by=%s', coalesce(wait_event_type,'-'), coalesce(wait_event,'-'), pg_blocking_pids(pid)) || ' lock=' || coalesce((select string_agg(locktype || '(' || mode || ')', ',') from pg_locks l where l.pid = a.pid and not l.granted), '-') from pg_stat_activity a where pid = $pid_;"
    $w.Send("$sql`n\echo @@W-DONE@@")
    $null = $w.WaitFor('@@W-DONE@@', $from, 5000)
    $res = ($w.Range($from, $w.Count()) | Where-Object { $_ -and $_ -notmatch '@@W-DONE@@' }) -join ' '
    foreach ($n in 'A', 'B') { $res = $res.Replace("{$($script:Pids[$n])}", "{$n}").Replace("$($script:Pids[$n])", "$n") }
    return $res
}

function Write-NewOutput([string]$who, [string]$token) {
    $s = $script:Sessions[$who]
    $to = $s.Count()
    $new = $s.Range($script:Logged[$who], $to)
    $script:Logged[$who] = $to
    $kept = New-Object Collections.Generic.List[string]
    foreach ($l in $new) {
        if ($l -match '@@END\d+@@') { continue }
        $kept.Add($l); Log "$who|" $l
    }
    if ($script:LastOutput.ContainsKey($who)) { $script:LastOutput[$who] = $script:LastOutput[$who] + $kept } else { $script:LastOutput[$who] = $kept }
}

function Step([string]$who, [string]$sql, [int]$WaitMs = 1500) {
    if ($script:Pending.ContainsKey($who)) { throw "$who still has an unfinished step; call Await $who first" }
    $s = $script:Sessions[$who]
    $script:Seq++
    $token = "@@END$($script:Seq)@@"
    $script:LastOutput[$who] = New-Object Collections.Generic.List[string]
    foreach ($l in ($sql -split "`n")) { Log "$who>" $l }
    $from = $s.Count()
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $s.Send("$sql`n\echo $token")
    if ($s.WaitFor($token, $from, $WaitMs)) { Write-NewOutput $who $token; return 'done' }
    $info = Get-WaitInfo $who
    Write-NewOutput $who $token
    Log "$who~" "WAITING after $($sw.ElapsedMilliseconds) ms: $info"
    $script:Pending[$who] = @{ Token = $token; Watch = $sw; From = $from }
    return 'waiting'
}

function Await([string]$who, [int]$TimeoutMs = 20000) {
    $p = $script:Pending[$who]
    if (-not $p) { return 'done' }
    $s = $script:Sessions[$who]
    if (-not $s.WaitFor($p.Token, $p.From, $TimeoutMs)) { throw "$who is still blocked after $TimeoutMs ms" }
    Log "$who~" "UNBLOCKED, step finished after $($p.Watch.ElapsedMilliseconds) ms in total"
    Write-NewOutput $who $p.Token
    $script:Pending.Remove($who)
    return 'done'
}

# Same as Step / Await, but without returning a value (keeps scenario output quiet).
function Go([string]$who, [string]$sql, [int]$WaitMs = 1500) { [void](Step $who $sql $WaitMs) }
function Done([string]$who, [int]$TimeoutMs = 20000) { [void](Await $who $TimeoutMs) }

# True if $who has no pending step or it finished within $ms (then it is logged like Await).
function Poll([string]$who, [int]$ms = 0) {
    $p = $script:Pending[$who]
    if (-not $p) { return $true }
    if ($script:Sessions[$who].WaitFor($p.Token, $p.From, $ms)) { [void](Await $who); return $true }
    return $false
}

function Test-LastOutput([string]$who, [string]$pattern) { return [bool](@($script:LastOutput[$who]) -match $pattern).Count }

function Inspect([string]$label = '') {
    $out = Invoke-Docker @('bash', '/lab/run.sh', 'inspect')
    Log 'DB' ("committed state" + $(if ($label) { " ($label)" }))
    foreach ($l in $out) { if ($l.Trim()) { Log 'DB|' $l } }
    $script:LastInspect = $out
}

function Stop-Lab([string]$File = '') {
    foreach ($n in 'A', 'B') { if ($script:Pending.ContainsKey($n)) { Log "$n~" 'still waiting at the end of the scenario' } }
    foreach ($s in $script:Sessions.Values) { $s.Close() }
    if (-not $File) { $File = "$($script:LabName).txt" }
    $dir = Join-Path $script:RepoRoot 'lecture09\docs\transcripts'
    New-Item -ItemType Directory -Force $dir | Out-Null
    $path = Join-Path $dir $File
    [IO.File]::WriteAllText($path, (($script:Transcript -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
    Write-Host "transcript -> $path"
}
