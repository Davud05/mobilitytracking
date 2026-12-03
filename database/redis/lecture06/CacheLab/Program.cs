// CacheLab commands, run from the repository root:
//   dotnet run --project database/redis/lecture06/CacheLab -- <command> [options]
//
//   search [morning|evening|<invalid window>] [--ttl 20] [--uncached] [--write-delay ms]
//   key-tests
//   incomplete-key
//   concurrent [--requests 10] [--delay 200] [--coalesce] [--ttl 20]
//
// Exit codes: 0 ok, 1 rejected input or failed key test, 2 search error.
using System.Diagnostics;
using System.Text.Json;
using StackExchange.Redis;

var jsonOptions = new JsonSerializerOptions(JsonSerializerDefaults.Web);

var morning = new SearchRequest("CPH", "STOP-NORREPORT", "STOP-AIRPORT",
    DateTimeOffset.Parse("2026-10-02T06:00:00Z"),
    DateTimeOffset.Parse("2026-10-02T07:00:00Z"));
var evening = morning with
{
    Start = DateTimeOffset.Parse("2026-10-02T18:00:00Z"),
    End = DateTimeOffset.Parse("2026-10-02T19:00:00Z"),
};

var command = args.FirstOrDefault() ?? "search";
var positional = new List<string>();
var options = new Dictionary<string, string>();
for (var i = 1; i < args.Length; i++)
{
    if (args[i].StartsWith("--"))
    {
        var hasValue = i + 1 < args.Length && !args[i + 1].StartsWith("--");
        options[args[i][2..]] = hasValue ? args[++i] : "true";
    }
    else
    {
        positional.Add(args[i]);
    }
}

int IntOption(string name, int fallback) => options.TryGetValue(name, out var v) ? int.Parse(v) : fallback;
bool Flag(string name) => options.ContainsKey(name);

return command switch
{
    "key-tests" => KeyTests(),
    "search" => await RunSearch(),
    "incomplete-key" => await IncompleteKey(),
    "concurrent" => await Concurrent(),
    _ => Unknown(),
};

int Unknown()
{
    Console.Error.WriteLine($"unknown command '{command}'. Use search, key-tests, incomplete-key or concurrent.");
    return 1;
}

// One multiplexer for the whole run. These settings keep waits short and let the
// program start while Redis is down.
async Task<(ConnectionMultiplexer Redis, long Milliseconds)> ConnectRedis()
{
    var sw = Stopwatch.StartNew();
    var redisOptions = ConfigurationOptions.Parse("127.0.0.1:6379");
    redisOptions.AbortOnConnectFail = false;
    redisOptions.ConnectTimeout = 500;
    redisOptions.AsyncTimeout = 500;
    redisOptions.ConnectRetry = 1;
    // Without this, commands wait in a queue for a connection that is not coming.
    redisOptions.BacklogPolicy = BacklogPolicy.FailFast;
    var redis = await ConnectionMultiplexer.ConnectAsync(redisOptions);
    return (redis, sw.ElapsedMilliseconds);
}

void Report(string key, SearchOutcome outcome, int mongoCalls, long searchMs, long? connectMs)
{
    // One JSON array on its own line, then the facts recorded for every test.
    Console.WriteLine(JsonSerializer.Serialize(outcome.Items, jsonOptions));
    Console.WriteLine($"key: {key}");
    Console.WriteLine($"cache: {outcome.CacheStatus}");
    Console.WriteLine($"dataSource: {outcome.DataSource}");
    Console.WriteLine($"cacheWrite: {outcome.CacheWrite}");
    Console.WriteLine($"tripIds: {JsonSerializer.Serialize(outcome.Items.Select(j => j.TripId))}");
    Console.WriteLine($"mongoCalls: {mongoCalls}");
    if (connectMs is not null) Console.WriteLine($"redisConnectMs: {connectMs}");
    Console.WriteLine($"elapsedMs: {searchMs}");
}

async Task<int> RunSearch()
{
    var window = positional.FirstOrDefault() ?? "morning";
    var request = window switch
    {
        "morning" => morning,
        "evening" => evening,
        // Windows that must be rejected before Redis or MongoDB is used.
        "end-equals-start" => morning with { End = morning.Start },
        "end-before-start" => morning with { End = morning.Start.AddHours(-1) },
        "empty-origin" => morning with { FromStopId = "" },
        _ => throw new ArgumentException($"unknown window '{window}'"),
    };

    var source = new MongoJourneySearch();
    long? connectMs = null;
    var sw = new Stopwatch();
    try
    {
        CacheKey.Validate(request);

        if (Flag("uncached"))
        {
            sw.Start();
            var items = await source.Fetch(request);
            sw.Stop();
            Report("none, cache not used",
                new SearchOutcome("none, cache not used", "not used", "MongoDB", "not used", items),
                source.Calls, sw.ElapsedMilliseconds, null);
            return 0;
        }

        var (redis, connect) = await ConnectRedis();
        connectMs = connect;
        var cached = new CachedJourneySearch(source, redis.GetDatabase(),
            TimeSpan.FromSeconds(IntOption("ttl", 20)), Console.WriteLine)
        {
            DelayBeforeCacheWriteMilliseconds = IntOption("write-delay", 0),
        };

        sw.Start();
        var outcome = await cached.Search(request);
        sw.Stop();
        Report(outcome.Key, outcome, source.Calls, sw.ElapsedMilliseconds, connectMs);
        await redis.DisposeAsync();
        return 0;
    }
    catch (ArgumentException e)
    {
        Console.Error.WriteLine($"rejected: {e.Message}");
        Console.WriteLine($"mongoCalls: {source.Calls}");
        return 1;
    }
    catch (Exception e)
    {
        // A failed search is reported as a failure. It is never printed as [].
        sw.Stop();
        Console.Error.WriteLine($"search error: {e.Message}");
        Console.WriteLine($"mongoCalls: {source.Calls}");
        if (connectMs is not null) Console.WriteLine($"redisConnectMs: {connectMs}");
        Console.WriteLine($"elapsedMs: {sw.ElapsedMilliseconds}");
        return 2;
    }
}

