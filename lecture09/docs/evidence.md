# Lecture 9: the last seat

PostgreSQL 17, fixture `lab09` (`T-LAST` capacity 1, `T-TWO` capacity 2, `T-OTHER` capacity 2, `T-CANCELLED`).
Every experiment below ran **two real `psql` sessions, A and B**, started and stepped by `tools/Lab.ps1`
(see "How the experiments were run"). The fixture was reset before every run and both sessions had ended their
transactions. Raw output of each run, in the order the statements were sent, is in `docs/transcripts/<id>.txt`:
`A>`/`B>` are statements, `A|`/`B|` output, `B~ WAITING` shows `pg_stat_activity` while B is blocked, `DB` is the
committed state read from a third connection after the run. Errors carry their SQLSTATE (`VERBOSITY=verbose`).
Each transcript starts with my **prediction**, written into the scenario script before it was run.

"Wait" is judged at 1.5 s: the harness sends a step, and if it has not returned after 1.5 s it asks the server what
the session is waiting for. The 1.5 s is the harness' look-up delay, not the length of the lock wait (which lasts until
A's COMMIT/ROLLBACK).

Final implementation: **`sql/book.sql`** (identical copy of `sql/variants/06-final-idempotent-conditional.sql`):
conditional `UPDATE` for capacity plus `INSERT ... ON CONFLICT (request_id) DO NOTHING` for repeated requests.
It passes the supplied `run.sh check` (`docs/transcripts/06g-supplied-check.txt`) and every experiment in task 6.

Variants (one file each, including those I decided against) in `sql/variants/`:

| File | What | Kept? |
| --- | --- | --- |
| `01-unsafe-increment-write.sql` | task 1 constraint experiment (psql script) | experiment only |
| `02-conditional.sql` | conditional UPDATE ... RETURNING | basis of the final version |
| `03a-row-lock.sql` / `03b-table-lock.sql` / `03c-advisory-lock.sql` | `FOR UPDATE` / `LOCK TABLE ... EXCLUSIVE` / `pg_advisory_xact_lock(9009, key)` | rejected |
| `04-optimistic.sql` + `04-optimistic-read.sql` / `04-optimistic-write.sql` | optimistic check, function and manual stepping scripts | rejected as the main mechanism |
| `06a-check-then-insert.sql` | repeated request handled by "look first, then insert" | rejected |
| `06-final-idempotent-conditional.sql` | final | **kept** (= `sql/book.sql`) |

SQLSTATEs used by the functions: `ZB001` trip does not exist, `ZB002` trip cancelled, `ZB003` trip full,
`ZB004` request ID already used for a different passenger/trip, `ZB005` stale optimistic read, `22023` missing argument.

## Experiments

Columns: *Order* is the order in which statements were sent; "A: book" = `SELECT lab09.book(...)` inside an open
transaction. "Final" = committed state read afterwards: bookings / `reserved_seats` of the trip(s) involved.
Booking IDs come from an identity sequence that rolled-back inserts still consume.

### Task 1: reproduce the double booking

| ID | Isolation | Function / script | Order | Waits | Errors (SQLSTATE) | Final bookings / reserved |
| --- | --- | --- | --- | --- | --- | --- |
| 1a | READ COMMITTED | supplied `unsafe-read.sql` / `unsafe-write.sql` | A read (0, can_book t), B read (0, t), A write, A COMMIT, B write, B COMMIT | none | none | **T-LAST: 2 bookings, reserved 1** (`counts_agree = f`) |
| 1b | READ COMMITTED | `01-unsafe-increment-write.sql` (`reserved_seats + 1`, no capacity condition) | A read, B read, A write + COMMIT, B write, B ROLLBACK | none | B's UPDATE: **23514** check constraint `trips_check` (failing row `T-LAST, Scheduled, 1, 2`); B's INSERT then **25P02** (aborted transaction) | T-LAST: 1 booking, reserved 1 (agree) |
| 1c | READ COMMITTED for A; **B without BEGIN** | same as 1b | A read, B read, A write + COMMIT, B write (each statement commits alone) | none | B's UPDATE **23514**; B's INSERT still ran and committed | **T-LAST: 2 bookings, reserved 1** (`counts_agree = f`) |

