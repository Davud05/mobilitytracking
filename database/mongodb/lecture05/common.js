// Shared by the other lecture 5 scripts through load("/scripts/lecture05/common.js").
// Only functions live here: a top-level const would clash with the caller's own names.

function assertSearchInput(cityId, fromStopId, toStopId, start, end) {
  for (const [name, value] of Object.entries({ cityId, fromStopId, toStopId })) {
    if (typeof value !== "string" || value.trim() === "") {
      throw new Error(`${name} must be a non-empty string`);
    }
  }
  for (const [name, value] of Object.entries({ start, end })) {
    if (!(value instanceof Date) || isNaN(value.getTime())) {
      throw new Error(`${name} must be a valid date`);
    }
  }
  if (end <= start) {
    throw new Error("end must be after start");
  }
}

// Embedded model: one document per journey, several departures inside it.
function search(cityId, fromStopId, toStopId, start, end) {
  assertSearchInput(cityId, fromStopId, toStopId, start, end);
  const period = { $gte: start, $lt: end };

  return db.getSiblingDB("mobility").journey_search
    .aggregate([
      {
        $match: {
          cityId,
          fromStopId,
          toStopId,
          departures: { $elemMatch: { status: "Scheduled", departureUtc: period } },
        },
      },
      { $unwind: "$departures" },
      { $match: { "departures.status": "Scheduled", "departures.departureUtc": period } },
      {
        $replaceWith: {
          cityId: "$cityId",
          routeId: "$routeId",
          fromStopId: "$fromStopId",
          toStopId: "$toStopId",
          tripId: "$departures.tripId",
          departureUtc: "$departures.departureUtc",
          arrivalUtc: "$departures.arrivalUtc",
          availableSeats: "$departures.availableSeats",
          price: "$price",
          currency: "$currency",
        },
      },
      { $sort: { departureUtc: 1, tripId: 1 } },
    ])
    .toArray();
}

// Alternative model: one document per dated trip and stop pair.
function searchByTrip(cityId, fromStopId, toStopId, start, end) {
  assertSearchInput(cityId, fromStopId, toStopId, start, end);

  return db.getSiblingDB("mobility").journey_search_by_trip
    .find(
      {
        cityId,
        fromStopId,
        toStopId,
        status: "Scheduled",
        departureUtc: { $gte: start, $lt: end },
      },
      {
        _id: 0,
        cityId: 1,
        routeId: 1,
        fromStopId: 1,
        toStopId: 1,
        tripId: 1,
        departureUtc: 1,
        arrivalUtc: 1,
        availableSeats: 1,
        price: 1,
        currency: 1,
      },
    )
    .sort({ departureUtc: 1, tripId: 1 })
    .toArray();
}

// Every stored copy of one trip in the embedded model.
function tripCopies(tripId) {
  return db.getSiblingDB("mobility").journey_search
    .aggregate([
      { $match: { _id: /^LAB05:/, "departures.tripId": tripId } },
      { $unwind: "$departures" },
      { $match: { "departures.tripId": tripId } },
      {
        $project: {
          toStopId: 1,
          status: "$departures.status",
          departureUtc: "$departures.departureUtc",
          arrivalUtc: "$departures.arrivalUtc",
        },
      },
      { $sort: { _id: 1 } },
    ])
    .toArray();
}
