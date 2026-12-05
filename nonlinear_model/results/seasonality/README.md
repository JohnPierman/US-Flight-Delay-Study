# Seasonality comparison on shared weekly folds

Each cell reports AUC (higher is better) and Brier score (lower is better) for departure delays of **at least 15 minutes**. All cells score the same 18,000 flights from 2023–2025 on the [same five whole-week folds](../../../linear_model/best_first_results/flight_folds.csv). The comparison is retrospective.

| Model | ISO-week fixed effects | Annual sine and cosine |
| --- | --- | --- |
| Jared-style linear LASSO | AUC 0.6575 · Brier 0.15621 | AUC 0.6656 · Brier 0.15556 |
| Four-input distribution forest | AUC 0.7626 · Brier 0.14581 | **AUC 0.7810 · Brier 0.13521** |

The annual sine/cosine terms improved both metrics for each model on these folds. For the forest, AUC rose by 0.0185 and Brier fell by 0.01059. For the LASSO, AUC rose by 0.0082 and Brier fell by 0.00065. The comparison does not estimate uncertainty in these differences.

## What changes across the four fits

- **Within a row**, change only the seasonal representation and refit. Both variants use the same departure-hour treatment, predictors, outcome, and partitions. The cyclic terms are sine and cosine of day of year with the 365.25-day period used in Jared's export. The fixed-effects variants use ISO week-of-year indicators. The LASSO tunes its penalty separately for each representation.
- **Linear LASSO.** Refit the binary logistic model from [Jared's checked-in specification](../../../linear_model/jared/Scaling%20LASSO.R) on the shared cutoff-aware fields. The mapping retains origin, airline, route distance and duration, the two origin congestion windows and their counts, seven weather measurements and their missingness flags, and the missingness flag for the three-hour average. Median imputation and rare-category pooling are learned from the fitting rows. Departure hour is numeric. Hour and season terms are unpenalized in both variants. Use the one-standard-error penalty on inner week-grouped AUC.
- **Forest.** Retain the same four inputs, 64 trees, minimum leaf size of 25, and bootstrap fraction. Scheduled hour stays categorical in the additive time baseline. Fit the forest to the remaining delay, add the time baseline back, and evaluate the resulting probability of a delay of at least 15 minutes. The fixed-effects cell reproduces the [earlier matched four-input forest](../grouped/model_comparison.csv).
- **Across rows**, the predictor sets and fitting targets also differ. The LASSO directly models the 15-minute event. The forest models the whole distribution and supplies the probability at 15 minutes. Both can be compared on AUC and Brier; only the forest predicts delay minutes.

Each outer evaluation uses the same three fitting folds and one held-out fold, with the remaining fold held in reserve to match the earlier comparison. The LASSO tunes its penalty via grouped validation within the three fitting folds. AUC averages per-fold values weighted by eligible positive–negative pairs. Brier averages over held-out flights.

The LASSO rows use the version of Jared's model available in the repository, refit with shared feature definitions and fold-local preprocessing. They are separate from his original 2025 holdout results. The forest's four predictors were selected during the earlier random-fold study.

## Reproduce

Run from the repository root after rebuilding the [monthly Parquet data](../../../data_prep/README.md) and installing `arrow`, `data.table`, `Matrix`, `ranger`, `glmnet`, and `tidyselect`:

```powershell
Rscript nonlinear_model/nonlinear_models.R --seasonality
```

See [aggregate scores](comparison.csv), [fold-level scores and selected penalties](fold_scores.csv), and the [four-slide presentation draft](../../presentation_draft/Nonlinear%20flight%20delay%20models.pptx).
