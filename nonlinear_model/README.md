# Nonlinear model

The planned nonlinear comparison is a quantile regression forest predicting a distribution of signed delay minutes. Use the same flights, predictor groups, grouped folds, and evaluation measures as the final linear model. Tune using training data only. For a selected threshold X, sum predicted probability at delay values ≥ X.

The final comparison script and results have **not yet been produced**. The earlier forest implementation is preserved in [previous_work/analysis/delay_forest.R](../previous_work/analysis/delay_forest.R); the exploratory grouped comparison is in [study_cv.R](../previous_work/analysis/study_cv.R). Its heat and prior-aircraft cohorts are not the agreed final project specification. The [existing explorer](../docs/index.html) displays those exploratory models.
