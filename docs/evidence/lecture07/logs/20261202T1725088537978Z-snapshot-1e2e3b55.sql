-- Parameters: {"@__snapshotId_0":"scale-plan"}
SELECT t.id, t.window_from_utc, t.window_to_utc, t.published_at_utc, p0.route_id, p0.route_name, p0.scheduled_trip_count, p0.next_departure_utc, p0.plan_id
FROM (
    SELECT p.id, p.window_from_utc, p.window_to_utc, p.published_at_utc
    FROM lab07.published_plans AS p
    WHERE p.id = @__snapshotId_0
    LIMIT 2
) AS t
LEFT JOIN lab07.published_plan_routes AS p0 ON t.id = p0.plan_id
ORDER BY t.id, p0.route_id