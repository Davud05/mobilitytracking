# Query optimization notes

PostgreSQL 17, fixture `lab08` (120,008 trips, 2×120,000 validation events). Every plan below is
`EXPLAIN (ANALYZE, BUFFERS)`, one warm-up plus five measured runs; the tables use the **median** and
**range** of the five `Execution Time` values (`docs/timings.txt`, raw plans in `docs/*-r7.txt` and
`docs/*-r0.txt`). All numbers come from one run of `run_all.ps1` on a freshly reset fixture, so they are
comparable with each other. Absolute times are small and noisy (a laptop in Docker); buffer counts and
plan shapes are the reliable evidence. Every row of the table was verified with `run.sh check` first:
24 PASS lines, no FAIL (`docs/checks.txt`).

## 1. The work behind the search

Baseline plan (`docs/baseline-r7.txt`, `docs/baseline-r0.txt`):

```
Limit
  -> Sort (scheduled_departure_utc, id)        R-7: quicksort 38 rows;  R-0: top-N heapsort of 991 rows
       -> Seq Scan on trips                    reads all 1,001 heap pages
            Filter: route_id = ... AND status = 'Scheduled' AND ((departure AT TIME ZONE 'UTC')::date = ...)
            Rows Removed by Filter: 119,970 (R-7) / 119,017 (R-0)
```

- **Reads:** the whole table (1,001 pages, top-node `shared hit=1007`) for 38 or 991 useful rows.
- **Discards:** 99.97% (R-7) / 99.2% (R-0) of the rows it reads.
- **Sorts:** every qualifying row of the day, only to keep 20 of them.
- The planner also misjudges the row count (estimate 16 vs. 38 actual for R-7, 415 vs. 991 for R-0) because the
  condition is an expression over the column, so the column statistics cannot be used.

**Part I chose to reduce first:** the rows read and thrown away by the scan. **Prediction:** rewriting the date
as a range removes the per-row time-zone cast (cheaper filter, better estimates) but cannot reduce the pages
read, because there is no index on departure time or route; only an index can. With a composite index that
delivers rows in `(departure, id)` order, `LIMIT 20` should also remove the sort and stop after 20 index entries.
The measurements below confirm both parts.

## 2. Improving the search

**Rewrite** (`queries/candidate.sql`): `scheduled_departure_utc >= day 00:00 UTC` and
`< next day 00:00 UTC`, written as `(:'query_day'::date)::timestamp at time zone 'UTC'` so the bounds do not
depend on the session time zone. Columns, status filter, ordering and limit are untouched.

**Does `check` catch a wrong boundary?** I temporarily changed `<` to `<=` (so trip 900002 at the next midnight
is included). Result: `PASS: R-7, LIMIT 20` but `FAIL: R-7, LIMIT NULL` — the first page looked correct and only
the full-day comparison caught it. The file was restored afterwards.

| Route | Query / active index | Median ms | Range ms | Scan / filter / sort observation | Top-node shared hit / read buffers | Check passes? |
| --- | --- | --- | --- | --- | --- | --- |
| R-7 | Baseline / primary key only | 5.093 | 4.878 – 6.172 | Seq Scan, 119,970 rows removed by filter, Sort of 38 rows | 1007 / 0 | yes |
| R-7 | Rewrite / primary key only | 4.123 | 4.028 – 7.114 | Still Seq Scan, 119,970 removed, Sort; range filter instead of cast; estimate 32–37 vs 38 | 1007 / 0 | yes |
| R-7 | Rewrite / route-only index | 1.383 | 1.299 – 1.519 | Bitmap Heap Scan: 3,337 route rows read from **all 1,001 heap pages**, 3,299 removed, Sort stays | 1011 / 0 | yes |
| R-7 | Rewrite / chosen index | 0.092 | 0.086 – 0.110 | Index Scan only: no filter, no sort, stops after 20 entries | 23 / 0 | yes |
| R-0 | Baseline / primary key only | 9.223 | 8.864 – 9.991 | Seq Scan, 119,017 removed, top-N heapsort of 991 rows | 1007 / 0 | yes |
| R-0 | Rewrite / primary key only | 4.105 | 4.034 – 4.225 | Seq Scan, 119,017 removed, top-N heapsort of 991 rows | 1007 / 0 | yes |
| R-0 | Rewrite / route-only index | 4.102 | 4.081 – 4.131 | **Index ignored**: Seq Scan (route is ~60% of the table), Sort stays | 1007 / 0 | yes |
| R-0 | Rewrite / chosen index | 0.093 | 0.086 – 0.094 | Index Scan only: no filter, no sort, 20 entries | 24 / 0 | yes |

What each step changed in the plan:

1. **Rewrite alone:** same scan, same pages (1,007 buffers) — only the filter got cheaper (R-0 9.2 → 4.1 ms,
   R-7 5.1 → 4.1 ms). It is a prerequisite: with the cast on the column no index on the departure time can be used.
