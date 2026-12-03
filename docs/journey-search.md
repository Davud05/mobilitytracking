# Journey search in MongoDB

Lecture 5 adds a MongoDB read model for direct journeys between two stops. PostgreSQL stays the source of truth for routes, trips, products, and tickets. Nothing here writes back to PostgreSQL.

The scripts are in `database/mongodb/lecture05/`. The captured output of every task is in `docs/evidence/lecture05/`.

## Running

```powershell
docker compose up -d --wait mongo
docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/reset.js
docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/search.js
```

Replace `search.js` with the script for the task. Every update task starts from `reset.js`, because each one changes the fixture. `reset.js` also removes the documents built by `alternative.js`, so run `alternative.js` again after a reset.

| Task | Script | Evidence |
| --- | --- | --- |
| Schema validator | `validation.js` | `validation.txt` |
| Journey search | `search.js`, `common.js` | `search.txt` |
| Search test cases | `search_tests.js` | `search_tests.txt` |
| Array query bug | `search_bug.js` | `search_bug.txt` |
| Cancel every copy, run twice | `updates.js` | `updates.txt` |
| Inconsistent copy and repair | `updates_inconsistent.js` | `updates_inconsistent.txt` |
| Move the departure | `updates_move.js` | `updates_move.txt` |
| Change the displayed price | `updates_price.js` | `updates_price.txt` |
| Document growth | `growth.js` | `growth.txt` |
| One departure per document | `alternative.js`, `search_tests.js`, `alternative_cancel.js` | `alternative.txt` |

`search_tests.js` exits with code 1 if a case fails. When `journey_search_by_trip` exists it runs every case against both collections and compares the full results field by field.

## Schema validator

Both invalid copies of `LAB05:A` are rejected with code `121`. The error names the failing rule: `departureUtc` has `bsonType: 'date'` and received a string, and `availableSeats` has `minimum: 0` and received `-1`. No invalid document is stored.

The validator checks types, required fields, and value sets. It does not check that `arrivalUtc` is after `departureUtc`, that a `tripId` appears once per document, or that `serviceDate` matches the departure dates.

## Search

`search()` in `common.js` takes `cityId`, `fromStopId`, `toStopId`, `start`, and `end`.

1. `$match` on city and stop pair, plus `$elemMatch` so only documents with at least one scheduled departure in the period are unwound.
2. `$unwind` the departures.
3. `$match` again on the single departure: `status` is `Scheduled` and `start <= departureUtc < end`.
4. `$replaceWith` builds the result in the requested field order.
5. `$sort` by `departureUtc`, then `tripId`.

Blank stop or city IDs, invalid dates, and `end <= start` throw before any query runs.

The first search returns `LAB05-T-OK`, 06:20 to 06:40, 36.00 DKK, 10 seats. All nine cases pass:

| Search | Expected | Result |
| --- | --- | --- |
| Nørreport to Airport, 06:00 to 07:00 | `LAB05-T-OK` | `LAB05-T-OK` |
| End at 06:20 | `[]` | `[]` |
| Start at 06:20 | `LAB05-T-OK` | `LAB05-T-OK` |
| Airport to Nørreport | `LAB05-T-E` | `LAB05-T-E` |
| Same search on 3 October | `LAB05-T-F` | `LAB05-T-F` |
| Destination `STOP-NO-MATCH` | `[]` | `[]` |
| `end` equal to `start` | rejected | `end must be after start` |
| `end` before `start` | rejected | `end must be after start` |
| Empty destination | rejected | `toStopId must be a non-empty string` |

`LAB05-T-EDGE` departs at exactly 07:00 and is excluded because the end is exclusive. `LAB05-T-CANCEL` is inside the period and excluded by its status.

## A query that looks right, but isn't

The broken query puts `departures.status` and `departures.departureUtc` in two separate conditions. It returns `LAB05:A` and `LAB05:B`.

MongoDB evaluates each condition against the array independently, so different elements can satisfy them:

| Departure in `LAB05:B` | Time | Status | Satisfies status | Satisfies time |
| --- | --- | --- | --- | --- |
| `LAB05-T-B1` | 05:55 | Scheduled | yes | no |
| `LAB05-T-B2` | 06:15 | Cancelled | no | yes |

No single departure in `B` is a scheduled departure inside the period, but the document still matches. The fix puts both conditions in one `$elemMatch`, which requires one element to satisfy both. The fixed query returns only `LAB05:A`. `search()` uses the same `$elemMatch`, and filters again after `$unwind`, because `$elemMatch` selects the document but still returns every departure in it.

## Updating duplicated data

`LAB05-T-OK` is stored in `LAB05:A` (to Airport) and `LAB05:C` (to Central).

