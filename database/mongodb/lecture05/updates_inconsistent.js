// Run reset.js first.
// Cancels LAB05-T-OK in LAB05:A only, shows the disagreement, then repairs it.
load("/scripts/lecture05/common.js");
const m = db.getSiblingDB("mobility");

const start = ISODate("2026-10-02T06:00:00Z");
const end = ISODate("2026-10-02T07:00:00Z");

const cancelIn = (documentFilter) =>
  m.journey_search.updateMany(
    { ...documentFilter, "departures.tripId": "LAB05-T-OK" },
    { $set: { "departures.$[trip].status": "Cancelled" } },
    { arrayFilters: [{ "trip.tripId": "LAB05-T-OK" }] },
  );

const bothSearches = () => ({
  norreportToAirport: search("CPH", "STOP-NORREPORT", "STOP-AIRPORT", start, end).map((r) => r.tripId),
  norreportToCentral: search("CPH", "STOP-NORREPORT", "STOP-CENTRAL", start, end).map((r) => r.tripId),
});

print("Cancel LAB05-T-OK in LAB05:A only:");
printjson(cancelIn({ _id: "LAB05:A" }));
printjson(bothSearches());
printjson(tripCopies("LAB05-T-OK"));

print("Repair: cancel the trip in every fixture document:");
printjson(cancelIn({ _id: /^LAB05:/ }));
printjson(bothSearches());
printjson(tripCopies("LAB05-T-OK"));
