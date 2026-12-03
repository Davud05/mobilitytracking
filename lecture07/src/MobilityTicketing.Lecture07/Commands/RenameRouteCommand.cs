using Microsoft.EntityFrameworkCore;
using MobilityTicketing.Lecture07.Contracts;
using MobilityTicketing.Lecture07.Data;

namespace MobilityTicketing.Lecture07.Commands;

// Renames a route. Only routes.short_name changes: the live board reads it on the next
// query, and saved plans keep the name they were published with.
//
// Transaction boundary: one short transaction around one UPDATE. Blank names are
// rejected before anything is opened.
public sealed class RenameRouteCommand(string connection)
{
    public Task<RenameResult> ExecuteAsync(string routeId, string name, CancellationToken ct = default)
    {
        DatabaseSession.RequireText(routeId, nameof(routeId));
        DatabaseSession.RequireText(name, nameof(name));
        var trimmed = name.Trim();

        return DatabaseSession.WriteAsync(connection, $"route:{routeId}", async db =>
        {
            var route = await db.Routes.SingleOrDefaultAsync(r => r.Id == routeId, ct);
            if (route is null) return RenameResult.NotFound;

            route.Name = trimmed;
            return RenameResult.Renamed;
        }, ct);
    }
}
