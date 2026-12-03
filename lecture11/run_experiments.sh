#!/usr/bin/env bash
# Reproduces every experiment of lecture 11 (lab step 6 plus my own extras).
# Run from this folder in Git Bash:   bash run_experiments.sh
#
# Step 0 runs `docker compose down -v` for THIS lab's Compose project only (mobility-storage-lab): it erases the
# lab's PostgreSQL and object-store volumes and the local receipts/ folder so every run starts from nothing.
# Raw output of every command (with its exit status) is written to docs/output/NN-name.txt.
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
source ./lab.win.sh
export DOTNET_NOLOGO=1 DOTNET_CLI_TELEMETRY_OPTOUT=1
# Same as lab.sh `s3`, only without Docker's "Container ... Creating" progress lines in the saved output.
s3() { lab_compose --progress quiet run --rm -T aws "$@"; }

OUT=docs/output
rm -rf "$OUT" && mkdir -p "$OUT"
LOG="$OUT/run-log.txt"
log() { echo "$(date +%H:%M:%S) $*" | tee -a "$LOG"; }

# step NAME COMMAND...   saves "$ command", its output and "[exit N]" in docs/output/NAME.txt
step() {
    local name=$1 rc; shift
    { echo "\$ $*"; "$@"; rc=$?; echo "[exit $rc]"; } > "$OUT/$name.txt" 2>&1
    log "$name  $*  -> exit $rc"
    LAST_RC=$rc
}

