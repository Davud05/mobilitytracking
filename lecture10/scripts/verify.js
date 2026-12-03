// Compares ONE successful read with the change the application meant to store.
//   actual   : the document returned by a successful query, or null if the query returned nothing
//   expected : { _id, tripId, status, sourceVersion }
//
// Returns exactly one of:
//   AbsentAtVerification  this successful query returned no document. It says nothing about earlier or
//                         later moments, and a FAILED read never reaches this function (the runner reports
//                         UnknownReadFailure for it), so "no answer" can never be mistaken for "not found".
//   PresentMatches        a document exists and all four fields equal the expected ones
//   PresentConflicts      a document exists but at least one field differs or is missing
//
// No database access, retries or writes here.
const CHANGE_FIELDS = ['_id', 'tripId', 'status', 'sourceVersion'];

// Numbers may arrive as plain JS numbers, Int32/Double wrappers or Long (64-bit); compare their numeric
// value, but never treat a string such as "2" as the number 2.
function numericValue(value) {
  if (typeof value === 'number') return value;
  if (value !== null && typeof value === 'object' && typeof value._bsontype === 'string' &&
      ['Int32', 'Double', 'Long'].includes(value._bsontype)) {
    return Number(value.valueOf());
  }
  return undefined;
}

function sameValue(actualValue, expectedValue) {
  const expectedNumber = numericValue(expectedValue);
  if (expectedNumber !== undefined) {
    const actualNumber = numericValue(actualValue);
    return actualNumber !== undefined && actualNumber === expectedNumber;
  }
  return actualValue === expectedValue; // strings: exact match, no trimming or case folding
}

function compareChange(actual, expected) {
  if (actual === null || actual === undefined) return 'AbsentAtVerification';
  if (typeof actual !== 'object' || Array.isArray(actual)) return 'PresentConflicts';
  for (const field of CHANGE_FIELDS) {
    // A missing field is a conflict; undefined never equals a defined expected value.
    if (!Object.prototype.hasOwnProperty.call(actual, field)) return 'PresentConflicts';
    if (!sameValue(actual[field], expected[field])) return 'PresentConflicts';
  }
  return 'PresentMatches';
}
