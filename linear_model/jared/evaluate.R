# Run Jared's original binary LASSO with its original split and tuning.
# From repository root: Rscript linear_model/jared/evaluate.R
if (dir.exists("data/r-library")) .libPaths(c(normalizePath("data/r-library"), .libPaths()))
library(glmnet)
auc = function(y, p) {
  positive = y == 1
  n1 = sum(positive); n0 = sum(!positive)
  (sum(rank(p, ties.method = "average")[positive]) - n1 * (n1 + 1) / 2) / (n1 * n0)
}
old = getwd()
setwd("linear_model/jared")
# DBI and duckdb are loaded by Jared's script but not used in this version.
# Keep all model-fitting, imputation, folds and lambda selection unchanged.
lines = readLines("Scaling LASSO.R", warn = FALSE)
lines = lines[!trimws(lines) %in% c("library(DBI)", "library(duckdb)")]
# Airport indicators make the design matrix sparse. Preserve every value and
# use sparse storage so glmnet can fit the original model more efficiently.
fit_line = which(trimws(lines) == "fit = cv.glmnet(")
stopifnot(length(fit_line) == 1L)
lines = append(lines, c("train_valX = Matrix::Matrix(train_valX, sparse = TRUE)",
                        "testingX = Matrix::Matrix(testingX, sparse = TRUE)"), after = fit_line - 1L)
png("tuning.png", width = 900, height = 650, res = 120)
eval(parse(text = lines), envir = .GlobalEnv)
dev.off()
rows = lapply(c("lambda.min", "lambda.1se"), function(choice) {
  p = as.numeric(predict(fit, newx = testingX, s = choice, type = "response"))
  data.frame(choice = choice, n_train = length(train_valY), n_test = length(testingY),
             event_rate = mean(testingY), auc = auc(testingY, p),
             brier = mean((p - testingY)^2), probability_rmse = sqrt(mean((p - testingY)^2)),
             baseline_brier = mean((mean(train_valY) - testingY)^2),
             selected_coefficients = sum(as.matrix(coef(fit, s = choice))[-1, 1] != 0))
})
metrics = do.call(rbind, rows)
write.csv(metrics, "evaluation_2025.csv", row.names = FALSE)
print(metrics)
setwd(old)
