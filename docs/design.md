# Design decision: route overview (lecture 7)

## Sketch

```text
Tables                                          Paths
------                                          -----
routes (id PK, short_name)                      Live board    ReadOverview  -> LiveBoardQuery     -> routes, trips
   1                                            Saved plan    ReadSnapshot  -> PublishedPlanQuery -> published_plans, published_plan_routes
   n                                            Cancel        CancelTrip    -> CancelTripCommand  -> trips (row lock)
trips (id PK, route_id FK, scheduled_departure_utc,   Rename        RenameRoute   -> RenameRouteCommand -> routes
       status 'Scheduled'|'Cancelled')           Book          BookTrip      -> BookTripCommand    -> bookings, trips (row lock)
   1                                            Publish       PublishSnapshot -> PublishSnapshotCommand
   n                                                            reads the board with LiveBoardQuery,
bookings (request_id PK, trip_id FK, booked_at_utc)             writes published_plans + published_plan_routes

published_plans (id PK, window_from_utc, window_to_utc, published_at_utc)
   1
   n   (no foreign key to routes: a plan is a copy)
published_plan_routes (plan_id FK, route_id, route_name, scheduled_trip_count,
                       next_departure_utc NULL, PK (plan_id, route_id))
```

Queries only read and never write. Commands write through `DatabaseSession.WriteAsync`, which owns the transaction. The SQL for the plan tables is in `database/postgres/lecture07/03-read-model.sql`.

## Two designs

**Design A (chosen).** The live board is calculated from `routes` and `trips` on every read, in one aggregate query. A published plan is a copy of the displayed rows, saved once.

**Design B.** A current-summary table that every write keeps up to date, with the board read from it.

**Why A.** The board accepts any window up to 24 hours, to the microsecond. A summary would need one row set per window, and every cancellation would have to update each window that contains the trip. A rename would have to be copied into all of them, and a missed update leaves the board silently wrong. In A, a cancellation changes one `trips` row and a rename one `routes` row, and the next read shows both. The price is that the aggregate runs on every read: 32 ms for 200 routes and 100,000 trips, one command. If that becomes too slow, cache the result as in lecture 6 instead of keeping a second copy in the database. A saved plan must not follow later changes, so it is copied, not computed.

| Question | Design A (chosen) | Design B |
| --- | --- | --- |
| What does a cancellation update? | `trips.status` of one row | the trip, and the summary rows of every window that contains it |
| What does a rename update? | `routes.short_name` of one row | the route, and its name in every summary row |
| Another time window | another parameter, nothing stored | another set of summary rows to build and maintain |
| Keeping an earlier plan | plan rows are a copy with no link to `routes` or `trips` | the plan would have to be copied out of the summary anyway |
| Risk | read cost grows with the data | summary drifts from `trips` |

## Live query: lazy loading, eager loading or projection

| Approach | Executed reads | Columns loaded | Objects created |
| --- | --- | --- | --- |
| Lazy loading (baseline, measured) | 1 + one per route: 5, and 201 at 200 routes | every column of every route and of every trip of every route, whether or not it is in the window | all routes and all trips, tracked: 4 + 9, and 200 + 100,000 |
| Eager `Include(r => r.Trips)` (analysis, not measured) | 1 joined command, or 2 with a split query | the same columns, with the route columns repeated on every trip row | all routes and all trips again. A filtered include loads only trips in the window, which is about half the trips in the large fixture, but they are still entities |
| Projection to `RouteOverviewDto` (chosen, measured) | 1 | four values per route: id, name, count, earliest departure | 200 DTOs, 0 `Route`, 0 `Trip` |

Eager loading fixes the number of round trips but not the amount of data. Only the projection lets PostgreSQL do the counting, so the application receives what it shows.

## Where the rules live

- **Booking rules** are in `BookTripCommand`, not in the board and not in a snapshot. A screen can be old, so the command decides from the current trip row.
- **Retries** use the ID the caller already has. For booking it is the request ID, the primary key of `bookings`. For publishing it is the plan ID, the primary key of `published_plans`. The same ID is the transaction's advisory-lock key, so retries run one after another and the second one finds the first one's row.
- **Transaction boundaries** are marked in the comments of each command class.

| Command | One transaction | Locks |
| --- | --- | --- |
| Book | lock request ID, look the request up, lock trip row, check status, insert booking, commit | advisory lock `request:<id>`, row lock on the trip |
| Cancel | lock trip row, check status, update, commit | advisory lock `trip:<id>`, row lock on the trip |
| Rename | one `UPDATE` on the route | advisory lock `route:<id>` |
| Publish | lock plan ID, check existing plan, read board, insert header and rows, run the `BeforePublishCommit` hook, commit | advisory lock `snapshot:<id>` |

Booking and cancellation both take the row lock on the same trip, so they are strictly ordered: either the booking sees `Cancelled` and is rejected, or it commits first and the cancellation follows. A booking looks up its request ID before it checks the trip, so a retry after a later cancellation returns the original receipt instead of `Cancelled`. If publication fails anywhere, including in the hook, the whole transaction rolls back, so no half-written plan is left and the same ID can be published again.
