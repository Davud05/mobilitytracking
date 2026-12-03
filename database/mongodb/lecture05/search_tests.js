// Runs the section 2 cases against journey_search, and against
// journey_search_by_trip when alternative.js has built it.
// Exits with code 1 if any case fails.
load("/scripts/lecture05/common.js");

const at = (date, time) => ISODate(`${date}T${time}:00Z`);
const norreportToAirport = ["CPH", "STOP-NORREPORT", "STOP-AIRPORT"];

const cases = [
  {
    name: "Norreport to Airport, 06:00 to 07:00",
    args: [...norreportToAirport, at("2026-10-02", "06:00"), at("2026-10-02", "07:00")],
    expected: ["LAB05-T-OK"],
  },
  {
    name: "End at 06:20",
    args: [...norreportToAirport, at("2026-10-02", "06:00"), at("2026-10-02", "06:20")],
    expected: [],
  },
  {
    name: "Start at 06:20",
    args: [...norreportToAirport, at("2026-10-02", "06:20"), at("2026-10-02", "07:00")],
    expected: ["LAB05-T-OK"],
  },
  {
    name: "Airport to Norreport",
    args: ["CPH", "STOP-AIRPORT", "STOP-NORREPORT", at("2026-10-02", "06:00"), at("2026-10-02", "07:00")],
    expected: ["LAB05-T-E"],
  },
  {
    name: "Same search on 3 October",
    args: [...norreportToAirport, at("2026-10-03", "06:00"), at("2026-10-03", "07:00")],
    expected: ["LAB05-T-F"],
  },
  {
    name: "Destination STOP-NO-MATCH",
    args: ["CPH", "STOP-NORREPORT", "STOP-NO-MATCH", at("2026-10-02", "06:00"), at("2026-10-02", "07:00")],
    expected: [],
  },
  {
    name: "Rejected: end equals start",
    args: [...norreportToAirport, at("2026-10-02", "06:00"), at("2026-10-02", "06:00")],
    error: "end must be after start",
  },
  {
    name: "Rejected: end before start",
    args: [...norreportToAirport, at("2026-10-02", "07:00"), at("2026-10-02", "06:00")],
    error: "end must be after start",
  },
  {
    name: "Rejected: empty destination",
    args: ["CPH", "STOP-NORREPORT", "", at("2026-10-02", "06:00"), at("2026-10-02", "07:00")],
    error: "toStopId must be a non-empty string",
  },
];

const models = [["journey_search", search]];
const alternativeBuilt =
  db.getSiblingDB("mobility").journey_search_by_trip.countDocuments({ tripId: /^LAB05-/ }) > 0;
if (alternativeBuilt) {
  models.push(["journey_search_by_trip", searchByTrip]);
}

function outcome(run, args) {
  try {
    return run(...args).map((result) => result.tripId);
  } catch (error) {
    return `error: ${error.message}`;
  }
}

let failures = 0;
for (const [model, run] of models) {
  for (const testCase of cases) {
    const expected = testCase.error ? `error: ${testCase.error}` : testCase.expected;
    const actual = outcome(run, testCase.args);
    const pass = JSON.stringify(actual) === JSON.stringify(expected);
    if (!pass) failures++;
    print(
      `${pass ? "PASS" : "FAIL"}  ${model.padEnd(22)}  ${testCase.name.padEnd(36)}  ` +
        `expected ${JSON.stringify(expected)}  got ${JSON.stringify(actual)}`,
    );
  }
}

if (alternativeBuilt) {
  print("");
  print("Full results compared field by field between the two models:");
  for (const testCase of cases.filter((c) => !c.error)) {
    const same =
      EJSON.stringify(search(...testCase.args)) === EJSON.stringify(searchByTrip(...testCase.args));
    if (!same) failures++;
    print(`${same ? "SAME" : "DIFF"}  ${testCase.name}`);
  }
}

print("");
print(`${failures === 0 ? "All cases passed" : `${failures} failing`}`);
if (failures > 0) quit(1);
