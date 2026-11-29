# Predict the full distribution of signed departure delay with a regression forest.
# Run from the repository root: Rscript previous_work/legacy_nonlinear/fit_forest.R [rows_per_month]
# Outer folds evaluate the complete tuning procedure; all preprocessing and
# leaf-size selection use only the outer training weeks.
local_library = "data/r-library"
if (dir.exists(local_library)) .libPaths(c(normalizePath(local_library), .libPaths()))
library(data.table)
library(arrow)
library(ranger)
library(Matrix)
setDTthreads(2)
source("previous_work/analysis/delay_forest.R")

args = commandArgs(trailingOnly = TRUE)
rows_per_month = if (length(args)) as.integer(args[1]) else 500L
if (is.na(rows_per_month) || rows_per_month < 100L) stop("Use at least 100 rows per month.")
out = "previous_work/legacy_nonlinear/results"
dir.create(out, recursive = TRUE, showWarnings = FALSE)
months = format(seq(as.Date("2023-01-01"), as.Date("2025-12-01"), by = "month"), "%Y-%m")
paths = file.path("data/_archive/legacy/study-three-year", paste0("flights-", months, ".parquet"))
if (!all(file.exists(paths))) stop("Missing prepared monthly partitions; see previous_work/README.md.")
columns = c("flight_id", "flight_day", "Origin", "Reporting_Airline", "Distance", "minute_of_day",
            "departure_delay_minutes", "wind_speed_kt", "visibility_m")
set.seed(487)
sampled = lapply(paths, function(path) {
  d = as.data.table(read_parquet(path, col_select = tidyselect::all_of(columns)))
  d = d[!is.na(flight_id) & !is.na(flight_day) & !is.na(Origin) & !is.na(Reporting_Airline) &
          is.finite(Distance) & is.finite(minute_of_day) & is.finite(departure_delay_minutes)]
  setorder(d, flight_id)
  d[sample.int(.N, min(.N, rows_per_month))]
})
data = rbindlist(sampled)
data[, flight_day := as.IDate(flight_day)]
data[, week_start := flight_day - (as.integer(flight_day) + 3L) %% 7L]
data[, month_number := as.integer(format(flight_day, "%m"))]
data[, `:=`(hour = minute_of_day / 60, season_sin = sin(2 * pi * month_number / 12),
            season_cos = cos(2 * pi * month_number / 12))]
stopifnot(!anyDuplicated(data$flight_id), uniqueN(format(data$flight_day, "%Y-%m")) == 36L)

# Reproduce the study's year/quarter-balanced assignment of whole calendar weeks.
weeks = fread("data/_archive/legacy/study-three-year/weekly_summary.csv", select = c("week_start", "flights"))
weeks[, week_start := as.IDate(week_start)]
weeks[, anchor := pmin(pmax(week_start + 3L, as.IDate("2023-01-01")), as.IDate("2025-12-31"))]
weeks[, `:=`(season_year = format(anchor, "%Y"), quarter = (as.integer(format(anchor, "%m")) - 1L) %/% 3L + 1L)]
setorder(weeks, week_start)
set.seed(487)
weeks[, fold := sample(rep(sample.int(5L), length.out = .N)), by = .(season_year, quarter)]
data[, fold := weeks$fold[match(week_start, weeks$week_start)]]
stopifnot(!anyNA(data$fold), all(weeks[, uniqueN(fold), by = .(season_year, quarter)]$V1 == 5L))
fwrite(data[, .(flight_id, flight_day, week_start, fold)], file.path(out, "flight_folds.csv"))
fwrite(weeks, file.path(out, "week_folds.csv"))

# Learn category pooling and weather medians separately for each training split.
learn_preprocess = function(train) {
  cats = lapply(c("Origin", "Reporting_Airline"), function(col) {
    counts = table(train[[col]])
    keep = names(counts)[counts >= 25L]
    # Ensure OTHER is represented in the training data, including at small samples.
    if (length(keep) == length(counts) && length(keep) > 1L) keep = setdiff(keep, names(which.min(counts)))
    c(keep, "OTHER")
  })
  names(cats) = c("Origin", "Reporting_Airline")
  medians = vapply(c("wind_speed_kt", "visibility_m"), function(col) {
    value = median(train[[col]][is.finite(train[[col]])])
    if (is.finite(value)) value else 0
  }, numeric(1))
  list(categories = cats, medians = medians)
}
apply_preprocess = function(d, prep) {
  d = copy(d)
  for (col in names(prep$categories)) {
    value = as.character(d[[col]])
    value[is.na(value) | !value %in% prep$categories[[col]]] = "OTHER"
    set(d, j = paste0(col, "_group"), value = factor(value, levels = prep$categories[[col]]))
  }
  for (col in names(prep$medians)) {
    value = d[[col]]
    missing = !is.finite(value)
    value[missing] = prep$medians[[col]]
    set(d, j = paste0(col, "_missing"), value = as.integer(missing))
    set(d, j = col, value = value)
  }
  d
}
formula = departure_delay_minutes ~ hour + season_sin + season_cos + Origin_group +
  Reporting_Airline_group + Distance + wind_speed_kt + wind_speed_kt_missing +
  visibility_m + visibility_m_missing
