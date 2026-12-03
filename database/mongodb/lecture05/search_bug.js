const m = db.getSiblingDB("mobility");

const start = ISODate("2026-10-02T06:00:00Z");
const end = ISODate("2026-10-02T07:00:00Z");
const route = { cityId: "CPH", fromStopId: "STOP-NORREPORT", toStopId: "STOP-AIRPORT" };

// Each condition may be satisfied by a different element of departures.
const brokenQuery = {
  ...route,
  "departures.status": "Scheduled",
  "departures.departureUtc": { $gte: start, $lt: end },
};

// Both conditions must hold for the same element.
const fixedQuery = {
  ...route,
  departures: {
    $elemMatch: { status: "Scheduled", departureUtc: { $gte: start, $lt: end } },
  },
};

const matchingIds = (query) =>
  m.journey_search.find(query, { _id: 1 }).sort({ _id: 1 }).toArray().map((d) => d._id);

print("Broken query, two separate conditions on departures:");
printjson(matchingIds(brokenQuery));

print("Departures stored in LAB05:B:");
printjson(
  m.journey_search.findOne({ _id: "LAB05:B" }).departures.map((d) => ({
    tripId: d.tripId,
    departureUtc: d.departureUtc,
    status: d.status,
    satisfiesStatus: d.status === "Scheduled",
    satisfiesTime: d.departureUtc >= start && d.departureUtc < end,
  })),
);

print("Fixed query, both conditions inside one $elemMatch:");
printjson(matchingIds(fixedQuery));
