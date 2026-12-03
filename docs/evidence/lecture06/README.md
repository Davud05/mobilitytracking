# Lecture 6: caching journey search with Redis

PostgreSQL stays the source of truth. MongoDB `journey_search` is the read model from lecture 5. Redis sits in front of the MongoDB query as a disposable cache: persistence is off (`--save "" --appendonly no`), so a Redis restart empties it, and nothing in it may be the only copy of anything.

## How to run

```powershell
docker compose up -d mongo redis
docker compose exec -T redis redis-cli PING                                   # PONG
docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/reset.js
dotnet run --project database/redis/lecture06/CacheLab -- search morning      # cached search
.\database\redis\lecture06\run_lab.ps1 -Section 4,5                           # re-record chosen sections
```

`CacheLab` commands: `search [morning|evening] [--ttl 20] [--uncached]`, `key-tests`, `incomplete-key`, `concurrent [--requests 10] [--delay 200] [--coalesce]`. Every key is prefixed `LAB06` and removed with `DEL`; `FLUSHALL` is never used.

| File in `database/redis/lecture06/` | Purpose |
| --- | --- |
| `CacheLab/MongoJourneySearch.cs`, `CacheLab.csproj` | The uncached query, unchanged from the starter |
| `CacheLab/CacheKey.cs` | Key function and input checks |
| `CacheLab/CachedJourneySearch.cs` | Cache-aside wrapper, cache format, validation, failure handling |
| `CacheLab/Program.cs` | The commands above |
| `decrement_if_positive.lua` | Atomic seat decrement |
| `run_lab.ps1` | Runs every experiment and writes the evidence files |
| `database/mongodb/lecture06/cancel_trip.js` | Cancels every copy of `LAB05-T-OK` (must live under `database/mongodb`, the folder the Mongo container mounts) |

| Evidence file | Section |
| --- | --- |
| [01-expiry-basics.txt](01-expiry-basics.txt) | 1. Value with an expiry |
| [02-uncached-search.txt](02-uncached-search.txt) | 2. Last week's search, no cache |
| [03-cache-keys.txt](03-cache-keys.txt) | 3. Incomplete key, key function and checks |
| [04-cache-aside-tests.txt](04-cache-aside-tests.txt) | 4. Cache-aside tests, cache format, bad values |
| [05-invalidation.txt](05-invalidation.txt) | 5. Cancelling a cached departure, and the race |
| [06-outages.txt](06-outages.txt) | 6. Redis and MongoDB outages |
| [06-outages-before-failfast.txt](06-outages-before-failfast.txt) | 6. Same run before the fail-fast fix |
| [07-concurrent-searches.txt](07-concurrent-searches.txt) | 7. Ten searches at once |
| [08-seat-counter.txt](08-seat-counter.txt) | 8. Seat counter and Lua script |
| [09-redis-contents.txt](09-redis-contents.txt) | 9. What lives in Redis |

## 1. A value with an expiry

`SET stop:LAB06:STOP-NORREPORT "Norreport" EX 20` stores value and expiry in one command. `TTL` read 19, then 13 after six seconds. After 21 seconds `GET` returned `(nil)` and `TTL` returned `-2`, which means "the key does not exist". Expiry deletes the key; Redis keeps no trace of it.

## 2. Last week's search, uncached

With the fixture reset, CPH / `STOP-NORREPORT` / `STOP-AIRPORT`, 2 Oct 2026 06:00-07:00 UTC returns only `LAB05-T-OK` with one MongoDB call, and the 18:00-19:00 window returns `[]`. The starter query was already correct, so nothing needed fixing before adding the cache.

## 3. Cache keys

**Incomplete key.** `search:LAB06:CPH:STOP-NORREPORT:STOP-AIRPORT` has no start, no end and no version. I stored the morning result under it, then ran the evening search uncached (`[]`), then read the key: Redis still held the morning result. The evening search would have been handed the morning departure, because both searches map to the same key. A key must contain every input that changes the answer.

**Key function.** `search:LAB06:v2:<city>:<origin>:<destination>:<start>:<end>`.

- Each ID goes through `Uri.EscapeDataString`, so the separator `:` inside an ID cannot blur two parts together. IDs stay case-sensitive.
- Both times are written as UTC in one fixed text form, so `06:00Z` and `08:00+02:00` give the same key.
- `v2` is the format version. Changing the cached value's shape means bumping it, so old entries are never read as the new format.
- Empty IDs and `end <= start` throw `ArgumentException` before Redis or MongoDB is touched.

| Check | Result |
| --- | --- |
| Morning vs evening window | different keys |
| Origin and destination swapped | different keys |
| Same instant as `06:00Z` and `08:00+02:00` | same key |
| Stops `A:B` / `C` vs `A` / `B:C` | different keys (`A%3AB` vs `B%3AC`) |
| `cph` vs `CPH` | different keys |
| Empty origin, empty city, end = start, end < start | rejected |

