// My own extra checks for compareChange (the supplied scripts/check.js stays unchanged).
// Pure function checks; no connection. Run:
//   docker compose exec -T client mongosh --quiet --nodb --file /lab/scripts/my-checks.js
load('/lab/scripts/verify.js');
const expected = {_id: 'CHECK', tripId: 'T102', status: 'Cancelled', sourceVersion: 2};
const cases = [
  ['undefined instead of null', undefined, 'AbsentAtVerification'],
  ['extra unrelated field is ignored', {...expected, note: 'extra'}, 'PresentMatches'],
  ['field order does not matter', {sourceVersion: 2, status: 'Cancelled', tripId: 'T102', _id: 'CHECK'}, 'PresentMatches'],
  ['sourceVersion as Int32', {...expected, sourceVersion: Int32(2)}, 'PresentMatches'],
  ['sourceVersion as Long', {...expected, sourceVersion: Long(2)}, 'PresentMatches'],
  ['sourceVersion as Double 2.0', {...expected, sourceVersion: Double(2)}, 'PresentMatches'],
  ['sourceVersion as string "2"', {...expected, sourceVersion: '2'}, 'PresentConflicts'],
  ['sourceVersion null', {...expected, sourceVersion: null}, 'PresentConflicts'],
  ['sourceVersion 2.5', {...expected, sourceVersion: 2.5}, 'PresentConflicts'],
  ['status case differs', {...expected, status: 'cancelled'}, 'PresentConflicts'],
  ['status with trailing space', {...expected, status: 'Cancelled '}, 'PresentConflicts'],
  ['tripId missing', {_id: 'CHECK', status: 'Cancelled', sourceVersion: 2}, 'PresentConflicts'],
  ['status missing', {_id: 'CHECK', tripId: 'T102', sourceVersion: 2}, 'PresentConflicts'],
  ['_id missing', {tripId: 'T102', status: 'Cancelled', sourceVersion: 2}, 'PresentConflicts'],
  ['_id is an ObjectId', {...expected, _id: ObjectId()}, 'PresentConflicts'],
  ['empty document', {}, 'PresentConflicts'],
  ['array instead of document', [expected], 'PresentConflicts'],
  ['string instead of document', 'CHECK', 'PresentConflicts']
];
let failures = 0;
for (const [name, actual, wanted] of cases) {
  let got;
  try { got = compareChange(actual, expected); } catch (error) { got = 'THREW: ' + error.message; }
  const ok = got === wanted;
  if (!ok) failures++;
  print(JSON.stringify({test: name, outcome: ok ? 'Pass' : 'Fail', wanted, got}));
}
print(JSON.stringify({passed: cases.length - failures, failed: failures}));
if (failures) quit(1);
