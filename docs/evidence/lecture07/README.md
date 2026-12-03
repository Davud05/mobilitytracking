# Results: lecture 7, route overview

Design and reasoning: [docs/design.md](../../design.md). Storage: [03-read-model.sql](../../../database/postgres/lecture07/03-read-model.sql). Code: `lecture07/src/MobilityTicketing.Lecture07/` (`Commands/`, `Queries/`, `StudentApplication.cs`).

## Measured reads

| Data size | Read | Executed commands | Route entities | Trip entities | SQL log |
| --- | --- | ---: | ---: | ---: | --- |
| 4 routes / 9 trips | Baseline | 5 | 4 | 9 | [sql](logs/20261202T1724241336004Z-baseline-039e0edd.sql) |
| 4 routes / 9 trips | Live board | 1 | 0 | 0 | [sql](logs/20261202T1724265618249Z-live-3623bc79.sql) |
| 4 routes / 9 trips | Published plan | 1 | 0 | 0 | [sql](logs/20261202T1724447258051Z-snapshot-5560e4e5.sql) |
| 200 routes / 100,000 trips | Baseline | 201 | 200 | 100,000 | [sql](logs/20261202T1725027151408Z-baseline-38e06437.sql) |
| 200 routes / 100,000 trips | Live board | 1 | 0 | 0 | [sql](logs/20261202T1725047809727Z-live-c2cc1625.sql) |
| 200 routes / 100,000 trips | Published plan | 1 | 0 | 0 | [sql](logs/20261202T1725088537978Z-snapshot-1e2e3b55.sql) |

The baseline grows with the data: one read per route, and every trip becomes an object. The live board stays at one command and creates no entities, and returns the same rows as the baseline (the large-fixture test compares them). The numbers come from the program's own counters, not from the log files by hand; each row links to the SQL it ran, and the matching `.json` sits next to it.

`EXPLAIN (ANALYZE)` of the live board SQL on the large fixture: 32 ms, one local run ([live-board-explain.txt](live-board-explain.txt)). It is not index-only throughout: the count uses a bitmap scan on `trips_route_window`, because the data was just loaded and PostgreSQL had not yet marked all rows visible. I did not time the baseline.

## The scenario

Full output: [sequence.txt](sequence.txt). Each step on the 4 routes / 9 trips fixture:

| Step | Result |
| --- | --- |
| `publish morning` | `Published` |
| `book T201 campus-1`, twice | `Booked`, then `AlreadyBooked`, with the same receipt and the same `BookedAtUtc` |
| `cancel T102`, `rename R1 "City Ring"` | `Cancelled`, `Renamed` |
| `book T102 cancelled-1` | `Cancelled`, exit code 2, no booking written |
| live board | `R1 \| City Ring \| 1 \| 06:20`, other routes unchanged |
| `snapshot morning` | still `R1 \| City Loop \| 2 \| 06:00`, with its original publication time |
| `publish revised`, `snapshot revised` | `R1 \| City Ring \| 1 \| 06:20`: the new plan records the changed values |
| `publish revised` for another window | conflict: `Snapshot 'revised' belongs to another time window.` |
| `publish revised` again | `AlreadyPublished` |

## Tests

[tests.txt](tests.txt) lists all 53 tests with their outcome: 9 Starter, 38 Acceptance and 6 of my own in [StudentTests.cs](../../../lecture07/tests/MobilityTicketing.Lecture07.Tests/StudentTests.cs). All pass. Before the implementation the Acceptance tests failed, as the starter says.

My own tests, and what each protects:

| Test | Protects |
| --- | --- |
| `Concurrent_bookings_with_different_request_IDs_each_keep_their_own_receipt` | the retry lock is per request ID, not per trip: eight passengers booking one trip all succeed |
| `Concurrent_cancellations_report_exactly_one_Cancelled` | cancellation is idempotent under concurrency, because it locks the trip row |
| `Two_plans_published_at_the_same_time_keep_their_own_window_and_rows` | plans are independent: own window, own four rows each, nothing mixed |
| `A_failed_publication_leaves_nothing_behind_and_the_same_ID_can_be_retried` | all-or-nothing publication: no half-written header, and the ID is free again |
| `A_new_plan_records_the_changes_and_the_earlier_plan_keeps_its_values` | the lab's sequence: later values go into a new plan, the old plan is untouched, an old screen cannot book a cancelled trip |
| `Rename_trims_the_name_and_a_blank_name_keeps_the_old_one` | names are trimmed, and a blank name is rejected without changing the old one |

I checked that the concurrency test can fail. With the lock removed from `CancelTripCommand`, `Concurrent_cancellations_report_exactly_one_Cancelled` failed with `Expected: 1, Actual: 8`. I restored the code afterwards and the test passes again.

One thing the first run showed: adding my `PublishedPlan` entity made the large-fixture test fail with `Property 'PublishedPlan.Routes' is not virtual`. The lazy-loading baseline builds the whole model with proxies, and EF then requires every navigation in the model to be `virtual`, including the ones in my plan tables. Making `Routes` virtual fixed it.

## Reproduce

```powershell
docker compose up -d --wait postgres-l07
docker compose build app tests
docker compose run --rm app reset
docker compose run --rm tests                 # all 53; add --filter Category=Student for mine
.\lecture07\run_evidence.ps1                  # re-records everything in this folder
```

The lecture 7 services use the `lecture07` profile and their own database (`postgres-l07`, volume `lab07data`), so the other lectures' containers and data are not affected. The solution is in `lecture07/` because its `global.json` and `Directory.Build.props` would otherwise apply to every .NET project in the repository. In `MobilityTicketing.Lecture07.csproj` the SQL path became `../../../database/postgres/lecture07/*.sql` for that layout, and the `Dockerfile` copies the solution and the SQL folder from the repository root.
