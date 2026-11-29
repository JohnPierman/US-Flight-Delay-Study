"""Create 2023-2025 model data, with cutoff-safe historical features.

Run after previous_work/src/main.py --workspace data/full-rebuild. The output is
one CSV plus monthly Parquet checkpoints; no future target outcome is a model
input. See data_prep/README.md for assumptions and rebuild instructions.
"""
from __future__ import annotations
import argparse
import csv
import gc
import json
import shutil
from datetime import datetime, timezone
from pathlib import Path
import polars as pl

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data" / "full-rebuild" / "data"
SRC = DATA / "intermediate" / "bts_flights"
MODEL = DATA / "processed" / "history" / "flights_model_ready"
OUTPUT = ROOT / "data" / "model_61"
VARIABLES = ROOT / "linear_model" / "candidate_variables.csv"
START = datetime(2023, 1, 2, tzinfo=timezone.utc)  # conservative history warm-up


def month_path(base: Path, year: int, month: int, name: str) -> Path:
    return base / f"year={year}" / f"month={month:02d}" / name


def month_neighbors(year: int, month: int):
    serial = year * 12 + month - 1
    for value in range(serial - 1, serial + 2):
        y, m = divmod(value, 12)
        path = month_path(SRC, y, m + 1, "flights.parquet")
        if path.exists():
            yield path


def cutoff_local_dates(frame: pl.DataFrame) -> pl.DataFrame:
    """Local date and midnight for the cutoff using the origin time zone."""
    pieces = []
    for (zone,), part in frame.partition_by("origin_timezone", as_dict=True).items():
        if zone is None:
            pieces.append(part.with_columns(pl.lit(None, dtype=pl.Date).alias("_local_cutoff_day"),
                pl.lit(None, dtype=pl.Datetime("us", "UTC")).alias("_local_midnight")))
        else:
            local = pl.col("prediction_cutoff_utc").dt.convert_time_zone(zone)
            pieces.append(part.with_columns(local.dt.date().alias("_local_cutoff_day")).with_columns(
                pl.col("_local_cutoff_day").cast(pl.Datetime("us"))
                .dt.replace_time_zone(zone, ambiguous="null", non_existent="null")
                .dt.convert_time_zone("UTC").alias("_local_midnight")))
    return pl.concat(pieces, how="vertical_relaxed")


def scheduled_counts() -> tuple[pl.DataFrame, pl.DataFrame]:
    paths = sorted(SRC.glob("year=*/month=*/flights.parquet"))
    if len(paths) != 36:
        raise RuntimeError(f"Expected 36 source flight partitions; found {len(paths)}")
    dep = pl.col("CRSDepTime").cast(pl.Int32, strict=False)
    day = (pl.col("FlightDate").str.to_date(strict=False) + pl.duration(days=(dep == 2400).cast(pl.Int32)))
    daily = (pl.scan_parquet(paths).filter(dep.is_not_null() & (dep >= 0) & (dep % 100 < 60)
                & ((dep < 2400) | (dep == 2400)) & pl.col("Origin").is_not_null())
             .select("Origin", day.alias("day")).group_by("Origin", "day").len().collect(engine="streaming"))
    week = pl.col("day") - pl.duration(days=pl.col("day").dt.weekday() - 1)
    weekly = daily.with_columns(week.alias("week")).group_by("Origin", "week").agg((pl.col("len").sum()/7).alias("weekly"))
    return daily.rename({"len": "daily"}), weekly


def aircraft_links(history: pl.DataFrame) -> pl.DataFrame:
    """Link scheduled legs without consulting target-flight outcomes."""
    x = history.filter(pl.col("Tail_Number").is_not_null() & pl.col("scheduled_departure_utc").is_not_null())
    x = x.sort(["Tail_Number", "scheduled_departure_utc", "flight_id"]).with_columns(
        pl.struct("Tail_Number", "scheduled_departure_utc").is_duplicated().alias("_tie"))
    shift = ["Dest", "scheduled_arrival_utc", "actual_arrival_utc", "ArrDelay", "Cancelled", "Diverted", "_tie"]
    x = x.with_columns([pl.col(c).shift(1).over("Tail_Number").alias("_prev_"+c) for c in shift])
    turn = (pl.col("scheduled_departure_utc") - pl.col("_prev_scheduled_arrival_utc")).dt.total_minutes()
    linked = (~pl.col("_tie") & ~pl.col("_prev__tie").fill_null(True) &
              (pl.col("Origin") == pl.col("_prev_Dest")) & turn.is_between(0, 720, closed="both")).fill_null(False)
    known = (linked & (pl.col("_prev_actual_arrival_utc") <= pl.col("prediction_cutoff_utc")) &
             (pl.col("_prev_Cancelled") == 0) & (pl.col("_prev_Diverted") == 0) &
             pl.col("_prev_ArrDelay").is_not_null()).fill_null(False)
    return x.select("flight_id", known.alias("_prior_known"),
                    pl.when(known).then(pl.col("_prev_ArrDelay")).otherwise(None).alias("_prior_delay"),
                    pl.when(linked).then(turn).otherwise(None).alias("_turn_minutes"))