## 4. Cache-aside and the cached format

`CachedJourneySearch.Search` validates the request, builds the key, reads Redis with plain `GET` (reading never renews the expiry: TTL went 20, then 19), and on anything other than a usable entry queries MongoDB and writes the result with `SET ... EX`. It prints one of `hit`, `miss`, `invalid`, `cache unavailable`.

Stored value: `{"schemaVersion":2,"cachedAtUtc":"...","items":[...]}`. A cached entry counts as a hit only if it parses as JSON, has `schemaVersion` 2, has a parseable `cachedAtUtc`, and every item is a complete journey (required fields present, non-empty IDs, non-negative seats and price) for the same city, origin and destination with a departure inside the requested window. Anything else is `invalid`, treated like a miss, and overwritten by the fresh MongoDB result.

| Test | Cache | Data source | Trip IDs | MongoDB calls | Elapsed |
| --- | --- | --- | --- | --- | --- |
| A. First search, empty cache | miss | MongoDB | `LAB05-T-OK` | 1 | 46 ms |
| B. Same search within 20 s | hit | Redis | `LAB05-T-OK` | 0 | 19 ms |
| C. After expiry (`TTL` = -2) | miss | MongoDB | `LAB05-T-OK` | 1 | 46 ms |
| D. Bad value under the key (5 variants) | invalid | MongoDB | `LAB05-T-OK` | 1 | 46-50 ms |
| Evening search, first / second | miss / hit | MongoDB / Redis | none | 1 / 0 | 41 / 7 ms |

Key for all rows except the last: `search:LAB06:v2:CPH:STOP-NORREPORT:STOP-AIRPORT:2026-10-02T06:00:00.0000000Z:2026-10-02T07:00:00.0000000Z`. The five bad values in D were: not JSON, `schemaVersion` 1, no `items`, no timestamp, and an item missing fields. All were rejected as `invalid`, and the next search was a `hit` on the repaired entry.

Two honest observations. An empty result is cached too, so "no departures" is not re-queried either. And validation checks shape, not truth: a well-formed entry with `items: []` is accepted as a `hit` and returns nothing (last case in the evidence). Timings are single local runs against six documents, so the gain is mostly less load on MongoDB, not a big latency win.

## 5. Cancelling a cached departure

| Step | Search returns |
| --- | --- |
| Cache the morning search (5 min) | `LAB05-T-OK` |
| Cancel the trip in MongoDB (2 documents matched and modified) | uncached search returns `[]` |
| Search again, entry still in Redis | `hit`, still `LAB05-T-OK` |
| `DEL` the key, search again | `miss`, `[]` |

Before the `DEL` the passenger sees a departure that no longer runs, for as long as the entry lives. After the `DEL` the next search rebuilds the entry and shows the cancellation. The order matters: delete the key after the MongoDB update has committed, otherwise a search between the two steps caches the old state again.

**A DEL does not close the race.** I reproduced it: a search read MongoDB (trip still scheduled) and was held for 8 seconds before its Redis write. During that wait the trip was cancelled and the key deleted (`DEL` returned 0, there was nothing to delete yet). Then the slow search wrote its old answer with a 300 s expiry. Afterwards MongoDB returned `[]` while Redis returned `LAB05-T-OK` as a `hit`. A reader that fetched before the change can write after the invalidation. Possible fixes, not implemented: short expiries so the damage is bounded, or a version number in the key that cancellations increment, so a late write lands on a key nobody reads.

Search keys carry arbitrary time windows, so a cancellation cannot list every affected key. That is another reason the expiry, not invalidation, is the real safety net for search results.

## 6. Redis and MongoDB outages

| Situation | Behaviour | Measured |
| --- | --- | --- |
| Redis down, MongoDB up | `cache unavailable`, answer from MongoDB, write skipped | 31 ms per search, plus 525-530 ms one-off connection attempt at start |
| Redis and MongoDB down | `search error`, exit code 2, no JSON array printed | 2021 ms (MongoDB server selection timeout of 2 s) |
| MongoDB down, Redis has the entry | `hit` | 18 ms, MongoDB not contacted |
| MongoDB down, Redis has no entry | `search error`, exit code 2 | 2022 ms |
| Empty ID or `end <= start` | `rejected`, exit code 1 | MongoDB calls: 0, no wait |

A failed search is never turned into `[]`: an empty list means "no departures", and a passenger would read an outage as a fact.

**The configured timeout was not the wait.** I first set `AsyncTimeout` to 500 ms and measured 5040 ms and 5028 ms per search with Redis down (7035 ms with both down), see [06-outages-before-failfast.txt](06-outages-before-failfast.txt). The command waited in the library's queue for a connection that never came, about 5 s, which matches the library's default timeout, so my 500 ms setting did not bound it. Setting `BacklogPolicy = BacklogPolicy.FailFast` made the command fail at once: 31 ms. I did not investigate why the 500 ms setting had no effect. The 525-530 ms at start is the connection attempt (`ConnectTimeout` 500 ms) and in a long-running service is paid once, not per search. A write failing after a successful MongoDB read is handled (result returned, `cache write failed` logged) but was not provoked separately here, because a stopped Redis already fails the read first.

