# Data folder

Start with **`flights_2023_2025_61_variables.csv`**, directly beside this README. It contains 20,420,136 eligible flights from 2023–2025, the 61 candidate variables, two controls, the delay outcome, and identifiers. The local file is about 7.62 GiB and is intentionally not included in GitHub downloads. It exceeds Excel's worksheet row limit, so use a data-analysis tool for the full file.

The [model comparison](../nonlinear_model/README.md) summarizes the subset search inputs and the performance of the models tested with them.

The other folders have specific purposes:

- `model_61/` holds the same data as 36 smaller monthly Parquet files, plus a manifest and feature-coverage report. Current R model scripts read these monthly files.
- `full-rebuild/` contains the downloaded source data, forecast-enriched intermediate data, and audit reports used to produce the CSV. Keep it if you want to rebuild the 61-variable files without downloading everything again.
- `r-library/` contains this computer's local R packages. It is not part of a GitHub download.
- `_archive/` holds earlier exploratory datasets, generated checks, and small smoke-test fixtures. They are preserved for reference; the current 61-variable models do not depend on them. Older exploratory scripts use `_archive/legacy/study-three-year/`.

To rebuild the complete data, follow the [rebuild instructions](../data_prep/README.md) and run `python data_prep/rebuild_all.py` from the repository root. This requires internet access, time, and disk space. The [input inventory](../linear_model/candidate_variables.csv) describes the variables and which ones the linear search selected. See the [data dictionary](../previous_work/reports/data_dictionary.md) for source definitions and limitations.

## Forward selection

The earlier best-first run had a 150-subset budget and no input-count cap. It scored one controls-only model, 61 single additions, 60 two-input combinations, and 28 three-input combinations before the budget ran out. Here, input counts exclude the always-included departure hour and cyclic ISO week. A categorical input counts as one variable even when it uses several coefficients.

| Model | Selected inputs | Development AUC | Test AUC | Test Brier | Test MAE | Test RMSE |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Ridge logistic regression | 8 | 0.7849 | 0.7843 | 0.13378 | — | — |
| Forest | 6 | **0.7924** | **0.7983** | **0.12894** | **20.54 min** | **52.69 min** |
| Natural splines | 4 | 0.7783 | 0.7781 | 0.16064 | 22.11 min | 53.57 min |

Inputs in the order each model added them:

- **Logistic regression:** prior arrival known by cutoff, same-day cumulative origin delay, airline, scheduled turnaround, origin weather code, prior three-hour average origin delay, scheduled flight duration, destination weather code.
- **Forest:** prior arrival known by cutoff, scheduled turnaround, prior three-hour average origin delay, scheduled flight duration, airline, same-day cumulative origin delay.
- **Natural splines:** prior arrival known by cutoff, same-day cumulative origin delay, scheduled turnaround, airline.

The six-input forest was 0.29 AUC percentage points below the [61-input benchmark](../nonlinear_model/README.md#results-on-500000-test-flights) and had slightly lower Brier score and MAE on the same test flights. The best additional input at the stopping step gained less than 0.001 AUC in each search. See the [confirmed additions and final test scores](forward_selection_results.csv).

### How the searches ran

The new searches use ridge logistic regression, a regression forest, and natural splines. At each step, each model screens every remaining candidate on two of the random development folds, using 12,000 fitting flights and 6,000 validation flights per fold. It then scores the best three additions across all 20 random folds (500,000 validation flights total), using 50,000 randomly sampled fitting flights per fold. An addition must gain at least 0.001 in 15-minute AUC to enter. There is no preset maximum subset size. This is a greedy search with screening, so the results depend on the search path and cutoff.

Each final model is refitted on development data and scored on the same 500,000 test flights used in the earlier comparison. The logistic model predicts a probability of delay of at least 15 minutes, so it has no delay prediction in minutes. Forests use 8 trees for screening, 16 for confirmation, and 64 for the test fit. Splines use five degrees of freedom when distinct knots are available, with a separate fold for calibration in the final fit.

Run `Rscript nonlinear_model/nonlinear_models.R --forward` from the repository root after following the [R setup guide](../nonlinear_model/README.md). Install `glmnet` for logistic regression. Append `logistic`, `forest`, or `splines` to run just one search. The full local run is saved under `data/forward_selection/`.
