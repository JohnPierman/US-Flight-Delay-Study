# Nonlinear models using the best-first inputs

## Inputs and comparison

The best-first linear search selected the same three optional variables in each outer fold: earlier same-day cumulative origin departure delay; whether the previous aircraft arrival was known by cutoff; and scheduled aircraft turnaround time. Scheduled local departure hour and cyclic ISO week of year are required controls. The [input inventory](../../linear_model/candidate_variables.csv) marks these rows.

The comparison uses the same 18,000 monthly-sampled flights, five grouped outer week folds, and fitting/calibration/holdout allocation as the [61-variable forest evaluation](../../linear_model/best_first_results/README.md). Each model uses the outer fold's independently selected subset. All models predict signed delay in minutes and produce a probability of delay ≥ 15 minutes. Hyperparameters are selected by 15-minute AUC on four inner grouped validations within the outer training data; the outer fold is not used for selection or tuning. The 61-input forest and best-first linear results are the previously saved benchmark scores, not refitted in this comparison.

| Model | AUC at 15 min | Brier | MAE (min) | RMSE (min) | CRPS (min) |
|---|---:|---:|---:|---:|---:|
| Forest: all 61 candidates | 0.7930 | 0.13303 | 20.7798 | 49.29 | 13.83 |
| Forest: selected inputs | 0.7878 | 0.13266 | 20.7716 | 49.41 | 13.91 |
| Bagged regression trees | 0.7846 | 0.13322 | 20.7828 | 49.51 | 13.96 |
| Natural splines | 0.7764 | 0.16120 | 21.8633 | 49.89 | 16.33 |
| Boosted regression trees | 0.7733 | 0.16216 | 21.0483 | 49.71 | 15.80 |
| Best-first linear | 0.7723 | 0.16179 | 21.6676 | 50.20 | 16.26 |
| Nearest-neighbor regression | 0.7631 | 0.16360 | 20.9778 | 50.17 | 16.00 |
| Single regression tree | 0.7611 | 0.16332 | 21.1265 | 50.44 | 16.44 |

The all-input forest has the highest AUC and lowest RMSE and CRPS in this comparison. The selected-input forest has a slightly lower Brier score and MAE (differences of about 0.00038 and 0.008 minutes). These are small descriptive differences; no uncertainty intervals or significance test were calculated. The full forest had a higher AUC than the selected-input forest in each outer fold, but this does not prove a future-data advantage. Different random seeds and the 61 versus three optional inputs mean the two forests are not an isolated comparison of model form. The selected subset was chosen using a budgeted linear search, so it may not be the best subset for nonlinear models.

## Methods and limitations

The course R examples cover natural splines (Nov. 9), k-nearest-neighbor regression (Nov. 2), regression trees (Nov. 16), bagging, forests, and boosting (Nov. 23). Here spline degrees of freedom 3 and 5 are compared for hour, cumulative airport delay and turnaround; the prior-arrival indicator and seasonal terms are linear. The regression tree compares three pruning parameters. Boosting uses Gaussian-loss depth-two trees with 50, 150, or 300 trees. Nearest neighbors compares k = 25, 100, and 250 after standardizing inputs on fitting rows. The selected-input forest and bagging compare minimum leaf sizes 25 and 100. Bagging allows all six encoded input columns as split candidates; the selected-input forest uses ranger's usual random subset of columns. Inner forest fits use 32 trees; outer fits use 64.

The spline, single tree, boosting, and nearest-neighbor models predict a mean and use a separately calibrated empirical residual distribution for probabilities and CRPS. That common-residual assumption can cause poor probability calibration. The forest and bagging use empirical leaf distributions. AUC is a ranking measure, not a calibration measure, and all model/hyperparameter searches are limited to the settings described above. Sampling is monthly balanced and the folds mix 2023–2025, so the estimates are retrospective rather than future-year validation.

Historical availability of final schedules, departure information, and aircraft assignments remains unverified. In particular, previous-arrival availability is influential, but its historic availability as a real-time predictor has not been established. The comparison does not establish causal effects and does not test all possible nonlinear methods or tunings.

## Files and reproduction

- [model_comparison.csv](model_comparison.csv): pooled held-out scores.
- [outer_scores.csv](outer_scores.csv): each model's held-out fold results.
- [inner_tuning.csv](inner_tuning.csv): training-only hyperparameter comparisons.
- [compare_selected_61.R](../compare_selected_61.R): reproducible analysis; requires `arrow`, `data.table`, `ranger`, `Matrix`, `rpart`, `splines`, `gbm`, `FNN`, and the local rebuilt data and best-first results.
- [verify_selected_preprocessing.R](../verify_selected_preprocessing.R): confirms the five selected variables and controls are transformed identically to the original best-first evaluation in all outer folds.

Run `Rscript nonlinear_model/compare_selected_61.R` from the repository root. Existing completed results are reused only if input files, relevant scripts, inventory, and package versions match the recorded run configuration. Set `STUDY_COMPARISON_DIR` to a different output folder to run a new comparison after changes.
