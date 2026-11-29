# Exploratory matched point-prediction comparison. Run from repository root.
# Load the forest script's common sample/fold/preprocessing definitions without
# executing its fitting loop, so this comparison uses exactly the same flights.
lines = readLines("previous_work/legacy_nonlinear/fit_forest.R", warn = FALSE)
stop_line = grep("^leaf_sizes =", lines)
stopifnot(length(stop_line) == 1L)
eval(parse(text = lines[seq_len(stop_line - 1L)]), envir = .GlobalEnv)
forest = fread("previous_work/legacy_nonlinear/results/held_out_predictions.csv")
stopifnot(setequal(data$flight_id, forest$flight_id))
rows = lapply(1:5, function(f) {
  train = data[fold != f]
  hold = data[fold == f]
  preprocess = learn_preprocess(train)
  fit = lm(formula, data = apply_preprocess(train, preprocess))
  predicted = as.numeric(predict(fit, newdata = apply_preprocess(hold, preprocess)))
  stopifnot(all(is.finite(predicted)))
  data.table(flight_id = hold$flight_id, fold = f, actual = hold$departure_delay_minutes,
             linear = predicted, baseline = mean(train$departure_delay_minutes))
})
comparison = merge(rbindlist(rows), forest[, .(flight_id, forest = mean)], by = "flight_id", all = FALSE)
stopifnot(nrow(comparison) == nrow(data))
metrics = rbindlist(lapply(c("baseline", "linear", "forest"), function(name) {
  error = comparison[[name]] - comparison$actual
  data.table(model = name, n = nrow(comparison), MSE = mean(error^2),
             RMSE = sqrt(mean(error^2)), MAE = mean(abs(error)))
}))
dir.create("linear_model/results", showWarnings = FALSE)
fwrite(metrics, "linear_model/results/point_comparison.csv")
print(metrics)
