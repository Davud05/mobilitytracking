using System.Collections.Concurrent;
using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using StackExchange.Redis;

public sealed record SearchOutcome(
    string Key,
    string CacheStatus,   // hit, miss, invalid or cache unavailable
    string DataSource,    // Redis or MongoDB
    string CacheWrite,
    List<Journey> Items);

// Raised when MongoDB cannot answer and there is no usable cached result.
// It is never turned into an empty list: [] would look like "no departures".
public sealed class SearchFailedException(string message, Exception inner)
    : Exception(message, inner);

// Cache-aside: read Redis, fall back to MongoDB on a miss, then store the result.
public sealed class CachedJourneySearch
{
    public const int SchemaVersion = 2;

    static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    readonly MongoJourneySearch source;
    readonly IDatabase cache;
    readonly TimeSpan ttl;
    readonly Action<string> log;

    // Concurrent misses for one key share one MongoDB lookup (section 7, optional).
    // This only works inside one process. Several processes would need a Redis lock.
    public bool Coalesce { get; init; }

    // Only for the race demonstration in section 5: pause between the MongoDB
    // answer and the Redis write.
    public int DelayBeforeCacheWriteMilliseconds { get; init; }

    readonly ConcurrentDictionary<string, Lazy<Task<(List<Journey> Items, string CacheWrite)>>> inFlight = new();

    public CachedJourneySearch(MongoJourneySearch source, IDatabase cache, TimeSpan ttl, Action<string>? log = null)
    {
        this.source = source;
        this.cache = cache;
        this.ttl = ttl;
        this.log = log ?? (_ => { });
    }

    public async Task<SearchOutcome> Search(SearchRequest request)
    {
        // Rejected before Redis or MongoDB is touched.
        CacheKey.Validate(request);
        var key = CacheKey.ForSearch(request);

        string status;
        var cacheReadable = true;
        try
        {
            // GET only. Reading never renews the expiry.
            var raw = await cache.StringGetAsync(key);
            if (raw.HasValue)
            {
                if (TryReadEnvelope(raw.ToString(), request, out var cachedItems))
                {
                    log("hit");
                    return new SearchOutcome(key, "hit", "Redis", "not needed", cachedItems);
                }
                log("invalid");
                status = "invalid";
            }
            else
            {
                log("miss");
                status = "miss";
            }
        }
        catch (Exception e) when (e is RedisException or TimeoutException)
        {
            log($"cache unavailable ({e.GetType().Name})");
            status = "cache unavailable";
            cacheReadable = false;
        }

        var (items, cacheWrite) = await LoadAndStore(key, request, cacheReadable);
        return new SearchOutcome(key, status, "MongoDB", cacheWrite, items);
    }

    async Task<(List<Journey> Items, string CacheWrite)> LoadAndStore(
        string key, SearchRequest request, bool cacheReadable)
    {
        if (!Coalesce) return await LoadAndStoreCore(key, request, cacheReadable);

        var lazy = inFlight.GetOrAdd(key, _ => new(() => LoadAndStoreCore(key, request, cacheReadable)));
        try
        {
            return await lazy.Value;
        }
        finally
        {
            inFlight.TryRemove(new KeyValuePair<string, Lazy<Task<(List<Journey>, string)>>>(key, lazy));
        }
    }

    async Task<(List<Journey> Items, string CacheWrite)> LoadAndStoreCore(
        string key, SearchRequest request, bool cacheReadable)
    {
        List<Journey> items;
        try
        {
            items = await source.Fetch(request);
        }
        catch (Exception e)
        {
            // The driver's message holds the whole cluster state. One short line is enough here.
            var reason = e.Message.Split('\n')[0].Trim();
            if (reason.Length > 100) reason = reason[..100] + "...";
            throw new SearchFailedException(
                $"MongoDB search failed and there is no usable cached result ({e.GetType().Name}: {reason})", e);
        }

        // The read already failed, so a write would only add another wait.
        if (!cacheReadable) return (items, "skipped, cache unavailable");

        if (DelayBeforeCacheWriteMilliseconds > 0)
            await Task.Delay(DelayBeforeCacheWriteMilliseconds);

        try
        {
            var envelope = new JsonObject
            {
                ["schemaVersion"] = SchemaVersion,
                ["cachedAtUtc"] = DateTimeOffset.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture),
                ["items"] = JsonSerializer.SerializeToNode(items, Json),
            };
            // Value and expiry are set in one command.
            await cache.StringSetAsync(key, envelope.ToJsonString(), ttl);
            return (items, $"ok, expires in {ttl.TotalSeconds:0}s");
        }
        catch (Exception e) when (e is RedisException or TimeoutException)
        {
            // The search itself succeeded, so the result is still returned.
            log("cache write failed");
            return (items, "failed");
        }
    }

    // A cached value is used only if it is readable JSON, has the expected schema
    // version and a timestamp, and holds valid journeys for this exact request.
    static bool TryReadEnvelope(string text, SearchRequest request, out List<Journey> items)
    {
        items = [];
        try
        {
            if (JsonNode.Parse(text) is not JsonObject root) return false;

            if (root["schemaVersion"] is not JsonValue version
                || !version.TryGetValue<int>(out var versionNumber)
                || versionNumber != SchemaVersion) return false;

            if (root["cachedAtUtc"] is not JsonValue stamp
                || !stamp.TryGetValue<string>(out var stampText)
                || !DateTimeOffset.TryParse(stampText, CultureInfo.InvariantCulture,
                    DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out _)) return false;

            if (root["items"] is not JsonArray array) return false;

            var parsed = new List<Journey>();
            foreach (var node in array)
            {
                if (node is null) return false;
                var journey = node.Deserialize<Journey>(Json);
                if (journey is null || !IsValidFor(journey, request)) return false;
                parsed.Add(journey);
            }

            items = parsed;
            return true;
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or FormatException)
        {
            return false;
        }
    }

    static bool IsValidFor(Journey journey, SearchRequest request) =>
        journey.CityId == request.CityId
        && journey.FromStopId == request.FromStopId
        && journey.ToStopId == request.ToStopId
        && !string.IsNullOrWhiteSpace(journey.RouteId)
        && !string.IsNullOrWhiteSpace(journey.TripId)
        && !string.IsNullOrWhiteSpace(journey.Currency)
        && journey.AvailableSeats >= 0
        && journey.Price >= 0
        && journey.DepartureUtc >= request.Start
        && journey.DepartureUtc < request.End;
}
