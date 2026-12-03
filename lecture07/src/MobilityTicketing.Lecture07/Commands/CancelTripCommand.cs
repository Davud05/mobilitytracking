using MobilityTicketing.Lecture07.Contracts;
using MobilityTicketing.Lecture07.Data;

namespace MobilityTicketing.Lecture07.Commands;

// Cancels a trip by changing its status. The row stays, so bookings keep a valid reference.
//
// Transaction boundary: one transaction that locks the trip row (FOR UPDATE). Booking
// locks the same row, so a booking and a cancellation of one trip are strictly ordered:
// either the booking sees "Cancelled" and is rejected, or it commits first and the
// cancellation follows it. The advisory key only serialises two cancellations of the same trip.
public sealed class CancelTripCommand(string connection)
{
    public Task<CancelResult> ExecuteAsync(string tripId, CancellationToken ct = default)
    {
        DatabaseSession.RequireText(tripId, nameof(tripId));

        return DatabaseSession.WriteAsync(connection, $"trip:{tripId}", async db =>
        {
            var trip = await DatabaseSession.LockTripAsync(db, tripId, ct);
            if (trip is null) return CancelResult.NotFound;
            if (trip.Status == "Cancelled") return CancelResult.AlreadyCancelled;

            trip.Status = "Cancelled";
            return CancelResult.Cancelled;
        }, ct);
    }
}
