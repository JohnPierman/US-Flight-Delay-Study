# Time and season controls: previous monthly analysis

This is a retrospective diagnostic of the **previous monthly seasonal encoding**, not the requested week-of-year specification. The 18,000 sampled flights and five grouped week folds are identical across comparisons. Each linear model retains origin, airline, distance, wind and visibility controls, with imputation and category pooling learned within each training fold. The time term is scheduled local departure hour; season uses cyclic sine and cosine of calendar month.

| Additional time controls | Held-out MAE (min) | Held-out RMSE (min) |
|---|---:|---:|
| Neither hour nor season | 24.198 | 52.255 |
| Hour only | 23.692 | 51.969 |
| Season only | 24.149 | 52.163 |
| Hour and season | 23.666 | 51.874 |
| Four-degree-of-freedom hour spline and season | 23.662 | 51.865 |

On this sample, adding hour and season together reduced MAE by about 0.53 minutes compared with omitting both. These are predictive comparisons, not causal estimates. They do not establish the value of ISO week effects or imply that individual months or hours have little association with delay. The hour-spline comparison is exploratory and its degrees of freedom were fixed in advance.

Reproduce the monthly comparison with `Rscript linear_model/season_time_check.R` from the repository root while the fitting code uses the monthly encoding. The [pooled scores](season_time_comparison.csv) and [fold scores](season_time_folds.csv) are available.
