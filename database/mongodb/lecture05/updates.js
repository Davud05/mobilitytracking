// Run reset.js first.
// Cancels every copy of LAB05-T-OK, then runs the same update again.
load("/scripts/lecture05/common.js");
const m = db.getSiblingDB("mobility");

const start = ISODate("2026-10-02T06:00:00Z");
const end = ISODate("2026-10-02T07:00:00Z");

const cancelEveryCopy = () =>
  m.journey_search.updateMany(
    { _id: /^LAB05:/, "departures.tripId": "LAB05-T-OK" },
    { $set: { "departures.$[trip].status": "Cancelled" } },
    { arrayFilters: [{ "trip.tripId": "LAB05-T-OK" }] },
  );

print("First run:");
printjson(cancelEveryCopy());

print("Second run:");
printjson(cancelEveryCopy());

print("Copies of LAB05-T-OK:");
printjson(tripCopies("LAB05-T-OK"));

printjson({
  norreportToAirport: search("CPH", "STOP-NORREPORT", "STOP-AIRPORT", start, end).map((r) => r.tripId),
  norreportToCentral: search("CPH", "STOP-NORREPORT", "STOP-CENTRAL", start, end).map((r) => r.tripId),
});