def rolling_events(history: pl.DataFrame, targets: pl.DataFrame) -> pl.DataFrame:
    """Summaries of other completed origin departures strictly before cutoff."""
    events = (history.filter((pl.col("Cancelled") == 0) & pl.col("actual_departure_utc").is_not_null()
                             & pl.col("departure_delay_minutes").is_finite() & pl.col("Origin").is_not_null())
              .group_by("Origin", "actual_departure_utc")
              .agg(pl.len().alias("_count"), pl.col("departure_delay_minutes").sum().alias("_delay"))
              .sort(["Origin", "actual_departure_utc"])
              .with_columns(pl.col("_count").cum_sum().over("Origin").alias("_total_count"),
                            pl.col("_delay").cum_sum().over("Origin").alias("_total_delay"))
              .sort("actual_departure_utc"))

    def lookup(timecol: str, label: str) -> pl.DataFrame:
        q = targets.select("flight_id", "Origin", timecol).filter(pl.col(timecol).is_not_null()).sort(timecol)
        return (q.join_asof(events, left_on=timecol, right_on="actual_departure_utc", by="Origin",
                            strategy="backward", allow_exact_matches=False, check_sortedness=False)
                .select("flight_id", pl.col("_total_count").fill_null(0).alias(label+"_count"),
                        pl.col("_total_delay").fill_null(0).alias(label+"_delay")))

    q = targets.with_columns((pl.col("prediction_cutoff_utc") - pl.duration(hours=3)).alias("_three_start"))
    # Lookup uses q so the three-hour start is present.
    original = targets
    targets = q
    end = lookup("prediction_cutoff_utc", "_end")
    start = lookup("_three_start", "_start")
    day = lookup("_local_midnight", "_day")
    x = original.join(end, on="flight_id", how="left", validate="1:1")
    x = x.join(start, on="flight_id", how="left", validate="1:1").join(day, on="flight_id", how="left", validate="1:1")
    # Remove the target's own departure if it was already in the event history.
    self_in = ((pl.col("Cancelled") == 0) & pl.col("actual_departure_utc").is_not_null() &
               pl.col("departure_delay_minutes").is_finite() &
               (pl.col("actual_departure_utc") < pl.col("prediction_cutoff_utc"))).fill_null(False)
    self_three = (self_in & (pl.col("actual_departure_utc") >= pl.col("prediction_cutoff_utc") - pl.duration(hours=3))).fill_null(False)
    self_day = (self_in & (pl.col("actual_departure_utc") >= pl.col("_local_midnight"))).fill_null(False)
    n3 = pl.col("_end_count") - pl.col("_start_count") - self_three.cast(pl.Int64)
    s3 = pl.col("_end_delay") - pl.col("_start_delay") - pl.when(self_three).then(pl.col("departure_delay_minutes")).otherwise(0)
    nd = pl.col("_end_count") - pl.col("_day_count") - self_day.cast(pl.Int64)
    sd = pl.col("_end_delay") - pl.col("_day_delay") - pl.when(self_day).then(pl.col("departure_delay_minutes")).otherwise(0)
    ok = (pl.col("prediction_cutoff_utc") >= pl.lit(START)) & pl.col("_local_midnight").is_not_null()
    return x.select("flight_id", pl.when(ok).then(n3).otherwise(None).alias("_recent_count"),
                    pl.when(ok & (n3 > 0)).then(s3/n3).otherwise(None).alias("_recent_mean"),
                    pl.when(ok).then(nd).otherwise(None).alias("_day_count_out"),
                    pl.when(ok).then(sd).otherwise(None).alias("_day_delay_out"))