After restart Redis was empty (`miss`, then `hit`), as expected with persistence off.

## 7. Ten searches at once

With a 200 ms delay before each MongoDB query, ten simultaneous identical searches on an empty cache:

| Run | Batch 1 | Batch 2 (immediately after) |
| --- | --- | --- |
| No protection | 10 MongoDB calls, all `miss`, 284 ms | 0 calls, all `hit`, 7 ms |
| Concurrent misses share one lookup | 1 MongoDB call, all `miss`, 251 ms | 0 calls, all `hit`, 6 ms |

All ten read Redis before any of them had written, because the first MongoDB answer takes at least 200 ms. "Read, then fill if missing" is not atomic, so all ten miss and all ten query MongoDB. This is a cache stampede. For a popular key it happens every time the entry expires. The in-process fix (`--coalesce`: callers for one key wait for one shared lookup) only works inside one process. Several application instances would still send one query each, and would need a cross-instance lock such as `SET ... NX PX`, or serving the old value while one caller refreshes it.

## 8. Seat counter

Counters loaded from PostgreSQL (`capacity - reserved_seats`): `availability:LAB06:TRIP-M2-20260429-0800` = 118 and `...-1200` = 120.

**Missing is not zero.** `GET` on a stored `0` returns `"0"` and `EXISTS` says 1. `GET` on a key that was never loaded returns `(nil)` and `EXISTS` says 0. A stored zero means "sold out, reject". A missing key means "Redis does not know, ask PostgreSQL". Since Redis starts empty after every restart, treating missing as zero would show every trip as sold out after a restart.

**The script** (`decrement_if_positive.lua`) checks and decrements in one atomic step, so two clients cannot both take the last seat between the check and the `DECR`. On a counter with one seat: first run returned 0 (seat taken, none left), second returned -1 (nothing to take), stored value stays 0. A stored zero also returns -1. A missing key returns the error `availability unknown`, not a number.

**A counter is not a ticket.** Nothing here created a ticket, took a payment or touched PostgreSQL: the trips and the `tickets` row count are identical before and after (`reserved_seats` 2 and 0, 3 tickets). If `DECR` succeeds but the PostgreSQL insert fails, seats are lost from the counter until it expires or is reloaded. If PostgreSQL succeeds and Redis is not updated, the counter shows seats that no longer exist. The authority must stay PostgreSQL's guarded update, as in lectures 2 and 3. Redis can only be a fast gate or a display value in front of it.

## 9. What belongs in Redis

One value of each kind was copied from its real source and removed again ([09-redis-contents.txt](09-redis-contents.txt)).

| Kind | Key | Value | Source of truth | Expiry | Updated or deleted by | If Redis has no usable copy |
| --- | --- | --- | --- | --- | --- | --- |
| Journey search result | `search:LAB06:v2:CPH:...:<start>:<end>` | cache envelope | MongoDB `journey_search`, derived from PostgreSQL | 60 s | expiry; `DEL` of exact keys when known | query MongoDB, else search error |
| Route information | `route:LAB06:CPH:LINE-M2` | route row as JSON | PostgreSQL `routes` | 24 h | code that edits a route deletes the key after the commit | read PostgreSQL, store again |
| Stop name | `stop:LAB06:STOP-AIRPORT` | `Copenhagen Airport` | PostgreSQL `stops` | 24 h | code that renames a stop deletes the key after the commit | read PostgreSQL, store again |
| Trip availability | `availability:LAB06:TRIP-M2-20260429-0800` | `118` | PostgreSQL `trips` | 60 s | after each purchase or cancellation, set the fresh number or delete the key | compute from PostgreSQL |

Route and stop data change rarely and a stale value is harmless, so a long expiry fits. Availability and search results are the opposite: a stale value shows a seat that is gone or a trip that was cancelled, so they get short expiries. Whatever the cache says, PostgreSQL decides at purchase.

**Expiry I would try for journey search: 60 seconds.** It is long enough that repeated searches on a busy route share one MongoDB query, and short enough that a cancellation or a sold-out trip is wrong for at most a minute. A result can still be out of date through a cancellation or sale in the last minute, through the in-flight write race in section 5, or through a well-formed entry with wrong content (section 4).

**Do two passengers searching a minute apart share an entry?** Only if city, both stops and both window times are exactly equal, because the key holds the full start and end instants. If the app uses "now" as the start, a minute later gives a different key, so they do not share. Even with an identical window, a 20 s expiry is gone after a minute, and a 60 s one is borderline. To raise the hit rate, round the window to buckets (for example 5 minutes), cache the bucket, and filter the departures after reading, at the cost of larger cached values.