- **Why two committed bookings coexist with a reserved-seat count of one.** Both sessions decided from a read taken
  *before either wrote* (`can_book = t`). The supplied write sets `reserved_seats = :seen_reserved + 1`, an *absolute*
  value computed from the stale variable, so B overwrote A's 1 with another 1 (legal: 1 <= capacity 1), and the two
  `INSERT`s are different rows with different request IDs. Nothing in the schema ties the number of booking rows to
  the counter.
- **Why `BEGIN`/`COMMIT` did not prevent it.** A transaction makes its own statements atomic and isolated; it does not
  make "read availability, then decide, then write" one atomic step. At READ COMMITTED each statement sees the latest
  committed data, and a plain `SELECT` takes no lock that would keep the value from changing. The decision lived in
  psql variables between two statements.
- **Why the counter's `CHECK` accepted it.** `CHECK (reserved_seats >= 0 AND reserved_seats <= capacity)` is a
  single-row predicate. The value written (1) is within range; the constraint cannot know how many booking rows exist.
- **Constraint experiment (1b/1c).** Written as `reserved_seats + 1`, the second increment would be 2 > capacity, and
  the `CHECK` refuses it (23514). So the constraint protects *the counter's range*, i.e. it turns an overbooking into an
  error. It does **not** prove that booking rows agree with the counter: in 1b they agree only because both writes were
  in one transaction that was rolled back. In 1c the INSERT committed separately, and the database ended with **2 bookings
  and 1 reserved seat** although the CHECK did its job. So the counter update and the booking insert must be in one
  transaction.

### Task 2: conditional update (`02-conditional.sql`)

| ID | Isolation | Order | Waits | Errors | Final bookings / reserved |
| --- | --- | --- | --- | --- | --- |
| 2a | READ COMMITTED | A BEGIN, A book(request-A, T-LAST) → 1, B BEGIN, B book(request-B, T-LAST), A COMMIT, B ROLLBACK | **B waits** at its UPDATE: `Lock/transactionid`, blocked by A; resumes at A's COMMIT | B: **ZB003** "Trip T-LAST is full" | 1 booking (A), reserved 1 |
| 2b | READ COMMITTED | same, but A ROLLBACK, B COMMIT | B waits (`Lock/transactionid`, blocked by A); resumes at A's ROLLBACK | none; B gets booking ID 2 (A's ID 1 consumed) | 1 booking (B), reserved 1 |
| 2c | READ COMMITTED, single session | book on T-CANCELLED, T-MISSING, T-LAST (ok), T-LAST again | none | **ZB002**, **ZB001**, ok, **ZB003** | only the one successful booking; no rows from the failures |
| 2d | single session | the lab's UPDATE ... RETURNING alone, twice, then for a missing trip | none | none | zero rows returned (`UPDATE 0`) for the second and the missing-trip statement; rolled back |

My prediction for B was "waits, then rejected after A commits / succeeds after A rolls back"; both held (2a, 2b).

- **Which statement makes the capacity decision?** The `UPDATE ... WHERE status = 'Scheduled' AND reserved_seats < capacity`.
  It evaluates the condition against the row version it has locked, and when it had to wait for A, PostgreSQL re-checks the
  `WHERE` against the newly committed row version before updating it. The booking `INSERT` is only reached if it
  returned a row.
- **Why reading availability first is insufficient.** The read and the write are separate statements; nothing stops the value
  from changing between them (task 1). A conditional `UPDATE` merges check and change into one statement on one locked row.
- **Does a conditional update avoid waiting for another writer?** No (2a/2b): it waits for the row lock of A's uncommitted
  update, but that wait is what makes the result correct.
- **What a zero-row result tells you, and what it cannot distinguish.** It says "the row did not satisfy the condition when it
  was locked". It cannot say *why*: trip missing, trip cancelled and trip full all give `UPDATE 0` (2d). The function looks
  again only to choose the error (ZB001/2/3); that second read is diagnostic, not part of the decision.

