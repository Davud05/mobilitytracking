using Microsoft.EntityFrameworkCore;
using MobilityTicketing.Lecture07.Contracts;
using MobilityTicketing.Lecture07.Data;

namespace MobilityTicketing.Lecture07.Commands;

// Books a trip once per request ID. The request ID is the retry key and the primary key
// of bookings.
//
// The booking rule lives here, not in the board or in a snapshot: a screen can be old, so
// the command decides from the current trip row, inside the transaction.
//
// Transaction boundary: one transaction that
//   1. waits for the advisory lock on the request ID, so concurrent retries of one request
//      run one after another,
//   2. looks the request ID up first: the same trip returns the ORIGINAL receipt (also after
//      the trip was cancelled later), another trip is a RequestConflict,
//   3. locks the trip row and rejects a missing or cancelled trip,
//   4. inserts the booking and commits.
// Step 2 comes before step 3 on purpose: a retry must not turn into "Cancelled".
public sealed class BookTripCommand(string connection, TimeProvider clock)
{
    public Task<BookingResult> ExecuteAsync(string tripId, string requestId, CancellationToken ct = default)
    {
        DatabaseSession.RequireText(tripId, nameof(tripId));
        DatabaseSession.RequireText(requestId, nameof(requestId));

        return DatabaseSession.WriteAsync(connection, $"request:{requestId}", async db =>
        {
            var existing = await db.Bookings.SingleOrDefaultAsync(b => b.RequestId == requestId, ct);
            if (existing is not null)
            {
                return existing.TripId == tripId
                    ? new BookingResult(BookingStatus.AlreadyBooked, Receipt(existing))
                    : new BookingResult(BookingStatus.RequestConflict);
            }

            var trip = await DatabaseSession.LockTripAsync(db, tripId, ct);
            if (trip is null) return new BookingResult(BookingStatus.NotFound);
            if (trip.Status != "Scheduled") return new BookingResult(BookingStatus.Cancelled);

            var booking = new Booking
            {
                RequestId = requestId,
                TripId = tripId,
                // Cut to microseconds now, so the receipt returned here equals the value
                // PostgreSQL stores and every later retry reads back.
                BookedAtUtc = Timestamps.ToMicrosecond(clock.GetUtcNow().UtcDateTime),
            };
            db.Bookings.Add(booking);
            return new BookingResult(BookingStatus.Booked, Receipt(booking));
        }, ct);
    }

    static BookingReceipt Receipt(Booking b) => new(b.RequestId, b.TripId, b.BookedAtUtc);
}
