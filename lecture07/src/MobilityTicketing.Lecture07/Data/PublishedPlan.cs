namespace MobilityTicketing.Lecture07.Data;

// Header of a published dispatch plan. See 03-read-model.sql.
public class PublishedPlan
{
    public string Id { get; set; } = "";
    public DateTime WindowFromUtc { get; set; }
    public DateTime WindowToUtc { get; set; }
    public DateTime PublishedAtUtc { get; set; }
    // virtual: the lazy-loading baseline builds the whole model with proxies, and EF
    // requires every navigation in the model to be virtual for that.
    public virtual List<PublishedPlanRoute> Routes { get; set; } = [];
}

// One route as it was displayed when the plan was published.
public class PublishedPlanRoute
{
    public string PlanId { get; set; } = "";
    public string RouteId { get; set; } = "";
    public string RouteName { get; set; } = "";
    public int ScheduledTripCount { get; set; }
    public DateTime? NextDepartureUtc { get; set; }
}
