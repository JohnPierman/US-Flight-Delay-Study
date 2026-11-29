"""Write a tiny synthetic 61-variable fixture for the search smoke test."""
from datetime import date
from pathlib import Path
import csv
import random
import polars as pl

root = Path(__file__).resolve().parents[1]
out = root / "data" / "_archive" / "smoke" / "best_first_smoke" / "monthly"
out.mkdir(parents=True, exist_ok=True)
with (root / "linear_model" / "candidate_variables.csv").open(newline="", encoding="utf-8") as f:
    variables = list(csv.DictReader(f))
rng = random.Random(487)
for year in range(2023, 2026):
    for month in range(1, 13):
        rows = []
        for i in range(100):
            day = date(year, month, i % 28 + 1)
            signal = rng.gauss(0, 1)
            row = {"flight_id": f"{year}-{month:02d}-{i:04d}", "scheduled_local_date": day,
                   "departure_delay_minutes": 9 + 18*signal + rng.gauss(0, 20)}
            for v in variables:
                name, kind = v["variable"], v["type"]
                if v["id"] == "C1": value = rng.randrange(1440)
                elif v["id"] == "C2": value = day.isocalendar().week
                elif v["id"] == "16": value = signal
                elif "categorical" in kind: value = rng.choice(["A", "B", "C", None])
                elif kind == "binary": value = rng.choice([True, False, None])
                elif kind == "cyclic numeric": value = rng.randrange(360)
                else: value = None if rng.random() < 0.05 else rng.gauss(5, 2)
                row[name] = value
            rows.append(row)
        pl.DataFrame(rows).write_parquet(out / f"{year}-{month:02d}.parquet")
print(f"Synthetic fixture created at {out}")
