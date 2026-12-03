// Run reset.js and alternative.js first.
// Cancels LAB05-T-OK in the one-departure-per-document model.
load("/scripts/lecture05/common.js");
const m = db.getSiblingDB("mobility");

const start = ISODate("2026-10-02T06:00:00Z");
const end = ISODate("2026-10-02T07:00:00Z");

printjson(m.journey_search_by_trip.updateMany({ tripId: "LAB05-T-OK" }, { $set: { status: "Cancelled" } }));

printjson(m.journey_search_by_trip.find({ tripId: "LAB05-T-OK" }, { status: 1 }).sort({ _id: 1 }).toArray());

printjson({
  norreportToAirport: searchByTrip("CPH", "STOP-NORREPORT", "STOP-AIRPORT", start, end).map((r) => r.tripId),
  norreportToCentral: searchByTrip("CPH", "STOP-NORREPORT", "STOP-CENTRAL", start, end).map((r) => r.tripId),
});
