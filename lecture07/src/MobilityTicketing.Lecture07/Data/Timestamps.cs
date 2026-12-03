namespace MobilityTicketing.Lecture07.Data;

public static class Timestamps
{
    // PostgreSQL timestamptz keeps microseconds; .NET keeps 100 ns ticks. Cutting to
    // microseconds before saving makes the value we return equal the value read back later.
    public static DateTime ToMicrosecond(DateTime utc) =>
        new(utc.Ticks - utc.Ticks % TimeSpan.TicksPerMicrosecond, DateTimeKind.Utc);
}
