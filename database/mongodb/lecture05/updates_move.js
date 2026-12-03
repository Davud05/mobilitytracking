// Run reset.js first.
// Moves every copy of LAB05-T-OK to depart 07:05 and arrive 07:25.
load("/scripts/lecture05/common.js");
const m = db.getSiblingDB("mobility");

printjson(
  m.journey_search.updateMany(
    { _id: /^LAB05:/, "departures.tripId": "LAB05-T-OK" },
    {
      $set: {
        "departures.$[trip].departureUtc": ISODate("2026-10-02T07:05:00Z"),
        "departures.$[trip].arrivalUtc": ISODate("2026-10-02T07:25:00Z"),
      },
    },
    { arrayFilters: [{ "trip.tripId": "LAB05-T-OK" }] },
  ),
);

printjson(tripCopies("LAB05-T-OK"));

const at = (time) => ISODate(`2026-10-02T${time}:00Z`);
const summary = (results) => results.map((r) => ({ tripId: r.tripId, departureUtc: r.departureUtc }));

printjson({
  airport0600to0700: summary(search("CPH", "STOP-NORREPORT", "STOP-AIRPORT", at("06:00"), at("07:00"))),
  airport0700to0800: summary(search("CPH", "STOP-NORREPORT", "STOP-AIRPORT", at("07:00"), at("08:00"))),
  central0700to0800: summary(search("CPH", "STOP-NORREPORT", "STOP-CENTRAL", at("07:00"), at("08:00"))),
});
