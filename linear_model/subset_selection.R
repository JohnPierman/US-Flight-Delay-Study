# Exhaustive grouped-subset search with nested, whole-week cross-validation.
# Run from repository root after fitting the earlier forest (for its flight/fold
# manifest). All candidate models use OLS for mean minutes plus an empirical
# residual distribution estimated on separate calibration weeks.
if (dir.exists("data/r-library")) .libPaths(c(normalizePath("data/r-library"), .libPaths()))
library(data.table)
library(arrow)
setDTthreads(2)
source("previous_work/legacy_nonlinear/seasonality.R")
out = "linear_model/subset_results"
dir.create(out, recursive = TRUE, showWarnings = FALSE)
manifest = fread("previous_work/legacy_nonlinear/results/flight_folds.csv")
manifest[, flight_day := as.IDate(flight_day)]
months = format(seq(as.Date("2023-01-01"), as.Date("2025-12-01"), by = "month"), "%Y-%m")
cols = c("flight_id", "flight_day", "Origin", "Dest", "Reporting_Airline", "Distance", "minute_of_day",
         "departure_delay_minutes", "wind_speed_kt", "visibility_m", "temperature_c", "traffic_daily", "traffic_weekly")
flights = rbindlist(lapply(months, function(m) {
  path = file.path("data/_archive/legacy/study-three-year", paste0("flights-", m, ".parquet"))
  ids = manifest[format(flight_day, "%Y-%m") == m, flight_id]
  part = as.data.table(read_parquet(path, col_select = tidyselect::all_of(cols)))
  part[flight_id %in% ids]
}))
data = merge(manifest[, .(flight_id, fold)], flights, by = "flight_id", all.x = TRUE, sort = FALSE)
stopifnot(nrow(data) == nrow(manifest), !anyDuplicated(data$flight_id), !anyNA(data$departure_delay_minutes))
season = week_season_terms(data$flight_day)
data[, `:=`(hour = minute_of_day / 60, season_sin = season$season_sin, season_cos = season$season_cos)]

# Origin/destination/airline factors and related value+missingness indicators
# form indivisible groups. This is 2^8 = 256 subsets; hour and week are fixed.
groups = list(origin = "Origin_group", destination = "Dest_group", airline = "Reporting_Airline_group",
              distance = "Distance", wind = c("wind_speed_kt", "wind_missing"),
              visibility = c("visibility_m", "visibility_missing"),
              temperature = c("temperature_c", "temperature_missing"),
              traffic = c("traffic_daily", "traffic_daily_missing", "traffic_weekly", "traffic_weekly_missing"))
group_names = names(groups)
bits = as.matrix(expand.grid(rep(list(c(FALSE, TRUE)), length(groups))))
colnames(bits) = group_names
sets = data.table(subset_id = seq_len(nrow(bits)), n_groups = rowSums(bits),
                  groups = apply(bits, 1, function(x) if (!any(x)) "(controls only)" else paste(group_names[x], collapse = "+")))
for (j in seq_along(groups)) set(sets, j = group_names[j], value = bits[, j])
fwrite(sets, file.path(out, "candidate_subsets.csv"))

preprocess = function(train, others) {
  all = rbindlist(c(list(copy(train)), lapply(others, copy)), use.names = TRUE)
  n_train = nrow(train)
  for (col in c("Origin", "Dest", "Reporting_Airline")) {
    counts = table(train[[col]])
    keep = names(counts)[counts >= 25L]
    # Put at least one training level in OTHER to support previously unseen levels.
    if (length(keep) == length(counts) && length(keep) > 1L) keep = setdiff(keep, names(which.min(counts)))
    values = as.character(all[[col]])
    values[is.na(values) | !values %in% keep] = "OTHER"
    set(all, j = paste0(col, "_group"), value = factor(values, levels = c(keep, "OTHER")))
  }
  numeric_columns = c(wind_speed_kt = "wind_missing", visibility_m = "visibility_missing",
                      temperature_c = "temperature_missing", traffic_daily = "traffic_daily_missing",
                      traffic_weekly = "traffic_weekly_missing")
  for (col in names(numeric_columns)) {
    center = median(train[[col]][is.finite(train[[col]])])
    if (!is.finite(center)) center = 0
    v = all[[col]]; missing = !is.finite(v); v[missing] = center
    set(all, j = numeric_columns[[col]], value = as.integer(missing))
    set(all, j = col, value = v)
  }
  stopifnot(nrow(all) >= n_train, all(is.finite(all$Distance)), all(is.finite(all$hour)))
  all
}

