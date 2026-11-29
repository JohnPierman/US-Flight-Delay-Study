# Rebuilding the 61-variable dataset

Run from the repository root with Python 3.11+ after installing the dependencies in `previous_work/pyproject.toml`:

```powershell
python -m pip install -e ./previous_work
python data_prep/rebuild_all.py
```

The command downloads and validates the 2023–2025 BTS flight records, cutoff weather observations, and archived destination forecasts into `data/full-rebuild`. It then creates monthly Parquet checkpoints and one full CSV at `data/flights_2023_2025_61_variables.csv`. The CSV includes a flight identifier, local date, prediction cutoff, response, two controls, and the 61 candidate variables in `linear_model/candidate_variables.csv`. Full data are intentionally ignored by Git.

Downloads and processing require internet access, substantial time and disk space. The older source pipeline uses a 10 GiB data-directory cap and a 2 GiB reserve; the formatter stops with less than 5 GiB free. The final CSV is substantially larger than Parquet. Completed source and monthly feature checkpoints are reused on rerun; do not reuse them after changing source data or feature code without separately validating or rebuilding them.

The previous-aircraft link is constructed using scheduled ordering and the aircraft identifier, without using the target flight's eventual departure. A previous arrival delay is only exposed if a valid prior arrival occurred by the target cutoff. Recent-airport histories use other completed departures strictly before cutoff and exclude the target flight itself. Missing data remain blank. Historical delivery times, aircraft assignment availability, and final schedule availability cannot be proved from BTS, IEM or the archived forecast timestamps; this remains a retrospective study. Some airports have no weather or forecast coverage.

Run `python data_prep/test_build_61.py` for targeted cutoff checks. With the January 2024 flight partition available, `python data_prep/smoke_build_61.py` also tests the complete feature mapping on 1,000 flights with deliberately missing weather/forecast values. The smoke output is not a study dataset.

After the full build, `python data_prep/audit_61.py` verifies the 36 schemas, row totals and basic cutoff-related flags, and writes `data/model_61/feature_coverage.csv`. `python data_prep/audit_recent_sample.py` independently recomputes the rolling origin-delay features for a small sample of real flights.
