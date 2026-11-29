# Matched, retrospective five-fold check of time and seasonal controls.
# Run from the repository root after fitting the nonlinear model.
library(splines)
lines = readLines("previous_work/legacy_nonlinear/fit_forest.R", warn = FALSE)
stop_line = grep("^leaf_sizes =", lines)
stopifnot(length(stop_line) == 1L)
eval(parse(text = lines[seq_len(stop_line - 1L)]), envir = .GlobalEnv)
forest = fread("previous_work/legacy_nonlinear/results/held_out_predictions.csv")
matched = forest[match(data$flight_id, forest$flight_id)]
stopifnot(nrow(matched) == nrow(data), !anyNA(matched$flight_id),
          all(data$fold == matched$fold), all(data$departure_delay_minutes == matched$actual))

# The same airport, airline, distance, wind, and visibility controls are used in
# all models. Season is a pair of cyclic month terms; hour is scheduled local time.
base = departure_delay_minutes ~ Origin_group + Reporting_Airline_group + Distance +
  wind_speed_kt + wind_speed_kt_missing + visibility_m + visibility_m_missing
models = list(no_time_or_season = base,
              hour_only = update(base, . ~ . + hour),
              season_only = update(base, . ~ . + season_sin + season_cos),
              both = update(base, . ~ . + hour + season_sin + season_cos),
              spline_hour = update(base, . ~ . + ns(hour, df = 4) + season_sin + season_cos))
rows = list()
for (f in 1:5) {
  message("Fitting time/season controls: held-out fold ", f)
  train = data[fold != f]
  hold = data[fold == f]
  prep = learn_preprocess(train)
  a = apply_preprocess(train, prep)
  b = apply_preprocess(hold, prep)
  for (name in names(models)) {
    model = lm(models[[name]], data = a)
    prediction = as.numeric(predict(model, b))
    stopifnot(all(is.finite(prediction)))
    rows[[length(rows) + 1L]] = data.table(model = name, fold = f, flight_id = hold$flight_id,
                                            actual = hold$departure_delay_minutes, prediction = prediction)
  }
}
pred = rbindlist(rows)
summary = pred[, .(n = .N, MAE = mean(abs(prediction - actual)),
                    RMSE = sqrt(mean((prediction - actual)^2)),
                    median_absolute_error = median(abs(prediction - actual))), by = model]
folds = pred[, .(n = .N, MAE = mean(abs(prediction - actual)),
                  RMSE = sqrt(mean((prediction - actual)^2))), by = .(model, fold)]
dir.create("linear_model/results", showWarnings = FALSE)
fwrite(summary, "linear_model/results/season_time_comparison.csv")
fwrite(folds, "linear_model/results/season_time_folds.csv")
print(summary)