// Section 2: the key has no times, so every window on that route shares one entry.
async Task<int> IncompleteKey()
{
    var source = new MongoJourneySearch();
    var (redis, _) = await ConnectRedis();
    var cache = redis.GetDatabase();

    var key = CacheKey.Incomplete(morning);
    Console.WriteLine($"incomplete key: {key}");
    Console.WriteLine($"same key for the evening search: {CacheKey.Incomplete(evening) == key}");

    var morningResult = await source.Fetch(morning);
    await cache.StringSetAsync(key, JsonSerializer.Serialize(morningResult, jsonOptions), TimeSpan.FromMinutes(5));
    Console.WriteLine($"stored morning result under it for 5 minutes: {JsonSerializer.Serialize(morningResult.Select(j => j.TripId))}");

    var eveningResult = await source.Fetch(evening);
    Console.WriteLine($"uncached evening search: {JsonSerializer.Serialize(eveningResult, jsonOptions)}");

    await redis.DisposeAsync();
    return 0;
}

// Section 7: ten searches at once, twice in a row.
async Task<int> Concurrent()
{
    var requests = IntOption("requests", 10);
    var source = new MongoJourneySearch { DelayMilliseconds = IntOption("delay", 200) };
    var (redis, _) = await ConnectRedis();
    var cached = new CachedJourneySearch(source, redis.GetDatabase(),
        TimeSpan.FromSeconds(IntOption("ttl", 20)))
    {
        Coalesce = Flag("coalesce"),
    };

    Console.WriteLine($"key: {CacheKey.ForSearch(morning)}");
    Console.WriteLine($"requests per batch: {requests}, artificial MongoDB delay: {source.DelayMilliseconds} ms, coalesce: {Flag("coalesce")}");

    for (var batch = 1; batch <= 2; batch++)
    {
        var before = source.Calls;
        var sw = Stopwatch.StartNew();
        var outcomes = await Task.WhenAll(Enumerable.Range(0, requests).Select(_ => cached.Search(morning)));
        sw.Stop();

        var statuses = string.Join(", ", outcomes.GroupBy(o => o.CacheStatus).OrderBy(g => g.Key)
            .Select(g => $"{g.Key}={g.Count()}"));
        var ids = outcomes.Select(o => string.Join('+', o.Items.Select(j => j.TripId))).Distinct();
        Console.WriteLine($"batch {batch}: mongoCalls={source.Calls - before} elapsedMs={sw.ElapsedMilliseconds} statuses=[{statuses}] tripIds=[{string.Join(" | ", ids)}]");
    }

    source.DelayMilliseconds = 0;
    Console.WriteLine($"total mongoCalls: {source.Calls}. The artificial delay is removed again.");
    await redis.DisposeAsync();
    return 0;
}

// Section 2: the four required checks, plus rejections and case sensitivity.
int KeyTests()
{
    var failures = 0;

    void Check(string name, bool pass, string detail)
    {
        if (!pass) failures++;
        Console.WriteLine($"{(pass ? "PASS" : "FAIL")}  {name}");
        Console.WriteLine($"      {detail}");
    }

    void CheckKeys(string name, SearchRequest a, SearchRequest b, bool expectSame)
    {
        var (keyA, keyB) = (CacheKey.ForSearch(a), CacheKey.ForSearch(b));
        Check(name, (keyA == keyB) == expectSame,
            $"{keyA}{Environment.NewLine}      {keyB}");
    }

    void CheckRejected(string name, SearchRequest request, string expectedMessage)
    {
        try
        {
            var key = CacheKey.ForSearch(request);
            Check(name, false, $"built a key instead: {key}");
        }
        catch (ArgumentException e)
        {
            Check(name, e.Message == expectedMessage, $"rejected: {e.Message}");
        }
    }

    CheckKeys("Morning and evening searches", morning, evening, expectSame: false);
    CheckKeys("Origin and destination reversed", morning,
        morning with { FromStopId = morning.ToStopId, ToStopId = morning.FromStopId }, expectSame: false);
    CheckKeys("The same instant written as 06:00Z or 08:00+02:00", morning,
        morning with
        {
            Start = DateTimeOffset.Parse("2026-10-02T08:00:00+02:00"),
            End = DateTimeOffset.Parse("2026-10-02T09:00:00+02:00"),
        }, expectSame: true);
    CheckKeys("Stop pairs A:B / C and A / B:C",
        morning with { FromStopId = "A:B", ToStopId = "C" },
        morning with { FromStopId = "A", ToStopId = "B:C" }, expectSame: false);
    CheckKeys("IDs are case-sensitive", morning, morning with { CityId = "cph" }, expectSame: false);

    CheckRejected("Empty origin is rejected", morning with { FromStopId = "" }, "fromStopId must not be empty");
    CheckRejected("Empty city is rejected", morning with { CityId = "  " }, "cityId must not be empty");
    CheckRejected("End equal to start is rejected", morning with { End = morning.Start }, "end must be after start");
    CheckRejected("End before start is rejected", morning with { End = morning.Start.AddHours(-1) }, "end must be after start");

    Console.WriteLine();
    Console.WriteLine(failures == 0 ? "All key checks passed" : $"{failures} failing");
    return failures == 0 ? 0 : 1;
}
