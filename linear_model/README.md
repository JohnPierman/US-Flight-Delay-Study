# Linear model

The final linear model will predict signed delay minutes. To show a full distribution and calculate P(delay ≥ X), combine each fitted mean with a residual distribution calibrated on training data separate from the validation fold. Evaluate it on the same grouped weeks and flights as the nonlinear model.

The final, compact model script and its results have **not yet been produced**. The earlier exploratory linear code is preserved in [previous_work/analysis/linear_study.R](../previous_work/analysis/linear_study.R), with shared preparation in [study_inputs.R](../previous_work/analysis/study_inputs.R). Those files answer different exploratory questions and should not be presented as the finished model.

Jared's files are in [jared](jared/README.md). They offer a useful starting point for predictors and airport indicators, but his response and validation setup differ from the agreed final comparison.