| Update | matchedCount | modifiedCount |
| --- | --- | --- |
| Cancel every copy | 2 | 2 |
| Same update again | 2 | 0 |
| Cancel in `LAB05:A` only | 1 | 1 |
| Repair with the every-copy update | 2 | 1 |
| Move every copy to 07:05 | 2 | 2 |
| Price to 40.00 for `CPH` and `LINE-M2` | 4 | 4 |

The second run matches two documents because the filter only asks whether the document contains `LAB05-T-OK`. It does not ask whether that departure is still scheduled. Both documents match, the array filter finds the departure, and MongoDB sees that the new value equals the stored value, so nothing is written. The update is idempotent, and `modifiedCount` is the number that tells you whether anything changed.

After cancelling only in `LAB05:A`, the two searches disagree about one trip. Nørreport to Airport returns nothing. Nørreport to Central still returns `LAB05-T-OK` as scheduled, because `LAB05:C` holds its own copy that was never updated. Running the every-copy update repairs it: one more document is modified, and both searches return `[]`.

After the move, 06:00 to 07:00 returns nothing. 07:00 to 08:00 to the Airport returns `LAB05-T-EDGE` at 07:00 and `LAB05-T-OK` at 07:05, and to Central returns `LAB05-T-OK`.

The price update changes `A`, `C`, `E`, and `F`. `B` belongs to another route. `D` has `routeId: 'LINE-M2'` but `cityId: 'LAB-OTHER-CITY'`. A route ID is only unique within a city, so `D` is a different route that happens to share the code, and the filter needs `cityId` as well. The price is the price shown in search. Tickets already sold in PostgreSQL keep the price they were sold at.

Duplication makes each search a single read, but every change to a trip has to reach every copy. Nothing in MongoDB tells you a copy was missed.

## Document growth

| Document | Departures | Bytes |
| --- | --- | --- |
| `LAB05:A` | 4 | 691 |
| `LAB05:GROWTH` | 100 | 12,307 |
| `LAB05:GROWTH` | 1,000 | 123,007 |

Each departure costs about 123 bytes. The 16 MiB document limit would be reached at roughly 136,000 departures. The real problem starts long before that: every search on the stop pair loads the whole array, and every update rewrites a larger document.

Limit it by keeping one document per city, stop pair, and service date, which the fixture's `serviceDate` already supports, and by removing departures once the day has passed. A busy stop pair then holds one day of departures, a few hundred at most.

## One departure per document

`alternative.js` builds `journey_search_by_trip` from the fixture. The `_id` is `cityId:routeId:fromStopId:toStopId:tripId`, so rebuilding produces the same IDs. The collection has 10 documents, and `LAB05-T-OK` appears twice, once per destination.

`searchByTrip()` is a plain `find` on city, stop pair, status, and the departure period, sorted by departure time. All nine cases pass, and the six non-error searches return exactly the same documents as `search()`.

Cancelling `LAB05-T-OK` is `updateMany({ tripId: 'LAB05-T-OK' }, { $set: { status: 'Cancelled' } })`. It matches and modifies 2 documents, the same number as in the first model, but it needs no array filter.

| | `journey_search` | `journey_search_by_trip` |
| --- | --- | --- |
| Search | Aggregation with `$elemMatch`, `$unwind`, a second `$match` | One `find` with a range on `departureUtc` |
| Array query mistake | Possible, as `search_bug.js` shows | Not possible, there is no array |
| Duplicated per trip | One copy per stop pair the trip serves | The same: one copy per stop pair |
| Duplicated per journey | City, route, stops, and price once per document | Repeated on every departure |
| Cancel a trip | `arrayFilters` on every document holding the trip | `updateMany` on `tripId` |
| Change a route price | 4 documents in the fixture | 7 documents in the fixture |
| Growth | One document grows with every departure | Document size is fixed, the number of documents grows |

## Decision

We would continue with `journey_search_by_trip`.

The search a passenger runs is a range over departure times for one stop pair, and in this model that is one indexed `find`. The array version needed `$elemMatch` to be correct, and the broken version still looked right and returned plausible documents. Each document has a fixed size, so the growth question disappears. A trip change is an ordinary update by `tripId`.

The cost is more duplication of route-level data. A price change touches 7 documents instead of 4, and city, route, and stops are stored with every departure. Both models still store a trip once per stop pair, so splitting the documents does not remove the need to update every copy.

The next step is a compound index on `cityId`, `fromStopId`, `toStopId`, `departureUtc`, which is not created yet. Still open: how changes in PostgreSQL reach these documents, and how fresh `availableSeats` has to be for a passenger to trust it.

The Redis cache in front of the search query (lecture 6) is documented in [docs/evidence/lecture06/README.md](evidence/lecture06/README.md).
