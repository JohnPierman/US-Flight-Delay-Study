# Exhaustive input-subset comparison

## Scope

This is a **linear location model** for signed delay minutes, with a separately calibrated empirical residual distribution to calculate P(delay ≥ 15 minutes). It is not a forest subset search. It uses the same 18,000 monthly-sampled flights and grouped five outer folds as the earlier study. Scheduled local departure hour and cyclic **ISO week-of-year** terms are forced into every model as controls. Those controls are included in the prediction of actual delay; they are not removed from the outcome. The two cyclic terms represent a smooth annual pattern at weekly resolution, not 52 separate week effects.

The eight optional groups are origin airport, destination airport, airline, distance, wind and its missingness flag, visibility and its missingness flag, temperature and its missingness flag, and completed daily/weekly scheduled origin traffic with missingness flags. All 2^8 = 256 subsets are considered, including the controls-only model. Airport and airline categories are pooled and numeric missing values are imputed using fitting data only. This is not an exhaustive search of every field in the wider project: for example, Jared's recent-airport-delay features lack documented construction and historical availability, and prior-aircraft outcomes may be unavailable at the cutoff. Those features are excluded. Traffic relies on historical final schedules, and actual availability at the cutoff is not proven.

## Validation

Each of the five outer folds is held out. Within its remaining four folds, each candidate is assessed on four inner validation folds. For each inner split, one separate fold calibrates residuals and the other two fit the linear mean. RMSE, MAE, Brier score, and AUC are scored on the inner validation fold. AUC and Brier use the 15-minute threshold; AUC is averaged by the number of positive/negative pairs. A different subset can be selected for each metric. The chosen subsets are then fit on three outer-training folds, calibrated on the fourth, and assessed on the outer holdout. This nested process reduces selection optimism; it does not guarantee absence of overfitting. The relatively small fit/calibration splits are a limitation.

The final candidate list below pools repeated inner validation results across all five outer searches. These are **selection scores**, with correlated repeated validations, not independent estimates of performance. The held-out outer folds evaluate the *selection procedure*, which can choose different subsets in different folds. A single final subset has not been independently tested after selecting it from all of the data.

## Leading candidate subsets

Every row also includes the mandatory hour and ISO-week controls.

| Selection criterion | Optional groups in leading candidate | Repeated inner score |
|---|---|---:|
| Lowest RMSE | Wind, visibility, traffic | 51.865 min |
| Lowest MAE | Airline, wind, visibility, traffic | 23.578 min |
| Lowest Brier score | None (controls only) | 0.16177 |
| Highest AUC | Airline, wind, visibility, traffic | 0.63773 |

The top alternatives are close: for example, the second-lowest inner RMSE adds temperature and differs by only 0.0024 minutes. Treat the exact rankings as tentative. Wind and visibility appear in all five outer-fold winners for RMSE and MAE; the exact airline, distance, and traffic choices vary. The Brier winner is controls-only in three of five outer folds. This does not prove that excluded inputs have no effect or that included inputs are causal.

## Nested outer-fold assessment

Each row evaluates the procedure that selected a subset using the named criterion within each outer fold; it is not necessarily one fixed subset across the five folds. Lower is better for RMSE, MAE and Brier; higher is better for AUC.

| Selection method | RMSE (min) | MAE (min) | Brier at 15 min | AUC at 15 min |
|---|---:|---:|---:|---:|
| RMSE selection | 51.847 | 23.578 | 0.1630 | 0.635 |
| MAE selection | 51.844 | 23.572 | 0.1632 | 0.637 |
| Brier selection | 51.895 | 23.693 | 0.1612 | 0.632 |
| AUC selection | 51.849 | 23.579 | 0.1648 | 0.640 |
| Controls only | 51.930 | 23.699 | 0.1614 | 0.630 |
| All optional groups | 52.044 | 23.879 | 0.1747 | 0.626 |

All results are retrospective across 2023–2025, not estimates for a future year. The monthly sample is not flight-weighted, and sparse airport levels, imputed weather, class imbalance, and sample size can change rankings. AUC measures ranking, while Brier score also reflects probability calibration; neither is an error in minutes.

## Files and reproduction

- [candidate_winners.csv](candidate_winners.csv): leading subsets based on the repeated inner scores.
- [candidate_inner_summary.csv](candidate_inner_summary.csv): all 256 repeated-inner summaries, which are not unbiased performance estimates.
- [selected_subsets.csv](selected_subsets.csv): subset chosen separately within each outer fold and criterion.
- [nested_performance.csv](nested_performance.csv) and [outer_scores.csv](outer_scores.csv): held-out assessment of the selection procedures and the controls-only and all-groups references.
- [inner_scores.csv](inner_scores.csv): all 5,120 inner-split/candidate scores; [candidate_subsets.csv](candidate_subsets.csv) defines the groups.

From the repository root, with the prepared 36 partitions and flight-fold manifest in place, run `Rscript linear_model/subset_selection.R`. The search can take several minutes. The separate `Rscript linear_model/summarize_subset_results.R` reconstructs the candidate rankings from completed inner scores.
