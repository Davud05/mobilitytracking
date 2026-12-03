# Cloud Storage: evidence

Lab: "Can you reopen the original report?" - the corrected validation export lands at the **same S3 key** as the original.
The workflow in `src/MobilityTicketing.Reports.Application/ReportWorkflow.cs` verifies either report by ID and finishes
publishing after an interrupted write. Nothing else in the starter was changed (the supplied files are byte-identical to the
starter commit; `fixtures/` untouched).

Everything below comes from one scripted run, `run_experiments.sh` (Git Bash; step 0 runs `docker compose down -v` for this
lab's own Compose project only). Raw output and exit status of every command are in `docs/output/NN-name.txt`; the
predictions were written first and are saved unchanged in `docs/predictions.txt`; `docs/output/run-log.txt` is the
timestamped log. Fixtures: v1 = 303 bytes, 3 newlines, sha256 `3a41a3be...4a2f`; v2 = 404 bytes, 4 newlines,
sha256 `545370b3...4641`. Bucket `mobility-archive-lab` with versioning enabled; key
`validation-exports/2026-11-20/validations.jsonl`.

Exit codes of the CLI: `0` Matches, `1` any error/exception, `2` usage, `3` UnknownReport, `4` CatalogueReadFailed,
`5` ReadFailed, `1` for Mismatch (enum value).

## Experiments

| Scenario | Prediction | Command, result and exit status | What changed in the catalogue and bucket? |
| --- | --- | --- | --- |
| Publish the original | `Saved R-001`, exit 0; row with 3 rows, sha of v1 | `report publish R-001 fixtures/validations-v1.jsonl` -> `Saved R-001`, exit 0 (`01a`) | Catalogue row R-001 (row_count 3, no predecessor, version `fae97ba7-ad39-420a-b807-0127ed261b80`). Bucket: one version. Receipt `receipts/R-001.json` written. |
| Interrupt after staging a correction | stage prints a version ID, exit 0, no catalogue row, `verify R-002` -> UnknownReport (3) | `report stage R-002 fixtures/validations-v2.jsonl` -> `4e56b899-f034-415c-ac7d-230c4ed4515d`, exit 0 (`01b`); `report verify R-002` -> `UnknownReport`, exit 3 (`01f`) | Catalogue still holds only R-001 (`01d`). Bucket now has **two versions of the same key**; `4e56b899...` (404 bytes) is `IsLatest=true`, `fae97ba7...` (303 bytes) is not (`01e`). Receipt `R-002.json` records the new version and expected measurements (`01c`). |
| Verify the original after the correction (part of the same stage) | Matches (exact version is read) | `report verify R-001` -> `Matches`, exit 0 (`01g`) | Nothing. The latest object at the key is now the 4-row export, but R-001 reads its own version. |
| Recover with a mismatched receipt | `Mismatch` -> exception, exit 1, catalogue and bucket unchanged | Receipt `R-002.json` with `Sha256` = 64 zeros (`02a`), `report recover R-002 R-001` -> `Recovery of R-002 stopped: verification of version 4e56b899-... returned Mismatch. The catalogue was not changed.`, exit 1 (`02b`) | Catalogue unchanged (only R-001, `02c`); versions unchanged (two, `02d`): recovery never uploads. Backup restored (`02e`, identical to the original). |
| Recover with a nonexistent predecessor | verification passes, INSERT violates the foreign key, exit 1, nothing changes | `report recover R-002 NOPE` -> `23503: insert or update on table "reports" violates foreign key constraint "reports_supersedes_fkey"`, exit 1 (`03a`) | Catalogue unchanged (`03b`), versions unchanged (two, `03c`). The receipt is still intact, so recovery can be repeated. |
| Recover and repeat recovery | both calls `Saved R-002`, exit 0; one row, no new version | `report recover R-002 R-001` -> `Saved R-002`, exit 0 (`03d`); the same again -> `Saved R-002`, exit 0 (`03e`) | Row R-002 (row_count 4, `supersedes = R-001`, version `4e56b899-...`) exists exactly once (`03h`). Versions still two (`03i`). |
| Verify the original after the correction (after recovery) | both Matches | `verify R-001` -> `Matches` (0) (`03f`); `verify R-002` -> `Matches` (0) (`03g`) | Nothing changed: R-001 still resolves to the 3-row version, R-002 to the 4-row version. |
| Verify with object storage stopped | `ReadFailed`, exit 5; after restart `Matches` | `docker compose stop object-store`; `report verify R-001` -> `ReadFailed`, exit **5** (`04b`); after restart (`04c`) `report verify R-001` -> `Matches`, exit 0 (`04d`) | Nothing changed in the catalogue or the bucket; the catalogue read worked, the version read did not. |
| Verify with PostgreSQL stopped (lab step 5) | `CatalogueReadFailed`, exit 4 | `docker compose stop postgres`; `report verify R-001` -> `CatalogueReadFailed`, exit **4** (`05b`); after restart `Matches`, exit 0 (`05d`) | Nothing changed. The object store was healthy, but without the catalogue the version is unknown, so no object read was tried. |
| Own extra 1: recover again with a different predecessor | `ReportConflict`, exit 1, row unchanged | `report recover R-002` (no predecessor) after R-002 was saved with R-001 -> `ReportConflict`, exit 1 (`03j`) | Row R-002 still has `supersedes = R-001` (`03k`): the app refuses to rewrite history; the identical retry (`03e`) succeeds, the different one does not. |
| Own extra 2: failed PUT | stage fails with `Object upload failed.`, an empty receipt stays, retry is refused, recover says `InvalidReceipt` | Store stopped; `report stage R-003 fixtures/validations-v1.jsonl` -> `Object upload failed.`, exit 1 (`06a`); `receipts/R-003.json` has **0 bytes** (`06b`); retry -> `The file '...\receipts\R-003.json' already exists.`, exit 1 (`06c`); `report recover R-003` -> `InvalidReceipt`, exit 1 (`06d`) | No catalogue row, no new object version (still two, `06e`). The empty reservation blocks a second PUT until someone looks. |
| Own extra 3: delete marker on the key (additional check, below) | exact-version verify still Matches | see "An additional check" (`07a`-`07h`) | A delete marker is added, then removed; versions and catalogue end up as before. |

## Version IDs and row counts

| Report | Version ID | Bytes | Rows (newlines) | SHA-256 | Latest at the key? | In the catalogue? |
| --- | --- | --- | --- | --- | --- | --- |
| R-001 (original) | `fae97ba7-ad39-420a-b807-0127ed261b80` | 303 | 3 | `3a41a3be76217883a3790a0c8889e53278575188dd5b61cf85226e6210ba4a2f` | No (after R-002 was staged) | Yes (published first, `supersedes` empty) |
| R-002 (correction) | `4e56b899-f034-415c-ac7d-230c4ed4515d` | 404 | 4 | `545370b304ada29a502c2e9430fe20d36d62f5bf527729220e24bd7fb81c4641` | Yes | Only after `recover` (not after `stage`); `supersedes = R-001` |

Both reports have the **same bucket and key**; only the version ID tells them apart. The catalogue's
`UNIQUE (bucket_name, object_key, version_id)` prevents two report IDs from pointing at the same bytes. The locally computed
hashes and the hashes the app stored are identical (`07a`, `07b`: `get-object` of the latest version and of
`fae97ba7...` hash to the v2 and v1 files). The row count is the number of `\n` bytes; a file whose last line has no newline
would be counted one short, which is acceptable here because the fixtures are newline-terminated and the same function measures
both upload and verification.

## An additional check

**Delete marker on the key.** I ran `s3api delete-object` on the key **without** a version ID (what a naive cleanup or a
user "deleting the report" would do on a versioned bucket) and checked what each kind of read sees (`07a`-`07h`).

- Before: the latest object at the key hashes to the 4-row file (v2); the R-001 version ID hashes to the 3-row file (v1).
  A read without a version ID would therefore have returned the wrong bytes for R-001 even though nothing was wrong.
- After `delete-object` without a version ID: a delete marker `ea617479-b241-4b00-9803-f538087a81c4` becomes the latest
  "version"; both data versions are `IsLatest=false`, no bytes were removed (`07c`, log).
- A plain `get-object` (no version ID) -> `NoSuchKey`, exit 254 (`07d`).
- `report verify R-001` -> `Matches` and `report verify R-002` -> `Matches`, exit 0 (`07e`, `07f`), because the verifier
  always reads the stored bucket, key and version ID, and delete markers never apply to a version-specific read.
- Removing the marker (`delete-object --version-id <marker>`) makes `4e56b899...` the latest version again; `verify R-001`
  -> `Matches` (`07h`).

What it shows: the catalogue's version ID, not the key, is what makes the report reopenable. Anything that works on
"the key" (plain reads, "delete", a lifecycle rule on current versions) is not safe for reports; a delete with a version ID,
or a lifecycle rule for noncurrent versions, would destroy the bytes behind R-001 (it is already a noncurrent version).

## Ownership (lab part 7.1)

```
CLI (Program.cs)
 |-- ReportWorkflow (Application) -- owns the rules: stage / recover / verify
 |      uses interfaces in Ports.cs (owned by Application):
 |        IReportObjectStore  --implemented by-->  S3ReportObjectStore  --> S3: PUT / GET version   (bytes)
 |        IReportCatalogue    --implemented by-->  ReportCatalogue      --> PostgreSQL `reports`   (metadata)
 |        IUploadReceipts     --implemented by-->  UploadReceipts       --> receipts/ID.json       (pending upload)
 |   gap: a PUT can succeed and the catalogue commit can still fail; the receipt bridges that gap
 `-- LocalReportServices (Infrastructure) wires the adapters (CLI -> Infrastructure -> Application references)
```

| What | Where it belongs | Evidence |
| --- | --- | --- |
| Original validation rows | PostgreSQL, operational tables (the source of an export; here the fixtures stand in for them). Corrections happen there, the export is a derived copy (the OLAP/analytical copy of the course reading is separate from the operational store) | `fixtures/*.jsonl`, `database/setup.sql` |
| Export bytes | Object storage, addressed by bucket + key + **version ID**; every PUT creates a new immutable version | `01e` two versions, same key |
| Report metadata (ID, predecessor, expected SHA-256 and row count, bucket, key, version) | PostgreSQL `reports` catalogue row. A report is **published when this row commits** | `01d`, `03h` |
| Pending upload state | Local receipt `receipts/ID.json` (version ID + expected measurements), reserved before the PUT | `01c`, `06b` |

How an API receiving `R-001` finds the three-row export after the correction became current: it looks up the catalogue row
for `R-001` (`FindAsync`), takes the **stored** bucket, key and version ID (`fae97ba7-...`), and reads exactly that
version (`ReadVersionAsync`). It never asks the object store for "the file at the key", which now holds the four-row
export (`07a`). The correction is its own report: `R-002` has `supersedes = R-001`, so a client that wants the current report
follows that link (the report that no other row supersedes), while a client that asks for `R-001` still gets exactly what
`R-001` was (`03f`, `01g`).

## Safe retries (lab part 7.2)

| Failure | What might already exist | What the caller sees | What can safely be retried |
| --- | --- | --- | --- |
| **Failed PUT** (`06a`-`06e`) | Certain: an **empty** receipt (reserved before the PUT). Possible: the object, if the PUT was applied but the response was lost (not the case in my run, the store was down: versions unchanged). No catalogue row. | `Object upload failed.`, exit 1; then `recover` -> `InvalidReceipt`, `stage` retry -> "already exists" | Not another PUT blindly: each PUT on a versioned bucket creates **another version**, so PUT is not idempotent. First list the versions and compare the newest one with the expected bytes/hash; if it is absent, delete the empty reservation and stage again; if present, write the receipt for that version and run `recover`. |
| **Failed catalogue write with a receipt** (`03a`; also PostgreSQL down) | Complete receipt, the exact S3 version, no catalogue row (an attempt inside a transaction is rolled back) | FK error / `CatalogueException`, exit 1 | `recover` (no PUT). It re-reads the receipt, re-verifies the recorded version and tries the catalogue write again; after the failed `NOPE` attempt the correct `recover R-002 R-001` worked (`03d`) and the version count stayed at two (`03i`). |
| **Crash before the receipt is written** | The S3 version (orphan) and an empty or no reservation, depending on whether the crash was before or after `Reserve`. The version ID exists only in S3 now. The state on disk looks the same as the failed-PUT case (`06b`, `06d`). | Process dies / non-zero exit; the next `stage` is refused if a reservation exists, `recover` says `InvalidReceipt` | Not `stage`. Investigate: list versions (`LastModified`, size, ETag), hash the candidate version, write the receipt by hand, then `recover`. The empty receipt exists exactly to force that look before a second PUT. |

Why an identical recovery can succeed twice: `recover` never uploads, and `SaveAsync` does `INSERT ... ON CONFLICT DO NOTHING`
and, when the row already exists, compares it to the intended row; an identical row is a success, so the second call is a no-op
(`03e`; one row, same version, two versions in the bucket, `03h`, `03i`).

`report recover R-002` after it had been saved with `R-001` as predecessor: the existing row differs in `supersedes`
(null vs `R-001`), so the app throws `ReportConflict`, exit 1 (`03j`), and the catalogue row is untouched (`supersedes = R-001`,
`03k`). The app therefore treats "same request again" as success and "different request, same ID" as an error that a person
has to look at.

## Storage decision (lab part 7.3)

**Where to check the caller's right to read.** In the API, before the object store is touched, and against PostgreSQL: the
caller sends a report ID, the API loads the catalogue row for that ID (the row, or an added owner/role column or related
table, is the authority) and checks the caller's permission on that row. Only then does it use the stored bucket, key and
version ID. The client never supplies a bucket, key or version ID, because a key does not identify a report (the same key
holds both reports) and a version ID is unguessable only by accident, not an authorization. The object store credentials stay
in the service; callers get bytes streamed through the API, or a short-lived pre-signed URL for exactly that version after the
check. Unknown report -> not found (exit 3 equivalent); catalogue unreadable -> "cannot decide" (exit 4), which must not become
"allowed" (fail closed).

**What the app's storage identity needs.** `bucket + key + version ID` (all three, as stored in the catalogue row and the
receipt) plus the expected `sha256` and `row_count` to prove the bytes. The key alone is ambiguous (`01e`, `07a`), the
version ID alone does not say where to read.

**How cleanup tells a pending upload from a version still referenced by a published report.** An object version is safe
to delete only if it is neither (a) referenced by a catalogue row `(bucket, key, version_id)` nor (b) referenced by a live
receipt/pending record. In this starter the pending state is a **local** file, which a cleanup job on another machine cannot
see, so in production the pending record needs a shared durable place (a `pending_uploads` table written before the PUT, or
object tags). The job lists versions (the way `list-object-versions` does), subtracts the catalogue's versions and the pending
ones, and deletes only what has been orphaned for longer than a grace period (so an upload that is between PUT and receipt
write is not killed). A plain S3 lifecycle rule cannot do that distinction: "expire noncurrent versions after N days" would
delete the bytes of **R-001** right now (it is noncurrent since R-002 was staged, `01e`) although the catalogue still points at
it. Either report versions are excluded from the rule (tag published versions and filter on the tag, or give each report its own
key/prefix) or the retention is done by the catalogue-aware job; the delete-marker check (`07`) shows the same fragility for
"delete".

## Implementation notes

- `StageAsync`: measure the same `byte[]` that is uploaded (lower-case hex SHA-256 and count of `\n` bytes), `Reserve`, `UploadAsync`,
  reject a blank/`null`/`None` version ID, `WriteAsync`, return the version ID. If the receipt write fails after the PUT the
  exception message includes the version ID so a person can finish by hand.
- `PublishAsync` = `StageAsync` then `RecoverAsync`. `RecoverAsync` reads only the receipt, calls `CheckAsync` and `SaveAsync`
  only on `Matches`, otherwise throws with the result; returns `Saved <id>` after the catalogue write.
- `CheckAsync` reads the **stored** bucket/key/version and maps `ObjectStoreException` to `ReadFailed`;
  `VerifyAsync` maps `CatalogueException` to `CatalogueReadFailed`, a missing row to `UnknownReport`.
- A failed read is never turned into `Mismatch` or `UnknownReport`: with no bytes (or no catalogue row to read) nothing is known
  about whether the bytes changed (`04b`, `05b`). Only a successful read of both pieces that disagree is `Mismatch` (`02b`).
- The lab text mentions an "Saved ID" return value; I return `Saved <reportId>` (e.g. `Saved R-001`).

## Environment notes and limits

- Windows: the starter README says WSL; I used Git Bash, and `lab.sh` produces `/c/...` paths that Docker for Windows cannot
  use, so `lab.win.sh` (not part of the starter) overrides `LAB_ROOT` with `pwd -W` after sourcing the unchanged `lab.sh`.
- One local S3-compatible store (`pgsty/silo`) and one PostgreSQL, one run of the script; version IDs differ per run.
- In `docs/output/06c-stage-R-003-retry.txt` the absolute path of my checkout in the error message was replaced by `<repo>`; nothing else was edited.
- The "crash before the receipt is written" and "PUT applied but response lost" cases were reasoned from the observed
  empty-receipt state (`06b`, `06d`) and not produced by killing the process at that instant.
