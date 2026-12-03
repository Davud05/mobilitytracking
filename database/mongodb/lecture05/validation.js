const m = db.getSiblingDB("mobility");

function tryInsert(label, document) {
  try {
    m.journey_search.insertOne(document);
    printjson({ label, inserted: true });
  } catch (error) {
    printjson({
      label,
      inserted: false,
      code: error.code,
      rulesNotSatisfied: error.errInfo?.details?.schemaRulesNotSatisfied,
    });
  }
}

const stringDate = m.journey_search.findOne({ _id: "LAB05:A" });
stringDate._id = "LAB05:INVALID-DATE";
stringDate.departures[0].departureUtc = "2026-10-02T06:20:00Z";
tryInsert("departureUtc stored as a string", stringDate);

const negativeSeats = m.journey_search.findOne({ _id: "LAB05:A" });
negativeSeats._id = "LAB05:INVALID-SEATS";
negativeSeats.departures[0].availableSeats = NumberInt(-1);
tryInsert("availableSeats is -1", negativeSeats);

printjson({
  invalidDocumentsStored: m.journey_search.countDocuments({ _id: /^LAB05:INVALID/ }),
});