wait_s3() { for _ in $(seq 1 40); do s3 s3api list-buckets >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
wait_sql() { for _ in $(seq 1 40); do sql -c 'select 1' >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
versions() { s3 s3api list-object-versions --bucket "$LAB_BUCKET" --prefix "$LAB_KEY"; }
# compact summary (newest first): VersionId  IsLatest  Size
vsum() {
    log "  versions at key (newest first): $(s3 s3api list-object-versions --bucket "$LAB_BUCKET" --prefix "$LAB_KEY" \
        --query 'Versions[].[VersionId,IsLatest,Size]' --output text 2>&1 | tr '\t\n' ' ;' )"
    log "  delete markers: $(s3 s3api list-object-versions --bucket "$LAB_BUCKET" --prefix "$LAB_KEY" \
        --query 'DeleteMarkers[].[VersionId,IsLatest]' --output text 2>&1 | tr '\t\n' ' ;' )"
}
receipt_version() { sed -E 's/.*"VersionId":"([^"]*)".*/\1/' "receipts/$1.json"; }

log "== 0. clean start"
lab_compose --progress quiet down -v >/dev/null 2>&1
rm -rf receipts
lab_compose --progress quiet up -d --wait postgres object-store >/dev/null 2>&1
wait_s3 || { log "object store did not come up"; exit 1; }
wait_sql || { log "postgres did not come up"; exit 1; }
step 00a-create-bucket s3 s3api create-bucket --bucket "$LAB_BUCKET"
step 00b-enable-versioning s3 s3api put-bucket-versioning --bucket "$LAB_BUCKET" --versioning-configuration Status=Enabled
step 00c-get-versioning s3 s3api get-bucket-versioning --bucket "$LAB_BUCKET"
step 00d-build dotnet build src/MobilityTicketing.Reports -nologo -v q

log "== 1. publish the original, stage the correction"
step 01a-publish-R-001 report publish R-001 fixtures/validations-v1.jsonl
step 01b-stage-R-002 report stage R-002 fixtures/validations-v2.jsonl
step 01c-receipts bash -c 'for f in receipts/*.json; do echo "$f: $(cat "$f")"; done'
step 01d-show-reports show_reports
step 01e-versions versions
vsum
step 01f-verify-R-002 report verify R-002
step 01g-verify-R-001-after-staging-v2 report verify R-001
V1=$(receipt_version R-001); V2=$(receipt_version R-002)
log "R-001 version = $V1 ; R-002 version = $V2"

log "== 2. recover with a mismatched receipt"
cp receipts/R-002.json "$OUT/receipt-R-002.original.json"
sed -E -i 's/"Sha256":"[0-9a-f]{64}"/"Sha256":"0000000000000000000000000000000000000000000000000000000000000000"/' receipts/R-002.json
step 02a-tampered-receipt cat receipts/R-002.json
step 02b-recover-mismatch report recover R-002 R-001
step 02c-show-reports show_reports
step 02d-versions versions
vsum
cp "$OUT/receipt-R-002.original.json" receipts/R-002.json
step 02e-restored-receipt cat receipts/R-002.json

log "== 3. recover with a nonexistent predecessor, then recover and repeat"
step 03a-recover-nonexistent-predecessor report recover R-002 NOPE
step 03b-show-reports show_reports
step 03c-versions versions
vsum
step 03d-recover-R-002-first report recover R-002 R-001
step 03e-recover-R-002-repeat report recover R-002 R-001
step 03f-verify-R-001 report verify R-001
step 03g-verify-R-002 report verify R-002
step 03h-show-reports show_reports
step 03i-versions versions
vsum
step 03j-recover-R-002-without-predecessor report recover R-002
step 03k-R-002-row sql -c "SELECT report_id, supersedes, version_id, row_count FROM reports WHERE report_id = 'R-002';"

log "== 4. object store stopped"
step 04a-stop-object-store lab_compose --progress quiet stop object-store
step 04b-verify-R-001-store-down report verify R-001
step 04c-start-object-store lab_compose --progress quiet start object-store
wait_s3 && log "object store answers again"
step 04d-verify-R-001-store-back report verify R-001

log "== 5. PostgreSQL stopped"
step 05a-stop-postgres lab_compose --progress quiet stop postgres
step 05b-verify-R-001-postgres-down report verify R-001
step 05c-start-postgres lab_compose --progress quiet start postgres
wait_sql && log "postgres answers again"
step 05d-verify-R-001-postgres-back report verify R-001
step 05e-show-reports show_reports

log "== 6. own extras"
log "-- 6a. failed PUT: object store stopped during stage"
lab_compose --progress quiet stop object-store >/dev/null 2>&1
step 06a-stage-R-003-store-down report stage R-003 fixtures/validations-v1.jsonl
step 06b-receipt-R-003-state bash -c 'ls -l receipts/R-003.json; echo "size=$(wc -c < receipts/R-003.json) bytes"'
lab_compose --progress quiet start object-store >/dev/null 2>&1
wait_s3
step 06c-stage-R-003-retry report stage R-003 fixtures/validations-v1.jsonl
step 06d-recover-R-003-empty-receipt report recover R-003
step 06e-versions-after-failed-put versions
vsum

log "-- 6b. additional check: delete marker on the key"
step 07a-get-latest-before-marker s3 s3api get-object --bucket "$LAB_BUCKET" --key "$LAB_KEY" /work/docs/output/latest-before.bin
log "  sha256 of latest object before marker : $(sha256sum "$OUT/latest-before.bin" | cut -d' ' -f1)  (v2 file: $(sha256sum fixtures/validations-v2.jsonl | cut -d' ' -f1))"
step 07b-get-v1-by-version-id s3 s3api get-object --bucket "$LAB_BUCKET" --key "$LAB_KEY" --version-id "$V1" /work/docs/output/v1-by-version.bin
log "  sha256 of R-001 version               : $(sha256sum "$OUT/v1-by-version.bin" | cut -d' ' -f1)  (v1 file: $(sha256sum fixtures/validations-v1.jsonl | cut -d' ' -f1))"
step 07c-delete-without-version-id s3 s3api delete-object --bucket "$LAB_BUCKET" --key "$LAB_KEY"
MARKER=$(sed -nE 's/.*"VersionId": *"([^"]+)".*/\1/p' "$OUT/07c-delete-without-version-id.txt")
log "  delete marker version = $MARKER"
vsum
step 07d-get-latest-with-marker s3 s3api get-object --bucket "$LAB_BUCKET" --key "$LAB_KEY" /work/docs/output/latest-marker.bin
step 07e-verify-R-001-with-marker report verify R-001
step 07f-verify-R-002-with-marker report verify R-002
step 07g-remove-marker s3 s3api delete-object --bucket "$LAB_BUCKET" --key "$LAB_KEY" --version-id "$MARKER"
vsum
step 07h-verify-R-001-after-marker-removed report verify R-001
rm -f "$OUT"/*.bin

log "== done"
step 08a-final-reports show_reports
step 08b-final-ps lab_compose --progress quiet ps
