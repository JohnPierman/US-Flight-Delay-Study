# Data folder

Start with **`flights_2023_2025_61_variables.csv`**, directly beside this README. It contains 20,420,136 eligible flights from 2023–2025, the 61 candidate variables, two controls, the delay outcome, and identifiers. The local file is about 7.62 GiB and is intentionally not included in GitHub downloads. It exceeds Excel's worksheet row limit, so use a data-analysis tool for the full file.

The [model comparison](../nonlinear_model/README.md) summarizes the subset search inputs and the performance of the models tested with them.

The other folders have specific purposes:

- `model_61/` holds the same data as 36 smaller monthly Parquet files, plus a manifest and feature-coverage report. Current R model scripts read these monthly files.
- `full-rebuild/` contains the downloaded source data, forecast-enriched intermediate data, and audit reports used to produce the CSV. Keep it if you want to rebuild the 61-variable files without downloading everything again.
- `r-library/` contains this computer's local R packages. It is not part of a GitHub download.
- `_archive/` holds earlier exploratory datasets, generated checks, and small smoke-test fixtures. They are preserved for reference; the current 61-variable models do not depend on them. Older exploratory scripts use `_archive/legacy/study-three-year/`.

To rebuild the complete data, follow the [rebuild instructions](../data_prep/README.md) and run `python data_prep/rebuild_all.py` from the repository root. This requires internet access, time, and disk space. The [input inventory](../linear_model/candidate_variables.csv) describes the variables and which ones the linear search selected. See the [data dictionary](../previous_work/reports/data_dictionary.md) for source definitions and limitations.