# Calculate all requested threshold probabilities from each held-out PMF.
score_thresholds = function(model, data, batch_size = 768L) {
  batches = split(seq_len(nrow(data)), (seq_len(nrow(data)) - 1L) %/% batch_size)
  rbindlist(lapply(batches, function(ids) {
    batch = data[ids]
    mass = forest_mass(model, batch)
    result = summarize_forest_mass(mass, model$support, batch[[model$response]])
    for (threshold in c(5L, 90L, 120L)) {
      set(result, j = paste0("p", threshold),
          value = as.numeric(Matrix::colSums(mass[model$support >= threshold, , drop = FALSE])))
    }
    result
  }))
}
leaf_sizes = c(25L, 100L)
trees = 64L
auc_score = function(p, actual, threshold = 15) {
  y = actual >= threshold
  n1 = sum(y); n0 = sum(!y)
  if (!n1 || !n0) return(NA_real_)
  (sum(rank(p, ties.method = "average")[y]) - n1*(n1+1)/2) / (n1*n0)
}
fold_results = list()
tuning_results = list()
predictions = list()
selection_comparison = list()
for (outer in 1:5) {
  message("Outer fold ", outer, ": tuning on separate training weeks")
  inner = outer %% 5L + 1L
  inner_train = data[fold != outer & fold != inner]
  inner_valid = data[fold == inner]
  prep_inner = learn_preprocess(inner_train)
  a = apply_preprocess(inner_train, prep_inner)
  b = apply_preprocess(inner_valid, prep_inner)
  tune = rbindlist(lapply(leaf_sizes, function(size) {
    model = fit_delay_forest(formula, a, size, seed = 487L + outer, trees = trees)
    scored = score_delay_forest(model, b)
    data.table(outer_fold = outer, inner_fold = inner, leaf_size = size, n = nrow(b), CRPS = mean(scored$crps),
               auc15 = auc_score(scored$p15, b$departure_delay_minutes))
  }))
  setorder(tune, CRPS, leaf_size)
  tuning_results[[outer]] = tune
  chosen = tune$leaf_size[1]
  chosen_auc = tune[order(-auc15, leaf_size)]$leaf_size[1]
  train = data[fold != outer]
  hold = data[fold == outer]
  stopifnot(!any(train$week_start %in% hold$week_start))
  prep = learn_preprocess(train)
  model = fit_delay_forest(formula, apply_preprocess(train, prep), chosen, seed = 1487L + outer, trees = trees)
  scored = score_thresholds(model, apply_preprocess(hold, prep))
  # Jared used AUC for the 15-minute classification task. Test the analogous
  # selection criterion without touching the outer fold during selection.
  scored_auc = if (chosen_auc == chosen) scored else {
    alternative = fit_delay_forest(formula, apply_preprocess(train, prep), chosen_auc,
                                   seed = 1487L + outer, trees = trees)
    score_delay_forest(alternative, apply_preprocess(hold, prep))
  }
  selection_comparison[[outer]] = rbindlist(lapply(list(CRPS = scored, AUC15 = scored_auc), function(s) {
    data.table(n = nrow(hold), CRPS = mean(s$crps), auc15 = auc_score(s$p15, hold$departure_delay_minutes),
               brier15 = mean((s$p15 - (hold$departure_delay_minutes >= 15))^2),
               mse_minutes = mean((s$mean - hold$departure_delay_minutes)^2))
  }), idcol = "selection")[, `:=`(fold = outer, leaf_crps = chosen, leaf_auc15 = chosen_auc)]
  result = forest_metrics(scored, hold$departure_delay_minutes)
  result[, `:=`(fold = outer, leaf_size = chosen, brier15 = mean((scored$p15 - (hold$departure_delay_minutes >= 15))^2))]
  fold_results[[outer]] = result
  predictions[[outer]] = cbind(hold[, .(flight_id, flight_day, week_start, fold, actual = departure_delay_minutes)], scored)
  message("Outer fold ", outer, " complete; CRPS = ", round(result$CRPS, 3))
}
scores = rbindlist(fold_results)
tuning = rbindlist(tuning_results)
oof = rbindlist(predictions)
setorder(oof, flight_id)
stopifnot(nrow(oof) == nrow(data), !anyDuplicated(oof$flight_id))
summary = data.table(n = nrow(oof), MAE = mean(abs(oof$mean-oof$actual)),
                     RMSE = sqrt(mean((oof$mean-oof$actual)^2)), CRPS = mean(oof$crps),
                     coverage90 = mean(oof$actual >= oof$q05 & oof$actual <= oof$q95),
                     width90 = mean(oof$q95-oof$q05), brier15 = mean((oof$p15-(oof$actual >= 15))^2),
                     brier30 = mean((oof$p30-(oof$actual >= 30))^2))
