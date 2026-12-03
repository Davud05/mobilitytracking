// Builds journey_search_by_trip: one document per dated trip and stop pair.
// setup.js removes these documents, so run this again after every reset.
const m = db.getSiblingDB("mobility");

if (!m.getCollectionNames().includes("journey_search_by_trip")) {
  m.createCollection("journey_search_by_trip");
} else {
  m.journey_search_by_trip.deleteMany({
    $or: [{ _id: /^LAB05:/ }, { tripId: /^LAB05-/ }],
  });
}

const journeys = m.journey_search.find({ _id: /^LAB05:/ }).toArray();
const documents = [];

for (const journey of journeys) {
  for (const departure of journey.departures) {
    documents.push({
      _id: [journey.cityId, journey.routeId, journey.fromStopId, journey.toStopId, departure.tripId].join(":"),
      cityId: journey.cityId,
      routeId: journey.routeId,
      fromStopId: journey.fromStopId,
      toStopId: journey.toStopId,
      tripId: departure.tripId,
      departureUtc: departure.departureUtc,
      arrivalUtc: departure.arrivalUtc,
      availableSeats: departure.availableSeats,
      status: departure.status,
      price: journey.price,
      currency: journey.currency,
      schemaVersion: journey.schemaVersion,
    });
  }
}

m.journey_search_by_trip.insertMany(documents);

printjson({
  documents: m.journey_search_by_trip.countDocuments({ tripId: /^LAB05-/ }),
  copiesOfOk: m.journey_search_by_trip
    .find({ tripId: "LAB05-T-OK" }, { _id: 1 })
    .toArray()
    .map((d) => d._id),
});