### Task 3: explicit locks (all READ COMMITTED; lock acquired before availability is read)

| ID | Version | Order | Waits | Errors | Final |
| --- | --- | --- | --- | --- | --- |
| 3a-1 | row lock (`03a`) | A BEGIN, A book(T-LAST), B BEGIN, B book(T-LAST), A COMMIT, B ROLLBACK | **B waits** `Lock/transactionid` (A's row lock) | B **ZB003** | 1 booking (A), T-LAST 1 |
| 3a-2 | row lock | same, A ROLLBACK, B COMMIT | B waits; resumes at A's ROLLBACK | none | 1 booking (B), T-LAST 1 |
| 3a-3 | row lock | A book(T-LAST) open, B book(**T-OTHER**) | **B does not wait** | none | 2 bookings, T-LAST 1, T-OTHER 1 |
| 3b-1 | table lock (`03b`) | as 3a-1 | **B waits** `Lock/relation`, `ExclusiveLock` | B **ZB003** | 1 booking (A), T-LAST 1 |
| 3b-2 | table lock | as 3a-2 | B waits `Lock/relation`; resumes at A's ROLLBACK | none | 1 booking (B), T-LAST 1 |
| 3b-3 | table lock | A book(T-LAST) open, B book(**T-OTHER**) | **B waits** `Lock/relation` although the trip differs; resumes at A's COMMIT | none | 2 bookings, T-LAST 1, T-OTHER 1 |
| 3c-1 | advisory lock (`03c`) | as 3a-1 | **B waits** `Lock/advisory`, `advisory(ExclusiveLock)` | B **ZB003** | 1 booking (A), T-LAST 1 |
| 3c-2 | advisory lock | as 3a-2 | B waits `Lock/advisory`; resumes at A's ROLLBACK | none | 1 booking (B), T-LAST 1 |
| 3c-3 | advisory lock | A book(T-LAST) open, B book(**T-OTHER**) | **B does not wait** (key 4 vs key 1) | none | 2 bookings, T-LAST 1, T-OTHER 1 |
| 3c-4 | advisory lock + B ignores it | A book(T-LAST) open; B runs the supplied unsafe read then unsafe write; A COMMIT; B COMMIT | B's **read does not wait** (sees 0); B's **write waits** `Lock/transactionid` (a *row* lock, not the advisory one); resumes at A's COMMIT | none | **T-LAST: 2 bookings, reserved 1** |
| 3c-5 | wait types side by side | A advisory lock / B same key; then A and B update the same row | `Lock/advisory` (`advisory(ExclusiveLock)`) vs `Lock/transactionid` (`transactionid(ShareLock)`) | none | – |
| 3d | row locks, opposite order | A locks T-LAST, B locks T-OTHER, A requests T-OTHER, B requests T-LAST | A waits; after `deadlock_timeout` (1 s) deadlock detected, **A is the victim**; B's request is granted immediately | A: **40P01** "deadlock detected" | no bookings written |
| 3e | row locks, same order | A locks T-LAST, B requests T-LAST, A locks T-OTHER, A COMMIT, B continues | B waits for A's T-LAST lock until A's COMMIT | none | no bookings written |

- **How the time between acquiring the lock and committing affects others (row lock).** All other bookings *of the same trip*
  queue behind it for the whole transaction, not just the statement (3a-1/2). Keep the lock-holding transaction short; do
  not call a payment provider while holding it. Other trips are unaffected (3a-3).
- **What concurrency a table lock loses.** B booking `T-OTHER` waited although the passengers want different trips (3b-3):
  one booking at a time for the whole table. It is correct and simple, but it scales with the number of trips as one
  queue. Plain reads still work (EXCLUSIVE allows `ACCESS SHARE`).
- **Can an advisory lock protect code that ignores the convention? No (3c-4).** The lock is just a named mutex in the
  application's protocol. B's unsafe path took no advisory lock, read without waiting, wrote after A's commit and produced
  the double booking. It waited only because it had to update the *row* A had locked by its own UPDATE: that is a row-lock
  wait (`transactionid`), different from the advisory wait (`advisory`) (3c-5). With a different key mapping or a path that only
  inserts, B would not have waited at all.
- **Deadlock (3d).** With opposite acquisition order each session held what the other wanted; PostgreSQL detected the cycle
  after `deadlock_timeout` and aborted **one** session (A, the one that had waited longest, whose timer expired first)
  with 40P01. *Correction of my prediction:* I expected the survivor to continue only after the victim's `ROLLBACK`; in fact
  the error aborts the transaction and releases its locks at once, B was granted its lock immediately, and `ROLLBACK` is just the
  formal end of the aborted block. With the **same order** (3e) B simply waits and no deadlock is possible.
- **What to retry after a deadlock:** the *whole transaction* (new `BEGIN`, re-read, re-write) after `ROLLBACK`; 40P01 is not a
  statement-level error that can be skipped. Better still: always acquire rows in one global order (e.g., sorted by trip ID).

### Task 4: optimistic check (manual scripts `04-optimistic-read/-write.sql`, READ COMMITTED)

| ID | Order | Waits | Errors / result | Final bookings / reserved |
| --- | --- | --- | --- | --- |
| 4a (T-TWO) | A read (0), B read (0), A write + COMMIT, B write, B ROLLBACK, B BEGIN, B read (1), B write, B COMMIT | none | B's first write `INSERT 0 0` (zero rows, **no booking**); retry succeeds | 2 bookings, reserved 2 (after B's failure: 1 booking, reserved 1 of capacity 2) |
| 4b (T-LAST) | A read, B read, A write + COMMIT, B write, B ROLLBACK, B BEGIN, B read | none | B's write `INSERT 0 0`; retry reads 1 = capacity: **really full** | 1 booking (A), reserved 1 |
| 4c (T-LAST) | A read, B read, A write (open), B write, A ROLLBACK, B COMMIT | **B waits** `Lock/transactionid` for A's UPDATE; resumes at A's ROLLBACK | B's write succeeds (`INSERT 0 1`) | 1 booking (B), reserved 1 |
| 4d (function `04-optimistic.sql`, T-TWO) | A book (open), B book, A COMMIT, B ROLLBACK, B BEGIN, B book again, COMMIT | B waits `Lock/transactionid` | first B call: **ZB005** "changed after it was read"; retry ok | 2 bookings, reserved 2 |
| 4e (ABA, T-LAST) | B read (0); A sets reserved 1 then back to 0 (two committed updates); B write, COMMIT | none | none: B's check passes | 1 booking (B), reserved 1 |

