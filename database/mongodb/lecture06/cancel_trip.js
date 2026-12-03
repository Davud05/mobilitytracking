// Cancels every copy of LAB05-T-OK in journey_search, as in the lecture 5 update lab.
// Run reset.js first. Used by the cache invalidation test in section 5.
const result = db.getSiblingDB("mobility").journey_search.updateMany(
  { _id: /^LAB05:/, "departures.tripId": "LAB05-T-OK" },
  { $set: { "departures.$[trip].status": "Cancelled" } },
  { arrayFilters: [{ "trip.tripId": "LAB05-T-OK" }] },
);

printjson({ matchedCount: result.matchedCount, modifiedCount: result.modifiedCount });
