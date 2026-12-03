using Microsoft.EntityFrameworkCore;
using MobilityTicketing.Lecture07.Contracts;
using Xunit;

namespace MobilityTicketing.Lecture07.Tests;

// Fixture resets the test database before each test.
[Trait("Category", "Student")]
public class StudentTests : Fixture
{
    // Protects: the retry lock is per request ID, not per trip. Eight different passengers
    // booking one trip at the same moment must all succeed, none may overwrite or block another.
    [Fact]
    public async Task Concurrent_bookings_with_different_request_IDs_each_keep_their_own_receipt()
    {
        var results = await Task.WhenAll(Enumerable.Range(0, 8)
            .Select(i => App.BookTripAsync("T201", $"passenger-{i}")));

        Assert.All(results, r => Assert.Equal(BookingStatus.Booked, r.Status));
        Assert.Equal(8, results.Select(r => r.Receipt!.RequestId).Distinct().Count());
        await using var db = Db();
        Assert.Equal(8, await db.Bookings.CountAsync(b => b.TripId == "T201"));
    }

    // Protects: cancellation is idempotent under concurrency. Eight dispatchers pressing
    // "cancel" on one trip give exactly one Cancelled, the rest AlreadyCancelled, and the
    // trip row and the other routes are untouched. This is why Cancel locks the trip row.
    [Fact]
    public async Task Concurrent_cancellations_report_exactly_one_Cancelled()
    {
        var results = await Task.WhenAll(Enumerable.Range(0, 8).Select(_ => App.CancelTripAsync("T102")));

        Assert.Equal(1, results.Count(r => r == CancelResult.Cancelled));
        Assert.Equal(7, results.Count(r => r == CancelResult.AlreadyCancelled));
        var rows = await App.ReadOverviewAsync(TimeWindow.Morning);
        AssertRows([Baseline[0] with { ScheduledTripCount = 1, NextDepartureUtc = Utc(6, 20) }, ..Baseline.Skip(1)], rows);
        await using var db = Db();
        Assert.Equal(9, await db.Trips.CountAsync());
    }

    // Protects: plans are independent. Two different plans published at the same time each
    // keep their own window and their own four rows, with no mixing and nothing lost.
    [Fact]
    public async Task Two_plans_published_at_the_same_time_keep_their_own_window_and_rows()
    {
        var later = new TimeWindow(Utc(7, 0), Utc(8, 0));
        var results = await Task.WhenAll(
            App.PublishSnapshotAsync("plan-a", TimeWindow.Morning),
            App.PublishSnapshotAsync("plan-b", later));
        Assert.All(results, r => Assert.Equal(PublishResult.Published, r));

        var a = await App.ReadSnapshotAsync("plan-a");
        var b = await App.ReadSnapshotAsync("plan-b");
        Assert.Equal(TimeWindow.Morning, a.Window);
        AssertRows(Baseline, a.Routes);
        Assert.Equal(later, b.Window);
        Assert.Equal(1, b.Routes[0].ScheduledTripCount);
        Assert.Equal(Utc(7, 0), b.Routes[0].NextDepartureUtc);
        Assert.All(b.Routes.Skip(1), r => Assert.Equal(0, r.ScheduledTripCount));
        await using var db = Db();
        Assert.Equal(8, await db.PublishedPlanRoutes.CountAsync());
    }

    // Protects: all-or-nothing publication (failure case). A failure just before commit
    // leaves no header and no rows, and the same ID can be published afterwards. A
    // half-written header would turn the retry into AlreadyPublished with missing rows.
    [Fact]
    public async Task A_failed_publication_leaves_nothing_behind_and_the_same_ID_can_be_retried()
    {
        var before = await State();
        var failing = new StudentApplication(Connection, Clock, new ApplicationHooks
        {
            BeforePublishCommit = () => throw new InvalidOperationException("commit failed")
        });
        await Assert.ThrowsAsync<InvalidOperationException>(() => failing.PublishSnapshotAsync("retry-me", TimeWindow.Morning));
        Assert.Equal(before, await State());

        Assert.Equal(PublishResult.Published, await App.PublishSnapshotAsync("retry-me", TimeWindow.Morning));
        AssertRows(Baseline, (await App.ReadSnapshotAsync("retry-me")).Routes);
        await using var db = Db();
        Assert.Equal(4, await db.PublishedPlanRoutes.CountAsync());
    }

    // Protects: a new plan captures later values while the old plan stays as published, and
    // an old screen still cannot book a cancelled trip. This is the lab's acceptance sequence
    // in one test: cancel T102, rename R1, try a fresh booking, then publish again.
    [Fact]
    public async Task A_new_plan_records_the_changes_and_the_earlier_plan_keeps_its_values()
    {
        await App.PublishSnapshotAsync("morning", TimeWindow.Morning);
        await App.CancelTripAsync("T102");
        await App.RenameRouteAsync("R1", "City Ring");

        Assert.Equal(BookingStatus.Cancelled, (await App.BookTripAsync("T102", "fresh-request")).Status);

        await App.PublishSnapshotAsync("revised", TimeWindow.Morning);
        var revised = await App.ReadSnapshotAsync("revised");
        Assert.Equal(new("R1", "City Ring", 1, Utc(6, 20)), revised.Routes[0]);
        var morning = await App.ReadSnapshotAsync("morning");
        Assert.Equal(new("R1", "City Loop", 2, Utc(6, 0)), morning.Routes[0]);
        AssertRows(revised.Routes, await App.ReadOverviewAsync(TimeWindow.Morning));
    }

    // Protects: names are trimmed before saving, and a blank name is rejected without
    // changing the old one.
    [Fact]
    public async Task Rename_trims_the_name_and_a_blank_name_keeps_the_old_one()
    {
        Assert.Equal(RenameResult.Renamed, await App.RenameRouteAsync("R1", "  City Ring  "));
        await Assert.ThrowsAsync<ArgumentException>(() => App.RenameRouteAsync("R1", "   "));

        var rows = await App.ReadOverviewAsync(TimeWindow.Morning);
        Assert.Equal("City Ring", rows[0].RouteName);
    }
}
