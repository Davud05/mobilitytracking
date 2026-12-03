using Microsoft.EntityFrameworkCore;
using MobilityTicketing.Lecture07.Contracts;
using MobilityTicketing.Lecture07.Data;

namespace MobilityTicketing.Lecture07.Queries;

// The live board, computed from the source tables on every read.
//
// The result is projected straight into RouteOverviewDto, so EF selects only the four
// columns it needs. No Route or Trip entity is created and nothing is tracked. The count
// and the earliest departure are aggregated by PostgreSQL, so the whole board is one
// executed command for any number of routes and trips. Routes with no departures stay
// in the result because the query starts from routes: Count gives 0 and Min gives null.
public static class LiveBoardQuery
{
    public static Task<List<RouteOverviewDto>> ExecuteAsync(
        LectureDbContext db, TimeWindow window, CancellationToken ct = default)
    {
        var start = window.FromUtc;
        var end = window.ToUtc;

        return db.Routes
            .AsNoTracking()
            .OrderBy(r => r.Id)
            .Select(r => new RouteOverviewDto(
                r.Id,
                r.Name,
                r.Trips.Count(t => t.Status == "Scheduled" && t.DepartureUtc >= start && t.DepartureUtc < end),
                r.Trips
                    .Where(t => t.Status == "Scheduled" && t.DepartureUtc >= start && t.DepartureUtc < end)
                    .Min(t => (DateTime?)t.DepartureUtc)))
            .ToListAsync(ct);
    }
}
