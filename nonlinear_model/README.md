# Nonlinear delay-distribution model

The final nonlinear model is a quantile regression forest for **signed departure delay in minutes**. It returns a probability distribution and the probability that a flight leaves at least any chosen number of minutes late. See the [analysis](analysis.md) for the held-out results and limitations.

## Files

- [fit_forest.R](fit_forest.R) prepares a reproducible monthly sample, assigns grouped folds, tunes and evaluates the forest, and refits the final model.
- [predict_forest.R](predict_forest.R) provides a threshold probability and a smoothed display of the predicted density.
- [evaluate_thresholds.R](evaluate_thresholds.R) calculates out-of-fold minute errors for flights grouped by actual delay, and AUC for each threshold.
- [compare_course_models.R](compare_course_models.R) compares a pruned tree, natural splines, and the forest on the same held-out weeks; see the [error-measure discussion](results/course_model_notes.md).
- [compare_selected_61.R](compare_selected_61.R) compares six course-taught nonlinear approaches using the newer best-first input subset against the 61-input forest; see the [results](selected_input_results/README.md).
- [results](results/) contains the fitted forest, fold assignments, tuning and assessment tables, out-of-fold predictions, calibration plot, and an illustrative density. The density is smoothed for presentation; probabilities use the original discrete distribution.

## Use the fitted model

Open R or RStudio with the repository root as the working directory. Install `data.table`, `ranger`, and `Matrix` if needed. Supply a row for each flight: local `flight_day`, scheduled `minute_of_day` (e.g., 15:30 is 930), `Origin`, `Reporting_Airline`, `Distance` in miles, `wind_speed_kt`, and `visibility_m`. Set unavailable wind or visibility to `NA`. Weather must have been available by the one-hour cutoff.

```r
source("nonlinear_model/predict_forest.R")
flight = data.frame(flight_day = as.Date("2024-06-01"), minute_of_day = 930,
                    Origin = "ATL", Reporting_Airline = "DL", Distance = 800,
                    wind_speed_kt = 8, visibility_m = 16000)
prediction = predict_final_forest(flight, threshold = 30)
prediction$probability_at_least  # P(delay >= 30 minutes)
plot_delay_density(prediction)
```

This model is for retrospective study, not a verified live forecasting service. Flight schedules and weather availability have historical limitations. Unseen or rare airports and airlines map to an `OTHER` category.

## Reproduce the fit

The full dataset and prepared partitions are not part of a GitHub ZIP. Follow [data instructions](../data/README.md), then from the repository root create the 36 prepared partitions using the earlier R preparation:

```r
install.packages(c("arrow", "data.table", "tidyselect", "ranger", "Matrix"))
```

```powershell
Rscript previous_work/analysis/prepare_study.R data/full-rebuild/data data/full-rebuild/data/intermediate/weather data/_archive/legacy/study-three-year 2025
Rscript nonlinear_model/fit_forest.R 500
```

The first command expects the pipeline's intermediate flight, airport, and weather files. The second samples up to 500 eligible flights per month (18,000 in the reported run), uses seed 487, and writes to `nonlinear_model/results`. Supplying a different sample size changes the model and results. For a fair linear comparison, reuse `flight_folds.csv`, the same flights, and the same response and preprocessing rules. The grouped folds measure retrospective performance across 2023–2025; they do not test a future year.