fwrite(tuning, file.path(out, "tuning.csv"))
fwrite(scores, file.path(out, "fold_scores.csv"))
fwrite(rbindlist(selection_comparison), file.path(out, "selection_comparison.csv"))
fwrite(summary, file.path(out, "summary.csv"))
fwrite(oof, file.path(out, "held_out_predictions.csv"))
# Compare with a no-predictor empirical distribution fitted on the other weeks.
source("previous_work/analysis/study_inputs.R")
baseline = rbindlist(lapply(1:5, function(f) {
  train_y = oof[fold != f, actual]
  valid_y = oof[fold == f, actual]
  metrics = distribution_scores(valid_y, rep(0, length(valid_y)), train_y)
  data.table(fold = f, n = length(valid_y), CRPS = metrics[["CRPS"]],
             brier15 = mean((mean(train_y >= 15) - (valid_y >= 15))^2))
}))
fwrite(baseline, file.path(out, "baseline_scores.csv"))
# Probability RMSE equals sqrt(Brier score). The baseline uses the event rate
# from the other four folds, independently for each held-out fold.
threshold_scores = rbindlist(lapply(c(5L, 15L, 30L, 60L, 90L, 120L), function(t) {
  p = oof[[paste0("p", t)]]
  observed = as.numeric(oof$actual >= t)
  fold_rates = vapply(1:5, function(f) mean(oof[fold != f, actual] >= t), numeric(1))
  baseline_p = fold_rates[oof$fold]
  model_brier = mean((p - observed)^2)
  baseline_brier = mean((baseline_p - observed)^2)
  data.table(threshold = t, n = length(p), event_rate = mean(observed),
             mean_forecast = mean(p), brier = model_brier, rmse = sqrt(model_brier),
             baseline_brier = baseline_brier, baseline_rmse = sqrt(baseline_brier),
             brier_skill = 1 - model_brier / baseline_brier)
}))
fwrite(threshold_scores, file.path(out, "threshold_scores.csv"))
source("previous_work/legacy_nonlinear/evaluate_thresholds.R")
reliability = oof[, .(n = .N, predicted = mean(p15), observed = mean(actual >= 15)),
                  by = .(bin = pmin(9L, floor(p15*10)))][order(bin)]
fwrite(reliability, file.path(out, "calibration_15.csv"))

# Select the final leaf size by pooling the inner validation scores, then refit.
selected = tuning[, .(CRPS = weighted.mean(CRPS, n)), by = leaf_size][order(CRPS, leaf_size)]$leaf_size[1]
prep = learn_preprocess(data)
final = fit_delay_forest(formula, apply_preprocess(data, prep), selected, seed = 2487L, trees = trees)
artifact = list(model = final, preprocessing = prep, formula = formula, leaf_size = selected,
                rows_per_month = rows_per_month, trees = trees)
saveRDS(artifact, file.path(out, "final_forest.rds"))
fwrite(data.table(leaf_size = selected, trees = trees, rows_per_month = rows_per_month), file.path(out, "final_settings.csv"))

# Illustrative distribution for a real sampled flight, not an assessment result.
profile = data[order(flight_id)][1]
mass = forest_mass(final, apply_preprocess(profile, prep))
dist = data.table(delay_minutes = final$support, probability = as.numeric(mass[, 1]))[probability > 0]
fwrite(dist, file.path(out, "example_distribution.csv"))
fwrite(profile[, .(flight_id, flight_day, Origin, Reporting_Airline, hour, Distance, wind_speed_kt, visibility_m)],
       file.path(out, "example_flight.csv"))
source("previous_work/legacy_nonlinear/predict_forest.R")
example = predict_final_forest(profile, threshold = 15)
png(file.path(out, "example_density.png"), width = 900, height = 650, res = 120)
plot_delay_density(example)
dev.off()
png(file.path(out, "calibration_15.png"), width = 900, height = 650, res = 120)
plot(reliability$predicted, reliability$observed, xlim = c(0, 1), ylim = c(0, 1), pch = 19,
     xlab = "Predicted probability of delay >= 15 minutes", ylab = "Observed proportion",
     main = "Held-out week calibration")
abline(0, 1, lty = 2, col = "grey50")
dev.off()
writeLines(capture.output(sessionInfo()), file.path(out, "r_session.txt"))
message("Complete. Pooled held-out CRPS: ", round(summary$CRPS, 3), "; final leaf size: ", selected)
