# Lecture 10 evidence

Lab: "Did the cancellation get through?" - MongoDB 8.0 replica set `rs0`, three voting data-bearing
members (`mongo1`, `mongo2`, `mongo3`) on one Docker host. PostgreSQL still owns the real timetable; MongoDB holds
copied notices `{_id: <request id>, tripId: "T102", status: "Cancelled", sourceVersion: 2}`.

All raw JSON is in `docs/output/` (file names are quoted in the tables). Everything was produced by one scripted run,
`run_experiments.ps1` (step 0 uses `docker compose down -v`, which only erases this lab's own volumes). The predictions
were written before the run and are saved unchanged in `docs/output/predictions.txt`; `docs/output/run-log.txt` is the
timestamped log of the run. Which member is primary varies between runs; in the final run the primary was `mongo1` at the
start, `mongo2` after the first stop, `mongo3` after the SIGKILL.

Client settings for every operation: `retryWrites=false`, `retryReads=false`, `serverSelectionTimeoutMS=3000`,
`wtimeout=2000` on writes, reads use read concern `local` (`verify` uses primary + `majority`). Replica-set settings
(`00-config.json`): 3 votes, `electionTimeoutMillis=10000`, `heartbeatIntervalMillis=2000`.

## Experiments

Majority of 3 voting members = 2 members. `w:1` = the primary only. `w:3` = all three.

| Member state | Action | Operation ID | Read/write settings | Prediction | Actual result / saved output |
| --- | --- | --- | --- | --- | --- |
| All 3 up, primary `mongo1` | `status` | - | - | 1 PRIMARY + 2 SECONDARY | as predicted (`00-status.json`, `00-config.json`) |
| All 3 up | write | `BASE-MAJ` | `w:"majority"`, wtimeout 2000 | 2 acknowledgements (primary + 1 secondary) | `Acknowledged`, 132 ms (`01a-write-BASE-MAJ-majority.json`) |
| All 3 up | write | `BASE-ONE` | `w:1` | 1 acknowledgement (primary only) | `Acknowledged`, 118 ms (`01b-write-BASE-ONE-1.json`) |
| All 3 up | read | `BASE-MAJ` | primary, `local` | Present | `Present` (`01c-read-BASE-MAJ-primary.json`) |
| All 3 up | read | `BASE-MAJ` | secondary, `local` | Present | `Present` (`01d-read-BASE-MAJ-secondary.json`) |
| All 3 up | read primary and secondary | `BASE-ONE` | `local` | Present on both, but a secondary could in principle be behind | `Present` on both (`01e`, `01f`) |
| Primary `mongo1` stopped (graceful `docker compose stop`) | read | `BASE-MAJ` | secondary, `local` | Present | `Present`, 127 ms right after the stop (`02a-read-BASE-MAJ-secondary-after-stop.json`) |
| same | write, first attempt right after the stop | `FAILOVER-01` | `w:"majority"` | Acknowledged or UnknownWriteOutcome (both valid) | `Acknowledged`, 381 ms - no error, no visible gap (`02b-write-FAILOVER-01-majority.json`) |
| same, 8 s after the stop began | status via `mongo2` | - | - | new primary within ~10 s | `mongo2=PRIMARY`, `mongo3=SECONDARY`, `mongo1` unhealthy (`02c-status-poll-after-stop.txt`, `02d-status-two-members.json`) |
| 2 members up | write | `FAILOVER-02` | `w:"majority"` | Acknowledged | `Acknowledged`, 108 ms (`02e-write-FAILOVER-02-majority.json`) |
| 2 members up (`mongo1` still stopped) | write | `ACK-ALL` | `w:3`, wtimeout 2000 | `WriteConcernFailed` (code 64, wtimeout) after ~2 s | `UnknownWriteOutcome`, code 64, `n:1`, 2127 ms (`02f-write-ACK-ALL-3.json`) |
| same | read | `ACK-ALL` | primary, `local` | Present: the timeout does not undo the insert | `Present` (`02g-read-ACK-ALL-primary.json`) |
| `mongo1` started again | `run.sh up`, status | - | - | 1 primary + 2 secondaries | recovered (`02i-status-recovered.json`) |
| Primary `mongo2` kept, `mongo1` + `mongo3` stopped | status polled on the survivor | - | - | survivor stops being PRIMARY after ~10 s | still `PRIMARY` for ~8 s, `SECONDARY` at +10.2 s (`03-status-poll-lost-majority.txt`, `03-status-survivor.json`) |
| Survivor now SECONDARY | read | `BASE-MAJ` | primary, `local` | `UnknownReadFailure` (no primary, 3 s selection timeout) | `UnknownReadFailure`, 3100 ms, `getaddrinfo EAI_AGAIN mongo1` (`03a-read-BASE-MAJ-primary.json`) |
| same | read | `BASE-MAJ` | secondary, `local` | Present | `Present`, 102 ms (`03b-read-BASE-MAJ-secondary.json`) |
| same | write | `NO-MAJ-ONE` | `w:1` | `UnknownWriteOutcome` - lower `w` cannot help | `UnknownWriteOutcome`, 3111 ms, no primary found (`03c-write-NO-MAJ-ONE-1.json`) |
| same | write | `NO-MAJ-MAJ` | `w:"majority"` | `UnknownWriteOutcome` | `UnknownWriteOutcome`, 3090 ms (`03d-write-NO-MAJ-MAJ-majority.json`) |
| same | verify | `BASE-MAJ` | primary, `majority` | `UnknownReadFailure`, exit code 1 | `UnknownReadFailure` (`03e-verify-BASE-MAJ-without-primary.json`) |
| All 3 restarted | `run.sh check` | - | - | 7/7 pass | 7 passed, 0 failed (`04a-check.json`) |
| All 3 up | write | `RECOVERED-01` | `w:"majority"` | Acknowledged | `Acknowledged` (`04b-write-RECOVERED-01-majority.json`) |
| All 3 up | read | `ACK-ALL`, `FAILOVER-01` | secondary, `local` | Present | `Present`, `Present` (`04d-*.json`) |
| Extra 1: primary `mongo2` killed with `docker compose kill` (SIGKILL, no step-down) | write immediately | `HARD-01` | `w:"majority"` | `UnknownWriteOutcome`, ~10 s without a primary | `UnknownWriteOutcome`, 3095 ms (`05a-write-HARD-01-majority.json`) |
| same | status poll | - | - | new primary after ~8-12 s | `mongo3=PRIMARY` seen 11.2 s after the kill (`05b-status-poll-after-kill.txt`) |
| New primary `mongo3` | write | `HARD-02` | `w:"majority"` | Acknowledged | `Acknowledged`, 102 ms (`05c-write-HARD-02-majority.json`) |
| Extra 2: survivor `mongo3` primary, others stopped, **before** it steps down | write | `STALE-ONE` | `w:1` | `Acknowledged` (still believes it is primary), so here changing `w` does change the result | `Acknowledged`, 106 ms, 0 s after the stop (`06a-write-STALE-ONE-1.json`) |
| same | write | `STALE-MAJ` | `w:"majority"` | `WriteConcernFailed`, but stored | `UnknownWriteOutcome`, code 64, `n:1`, 2121 ms (`06b-write-STALE-MAJ-majority.json`) |
| Survivor stepped down (10.7 s) | read primary / secondary | `STALE-ONE` | `local` | primary fails, secondary Present | primary `UnknownReadFailure`, secondary `Present` (`06d`, `06e`) |

Lab questions, answered from the observations:

- **Number of acknowledgements.** Majority of three voting members is 2 (the primary and one secondary); `w:1` is 1;
  `w:3` needs all three.
- **Both reads return the same notice.** `BASE-MAJ` was `Present` on the primary and on a secondary. That only
  establishes that this secondary held the notice at the moment of the read. It does not prove that every secondary is
  always up to date: a secondary read with read concern `local` can be behind on another occasion (for example right after
  a `w:1` write, or while the member is catching up after a restart), so a secondary read is "present at that member now",
  not "the cluster agrees".
- **Stopped primary.** Graceful stop (SIGTERM): the primary stepped down first, so the first `FAILOVER-01` attempt was
  acknowledged without any error (a valid, successful first attempt). With SIGKILL there was no step-down and the first
  write failed after 3 s; the new primary appeared 11.2 s after the kill (`electionTimeoutMillis=10000`).
- **Acknowledgement timeout.** The `ACK-ALL` write returned an error (code 64, `wtimeout`, `n:1`) but the read shows the
  notice is stored. A write concern timeout only says "I did not see enough members acknowledge in time"; it is not
  evidence that nothing was stored, so it is not safe to treat the timeout as "nothing happened".
- **Lost majority.** After about 10 s the survivor reports `SECONDARY`; primary reads and all writes fail with a
  server-selection error (the text `getaddrinfo EAI_AGAIN mongo1` is a DNS failure for a stopped container, not a database
  error). Secondary reads still work. Changing `w` cannot help once there is no writable primary, because `w` only says how
  many members must acknowledge a write that a primary accepted. The exception is the stale-primary window (extra 2) where
  `w:1` was acknowledged by a node that had no majority; that acknowledgement is weak (such data can be rolled back in
  other failure sequences, which I did not test).

## Read-only verification

`verify` reads from the primary with read concern `majority` and then calls `compareChange`. The set was restored
before the large verification run (`04c-verify-all.json`), except `ACK-ALL` once earlier (`02h`) and the two extra runs.

| Operation ID | Earlier write outcome | Verification result | What this establishes / leaves uncertain |
| --- | --- | --- | --- |
| `BASE-MAJ` | Acknowledged (`w:majority`) | `PresentMatches` | Stored and majority-visible with the intended content. |
| `BASE-ONE` | Acknowledged (`w:1`) | `PresentMatches` | Survived the later failovers here. Does not prove `w:1` is safe in general: it was majority-committed afterwards by replication, not by the write itself. |
| `FAILOVER-01` | Acknowledged (first attempt right after a graceful stop) | `PresentMatches` | The first attempt really did go through. |
| `FAILOVER-02` | Acknowledged | `PresentMatches` | Stored by the new primary. |
| `ACK-ALL` | `UnknownWriteOutcome` (WriteConcernFailed, code 64) | `PresentMatches` (also `PresentMatches` earlier in `02h` with only two members up) | The error and the stored notice are both real: the insert happened on the primary and was replicated to the second member, only the "all three" promise could not be met in time. Retrying blindly would have been a duplicate attempt. |
| `NO-MAJ-ONE` | `UnknownWriteOutcome` (no primary found) | `AbsentAtVerification` | Consistent with "request never reached a primary". It only says it is absent now, at this verification. |
| `NO-MAJ-MAJ` | `UnknownWriteOutcome` (no primary found) | `AbsentAtVerification` | Same as above; the stronger `w` did not change that. |
| `RECOVERED-01` | Acknowledged | `PresentMatches` | The set accepts majority writes again. |
| `NEVER-SENT` | never written | `AbsentAtVerification` | Control: the same result as `NO-MAJ-*`, so `AbsentAtVerification` by itself does not tell me whether the request was lost or never sent. It does not separate "never sent" from "sent and lost". |
| `HARD-01` | `UnknownWriteOutcome` (SIGKILL, no primary for 11 s) | `AbsentAtVerification` | Never reached a primary. |
| `HARD-02` | Acknowledged | `PresentMatches` | Written after the new election. |
| `STALE-ONE` | Acknowledged (`w:1`, stale primary) | `PresentMatches` | Survived in this run because no other member became primary meanwhile; a rollback is possible in other sequences (not tested). |
| `STALE-MAJ` | `UnknownWriteOutcome` (code 64) | `PresentMatches` | Error but stored, same as `ACK-ALL`. |
| `BASE-MAJ` during outage | - | `UnknownReadFailure` (exit code 1) | "No answer" is not "not found": a failed read must never be turned into `AbsentAtVerification`. |

How an error and a stored notice can both be real: the error is the answer to "did enough members acknowledge within
2000 ms?", the document is the answer to "was the insert applied on the primary?". The two questions have different
answers when the primary applies the write and then waits for members that are down. `ACK-ALL` and `STALE-MAJ` are the
original write outputs to keep next to the verification output.

## Application policy

| Operation | Freshness/consistency needed | During an outage | What the user sees | After recovery | Reason / evidence |
| --- | --- | --- | --- | --- | --- |
| Journey search | Eventual/slightly stale is acceptable; a notice should show up within seconds-minutes; it must still work without the primary. | Read from a secondary (`readPreference=secondary` or `primaryPreferred`) with `local`. If no member answers, fall back to PostgreSQL timetable data without MongoDB notices. Do not write from this path. | Normal search results; during a lost majority the cancellation notices may be missing or older, shown with "may be out of date" if staleness is known. | Nothing to replay: re-sync from PostgreSQL with `sourceVersion` and let secondaries catch up. | Lost-majority experiment: primary read `UnknownReadFailure`, secondary read `Present` (`03a`, `03b`). The same `BASE-MAJ` was readable from a secondary even right after the stop (`02a`). Reads are idempotent, so being a little stale only means a late cancellation notice. |
| Ticket purchase | Must see the authoritative data (PostgreSQL timetable) and not sell on a cancelled trip; no stale decision. Strongly consistent; purchase decisions use the primary / `majority`. | Do not buy on a secondary view. If the authoritative store or the primary is unavailable, refuse the purchase (fail closed). Never treat a write timeout as "nothing stored": keep the request ID and verify. | "Purchase temporarily unavailable, you were not charged" only after verification shows `AbsentAtVerification` for that request ID; otherwise "processing" until it is known. | Verify every pending request ID with the primary + `majority` read (`verify`); if `PresentMatches` complete it, if `AbsentAtVerification` it is safe to resend the same ID, if `UnknownReadFailure` keep waiting. | `ACK-ALL`: error but stored (`02f`, `02g`, `04c`), so a timeout cannot mean "retry as new". `NO-MAJ-ONE/MAJ`: no primary, nothing stored (`03c`, `03d`, `04c`). Not even `w:1` can be trusted during the stale-primary window (`STALE-ONE`: acknowledged without any majority). |
| Reporting | Can be minutes or hours late; correctness of totals matters more than latency; must not overload or change the operational path. | Use a secondary (`secondary`/`secondaryPreferred`) with `majority` read concern or a snapshot taken later; if the set is down, report the last completed run with a time stamp. | A report with an "as of" time; delayed reports instead of wrong ones. | Re-run the report; because documents are keyed by request ID the re-run counts each notice once. | Reads on a secondary worked during the outage (`03b`, `06e`); `NO-MAJ-*` shows the data is simply not there for requests that never reached a primary, so the report is based on `verify` (majority) and not on what clients believed. |

Chosen example explained with an observation: Ticket purchase fails closed because `ACK-ALL` returned an error (code 64)
while `verify` showed `PresentMatches` - an unverified retry could double-process a request, while `NO-MAJ-*` returned an
error and verification showed nothing was stored, so the same ID may only be resent after verification says so.

## AI second opinion

- **Prompt and model:** `docs/ai-prompt.txt`. It contains the `compareChange` code (from `scripts/verify.js`) and the three
  real outputs: the `ACK-ALL` write (`02f`), read (`02g`) and verify (`02h`), plus my interpretation, and asks for ONE
  missing check or ONE challenged claim. Model: Gemini (`gemini-4-neon-high`), run with no tools and no repository
  access, so it only had the prompt text. (It answered in Danish because of my standing language setting; it is quoted
  here in English.)
- **Suggested claim or experiment:** `compareChange` is missing a check for unexpected extra fields on `actual`. It
  proposes calling `compareChange` with `{_id:'ACK-ALL', tripId:'T102', status:'Cancelled', sourceVersion:2, reverted:true}`
  and predicts the current function returns `PresentMatches` while a version with
  `Object.keys(actual).some(k => !CHANGE_FIELDS.includes(k))` returns `PresentConflicts`.
- **My prediction (written before running `scripts/ai-suggestion-test.js`):** the current function gives
  `PresentMatches` for any document with the four correct fields, extra fields or not; the stricter variant gives
  `PresentConflicts` for any extra field - including harmless ones such as `ingestedAt` - and is unchanged for the
  exact four fields, a wrong value plus extra field, and `null`.
- **Actual output** (`docs/output/07-ai-suggestion-test.txt`):
  - exact four fields: current `PresentMatches`, strict `PresentMatches`
  - `reverted:true`: current `PresentMatches`, strict `PresentConflicts`
  - harmless `ingestedAt`: current `PresentMatches`, strict `PresentConflicts`
  - extra field and wrong status: both `PresentConflicts`
  - no document: both `AbsentAtVerification`

  The AI's prediction was right. Supplied `run.sh check` still 7/7 and my own `my-checks.js` still 18/18 (it contains
  the case "extra unrelated field is ignored").
