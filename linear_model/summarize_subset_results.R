# Reconstruct descriptive candidate rankings from completed nested search.
if (dir.exists("data/r-library")) .libPaths(c(normalizePath("data/r-library"), .libPaths()))
library(data.table)
out = "linear_model/subset_results"
scores = fread(file.path(out, "inner_scores.csv"))
sets = fread(file.path(out, "candidate_subsets.csv"))
stopifnot(uniqueN(scores$outer_fold) == 5L, nrow(scores) == 5L * 4L * nrow(sets))
pooled = scores[, .(n = sum(n), RMSE = sqrt(sum(SSE)/sum(n)), MAE = sum(SAE)/sum(n),
                    Brier = sum(brier_sum)/sum(n), AUC = weighted.mean(auc, pairs, na.rm = TRUE)), by = subset_id]
pooled = merge(pooled, sets[, .(subset_id, n_groups, groups)], by = "subset_id")
fwrite(pooled, file.path(out, "candidate_inner_summary.csv"))
winners = rbindlist(lapply(c("RMSE", "MAE", "Brier", "AUC"), function(metric) {
  val = if (metric == "AUC") -pooled[[metric]] else pooled[[metric]]
  row = order(val, pooled$n_groups, pooled$subset_id)[1]
  data.table(metric, subset_id = pooled$subset_id[row], groups = pooled$groups[row],
             repeated_inner_score = pooled[[metric]][row])
}))
fwrite(winners, file.path(out, "candidate_winners.csv"))
print(winners)
