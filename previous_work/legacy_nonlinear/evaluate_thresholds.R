# Evaluate out-of-fold predictions. Threshold groups are defined retrospectively
# by the actual delay; the prediction remains the unconditional forest mean.
if (dir.exists("data/r-library")) .libPaths(c(normalizePath("data/r-library"), .libPaths()))
library(data.table)
out = "previous_work/legacy_nonlinear/results"
oof = fread(file.path(out, "held_out_predictions.csv"))
thresholds = c(5L, 15L, 30L, 60L, 90L, 120L)
stopifnot(!anyDuplicated(oof$flight_id), all(oof$fold %in% 1:5))
threshold_results = rbindlist(lapply(thresholds, function(t) {
  label = oof$actual >= t
  p = oof[[paste0("p", t)]]
  # Calculate AUC within each fold, then weight by the number of comparable
  # delayed/not-delayed pairs. Average ranks correctly handle tied forecasts.
  auc_folds = rbindlist(lapply(1:5, function(f) {
    idx = which(oof$fold == f)
    y = label[idx]
    n1 = sum(y); n0 = sum(!y)
    ranks = rank(p[idx], ties.method = "average")
    data.table(fold = f, pairs = n1 * n0,
               auc = if (n1 && n0) (sum(ranks[y]) - n1*(n1+1)/2)/(n1*n0) else NA_real_)
  }))
  delayed = oof[label]
  baseline_means = vapply(1:5, function(f) mean(oof[fold != f, actual]), numeric(1))
  baseline = baseline_means[delayed$fold]
  error = delayed$mean - delayed$actual
  data.table(threshold = t, n = nrow(delayed), event_rate = mean(label),
             auc = weighted.mean(auc_folds$auc, auc_folds$pairs, na.rm = TRUE),
             mean_actual = mean(delayed$actual), mean_prediction = mean(delayed$mean),
             bias_minutes = mean(error), mae_minutes = mean(abs(error)),
             rmse_minutes = sqrt(mean(error^2)),
             baseline_rmse_minutes = sqrt(mean((baseline - delayed$actual)^2)))
}))
fwrite(threshold_results, file.path(out, "threshold_minute_errors.csv"))
print(threshold_results)
