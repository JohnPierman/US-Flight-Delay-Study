"""Directly recompute recent-airport features for real sampled flights."""
from datetime import timedelta
from zoneinfo import ZoneInfo
import math
import polars as pl
from build_61 import OUTPUT, month_neighbors

features = pl.read_parquet(OUTPUT / "monthly" / "2024-01.parquet").sample(n=25, seed=487)
cols = ["flight_id", "Origin", "origin_timezone", "actual_departure_utc", "scheduled_departure_utc",
        "departure_delay_minutes", "Cancelled"]
raw = pl.concat([pl.read_parquet(p, columns=cols) for p in month_neighbors(2024, 1)], how="vertical_relaxed")
source = raw.join(features.select("flight_id"), on="flight_id", how="semi")
records = {r["flight_id"]: r for r in source.to_dicts()}
checked = 0
for row in features.to_dicts():
    target = records[row["flight_id"]]
    cutoff = target["scheduled_departure_utc"] - timedelta(hours=1)
    zone = ZoneInfo(target["origin_timezone"])
    day = cutoff.astimezone(zone).date()
    events = raw.filter((pl.col("Origin") == target["Origin"]) & (pl.col("flight_id") != row["flight_id"]) &
        (pl.col("Cancelled") == 0) & pl.col("actual_departure_utc").is_not_null() &
        pl.col("departure_delay_minutes").is_finite() & (pl.col("actual_departure_utc") < cutoff))
    near = events.filter(pl.col("actual_departure_utc") >= cutoff-timedelta(hours=3))
    today = events.filter(pl.col("actual_departure_utc").dt.convert_time_zone(target["origin_timezone"]).dt.date() == day)
    assert near.height == row["Previous three-hour completed origin departures"]
    if near.height:
        assert math.isclose(near["departure_delay_minutes"].mean(),row["Previous three-hour average origin departure delay"],abs_tol=1e-8)
    assert today.height == row["Earlier same-day completed origin departures"]
    assert math.isclose(today["departure_delay_minutes"].sum() or 0,row["Earlier same-day cumulative origin departure delay"],abs_tol=1e-8)
    checked += 1
print(f"Direct history check passed for {checked} January 2024 flights")