design = function(train, calibration, validation) {
  all = preprocess(train, list(calibration, validation))
  terms = c("hour", "season_sin", "season_cos", unlist(groups, use.names = FALSE))
  x = model.matrix(reformulate(terms), data = all)
  assign = attr(x, "assign")
  colnames_by_group = lapply(groups, function(vars) which(assign %in% match(vars, terms)))
  controls = which(assign %in% 0:3)
  a = nrow(train); b = nrow(calibration)
  list(x = x, train = seq_len(a), calibration = a + seq_len(b),
       validation = a + b + seq_len(nrow(validation)), controls = controls, group_cols = colnames_by_group,
       y_train = train$departure_delay_minutes, y_cal = calibration$departure_delay_minutes,
       y_valid = validation$departure_delay_minutes)
}
auc = function(p, y) {
  n1 = sum(y); n0 = sum(!y)
  if (!n1 || !n0) return(NA_real_)
  (sum(rank(p, ties.method = "average")[y]) - n1*(n1+1)/2)/(n1*n0)
}
score = function(d, subset_id) {
  selected = which(bits[subset_id, ])
  cols = c(d$controls, unlist(d$group_cols[selected], use.names = FALSE))
  fit = lm.fit(d$x[d$train, cols, drop = FALSE], d$y_train)
  coefficients = fit$coefficients
  coefficients[is.na(coefficients)] = 0
  cal_mean = as.numeric(d$x[d$calibration, cols, drop = FALSE] %*% coefficients)
  prediction = as.numeric(d$x[d$validation, cols, drop = FALSE] %*% coefficients)
  residuals = sort(d$y_cal - cal_mean)
  # P(delay >= 15): residuals equal to the threshold count as delayed.
  p = 1 - findInterval(15 - prediction, residuals, left.open = TRUE) / length(residuals)
  y = d$y_valid; event = y >= 15
  data.table(subset_id = subset_id, n = length(y), SSE = sum((prediction-y)^2), SAE = sum(abs(prediction-y)),
             brier_sum = sum((p-event)^2), auc = auc(p, event), pairs = sum(event)*sum(!event))
}

