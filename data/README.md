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

### Search with week and hour fixed effects

Each training split jointly estimates a separate intercept adjustment for ISO week and scheduled departure hour. For the forest and splines, this baseline is subtracted from delay before fitting and added back when scoring. Ridge logistic regression includes unpenalized week and hour indicator terms directly. Searches use the same randomly assigned development folds, screening and 0.001 AUC stopping rule described below. The 500,000 test flights are the same as before.

| Model | Selected inputs | Validation AUC | Test AUC at 15 min | Test Brier | Test MAE |
| --- | ---: | ---: | ---: | ---: | ---: |
| Forest | 4 | 0.7837 | 0.7888 | 0.13185 | 21.22 min |
| Natural splines | 4 | 0.7742 | 0.7754 | 0.16423 | 22.43 min |
| Ridge logistic regression | 8 | 0.7880 | 0.7884 | 0.13258 | — |

The forest selected prior arrival known by cutoff, scheduled aircraft turnaround time, previous three-hour average origin departure delay, and reporting airline. Compared with the previous six-input forest, it did not select scheduled flight duration or earlier same-day cumulative origin delay.

The spline selected prior arrival known by cutoff, scheduled turnaround, earlier same-day cumulative origin delay, and reporting airline—the same four inputs as before. Logistic regression selected prior arrival known, same-day cumulative origin delay, airline, turnaround, origin weather code, destination airport, flight duration, and destination weather code. Destination airport replaced previous three-hour average origin delay in its earlier subset. See [all confirmed additions and test scores](fixed_effects_results.csv).

Run `Rscript nonlinear_model/nonlinear_models.R --fixed-forward` to repeat all three searches, or append `forest`, `splines`, or `logistic` for one model. The current presentation comparison below still describes the previous model fits.

For the requested common-input comparison, both nonlinear models were also fitted with the previously confirmed six forest inputs and the fixed-effects baseline. On the same 500,000 test flights, the forest scored AUC 0.7913, Brier 0.13106, MAE 21.12 minutes and RMSE 52.87 minutes. The spline scored AUC 0.7762, Brier 0.16510, MAE 22.39 minutes and RMSE 53.54 minutes. These use the existing forest leaf size of 25, 64 trees, and five spline degrees of freedom; they are not newly tuned settings.

### Previous forward selection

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