- **Failed check ≠ full trip (4a).** B's check failed, yet the trip had 1 of 2 seats taken. The count had *moved*; capacity had not
  *run out*. Only a new read in a new transaction answers whether a seat remains (4a: yes, 4b: no).
- **Waiting and retrying compared with the conditional update.** The conditional update (task 2) re-checks its `WHERE` on the
  newest row version after waiting, so B needs **no retry**: after A's commit it gets the right answer in the same call. The
  optimistic version needs a *new transaction* to retry, because the value it compares against is the one it read earlier.
  It is the same single row lock, so no less waiting.
- **Optimistic does not mean no locks (4c).** The UPDATE still waited for A's row lock; "optimistic" only describes the way the
  condition is written.
- **What the count comparison cannot detect (4e).** If the value changes and later returns to the original (0 → 1 → 0) the
  equality check cannot tell anything happened. A **version column incremented on every relevant change** (0 → 1 → 2) would have
  made B's `WHERE version = :seen_version` fail and forced a re-read. For a pure counter the ABA outcome is harmless; it is
  not when the decision also depends on other fields that were changed and restored.

### Task 5: isolation levels

| ID | Isolation | Order | Waits | Errors (SQLSTATE) | Final |
| --- | --- | --- | --- | --- | --- |
| 5a | REPEATABLE READ | supplied unsafe sequence: A read, B read, A write + COMMIT, B write, B COMMIT, B ROLLBACK, B BEGIN, B read, B write | none | B's UPDATE **40001** "could not serialize access due to concurrent update"; B's INSERT 25P02; retry: B reads `reserved_seats=1; can_book=f` and writes nothing | 1 booking, T-LAST 1 |
| 5b | SERIALIZABLE | identical | none | identical: **40001** concurrent update | 1 booking, T-LAST 1 |
| 5c | REPEATABLE READ | write skew, rule "one booking per passenger": A and B count passenger-W's bookings (0), A book(T-TWO), B book(T-OTHER), A COMMIT, B COMMIT | none | **none** | **2 bookings for passenger-W** (T-TWO 1, T-OTHER 1): rule broken |
| 5d | SERIALIZABLE | same schedule | none | B's **COMMIT**: **40001** "could not serialize access due to read/write dependencies among transactions" (`Canceled on identification as a pivot, during commit attempt`) | 1 booking (A), T-TWO 1, T-OTHER 0 |
| 5e | REPEATABLE READ | `lab09.book`: A book(T-LAST) open, B BEGIN + book, A COMMIT; B retries (max 3) | B waits `Lock/transactionid` | attempt 1: **40001**; attempt 2: **ZB003** (full) | 1 booking (A), T-LAST 1 |
| 5f | SERIALIZABLE | same | same | same | same |

