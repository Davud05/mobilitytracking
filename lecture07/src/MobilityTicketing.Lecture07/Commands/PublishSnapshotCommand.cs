using Microsoft.EntityFrameworkCore;
using MobilityTicketing.Lecture07.Contracts;
using MobilityTicketing.Lecture07.Data;
using MobilityTicketing.Lecture07.Queries;

namespace MobilityTicketing.Lecture07.Commands;

// Saves the live board as a named plan: header, every route row, the window and the
// publication time.
//
// Transaction boundary: one transaction that
//   1. takes the advisory lock on the plan ID, so concurrent retries run one after another,
//   2. checks whether the plan exists: same window is AlreadyPublished and changes nothing,
//      another window throws SnapshotConflictException,
//   3. reads the board with the same query as the live read, so a plan always holds exactly
//      what the live board would have shown,
//   4. inserts header and rows, runs the BeforePublishCommit hook, then commits.
// If anything throws, the transaction rolls back and no half-written plan remains, so the
// same ID can simply be published again.
public sealed class PublishSnapshotCommand(string connection, TimeProvider clock, ApplicationHooks hooks)
{
    public Task<PublishResult> ExecuteAsync(string snapshotId, TimeWindow window, CancellationToken ct = default)
    {
        // Rejected before any query or write.
        DatabaseSession.RequireText(snapshotId, nameof(snapshotId));
        window.Validate();

        return DatabaseSession.WriteAsync(connection, $"snapshot:{snapshotId}", async db =>
        {
            var existing = await db.PublishedPlans
                .AsNoTracking()
                .Where(p => p.Id == snapshotId)
                .Select(p => new { p.WindowFromUtc, p.WindowToUtc })
                .SingleOrDefaultAsync(ct);

            if (existing is not null)
            {
                if (existing.WindowFromUtc == window.FromUtc && existing.WindowToUtc == window.ToUtc)
                    return PublishResult.AlreadyPublished;
                throw new SnapshotConflictException(snapshotId);
            }

            var board = await LiveBoardQuery.ExecuteAsync(db, window, ct);

            db.PublishedPlans.Add(new PublishedPlan
            {
                Id = snapshotId,
                WindowFromUtc = window.FromUtc,
                WindowToUtc = window.ToUtc,
                PublishedAtUtc = Timestamps.ToMicrosecond(clock.GetUtcNow().UtcDateTime),
                Routes = board.Select(r => new PublishedPlanRoute
                {
                    RouteId = r.RouteId,
                    RouteName = r.RouteName,
                    ScheduledTripCount = r.ScheduledTripCount,
                    NextDepartureUtc = r.NextDepartureUtc,
                }).ToList(),
            });
            return PublishResult.Published;
        }, ct, hooks.BeforePublishCommit);
    }
}