2. **Route-only index:** helps the small route partly (about 3× faster than the plain rewrite) but reads the *same number of heap pages*:
   the fixture spreads each route's trips over every page, so 3,337 matching rows still touch 1,001 pages.
   For R-0 the planner correctly refuses the index. It also does nothing about the sort.
3. **Chosen index:** removes scan filtering and sorting altogether; buffers fall from 1,007 to 23/24.

### The index I chose

```sql
create index trips_route_departure_scheduled_idx
    on lab08.trips (route_id, scheduled_departure_utc, id)
    where status = 'Scheduled';
```

- `route_id` first: equality condition. `scheduled_departure_utc` second: the range on the chosen day **and** the
  primary sort key. `id` third: the tie-breaker of `ORDER BY scheduled_departure_utc, id`, so no sort is needed
  and `LIMIT 20` stops after 20 entries.
- `WHERE status = 'Scheduled'`: matches the query's filter, so cancelled trips (1 in 13) are not indexed at all.

### AI second opinion

Prompt (full text in `docs/ai-prompt.txt`): I gave a separate model (GPT, started as an independent agent
without access to my code or measurements) the original query, the table definition, "only the primary key
exists", the baseline plan of R-7, the workload (R-0 ≈ 60% of rows, R-7 small, inserts/reschedules/cancels
happen) and asked for **exactly one** index with `CREATE INDEX`, the plan parts it should change and its write cost.

Its answer:

```sql
CREATE INDEX trips_scheduled_route_departure_idx
ON lab08.trips (route_id, scheduled_departure_utc, id)
INCLUDE (status)
WHERE status = 'Scheduled';
```

"…can use an ordered index / index-only scan, stop after 20 rows and avoid the sequential scan, almost all
filtering and the separate sort. Cost: extra index work — scheduled inserts add an entry, moving the departure
updates it, cancelling removes it; inserting already-cancelled trips does not touch the index."
(The answer was in Danish; translated and shortened.)

Tested as candidate `ai` (`queries/indexes.sql`), `check` passes for both routes:

| State | R-7 median ms | Buffers (top node) | Plan |
| --- | --- | --- | --- |
| Fresh load (visibility map not yet set) | 0.109 | 24 | Index Only Scan, **Heap Fetches: 20** |
| After `VACUUM` | – | 5 (4–5) | Index Only Scan, Heap Fetches: 0 |
| After one `UPDATE` of that day's 39 rows | – | 44 | Index Only Scan, **Heap Fetches: 39** |
| After `VACUUM` again | – | 5 | Index Only Scan, Heap Fetches: 0 |

(`docs/index-ai-r7.txt`, `docs/index-only-fragility.txt`. While working through the lab I also saw 4–5 buffers /
≈0.05 ms right after a few minutes of idle time, once autovacuum had run; that run was overwritten by the
reproducible one above.)

**Decision:** I **accepted** the key and the `WHERE status = 'Scheduled'` predicate — I had reached the same
shape independently — but **rejected `INCLUDE (status)`**:

- It stores a column that is always `'Scheduled'` in this partial index: 6,384 kB vs. 4,408 kB (**+45%**).
- Its only benefit is an index-only scan, which depends on the visibility map. It is as fast as my index only
  between a `VACUUM` and the next write to those pages; one `UPDATE` made it *worse* (44 buffers) than my
  index (23), and a freshly loaded table shows no gain at all (24 buffers).
- The check that decided it: `check` passes for both, so correctness was not the criterion; the plan and buffer
  comparison above, plus the `UPDATE` experiment, were.

### Keep or remove?

- Index sizes: route-only **832 kB**; chosen index **4,408 kB**; (for reference: non-partial 4,776 kB;
  AI variant 6,384 kB; primary key 2,640 kB — `docs/index-sizes.txt`)
- Index to keep: `trips_route_departure_scheduled_idx` (the partial one).
- One result that supports the decision: top-node buffers 1,007 → 23 (R-7) and 24 (R-0); median 4.1 → 0.09 ms;
  `Sort` and `Filter` disappear from the plan for both the small and the large route.
- One alternative rejected, and why: the **non-partial** `(route_id, scheduled_departure_utc, id)` (4,776 kB).
  Same buffers (23) and the same speed, but it stores cancelled trips, filters `status` after the index
  (`Rows Removed by Filter: 1`) and — see the table below — still pays for every cancellation.
  The route-only index was also rejected: no buffer reduction and unused for R-0.
- What changes when a scheduled departure is inserted, rescheduled or cancelled? Measured on 20,000 trips
  rolled back (`docs/write-cost.txt`, WAL records are exact; WAL bytes also include full-page images after a
  checkpoint and vary between runs; times are within noise of each other):