- **Why 5a and 5b look alike.** In both, B writes the row A committed after B's snapshot: a direct write-write conflict. PostgreSQL
  refuses it at **both** levels with the same 40001, and (unlike READ COMMITTED) does not re-read the new row version. The
  difference between the levels is invisible for a single shared counter.
- **Why retrying only the failed statement is wrong (5a).** B's transaction is aborted; B must `ROLLBACK` and start again from
  the availability check, in a new snapshot. The retry then saw `reserved_seats = 1`, nothing to do.
- **Anomaly still possible under REPEATABLE READ: write skew (5c).** Two transactions read overlapping data, then each writes a
  *different* row, so there is no row conflict and both commit. The result broke the rule "one booking per passenger" although
  every counter was correct. SERIALIZABLE detected the read/write cycle and aborted B at commit (5d). This is the
  documented behaviour in the PostgreSQL transaction-isolation chapter: Repeatable Read prevents phantom reads in its snapshot
  but does not guarantee serializability.
- **Does protecting this shared counter prove that all multi-row business rules are safe? No.** 5c shows a multi-row rule that the
  counter-protection of `book()` does not cover; it needs SERIALIZABLE, a lock or a constraint on the data the rule is about.
- **Handling of 40001 (applies to REPEATABLE READ and SERIALIZABLE).** The whole transaction is repeated: `BEGIN`, the
  availability read(s), the write(s), `COMMIT`. In 5d the failure appeared at **`COMMIT`**, so the retry loop must wrap the commit
  too. My loop allows **3 attempts**; in 5e/5f attempt 1 failed with 40001 and attempt 2 returned a business answer. The passenger
  sees either the booking, or "sold out" (ZB003), or after 3 failed attempts a generic "please try again". The *same request
  ID* is reused in every attempt so duplicates cannot occur.
- **External payment inside the retry loop? No.** A retry re-executes everything in the loop; a payment in it would be repeated
  (charged twice) or performed for a booking that is then rolled back. Take payment after the booking commits (or pass the
  request ID to the payment provider as an idempotency key).

### Task 6: repeated requests (final function)

