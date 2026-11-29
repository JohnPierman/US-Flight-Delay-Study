# Nonlinear flight delay models

From the repository root, run:

```powershell
Rscript nonlinear_model/nonlinear_models.R
```

Install `arrow`, `data.table`, `Matrix`, `ranger`, and `tidyselect` in R first. The script reads the monthly Parquet files created by the [data rebuild](../data_prep/README.md). It writes local CSVs under `data/random_folds_500k/`. The full run can take a long time. Run the same command again to resume an interrupted run.

## What the script does

1. Draws one million distinct flights uniformly from the full dataset. The first 500,000 go into development and the rest go into the final test. It assigns individual development flights to 20 random folds of 25,000.
2. Starts the best-first linear search with the time controls and all 61 individual candidates. It expands the best subsets until it evaluates 150, ordered by validation AUC for a delay of at least 15 minutes. AUC is averaged across folds with weights equal to the number of event and non-event pairs. Each validation uses its own fold, a separate calibration fold, and fitting rows from the other 18 folds.
3. Tunes the all-input forest, selected-input forest, and natural splines on the same folds. All three account for scheduled local departure hour and cyclic ISO week. Forests use the empirical delay distribution in terminal leaves. Splines use a fitted delay plus residuals estimated on the separate calibration fold.
4. Fits the chosen models using development data, then scores them on the 500,000 test flights. It reports AUC and Brier score for delays of at least 5, 15, 30, 60, 90, and 120 minutes. MAE and RMSE measure errors in signed delay minutes.

Start with `model_comparison.csv` and `selected_inputs.csv`. Use `threshold_scores.csv` for the other delay cutoffs, `search_trace.csv` for the evaluated subsets, and `tuning.csv` to inspect the model settings. The [input inventory](../linear_model/candidate_variables.csv) describes each candidate.

Random folds measure performance on held-out flights drawn from the same years. Flights from the same day, airport, or aircraft rotation can occur in different folds. Historical predictor availability at the one-hour cutoff remains unverified.

## Earlier benchmark

The earlier run assessed 18,000 flights using grouped weeks. Its scores use a different validation design.

| Model | AUC at 15 min | Brier score | MAE (min) |
| --- | ---: | ---: | ---: |
| Forest with all 61 inputs | **0.7930** | 0.13303 | 20.780 |
| Forest with selected inputs | 0.7878 | **0.13266** | **20.772** |
| Bagged trees | 0.7846 | 0.13322 | 20.783 |
| Natural splines | 0.7764 | 0.16120 | 21.863 |
| Boosted trees | 0.7733 | 0.16216 | 21.048 |
| Nearest neighbours | 0.7631 | 0.16360 | 20.978 |
| Single regression tree | 0.7611 | 0.16332 | 21.126 |

[Earlier fold scores for the selected forest and spline](fold_scores.csv) and [best-first linear results](../linear_model/best_first_results/README.md) are available for reference.