| Operation (rows) | Primary key only | Route-only | Chosen (partial) | Non-partial | AI (INCLUDE) |
| --- | --- | --- | --- | --- | --- |
| Insert (20,000) WAL records | 40,108 | 60,371 | 60,321 | 60,326 | 60,412 |
| Reschedule (18,462) WAL records | 55,386 | 74,100 | 73,848 | 73,848 | 73,848 |
| Cancel (18,462) WAL records | 55,386 | 74,100 | **55,386** | 73,848 | **55,386** |

  The chosen index adds about one index record per inserted row (+20,213 for 20,000 rows, page splits included) and exactly one per rescheduled row (+18,462), and **nothing** when a
  trip is cancelled (the new row version no longer satisfies the predicate; the old entry is removed later by
  `VACUUM`). The non-partial and route-only indexes add one record per cancellation too. In addition every
  index costs 4.4 MB (chosen) of memory/disk and slows bulk loads (insert WAL +2.0 MB for 20,000 rows). Note that
  the fixture pages are full (no free space), so the primary-key-only baseline already writes new row versions
  on update; with free space on the pages, updating `scheduled_departure_utc` could otherwise be a HOT update
  without index maintenance — that difference is **not** measured here.
- Your AI prompt: `docs/ai-prompt.txt` (quoted above, see the AI second opinion section).
- One AI suggestion accepted, changed or rejected, and the check that decided it: accepted the partial composite key,
  **rejected `INCLUDE (status)`** — decided by the plan/buffer comparison across fresh load, `VACUUM`,
  `UPDATE` and `VACUUM`, plus the +45% size.

## 3. Partitioning

Raw output: `docs/partition-plans.txt` (fresh fixture) and `docs/partition-plans-after-vacuum.txt`
(after `VACUUM` of both validation tables). Both layouts count **40,889** October events and **12** events
for ticket 100; `different_ticket_history_rows` = **0**.

| Read | Plain-table plan | Partitions actually accessed | Same result? |
| --- | --- | --- | --- |
| October count | Fresh load: Seq Scan on `validations_plain`, 765 buffers, 5.2 ms. After `VACUUM`: Index Only Scan on `validations_plain_pkey`, Heap Fetches 0, 198 buffers, 2.8 ms | **Only `validations_oct`** (Seq Scan, 261 buffers, 3.0 ms; 2.8 ms after `VACUUM`). `validations_sep` and `validations_nov` do not appear in the plan (pruned) | yes, 40,889 |
| Ticket 100 history | Seq Scan + Sort, 771 buffers, 3.3 ms | **All three**: `validations_sep` (253), `validations_oct` (261), `validations_nov` (252) under an Append, 766 buffers, 2.7 ms | yes, 12 rows, 0 differences |

- **October report:** the query filters on the partition key with a range that exactly covers October, so the
  planner proves the other two partitions cannot hold matching rows and removes them from the plan (partition
  pruning). That cuts the buffers a full scan needs from 765 to 261. But the plain table has an index that starts
  with `validated_utc`; once the visibility map is set it answers the same count from 198 buffers, as fast as the
  partitioned layout (2.8 ms vs 2.8 ms). Pruning helps most when the alternative is a scan, and a suitable index
  gives the plain table the same effect.
- **Ticket lookup:** `ticket_id` is neither the partition key nor indexed (the primary key starts with
  `validated_utc`). The planner cannot know in which month the ticket's events are, so any partition could hold
  them and all three are scanned, each with a Seq Scan. Total work (766 vs. 765 buffers, 2.7 vs. 3.3 ms) is the same
  as for the plain table, plus Append overhead. Partitioning gives support **no benefit**; an index on `ticket_id`
  (per partition) would help both layouts, but I did not test it because this lab creates no new indexes.

### Would I choose monthly partitions?

- **Reporting alone:** no, not at this size. Pruning saves buffers only if the plain table has no usable
  index; with the `(validated_utc, id)` key the plain table is just as fast (198 vs. 261 buffers).
- **Ticket support:** no. It scans every partition and gets nothing from the layout.
- **Monthly retention:** yes — this is the reason that tips it. `docs/retention.txt` (inside a transaction that
  is rolled back, so the data is unchanged): removing September from the plain table = `DELETE` of 39,570 rows,
  **≈11 ms, 39,570 WAL records / 2.1 MB**, and leaves dead rows and index entries for `VACUUM`. In the monthly
  layout `DETACH PARTITION` (0.54 ms) + `DROP TABLE` (0.38 ms) take **≈0.9 ms** and touch no rows. The gap grows
  with the table (the delete is proportional to the rows, the drop is not). Caveat: this fixture is tiny, so the
  millisecond values are only indicative; the proportional argument is the point.

If the operator must remove old months I would use monthly partitions (and add an index on `ticket_id`); if
not, I would keep the plain table with the index on `validated_utc`.

## Reproduce

```powershell
docker compose up -d --wait postgres-l08
.\lecture08\run_all.ps1          # regenerates everything in lecture08\docs (about 30 s)
```

Individual steps are the commands of the starter README, with `postgres-l08` as service name
(`docker compose exec -T postgres-l08 bash /lab/run.sh check`, `... measure candidate R-7`, etc.) and
`$env:L8_INDEX` replaced by `-e L8_INDEX=<none|route|chosen|full|ai>` for `run.sh indexes`.
