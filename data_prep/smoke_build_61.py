"""Exercise the complete feature mapping on a small real-flight sample.

This creates only temporary files in data/_archive/smoke/model_61_smoke. Weather and forecast
fields are deliberately missing; it is not a model dataset or a source audit.
"""
from pathlib import Path
import sys
import polars as pl
import build_61 as b

root = b.ROOT
src = b.month_path(b.SRC, 2024, 1, "flights.parquet")
if not src.exists():
    sys.exit("January 2024 intermediate partition is required")
work = root / "data" / "_archive" / "smoke" / "model_61_smoke"
model = work / "flights_model_ready"
target = b.month_path(model, 2024, 1, "part.parquet")
target.parent.mkdir(parents=True, exist_ok=True)
frame = (pl.read_parquet(src).filter((pl.col("Cancelled") == 0) &
         pl.col("departure_delay_minutes").is_not_null() & pl.col("scheduled_departure_utc").is_not_null() &
         pl.col("actual_departure_utc").is_not_null()).head(1000)
         .with_columns((pl.col("scheduled_departure_utc")-pl.duration(minutes=60)).alias("prediction_cutoff_utc")))
fields = ["temperature_c", "dewpoint_c", "relative_humidity_pct", "wind_speed_kt", "wind_direction_deg",
          "wind_gust_kt", "visibility_m", "altimeter_hpa", "precipitation_mm", "precipitation_trace",
          "cloud_ceiling_ft", "weather_codes", "station", "weather_age_minutes"]
for prefix in ("predictive_origin_", "predictive_destination_"):
    frame = frame.with_columns([pl.lit(None, dtype=pl.Boolean if c == "precipitation_trace" else
                      pl.String if c in ("weather_codes", "station") else pl.Float64).alias(prefix+c) for c in fields])
forecast = {"station": pl.String, "issued_utc": pl.Datetime("us", "UTC"),
            "valid_from_utc": pl.Datetime("us", "UTC"), "valid_until_utc": pl.Datetime("us", "UTC"),
            "sknt": pl.Float64, "gust": pl.Float64, "drct": pl.Float64, "visibility": pl.Float64,
            "presentwx": pl.String, "skyc": pl.String, "skyl": pl.String}
frame = frame.with_columns([pl.lit(None, dtype=t).alias("destination_forecast_"+c) for c, t in forecast.items()])
frame.write_parquet(target)
b.MODEL = model
daily = pl.DataFrame(schema={"Origin": pl.String, "day": pl.Date, "daily": pl.UInt32})
weekly = pl.DataFrame(schema={"Origin": pl.String, "week": pl.Date, "weekly": pl.Float64})
import csv
with b.VARIABLES.open(newline="", encoding="utf-8") as f:
    inventory = list(csv.DictReader(f))
result = b.convert_month(2024, 1, daily, weekly, inventory)
assert result.height == 1000 and len(result.columns) == 67
assert result["flight_id"].n_unique() == 1000
print(f"Complete feature mapping: {result.height} rows, {len(result.columns)} columns; no row multiplication")