def convert_month(year: int, month: int, daily: pl.DataFrame, weekly: pl.DataFrame, inventory: list[dict]) -> pl.DataFrame:
    path = month_path(MODEL, year, month, "part.parquet")
    flights = pl.read_parquet(path)
    cols = ["flight_id", "Tail_Number", "Origin", "Dest", "origin_timezone", "scheduled_departure_utc",
            "scheduled_arrival_utc", "actual_departure_utc", "actual_arrival_utc", "departure_delay_minutes",
            "ArrDelay", "Cancelled", "Diverted"]
    history = pl.concat([pl.read_parquet(p, columns=cols) for p in month_neighbors(year, month)], how="vertical_relaxed")
    history = history.with_columns((pl.col("scheduled_departure_utc") - pl.duration(minutes=60)).alias("prediction_cutoff_utc"))
    target_ids = flights.select("flight_id")
    target_history = history.join(target_ids, on="flight_id", how="semi")
    targets = cutoff_local_dates(target_history)
    links = aircraft_links(history).join(target_ids, on="flight_id", how="semi")
    events = rolling_events(history, targets)
    clocks = pl.col("CRSDepTime").cast(pl.Int32, strict=False)
    local_day = pl.col("FlightDate").str.to_date(strict=False) + pl.duration(days=(clocks == 2400).cast(pl.Int32))
    flights = (flights.with_columns(local_day.alias("_flight_day"),
        ((clocks // 100 * 60 + clocks % 100) % 1440).alias("_departure_minute"))
        .join(targets.select("flight_id", "_local_cutoff_day"), on="flight_id", how="left", validate="1:1")
        .join(links, on="flight_id", how="left", validate="1:1")
        .join(events, on="flight_id", how="left", validate="1:1"))
    cutoff_day = pl.col("_local_cutoff_day")
    flights = flights.with_columns((cutoff_day-pl.duration(days=1)).alias("_daily_day"),
        (cutoff_day-pl.duration(days=cutoff_day.dt.weekday()-1+7)).alias("_weekly_start"))
    flights = flights.join(daily, left_on=["Origin", "_daily_day"], right_on=["Origin", "day"], how="left", validate="m:1")
    flights = flights.join(weekly, left_on=["Origin", "_weekly_start"], right_on=["Origin", "week"], how="left", validate="m:1")
    flights = flights.with_columns(
        pl.when(pl.col("_daily_day") >= pl.date(2023, 1, 1)).then(pl.col("daily").fill_null(0)).otherwise(None).alias("_traffic_daily"),
        pl.when(pl.col("_weekly_start") >= pl.date(2023, 1, 1)).then(pl.col("weekly").fill_null(0)).otherwise(None).alias("_traffic_weekly"))
    airports = pl.read_parquet(DATA / "intermediate" / "airport_metadata.parquet")
    for prefix, key in (("origin", "Origin"), ("destination", "Dest")):
        location = airports.select(pl.col("code").alias(key), pl.col("latitude").alias("_"+prefix+"_lat"),
                                   pl.col("longitude").alias("_"+prefix+"_lon"))
        flights = flights.join(location, on=key, how="left", validate="m:1")

    arrclock = pl.col("CRSArrTime").cast(pl.Int32, strict=False)
    output = {
        "C1": pl.col("_departure_minute"), "C2": pl.col("_flight_day").dt.week(),
        "1": pl.col("Origin"), "2": pl.col("Dest"), "3": pl.col("Reporting_Airline"),
        "4": pl.col("Flight_Number_Reporting_Airline"), "5": pl.col("Distance"), "6": pl.col("CRSElapsedTime"),
        "7": ((arrclock // 100 * 60 + arrclock % 100) % 1440), "8": pl.col("_flight_day").dt.weekday(),
        "9": pl.col("_origin_lat"), "10": pl.col("_origin_lon"), "11": pl.col("_destination_lat"),
        "12": pl.col("_destination_lon"), "13": pl.col("_flight_day").dt.year(),
        "14": pl.col("_traffic_daily"), "15": pl.col("_traffic_weekly"), "16": pl.col("_recent_mean"),
        "17": pl.col("_recent_count"), "18": pl.col("_day_delay_out"), "19": pl.col("_day_count_out"),
        "20": pl.col("_prior_delay"), "21": pl.col("_prior_known").fill_null(False), "22": pl.col("_turn_minutes"),
    }
    weather = ["temperature_c", "dewpoint_c", "relative_humidity_pct", "wind_speed_kt", "wind_direction_deg",
               "wind_gust_kt", "visibility_m", "altimeter_hpa", "precipitation_mm", "precipitation_trace",
               "cloud_ceiling_ft", "weather_codes", "station", "weather_age_minutes"]
    for prefix, start in (("predictive_origin_", 23), ("predictive_destination_", 37)):
        for index, field in enumerate(weather):
            value = pl.col(prefix+field)
            if field == "precipitation_trace":
                value = pl.when(pl.col(prefix+"precipitation_mm").is_null() & ~value.fill_null(False)).then(None).otherwise(value)
            output[str(start+index)] = value
    forecast = "destination_forecast_"
    output.update({"51": pl.col(forecast+"station"),
        "52": (pl.col("prediction_cutoff_utc")-pl.col(forecast+"issued_utc")).dt.total_minutes(),
        "53": (pl.col("scheduled_arrival_utc")-pl.col(forecast+"valid_from_utc")).dt.total_minutes(),
        "54": (pl.col(forecast+"valid_until_utc")-pl.col("scheduled_arrival_utc")).dt.total_minutes(),
        "55": pl.col(forecast+"sknt"), "56": pl.col(forecast+"gust"), "57": pl.col(forecast+"drct"),
        "58": pl.col(forecast+"visibility"), "59": pl.col(forecast+"presentwx"),
        "60": pl.col(forecast+"skyc"), "61": pl.col(forecast+"skyl")})
    if set(output) != {row["id"] for row in inventory}:
        raise RuntimeError("Feature mapping does not match the variable inventory")
    result = flights.select("flight_id", pl.col("_flight_day").alias("scheduled_local_date"),
                            "prediction_cutoff_utc", "departure_delay_minutes",
                            *[output[row["id"]].alias(row["variable"]) for row in inventory])
    if result.height != flights.height or result["flight_id"].n_unique() != result.height:
        raise RuntimeError("Feature joins changed rows or duplicated flights")
    if result.filter(pl.col("Previous arrival delay for same aircraft if known by cutoff").is_not_null() &
                     ~pl.col("Previous aircraft arrival known by cutoff")).height:
        raise RuntimeError("A prior delay was included without a known arrival")
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--month", help="Build one YYYY-MM month only (for checks)")
    parser.add_argument("--available", action="store_true", help="Build available completed source months without exporting the full CSV")
    args = parser.parse_args()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    paths = sorted(MODEL.glob("year=*/month=*/part.parquet"))
    if len(paths) != 36 and not (args.month or args.available):
        raise RuntimeError(f"Expected 36 model-ready partitions, found {len(paths)}. Complete the source rebuild first.")
    with VARIABLES.open(newline="", encoding="utf-8") as f:
        inventory = list(csv.DictReader(f))
    if len(inventory) != 63:
        raise RuntimeError("Expected 61 candidate variables and two controls")
    daily, weekly = scheduled_counts()
    for year in range(2023, 2026):
        for month in range(1, 13):
            label = f"{year}-{month:02d}"
            if args.month and args.month != label:
                continue
            if not month_path(MODEL, year, month, "part.parquet").exists():
                if args.available:
                    continue
                raise RuntimeError(f"Model-ready source partition is missing for {label}")
            target = OUTPUT / "monthly" / f"{label}.parquet"
            if target.exists():
                print(f"{label}: using existing checkpoint", flush=True)
                continue
            if shutil.disk_usage(OUTPUT).free < 5 * 1024**3:
                raise RuntimeError("Stopped: less than 5 GiB free; keep existing checkpoints and free space before resuming")
            target.parent.mkdir(parents=True, exist_ok=True)
            frame = convert_month(year, month, daily, weekly, inventory)
            temp = target.with_suffix(".parquet.tmp")
            frame.write_parquet(temp, compression="zstd")
            temp.replace(target)
            print(f"{label}: {frame.height:,} rows", flush=True)
            del frame
            gc.collect()
    if args.month or args.available:
        return
    parts = sorted((OUTPUT / "monthly").glob("*.parquet"))
    if len(parts) != 36:
        raise RuntimeError("Missing monthly feature checkpoints")
    csv_path = ROOT / "data" / "flights_2023_2025_61_variables.csv"
    temp = csv_path.with_suffix(".csv.tmp")
    total = 0
    with temp.open("wb") as stream:
        for index, part in enumerate(parts):
            frame = pl.read_parquet(part)
            frame.write_csv(stream, include_header=index == 0)
            total += frame.height
            if shutil.disk_usage(OUTPUT).free < 5 * 1024**3:
                raise RuntimeError("Stopped CSV export: less than 5 GiB free; monthly checkpoints remain")
    temp.replace(csv_path)
    (OUTPUT / "manifest.json").write_text(json.dumps({"rows": total, "variables": 61, "controls": 2,
        "monthly_files": len(parts), "csv": str(csv_path), "generated_utc": datetime.now(timezone.utc).isoformat(),
        "notes": "Historical timestamps and aircraft assignment availability are not proven."}, indent=2), encoding="utf-8")
    print(f"CSV: {csv_path} ({total:,} rows)", flush=True)


if __name__ == "__main__":
    main()
