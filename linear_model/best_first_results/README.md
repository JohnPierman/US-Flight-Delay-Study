# Budgeted best-first search: 61 candidates

## Data and method

The local [full dataset](../../data_prep/README.md) contains 20,420,136 eligible non-cancelled flights with 61 candidate variables, two time controls, a response and identifiers. Modeling uses a reproducible sample of 500 flights per month, 18,000 total, from all 36 months. The sample is monthly balanced, not a flight-weighted census. Whole calendar weeks are assigned to five folds, balanced by year and quarter. Results are retrospective across 2023–2025, not a future-year test.

The best-first search considers the 61 variables individually. In each outer fold it evaluates a controls-only model and all 61 single-variable additions, then expands the highest-AUC evaluated subsets in the order defined by the single-variable scores. The budget is 150 distinct subsets per outer fold. Hour and cyclic ISO week of year are retained in every model as controls. A categorical variable's indicator columns and a direction variable's sine/cosine columns enter together as the encoding of that one variable. Rare categories are pooled using fitting rows; numeric missing values are imputed using fitting rows. The 61 candidates and their types are listed in [candidate_variables.csv](../candidate_variables.csv).

Selection maximizes AUC for a delay of at least 15 minutes. Four inner grouped validations choose the subset inside each outer training set. In each inner split, two folds fit the linear mean, one calibrates an empirical residual distribution, and one validates. For the outer assessment, three folds fit, one calibrates, and the fifth is held out. This avoids using the outer outcomes for model selection, while leaving relatively small fit and calibration subsets. AUC measures ranking; Brier score assesses probability predictions; CRPS assesses the full distribution. Lower Brier, CRPS, RMSE, and MAE are better; higher AUC is better.

The nonlinear comparison is a quantile regression forest with **all 61 candidates**, not a forest restricted to the linear subset. For each outer fold, minimum leaf size (25 or 100) is selected by inner-fold AUC using 32 trees; the outer forest uses 64 trees and the same three fitting folds as the linear model. Both models are scored on the same 18,000 held-out flights. The models use different feature sets, so their comparison does not isolate the effect of model form alone. No claim is made that the budgeted search found the globally best subset.

## Results

| Model | AUC at 15 min | Brier at 15 min | MAE (min) | RMSE (min) | CRPS (min) |
|---|---:|---:|---:|---:|---:|
| Best-first linear | 0.772 | 0.162 | 21.67 | 50.20 | 16.26 |
| All-input forest | 0.793 | 0.133 | 20.78 | 49.29 | 13.83 |

All five outer searches selected the same three optional variables: **earlier same-day cumulative origin departure delay**, **whether a previous aircraft arrival was known at cutoff**, and **scheduled aircraft turnaround time**. Departure hour and week of year are also included. The numerical previous-arrival delay and previous-three-hour average airport delay were each considered; neither was selected in these particular budgeted linear searches. This does not mean those variables lack value in other models or unsearched combinations.

The all-input forest's descriptive held-out permutation checks show the largest AUC drop when the previous-arrival availability indicator is shuffled, followed by previous arrival delay, previous three-hour origin delay, same-day cumulative origin delay, and turnaround time. These checks are not used to select or refit the forest and do not establish causes or unique contributions. Correlated predictors and unrealistic combinations produced by shuffling can change the apparent importance.

## Calibration

The models' average 15-minute-delay probabilities on held-out flights were 34.2% for the linear model and 21.1% for the forest; 21.0% of the sampled flights actually reached 15 minutes. The linear empirical-residual approach overpredicted overall. The forest was closer overall, though its high-risk bins underpredicted: among 723 flights with an average forecast of 54.4%, 65.3% were delayed. A smaller bin of 165 flights averaged a 62.9% forecast and a 79.4% observed rate. The [calibration table](calibration_15.csv) and [plot](calibration_15.png) show all bins. These are descriptive, not uncertainty intervals.

## Important limitations

Historical data do not establish when final BTS schedules, individual departure reports, or aircraft assignments became available. The previous-aircraft indicator is especially influential in this retrospective analysis and should not be treated as proven available one hour ahead. The formatter links aircraft using scheduled ordering, and exposes a prior arrival delay only when the prior arrival timestamp is before the cutoff. Recent airport-delay features use other completed departures strictly before the cutoff. These conditions prevent obvious future-outcome leakage but do not independently establish real-time data delivery.

Weather is unavailable for some airports, and only 37.1% of all eligible flights have a usable destination forecast visibility. Previous arrival delay is available for 55.9%. Imputation and pooling are learned within the fitting split; the listed missingness/availability indicator is separately selectable. Severe delays contribute disproportionately to squared error. AUC does not establish calibration, and neither variable selection nor permutation importance establishes causation.

## Files and reproduction

- [performance.csv](performance.csv), [outer_scores.csv](outer_scores.csv): pooled and fold-level assessments.
- [selection_frequency.csv](selection_frequency.csv), [selected_by_fold.csv](selected_by_fold.csv), [search_trace.csv](search_trace.csv): selection stability and all 150 evaluated subsets per fold.
- [importance_summary.csv](importance_summary.csv) and [forest_permutation_importance.csv](forest_permutation_importance.csv): descriptive forest permutation checks.
- [held_out_predictions.csv](held_out_predictions.csv), [calibration_15.csv](calibration_15.csv), [calibration_15.png](calibration_15.png): out-of-fold probabilities and calibration.
- [forest_tuning.csv](forest_tuning.csv): training-only leaf-size comparisons.

With the full data already rebuilt, run `Rscript linear_model/best_first_61.R 500 150`, then `Rscript linear_model/calibrate_best_first.R`, from the repository root. A completed outer fold is checkpointed. The run refuses to reuse checkpoints if inputs, code, or settings have changed; set `STUDY_OUTPUT_DIR` to a new folder for a different run. `Rscript linear_model/best_first_61.R` uses these same default arguments. Dependencies are `arrow`, `data.table`, `ranger`, `Matrix`, and `tidyselect`. The scripts perform evaluation; the fold models are not saved as a single production model.