| ID | Isolation | Order | Waits | Errors | Final bookings / reserved |
| --- | --- | --- | --- | --- | --- |
| 6a | READ COMMITTED | book(repeat-1, passenger-A, T-LAST) → 1; same call again → 1 (trip now full); book(other-request, passenger-B, T-LAST) | none | third call **ZB003** | 1 booking, T-LAST 1 |
| 6b | READ COMMITTED | A BEGIN, A book(repeat-A, passenger-A, T-TWO) → 1, B BEGIN, B same call, A COMMIT, B COMMIT | **B waits** `Lock/transactionid` (the unique index entry of A's uncommitted row); resumes at A's COMMIT | none; **B returns A's ID 1** | 1 booking, T-TWO 1 |
| 6c | READ COMMITTED | same, A ROLLBACK, B COMMIT | B waits; resumes at A's ROLLBACK | none; B gets its own new ID **2** | 1 booking (ID 2), T-TWO 1 |
| 6d | READ COMMITTED | book(repeat-1, passenger-A, T-TWO) ok; then same ID with passenger-B; then same ID with T-OTHER | none | both **ZB004** | original booking only, T-TWO 1, T-OTHER 0 |
| 6e | READ COMMITTED | two **different** request IDs for T-LAST: A req-1 open, B req-2, A COMMIT | B waits `Lock/transactionid` | B **ZB003** | 1 booking (A), T-LAST 1 |
| 6f | READ COMMITTED | **rejected variant** `06a-check-then-insert`: same overlap as 6b | B waits `Lock/transactionid` | B: **23505** `bookings_request_id_key` instead of A's ID | 1 booking, T-TWO 1 |
| 6g | – | supplied `run.sh check` against the final function | – | "Single-session checks passed" (full, cancelled, missing, rollback after an ID was returned, replay after cancellation) | – |
| 6h | READ COMMITTED | same request twice inside one open transaction | none | none: both calls return ID 1 | 1 booking, T-TWO 1 |

- **Why a unique request ID does not stop two different requests from booking the last seat (6e).** Uniqueness only
  deduplicates *the same* ID. Two different IDs both pass it; capacity is a separate rule, enforced by the conditional UPDATE,
  and B was rejected because of it (ZB003).
- **Why checking for an existing ID before inserting is insufficient without the database constraint (6f).** Both overlapping
  calls look first and find nothing (the other booking is uncommitted), both proceed, and only the unique index stops the second:
  with an error (23505) instead of the original ID. The final function uses the constraint itself as the arbiter
  (`ON CONFLICT DO NOTHING`, which waits for the in-flight row, 6b), so the loser gets the original booking ID.
- **Failed attempts leave no stored booking; a returned ID is confirmed only after commit.** A rejected call raises, which aborts the
  statement and its booking row (6a, 6e, supplied check). In 6c A's call *returned* ID 1, but A rolled back, so that ID never
  existed; B's ID is 2. A caller must treat the ID as real only after the transaction commits, and the supplied check verifies that
  a later failure rolls the booking and the counter back together.
- Under REPEATABLE READ / SERIALIZABLE the same request overlap raises 40001 for the loser; see task 7.

### Task 7: AI review

**Prompt** (saved in full in `docs/ai-prompt.txt`, built from the real files): "Review this PostgreSQL 17 booking function for
concurrency and repeated-request errors. Schema: [`database/setup.sql`]. Function: [the final `lab09.book`]. Here is one two-session
experiment, including statement order and actual output: [transcript 6b]. Find one case this test does not cover … Give an exact
A/B schedule and predict the actual result including SQLSTATE and the final contents of bookings and `reserved_seats`. State the
assumption your suggestion tests. Keep it to one case." (It follows the lab's example prompt; the context paragraph states the
four requirements and that READ COMMITTED and REPEATABLE READ / SERIALIZABLE with a 40001 retry loop are in scope.)

**Model:** a separate GPT model (GPT 6.2, medium effort), run as an independent agent that I instructed to use no tools; it was given only the prompt text, not my repository,
my predictions or my other results. It answered in Danish; translated and shortened:

> Missed case: the **same request ID called concurrently at REPEATABLE READ** while the original booking takes the last seat. It tests the
> assumption that the client, on 40001, must roll back the whole transaction and retry in a new snapshot; only then can it receive the
> original booking ID. Schedule: A BEGIN RR; A book('repeat-last','passenger-A','T-LAST') → 1, stays open; B BEGIN RR; B same call
> (snapshot cannot see A's row, blocks at the INSERT); A COMMIT → B fails with **40001** "could not serialize access due to concurrent
> update" (the conflicting row is invisible to B's snapshot, so it never reaches the lookup after ON CONFLICT); B ROLLBACK; B BEGIN RR;
> B same call → **1** although the trip is full; B COMMIT. Final: one booking (1, repeat-last, passenger-A, T-LAST), `T-LAST.reserved_seats` = 1,
> the other trips 0.

**My prediction before running** (written in `scenarios/07-ai-suggested-case.ps1` before the run): the sequence is runnable as
proposed; B waits at the INSERT; after A's COMMIT B gets **40001** from the INSERT ... ON CONFLICT (a conflicting row its snapshot
cannot see); the retry in a new transaction returns ID 1; final 1 booking, T-LAST 1, others 0; the same at SERIALIZABLE.

