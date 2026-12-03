-- Published dispatch plans in lab07: one header row per plan, one detail row per route.
--
-- A plan is a COPY of the values shown when it was published. The detail rows
-- deliberately have no foreign key to lab07.routes: renaming a route or cancelling
-- a trip must never reach back into a saved plan, and the plan keeps its row even
-- if the route is later changed or removed.
--
-- Header and details are written in one transaction (see PublishSnapshotCommand).
-- The window is stored exactly as published. It is validated to whole
-- microseconds, which is what timestamptz stores, so an identical retry compares equal.
create table lab07.published_plans (
    id text primary key check (btrim(id) <> ''),
    window_from_utc timestamptz not null,
    window_to_utc timestamptz not null,
    published_at_utc timestamptz not null,
    check (window_to_utc > window_from_utc)
);

-- The primary key (plan_id, route_id) serves "all rows of one plan in route order"
-- with a single index range scan. next_departure_utc is null for a route with no
-- departures in the window.
create table lab07.published_plan_routes (
    plan_id text not null references lab07.published_plans(id),
    route_id text not null,
    route_name text not null,
    scheduled_trip_count integer not null check (scheduled_trip_count >= 0),
    next_departure_utc timestamptz,
    primary key (plan_id, route_id)
);
