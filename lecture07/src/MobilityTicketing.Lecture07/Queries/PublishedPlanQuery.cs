using Microsoft.EntityFrameworkCore;
using MobilityTicketing.Lecture07.Contracts;
using MobilityTicketing.Lecture07.Data;

namespace MobilityTicketing.Lecture07.Queries;

// Reads one saved plan from the snapshot tables only. It never touches routes or trips,
// so a rename or a cancellation cannot show up here. Header and rows come back in one
// executed command.
public static class PublishedPlanQuery
{
    public static async Task<PublishedSnapshot?> ExecuteAsync(
        LectureDbContext db, string snapshotId, CancellationToken ct = default)
    {
        var plan = await db.PublishedPlans
            .AsNoTracking()
            .Where(p => p.Id == snapshotId)
            .Select(p => new
            {
                p.Id,
                p.WindowFromUtc,
                p.WindowToUtc,
                p.PublishedAtUtc,
                Routes = p.Routes
                    .OrderBy(r => r.RouteId)
                    .Select(r => new RouteOverviewDto(r.RouteId, r.RouteName, r.ScheduledTripCount, r.NextDepartureUtc))
                    .ToList(),
            })
            .SingleOrDefaultAsync(ct);

        return plan is null
            ? null
            : new PublishedSnapshot(plan.Id, new TimeWindow(plan.WindowFromUtc, plan.WindowToUtc),
                plan.PublishedAtUtc, plan.Routes);
    }
}