**Result** (`docs/transcripts/07a-ai-same-request-repeatable-read.txt`, `07b-ai-same-request-serializable.txt`): the proposed sequence ran
exactly as written, at both levels. B waited (`Lock/transactionid`, blocked by A); after A's COMMIT B failed with **SQLSTATE 40001** raised
at `ExecCheckTupleVisible` inside the `INSERT ... ON CONFLICT`; the retry returned **ID 1**; final state: one booking, T-LAST 1, T-TWO 0,
T-OTHER 0, T-CANCELLED 0, `counts_agree = t` everywhere. My prediction and the AI's schedule matched.

**Decision: accepted; no code change.** The case exposed a gap in my *tests* (my same-request experiments 6b/6c ran only at READ COMMITTED), not a
bug in the function: the function already behaves correctly, and the supplied checks and the affected experiments still pass (nothing was
changed, so I did not need to rerun them). I kept the transcripts as additional experiments 7a/7b.

**Conclusion.** *What the AI identified:* an untested isolation-level combination of the repeated-request path. *What my experiment
established:* at REPEATABLE READ and SERIALIZABLE an overlapping duplicate request fails with 40001 and succeeds on a retry with the
original ID, so the retry loop of task 5 is part of the idempotency story, not only of the capacity story. *What remains untested:*
more than two sessions; a replay after the trip is cancelled while the original transaction is still open; SERIALIZABLE under load with
repeated 40001 (no starvation test); rollbacks via savepoints in the caller; `lock_timeout`/`statement_timeout` interactions; and an
external payment in the loop (only argued). The AI saw only one trace and the function; its agreement is not a test, the run is.

## Decision

Final `sql/book.sql` = **conditional UPDATE + `INSERT ... ON CONFLICT (request_id) DO NOTHING`**. It needs no table-wide or
long-held lock (row lock on the one trip, held until commit), is correct at READ COMMITTED without a retry loop, is idempotent
under overlapping retries, and needs a 40001 retry loop only if the caller chooses REPEATABLE READ or SERIALIZABLE.
I rejected the table lock (3b: serialises all trips), the advisory lock (3c: only a convention, 3c-4 shows the bypass, and needs a
key mapping for every trip), the explicit row lock (correct, but it needs a separate lock-then-read-then-decide-then-write sequence in code for the same effect
as the single conditional UPDATE, and a forgotten lock silently breaks it) and the optimistic check (4: correct, but needs a client retry for every conflict, and an equality check
can miss changes).

## How the experiments were run

```powershell
docker compose up -d --wait postgres-l09          # service postgres-l09 (own database, volume lab09data)
.\lecture09\run_all.ps1                           # reruns every scenario, rewrites docs\transcripts\*.txt (about 2 minutes)
.\lecture09\scenarios\02-conditional-update.ps1   # or a single task
```

- `tools/Lab.ps1` starts two `psql` processes (A, B) in the container, sends one step at a time, waits for the statement to finish or
  decides after 1.5 s that it is blocked, and then asks a third connection which lock it waits for (`pg_stat_activity`,
  `pg_locks`, `pg_blocking_pids`). Nothing is simulated: the interleavings are the real server's.
- Supplied files are unchanged except that line endings were normalised to LF (`.gitattributes`) because `\if` and `\set` misbehave
  with CRLF. `sql/variants/` contains my variants; `sql/book.sql` is the final one.
- Not covered: Windows-specific timing; the lock wait lasts as long as I leave A open (seconds here); SERIALIZABLE at scale.
