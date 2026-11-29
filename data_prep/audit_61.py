"""Check completed feature partitions and record per-variable coverage."""
from pathlib import Path
import csv
import json
import polars as pl

root = Path(__file__).resolve().parents[1]
data = root / "data" / "model_61"
paths = sorted((data / "monthly").glob("*.parquet"))
assert len(paths) == 36, f"Expected 36 feature partitions, found {len(paths)}"
with (root / "linear_model" / "candidate_variables.csv").open(newline="", encoding="utf-8") as f:
    inventory = list(csv.DictReader(f))
expected = ["flight_id", "scheduled_local_date", "prediction_cutoff_utc", "departure_delay_minutes"]
expected += [row["variable"] for row in inventory]
assert len(expected) == 67 and len(set(expected)) == 67
for p in paths:
    assert pl.read_parquet_schema(p).names() == expected, f"Unexpected schema in {p}"
scan = pl.scan_parquet(paths)
summary = scan.select(pl.len().alias("rows"),
    *[pl.col(c).is_not_null().sum().alias(c) for c in expected[4:]],
    (pl.col("Previous arrival delay for same aircraft if known by cutoff").is_not_null() &
     ~pl.col("Previous aircraft arrival known by cutoff")).sum().alias("invalid_prior"),
    (pl.col("Previous three-hour completed origin departures") < 0).sum().alias("negative_recent_count"),
    (pl.col("Earlier same-day completed origin departures") < 0).sum().alias("negative_daily_count")
).collect(engine="streaming").row(0, named=True)
manifest = json.loads((data / "manifest.json").read_text(encoding="utf-8"))
assert summary["rows"] == manifest["rows"], "Partition count disagrees with CSV manifest"
csv_path = root / "data" / "flights_2023_2025_61_variables.csv"
assert csv_path.is_file(), f"Full CSV missing: {csv_path}"
assert Path(manifest["csv"]).resolve() == csv_path.resolve(), "Manifest points to the wrong CSV"
with csv_path.open(newline="", encoding="utf-8") as f:
    assert next(csv.reader(f)) == expected, "CSV header does not match feature partitions"
assert not any(summary[x] for x in ("invalid_prior", "negative_recent_count", "negative_daily_count"))
with (data / "feature_coverage.csv").open("w", newline="", encoding="utf-8") as f:
    writer = csv.writer(f)
    writer.writerow(["id", "variable", "non_missing", "total", "proportion_non_missing"])
    for row in inventory:
        count = summary[row["variable"]]
        writer.writerow([row["id"], row["variable"], count, summary["rows"], count / summary["rows"]])
print(f"Audited {summary['rows']:,} rows, {len(paths)} partitions, 63 variables; timing/count checks passed")
