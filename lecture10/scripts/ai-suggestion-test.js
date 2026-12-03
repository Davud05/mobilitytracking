// Tests the AI second-opinion suggestion: "reject documents that carry extra, unexpected fields".
// Pure function test, no database access. Run:
//   docker compose exec -T client mongosh --quiet --nodb --file /lab/scripts/ai-suggestion-test.js
//
// Prediction written BEFORE running (see docs/evidence.md):
//   current compareChange        -> PresentMatches for every document with the four correct fields
//   suggested stricter variant   -> PresentConflicts for every document with any extra field
load('/lab/scripts/verify.js');

const KNOWN = ['_id', 'tripId', 'status', 'sourceVersion'];
function strictCompareChange(actual, expected) {
  const base = compareChange(actual, expected);
  if (base !== 'PresentMatches') return base;
  return Object.keys(actual).some((key) => !KNOWN.includes(key)) ? 'PresentConflicts' : 'PresentMatches';
}

const expected = {_id: 'ACK-ALL', tripId: 'T102', status: 'Cancelled', sourceVersion: 2};
const cases = [
  ['exact four fields (what the lab writes)', {...expected}],
  ['AI input: extra field reverted:true', {...expected, reverted: true}],
  ['harmless metadata field (ingestedAt)', {...expected, ingestedAt: new Date(0)}],
  ['extra field AND wrong status', {...expected, status: 'Scheduled', reverted: true}],
  ['no document', null]
];
for (const [name, actual] of cases) {
  print(JSON.stringify({
    test: name,
    current: compareChange(actual, expected),
    suggestedStrict: strictCompareChange(actual, expected)
  }));
}