# Inner selection uses four validation folds. A separate training fold is used
# for residual calibration each time; the other two fit the location model.
# This keeps each validation week out of fitting, imputation, and calibration.
inner_results = list(); chosen = list(); outer_results = list()
for (outer in 1:5) {
  message("Outer fold ", outer, ": exhaustive search across ", nrow(sets), " subsets")
  inner_rows = list()
  for (inner in setdiff(1:5, outer)) {
    remaining = setdiff(1:5, c(outer, inner))
    calibration_fold = remaining[1]
    fit_folds = setdiff(remaining, calibration_fold)
    d = design(data[fold %in% fit_folds], data[fold == calibration_fold], data[fold == inner])
    inner_rows[[length(inner_rows)+1L]] = rbindlist(lapply(seq_len(nrow(sets)), function(s) score(d, s)))[,
      `:=`(outer_fold = outer, inner_fold = inner, calibration_fold = calibration_fold)]
    message("  inner fold ", inner, " complete")
  }
  scored = rbindlist(inner_rows)
  inner_results[[outer]] = scored
  pooled = scored[, .(n = sum(n), RMSE = sqrt(sum(SSE)/sum(n)), MAE = sum(SAE)/sum(n),
                       Brier = sum(brier_sum)/sum(n), AUC = weighted.mean(auc, pairs, na.rm = TRUE)), by = subset_id]
  pooled = merge(pooled, sets[, .(subset_id, n_groups, groups)], by = "subset_id")
  winners = rbindlist(lapply(c("RMSE", "MAE", "Brier", "AUC"), function(metric) {
    rank_value = if (metric == "AUC") -pooled[[metric]] else pooled[[metric]]
    row = order(rank_value, pooled$n_groups, pooled$subset_id)[1]
    data.table(outer_fold = outer, metric = metric, subset_id = pooled$subset_id[row],
               groups = pooled$groups[row], inner_score = pooled[[metric]][row])
  }))
  chosen[[outer]] = winners
  # The final calibration fold is chosen without looking at outer outcomes.
  remaining = setdiff(1:5, outer)
  calibration_fold = remaining[1]
  d = design(data[fold %in% setdiff(remaining, calibration_fold)], data[fold == calibration_fold], data[fold == outer])
  to_score = unique(c(winners$subset_id, 1L, nrow(sets)))
  scores = rbindlist(lapply(to_score, function(s) score(d, s)))
  outer_results[[outer]] = merge(winners, scores, by = "subset_id", allow.cartesian = TRUE)[,
     `:=`(calibration_fold = calibration_fold)]
  baseline_rows = scores[subset_id %in% c(1L, nrow(sets))]
  baseline_rows[, `:=`(outer_fold = outer, metric = ifelse(subset_id == 1L, "controls_only", "all_groups"),
                       groups = sets$groups[subset_id], inner_score = NA_real_, calibration_fold = calibration_fold)]
  outer_results[[outer]] = rbindlist(list(outer_results[[outer]], baseline_rows), use.names = TRUE, fill = TRUE)
  fwrite(rbindlist(inner_results), file.path(out, "inner_scores.csv"))
  fwrite(rbindlist(chosen), file.path(out, "selected_subsets.csv"))
  fwrite(rbindlist(outer_results), file.path(out, "outer_scores.csv"))
}
outer = rbindlist(outer_results)
summary = outer[, .(n = sum(n), RMSE = sqrt(sum(SSE)/sum(n)), MAE = sum(SAE)/sum(n),
                    Brier = sum(brier_sum)/sum(n), AUC = weighted.mean(auc, pairs, na.rm = TRUE)), by = metric]
fwrite(summary, file.path(out, "nested_performance.csv"))
# Pool repeated inner scores only to identify candidate subsets for a final fit.
# These repeated validations are correlated and are not an unbiased assessment.
overall_inner = rbindlist(inner_results)[, .(n = sum(n), RMSE = sqrt(sum(SSE)/sum(n)), MAE = sum(SAE)/sum(n),
                     Brier = sum(brier_sum)/sum(n), AUC = weighted.mean(auc, pairs, na.rm = TRUE)), by = subset_id]
overall_inner = merge(overall_inner, sets[, .(subset_id, n_groups, groups)], by = "subset_id")
fwrite(overall_inner, file.path(out, "candidate_inner_summary.csv"))
final_candidates = rbindlist(lapply(c("RMSE", "MAE", "Brier", "AUC"), function(metric) {
  rank_value = if (metric == "AUC") -overall_inner[[metric]] else overall_inner[[metric]]
  row = order(rank_value, overall_inner$n_groups, overall_inner$subset_id)[1]
  data.table(metric, subset_id = overall_inner$subset_id[row], groups = overall_inner$groups[row],
             repeated_inner_score = overall_inner[[metric]][row])
}))
fwrite(final_candidates, file.path(out, "candidate_winners.csv"))
writeLines(capture.output(sessionInfo()), file.path(out, "r_session.txt"))
print(summary)
