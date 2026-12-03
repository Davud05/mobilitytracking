// Run reset.js first.
// Route IDs are only unique within a city, so cityId is part of the filter.
// This changes the search model only. Tickets in PostgreSQL keep the price they were sold at.
const m = db.getSiblingDB("mobility");

printjson(
  m.journey_search.updateMany(
    { _id: /^LAB05:/, cityId: "CPH", routeId: "LINE-M2" },
    { $set: { price: NumberDecimal("40.00") } },
  ),
);

printjson(
  m.journey_search
    .find({ _id: /^LAB05:/ }, { cityId: 1, routeId: 1, price: 1 })
    .sort({ _id: 1 })
    .toArray(),
);
