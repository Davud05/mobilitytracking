# MobilityTicketing

Semester project for the MobilityTicketing case. The database is PostgreSQL. The starter schema is the permissive slice published with the lectures. Student work is the migration files, the workload queries, and the notes in `docs/`.

The init scripts are the lecture starter. They are not edited. Constraints and reporting objects are applied afterwards, because the reporting lab has to be able to store a bad duplicate and a status correction before lecture 2's unique constraint exists.

## Layout

| Path | What it is |
| --- | --- |
| `database/postgres/init/` | Starter schema and seed. Loaded only into an empty data directory. |
| `database/postgres/queries/workload.sql` | The three route and trip queries. |
| `database/postgres/migrations/011_ticketing_integrity.sql` | Lecture 2 constraints. |
| `database/postgres/migrations/020_reporting_function.sql` | Revenue function over `payments`. |
| `database/postgres/migrations/021_daily_revenue_trigger.sql` | Incomplete insert-only summary, kept incomplete on purpose. |
| `database/postgres/migrations/022_daily_captured_revenue.sql` | Materialized view, created empty. |
| `database/postgres/queries/base_revenue.sql` | Reference aggregate from the starter. |
| `database/postgres/queries/rebuild_daily_revenue.sql` | Rebuild path for the summary table. |
| `docs/lab.md` | First relational slice: diagram, key decision, assumptions. |
| `docs/integrity-map.md` | Lecture 2 integrity map, traces, and open issues. |
| `docs/reporting.md` | Lecture 3 comparison and recommendation. |
| `docs/assignments/` | The lab texts from the starters. |

## Later lectures (weeks 40-47)

Lectures 1-4 are the Compulsory Assignment 1 material described below. Every later lecture has its own folder, its own database or Compose profile, and a results page. Branch `lectureN` contains lectures 5 to N.

| Lecture (week) | Topic | Work | Results |
| --- | --- | --- | --- |
| 5 (40) | MongoDB read model for direct journeys | [`database/mongodb/lecture05/`](database/mongodb/lecture05/) | [docs/journey-search.md](docs/journey-search.md), [docs/evidence/lecture05/](docs/evidence/lecture05/) |
| 6 (41) | Redis cache-aside, invalidation and a seat counter | [`database/redis/lecture06/`](database/redis/lecture06/), [`database/mongodb/lecture06/`](database/mongodb/lecture06/) | [docs/evidence/lecture06/](docs/evidence/lecture06/README.md) |
| 7 (43) | Route overview with EF Core: read model and command counts | [`lecture07/`](lecture07/), [`database/postgres/lecture07/`](database/postgres/lecture07/) | [docs/design.md](docs/design.md), [docs/evidence/lecture07/](docs/evidence/lecture07/README.md) |
| 8 (44) | Departure search and query optimization | [`lecture08/`](lecture08/README.md) | [lecture08/docs/evidence.md](lecture08/docs/evidence.md), [docs/evidence/lecture08/](docs/evidence/lecture08/README.md) |
| 9 (45) | The last seat: concurrency in PostgreSQL | [`lecture09/`](lecture09/README.md) | [lecture09/docs/evidence.md](lecture09/docs/evidence.md), [docs/evidence/lecture09/](docs/evidence/lecture09/README.md) |
| 10 (46) | MongoDB replica set: did the cancellation get through? | [`lecture10/`](lecture10/README.md) | [lecture10/docs/evidence.md](lecture10/docs/evidence.md), [docs/evidence/lecture10/](docs/evidence/lecture10/README.md) |
| 11 (47) | Object versions in S3 and a report catalogue | [`lecture11/`](lecture11/README.md) | [lecture11/docs/evidence.md](lecture11/docs/evidence.md), [docs/evidence/lecture11/](docs/evidence/lecture11/README.md) |

## Start

Docker Desktop with Compose.

```bash
docker compose down -v
docker compose up -d
```

`down -v` is required when the init scripts should run again. PostgreSQL runs `docker-entrypoint-initdb.d` only while the data directory is empty. The database is `mobility` on `localhost:5432`, user `mobility`, password `mobility`.

From PowerShell, feed a file to `psql` with `cmd`, because PowerShell does not support `<`:

```powershell
cmd /c "docker compose exec -T postgres psql -U mobility -d mobility < database\postgres\queries\workload.sql"
```

## Suggested order

1. Start a clean database and run `workload.sql`. Notes: `docs/lab.md`.
2. Apply `020`, then `021`, then `022`. Run `database/postgres/experiments/reporting_observations.sql`. Notes: `docs/reporting.md`.
3. Start a clean database again. Apply `011_ticketing_integrity.sql`. Run the files in `database/postgres/experiments/constraints_should_fail.sql`, `constraints_extra_should_fail.sql`, and `constraints_should_succeed.sql`. Notes: `docs/integrity-map.md`.
4. Start a clean database again. Follow the run order in `docs/step7.md` for the product identity migration.

# Compulsory Assignment 1 review guide

