using System.Globalization;

// Builds Redis keys for journey searches.
// Format: search:LAB06:v2:<city>:<origin>:<destination>:<start>:<end>
public static class CacheKey
{
    public const string Namespace = "LAB06";

    // Bump this when the cached value or the key layout changes, so old entries
    // are never read as the new format.
    public const string Version = "v2";

    // Escapes ':' and every other separator inside an ID, so ("A:B", "C") and
    // ("A", "B:C") cannot produce the same key. Case is kept as given.
    static string Part(string value) => Uri.EscapeDataString(value);

    // One fixed UTC text form, so the same instant always gives the same text,
    // whatever offset the caller wrote it with.
    static string Instant(DateTimeOffset value) =>
        value.UtcDateTime.ToString("O", CultureInfo.InvariantCulture);

    public static void Validate(SearchRequest request)
    {
        foreach (var (name, value) in new[]
        {
            ("cityId", request.CityId),
            ("fromStopId", request.FromStopId),
            ("toStopId", request.ToStopId),
        })
        {
            if (string.IsNullOrWhiteSpace(value))
                throw new ArgumentException($"{name} must not be empty");
        }

        if (request.End <= request.Start)
            throw new ArgumentException("end must be after start");
    }

    public static string ForSearch(SearchRequest request)
    {
        Validate(request);
        return string.Join(':',
            "search", Namespace, Version,
            Part(request.CityId), Part(request.FromStopId), Part(request.ToStopId),
            Instant(request.Start), Instant(request.End));
    }

    // The deliberately incomplete key from section 2. It has no times and no version.
    public static string Incomplete(SearchRequest request) =>
        $"search:{Namespace}:{request.CityId}:{request.FromStopId}:{request.ToStopId}";
}
