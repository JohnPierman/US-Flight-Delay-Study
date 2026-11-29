# Jared's contribution

These two files were extracted unchanged from `rstudio-export.zip` on branch `jwayneB`, commit `474533b942441852138fb50dcd7d4319cc880580`:

- `Scaling LASSO.R`: LASSO logistic regression for whether delay is at least 15 minutes.
- `model_data.rds`: the sample used by that script (101,832 rows). Its feature-building code and fitted results were not included in the ZIP.

To inspect the script, open it in RStudio. It expects `model_data.rds` in R's current working directory and packages `glmnet`, `DBI`, and `duckdb`. Its calls to `auc()` do not specify a package, so an appropriate AUC implementation must also be supplied before those lines will run. The script reports coefficients and metrics interactively; no fitted model or result tables were supplied.

This is a binary model, not a full delay distribution. It uses 2023–2024 for fitting and 2025 for testing. Weather medians are calculated before cross-validation, rather than separately within each fold. The construction and cutoff availability of its recent and cumulative airport-delay fields need verification before using those features in the final models. Preserve this contribution as a reference when adapting the workflow.

## Reproduced evaluation

Run `Rscript linear_model/jared/evaluate.R` from the repository root after installing `glmnet` and `Matrix`. The wrapper reads the unchanged script, skips its unused DBI and duckdb imports, supplies its missing AUC function, and uses sparse storage for the same design matrix. It retains Jared's feature preprocessing, training folds, AUC tuning, and 2025 test split.

On 34,053 held-out 2025 flights, his preferred `lambda.1se` fit has AUC 0.6763, Brier score (binary probability MSE) 0.1586, and probability RMSE 0.3982; the constant training-rate baseline has Brier score 0.1708. It retains 27 nonzero predictor columns. See [evaluation_2025.csv](evaluation_2025.csv) for both lambda choices. These are probability errors, not errors in minutes. His sample, predictors, and chronological test split differ from the 18,000-flight retrospective forest evaluation, so their scores are not a head-to-head comparison. The preprocessing and cutoff caveats above still apply.
