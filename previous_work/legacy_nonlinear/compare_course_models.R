# Compare point predictions on the forest's exact sampled flights and folds.
# From repository root: Rscript previous_work/legacy_nonlinear/compare_course_models.R
library(rpart)
library(splines)
lines = readLines("previous_work/legacy_nonlinear/fit_forest.R", warn = FALSE)
stop_line = grep("^leaf_sizes =", lines)
stopifnot(length(stop_line) == 1L)
eval(parse(text = lines[seq_len(stop_line - 1L)]), envir = .GlobalEnv)
forest = fread("previous_work/legacy_nonlinear/results/held_out_predictions.csv")
stopifnot(setequal(data$flight_id, forest$flight_id))
matched = forest[match(data$flight_id, forest$flight_id)]
stopifnot(all(data$fold == matched$fold), all(data$departure_delay_minutes == matched$actual))

# rpart's categorical splits support at most 32 levels. Pool categories using
# only the fitting split; weather imputation follows the existing procedure.
tree_preprocess = function(train) {
  prep = learn_preprocess(train)
  for (col in names(prep$categories)) {
    counts = sort(table(train[[col]]), decreasing = TRUE)
    prep$categories[[col]] = c(head(names(counts), 24L), "OTHER")
  }
  prep
}
spline_formula = departure_delay_minutes ~ ns(hour, df = 4) + ns(Distance, df = 4) +
  season_sin + season_cos + Origin_group + Reporting_Airline_group +
  wind_speed_kt + wind_speed_kt_missing + visibility_m + visibility_m_missing
choices = c(0.001, 0.005, 0.01)
results = list()
tuning = list()
for (outer in 1:5) {
  message("Comparing models: outer fold ", outer)
  inner = outer %% 5L + 1L
  inner_train = data[fold != outer & fold != inner]
  inner_valid = data[fold == inner]
  prep_inner = tree_preprocess(inner_train)
  train_inner = apply_preprocess(inner_train, prep_inner)
  valid_inner = apply_preprocess(inner_valid, prep_inner)
  tree = rpart(formula, data = train_inner, method = "anova",
               control = rpart.control(cp = min(choices), minbucket = 50L, xval = 0))
  scores = data.table(fold = outer, inner_fold = inner, cp = choices,
                      MAE = vapply(choices, function(cp) {
                        p = predict(prune(tree, cp), valid_inner)
                        mean(abs(p - valid_inner$departure_delay_minutes))
                      }, numeric(1)))
  setorder(scores, MAE, cp)
  tuning[[outer]] = scores
  chosen = scores$cp[1]
  train = data[fold != outer]
  hold = data[fold == outer]
  preprocess = learn_preprocess(train)
  a = apply_preprocess(train, preprocess)
  b = apply_preprocess(hold, preprocess)
  linear = lm(formula, data = a)
  spline = lm(spline_formula, data = a)
  prep_tree = tree_preprocess(train)
  tree = rpart(formula, data = apply_preprocess(train, prep_tree), method = "anova",
               control = rpart.control(cp = min(choices), minbucket = 50L, xval = 0))
  tree = prune(tree, chosen)
  results[[outer]] = data.table(flight_id = hold$flight_id, fold = outer,
    actual = hold$departure_delay_minutes, baseline_mean = mean(train$departure_delay_minutes),
    baseline_median = median(train$departure_delay_minutes),
    linear = as.numeric(predict(linear, b)), spline = as.numeric(predict(spline, b)),
    tree = as.numeric(predict(tree, apply_preprocess(hold, prep_tree))))
}
pred = merge(rbindlist(results), forest[, .(flight_id, forest_mean = mean, forest_median = median)],
             by = "flight_id", all = FALSE)
stopifnot(nrow(pred) == nrow(data), all(complete.cases(pred)))
names = c("baseline_mean", "baseline_median", "linear", "spline", "tree", "forest_mean", "forest_median")
metrics = rbindlist(lapply(names, function(name) {
  e = pred[[name]] - pred$actual
  data.table(model = name, n = length(e), MAE = mean(abs(e)), median_absolute_error = median(abs(e)),
             p90_absolute_error = unname(quantile(abs(e), 0.9)), RMSE = sqrt(mean(e^2)), bias = mean(e))
}))
fold_metrics = rbindlist(lapply(names, function(name) pred[, {
  e = get(name) - actual
  .(n = .N, MAE = mean(abs(e)), RMSE = sqrt(mean(e^2)))
}, by = fold][, model := name]))
fwrite(metrics, "previous_work/legacy_nonlinear/results/course_model_comparison.csv")
fwrite(fold_metrics, "previous_work/legacy_nonlinear/results/course_model_folds.csv")
fwrite(rbindlist(tuning), "previous_work/legacy_nonlinear/results/tree_tuning.csv")
print(metrics)
