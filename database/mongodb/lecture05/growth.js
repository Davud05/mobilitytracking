// Measures LAB05:A copied with 100 and 1,000 departures.
// The growth document is removed at the end so alternative.js does not copy it.
const m = db.getSiblingDB("mobility");

const original = m.journey_search.findOne({ _id: "LAB05:A" });

const measure = (_id) =>
  m.journey_search
    .aggregate([
      { $match: { _id } },
      { $project: { _id: 0, bytes: { $bsonSize: "$$ROOT" }, departures: { $size: "$departures" } } },
    ])
    .toArray()[0];

function measureWithDepartures(count) {
  const growth = { ...original, _id: "LAB05:GROWTH" };
  growth.departures = Array.from({ length: count }, (_, i) => ({
    ...original.departures[0],
    tripId: `LAB05-GROWTH-${i}`,
  }));

  m.journey_search.deleteOne({ _id: "LAB05:GROWTH" });
  m.journey_search.insertOne(growth);
  return measure("LAB05:GROWTH");
}

const fixture = measure("LAB05:A");
const hundred = measureWithDepartures(100);
const thousand = measureWithDepartures(1000);
m.journey_search.deleteOne({ _id: "LAB05:GROWTH" });

const bytesPerDeparture = (thousand.bytes - hundred.bytes) / (thousand.departures - hundred.departures);
const fixedBytes = hundred.bytes - hundred.departures * bytesPerDeparture;
const maxDocumentBytes = 16 * 1024 * 1024;

printjson({
  fixture,
  hundred,
  thousand,
  bytesPerDeparture,
  fixedBytes,
  departuresBefore16MiBLimit: Math.floor((maxDocumentBytes - fixedBytes) / bytesPerDeparture),
});