- **Decision and remaining uncertainty:** I tried the suggestion but did **not** adopt it in `verify.js`. The lab
  defines the comparison as the request ID and the three business fields (`tripId`, `status`, `sourceVersion`); an extra
  metadata field is outside that contract, and making it a conflict would turn a harmless field (for example an
  ingestion time stamp, as the test shows) into a false `PresentConflicts` and could trigger needless manual handling or
  a duplicate resend. In this lab the application only inserts these four fields and the `_id` is unique, so an
  unexpected `reverted` field cannot come from the application. If the document schema were to carry
  conflicting extra fields (a later update, a status flag), the better check is a named field for that case (for
  example compare `status` and `sourceVersion` newer/older), not a blanket rejection. Remaining uncertainty: a match
  on `_id`, `tripId`, `status` and `sourceVersion` shows the notice is stored with those values at the time of
  the read; it does not show which attempt wrote it (the first, or a later retry of the same ID) or that it will
  remain after a failure sequence I did not run (rollback of `w:1` data). The AI did not challenge my interpretation of
  the timeout; I think that interpretation is the part my own three runs (`ACK-ALL`, `STALE-MAJ`, `NO-MAJ-*`) cover best.

## Limits of this evidence

- One Docker host, one run of the script; the primary differs from run to run and the timings (8 s, 10.2 s, 11.2 s,
  10.7 s) depend on the election timeout and Docker.
- No network partitions or latency; "stopped" means a stopped container (DNS failure) or SIGKILL, not a slow link.
- Rollback of `w:1` writes, sharding and read-preference modes beyond `primary`/`secondary` were not tested; they are
  covered only by the course sources.