Submitted commit: branch `step8AI`, work up to `ceee719`. This guide was added on top of it.
Setup and reset instructions: [Start](#start)

## Where to find the work

Lecture 1: model, workload map and queries
- Model and diagram: [docs/lab.md](docs/lab.md#diagram)
- Workload queries: [database/postgres/queries/workload.sql](database/postgres/queries/workload.sql)
- Result: [docs/evidence/workload.txt](docs/evidence/workload.txt)

Lecture 2: constraints and tests
- Constraints: [database/postgres/migrations/011_ticketing_integrity.sql](database/postgres/migrations/011_ticketing_integrity.sql)
- Integrity map, traces and issues: [docs/integrity-map.md](docs/integrity-map.md)
- Tests: [constraints_should_fail.sql](database/postgres/experiments/constraints_should_fail.sql), [constraints_extra_should_fail.sql](database/postgres/experiments/constraints_extra_should_fail.sql), [constraints_should_succeed.sql](database/postgres/experiments/constraints_should_succeed.sql)
- Evidence: [integrity-fail.txt](docs/evidence/integrity-fail.txt), [integrity-extra-fail.txt](docs/evidence/integrity-extra-fail.txt), [integrity-succeed.txt](docs/evidence/integrity-succeed.txt)

Lecture 3: reporting experiment and comparison
- Approaches: [020_reporting_function.sql](database/postgres/migrations/020_reporting_function.sql), [021_daily_revenue_trigger.sql](database/postgres/migrations/021_daily_revenue_trigger.sql), [022_daily_captured_revenue.sql](database/postgres/migrations/022_daily_captured_revenue.sql)
- Experiment: [reporting_observations.sql](database/postgres/experiments/reporting_observations.sql), rebuild path [rebuild_daily_revenue.sql](database/postgres/queries/rebuild_daily_revenue.sql)
- Comparison and decision: [docs/reporting.md](docs/reporting.md)
- Evidence: [docs/evidence/reporting.txt](docs/evidence/reporting.txt)

Lecture 4: migration stages and verification
- Stages: [030_expand_product_identity.sql](database/postgres/migrations/030_expand_product_identity.sql), [031_backfill_ticket_product.sql](database/postgres/migrations/031_backfill_ticket_product.sql), [032_require_ticket_product.sql](database/postgres/migrations/032_require_ticket_product.sql), [033_drop_ticket_product_code.sql](database/postgres/migrations/033_drop_ticket_product_code.sql)
- Old and new application code: [database/postgres/experiments/lecture04/](database/postgres/experiments/lecture04/)
- Verification: [verify.sql](database/postgres/experiments/lecture04/verify.sql), [dependency_check.sql](database/postgres/experiments/lecture04/dependency_check.sql), [view_blocks_drop.sql](database/postgres/experiments/lecture04/view_blocks_drop.sql)
- Run order and notes: [docs/step7.md](docs/step7.md), evidence [docs/evidence/step7.txt](docs/evidence/step7.txt)
- EF Core comparison: [docs/step8.md](docs/step8.md)

## Two decisions worth discussing

### Revenue is read through a function over `payments`

**What we chose:** daily revenue is read through the function `captured_revenue_for_day`. It sums `payments` where `status = 'Captured'` every time it is called. Nothing is stored, so `payments` is the only authority.

**The alternative:** store the total in a second place. We built both versions: a summary table `daily_revenue_by_operator` kept up to date by an insert trigger, and a materialized view `daily_captured_revenue` that is filled by `REFRESH`.

**Why it fits MobilityTicketing:** a payment does not stay the way it was inserted. A failed payment is later captured, a captured payment is refunded, a payment is deleted, and the gateway can send the same capture twice. The trigger only reacts to a new `Captured` insert, so it misses every later change. The materialized view is only correct right after a refresh, and before the first refresh reading it fails. The function reads the current rows, so it is always correct.

**Evidence:** step 04 in [docs/evidence/reporting.txt](docs/evidence/reporting.txt). A 50 DKK payment changes from `Failed` to `Captured`. The function shows City Metro 122.00 across 3 payments. The trigger table still shows 36 across 1. The materialized view raises SQLSTATE `55000`. Full comparison: [docs/reporting.md](docs/reporting.md#decision).

### Product identity is changed in expand, backfill and contract stages

**What we chose:** to move tickets from `product_code` to a new `product_id` in four small migrations instead of one:

1. `030` adds `tickets.product_id` next to `product_code`, with a `NOT VALID` foreign key.
2. `031` copies the product id into every existing ticket. It only touches rows that are still empty, so it can be run again.
3. `032` validates the foreign key and makes `product_id` required.
4. `033` drops `product_code`, without `CASCADE`, and only after [dependency_check.sql](database/postgres/experiments/lecture04/dependency_check.sql) shows that nothing still uses it.

**The alternative:** one migration that drops `product_code` and adds `product_id` in the same step.

**Why it fits MobilityTicketing:** application code that still reads and writes `product_code` keeps running while tickets are sold. With one big migration the old writer and old reader in [lecture04/](database/postgres/experiments/lecture04/) fail as soon as it is applied, because the column is gone. With the staged version old and new code both work from `030` until `032`, and the column is only removed when nothing uses it. Dropping without `CASCADE` means a forgotten view stops the migration instead of being deleted silently.

**Evidence:** [docs/evidence/step7.txt](docs/evidence/step7.txt) shows the readers before and after the drop. [view_blocks_drop.sql](database/postgres/experiments/lecture04/view_blocks_drop.sql) shows that a view using `product_code` makes the drop fail. Run order: [docs/step7.md](docs/step7.md).

## One limitation or open question

**What we do not guarantee:** that a trip cannot be oversold when two people buy at the same time. The check `trips_reserved_seats_valid` only verifies that `reserved_seats <= capacity` on the row being written. Two purchases can both read "1 seat left", both write a legal value, and both commit. Nothing recounts `reserved_seats` against the tickets that actually exist either.

**Evidence:** Issue 1 in [docs/integrity-map.md](docs/integrity-map.md#issue-1). The tests in [constraints_should_fail.sql](database/postgres/experiments/constraints_should_fail.sql) only show that a single write above capacity is rejected.

**What we would check next:** open two sessions that buy the last seat of the same trip at the same time, and record whether both commit. Then repeat it with one conditional update, `set reserved_seats = reserved_seats + 1 where reserved_seats < capacity`, and treat zero updated rows as sold out. We are also unsure when a seat counts as taken: when the payment is authorized, or only when it is `Captured`.

