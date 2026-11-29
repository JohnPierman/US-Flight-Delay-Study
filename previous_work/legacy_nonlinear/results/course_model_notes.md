# Course-model comparison and error measures

The course's November 16 and 23 R examples compare regression trees and forests by cross-validated MSE; the November 9 examples use additive natural splines and cross-validation. Here we retain RMSE (the square root of MSE) in minutes and supplement it with absolute-error measures because delay has a long right tail. These absolute-error summaries are additional diagnostic choices, not claimed as requirements from the lecture examples.

Each model predicts signed departure delay on the same 18,000 sampled flights and five held-out week folds. A no-input training-fold mean and median provide baselines. The ordinary linear model has additive terms. The natural-spline model adds four-degree-of-freedom splines for hour and distance, fixed in advance. The tree uses a training-only inner fold to select its pruning parameter by MAE; to satisfy rpart's factor-level limit, its airports and airlines are pooled to the 24 most frequent levels plus OTHER using training data. The forest was selected by CRPS in its own training-only inner fold. All folds learn weather imputation and category handling without using the outer holdout. This is a small exploratory comparison, and the different tuning criteria and factor pooling should be kept in mind. The forest is the only one of these fits with a validated distribution produced here.

| Prediction | MAE (min) | Median absolute error (min) | 90th percentile absolute error (min) | RMSE (min) |
|---|---:|---:|---:|---:|
| Training-fold mean | 24.36 | 16.82 | 31.71 | 52.30 |
| Linear mean | 23.67 | 15.43 | 36.56 | 51.87 |
| Natural-spline mean | 23.67 | 15.41 | 36.94 | 51.87 |
| Pruned-tree mean | 23.67 | 14.70 | 35.25 | 52.08 |
| Forest mean | 23.36 | 14.56 | 38.02 | 51.63 |
| Training-fold median | 18.88 | 5.00 | 46.00 | 54.27 |
| Forest median | 18.51 | 5.00 | 44.00 | 53.73 |

MAE describes average absolute error; median absolute error describes the middle flight's error and is less influenced by extreme errors. The 90th percentile describes the upper end of ordinary absolute errors. RMSE gives more weight to very large misses and should remain visible. Means are natural point predictions for squared-error loss; medians are natural for absolute-error loss. The forest median has lower MAE but a higher RMSE than its mean. Its median and the no-input median both have a five-minute median absolute error: the model's improvement in typical error should not be overstated. Better point errors do not alone validate the model's probabilities.

For the probability distribution and questions like P(delay ≥ 30 minutes), use CRPS and threshold calibration/Brier scores alongside point-error summaries. All results are retrospective grouped-fold estimates, not future-year performance; the monthly sample is not flight-weighted. The full [comparison](course_model_comparison.csv), [fold scores](course_model_folds.csv), and [tree tuning](tree_tuning.csv) are available. Reproduce with `Rscript previous_work/legacy_nonlinear/compare_course_models.R` from the repository root after running the forest fitting script.
