# Subset search and model comparison

The budgeted best-first linear search selected three optional inputs in each outer fold: earlier same-day cumulative origin departure delay, whether the previous aircraft arrival was known by the prediction cutoff, and scheduled aircraft turnaround time. Scheduled local departure hour and cyclic ISO week of year were included as controls. The [input inventory](../linear_model/candidate_variables.csv) marks the selected variables.

The models below were evaluated on the same 18,000 sampled flights from 2023–2025 using five grouped outer folds. The all-input forest uses all 61 candidate inputs; the other models use the selected inputs and controls. AUC and Brier score assess predictions of departure at least 15 minutes late; MAE measures the average absolute error in predicted delay minutes.

| Model | AUC at 15 min | Brier score | MAE |
| ----------------------------- | ------------- | ----------- | -------------- |
| **Forest with all 61 inputs** | **0.7930** | 0.13303 | 20.780 min |
| Forest with selected inputs | 0.7878 | **0.13266** | **20.772 min** |
| Bagged trees | 0.7846 | 0.13322 | 20.783 min |
| Natural splines | 0.7764 | 0.16120 | 21.863 min |
| Boosted trees | 0.7733 | 0.16216 | 21.048 min |
| Nearest neighbours | 0.7631 | 0.16360 | 20.978 min |
| Single regression tree | 0.7611 | 0.16332 | 21.126 min |

The all-input forest has the highest AUC, while the selected-input forest has the lowest Brier score and MAE. The latter differences are small, and no uncertainty intervals or significance tests were calculated. These are retrospective results; the historical availability of aircraft assignment and other inputs at prediction time has not been established.

For methods, additional metrics, limitations, and reproduction instructions, see the [model comparison analysis](../nonlinear_model/selected_input_results/README.md) and [best-first search results](../linear_model/best_first_results/README.md).
