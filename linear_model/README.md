# Linear model

The final linear model will predict signed delay minutes. To show a full distribution and calculate P(delay ≥ X), combine each fitted mean with a residual distribution calibrated on training data separate from the validation fold. Evaluate it on the same grouped weeks and flights as the nonlinear model.

The final linear distribution model has **not yet been produced**. A [matched point-prediction comparison](results/comparison_notes.md) evaluates ordinary linear regression against the forest and a mean baseline on the same held-out flights. The earlier exploratory linear code is preserved in [previous_work/analysis/linear_study.R](../previous_work/analysis/linear_study.R), with shared preparation in [study_inputs.R](../previous_work/analysis/study_inputs.R). Those files answer different exploratory questions and should not be presented as the finished model.

An [exhaustive nested cross-validation search](subset_results/README.md) compares 256 linear-model input subsets for RMSE, MAE, and 15-minute Brier score and AUC, retaining departure hour and week of year as controls. Its leading candidates and held-out scores do not yet constitute a single final fitted linear model.

The newer [61-variable budgeted best-first analysis](best_first_results/README.md) includes cutoff-aware previous-delay candidates and compares its selected linear models with a separate all-input forest on held-out weeks. Its fold models are evaluation fits, not one saved deployment model.

The [matched nonlinear comparison](../nonlinear_model/README.md#matched-five-fold-comparison) reuses this linear evaluation's exact held-out weeks and flights to assess the four-input forest with fixed effects and its nonlinear benchmarks.

Jared's files are in [jared](jared/README.md). They offer a useful starting point for predictors and airport indicators, but his response and validation setup differ from the agreed final comparison.
