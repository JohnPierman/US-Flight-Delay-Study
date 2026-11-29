# Jared's contribution

These two files were extracted unchanged from `rstudio-export.zip` on branch `jwayneB`, commit `474533b942441852138fb50dcd7d4319cc880580`:

- `Scaling LASSO.R`: LASSO logistic regression for whether delay is at least 15 minutes.
- `model_data.rds`: the sample used by that script (101,832 rows). Its feature-building code and fitted results were not included in the ZIP.

To inspect the script, open it in RStudio. It expects `model_data.rds` in R's current working directory and packages `glmnet`, `DBI`, and `duckdb`. Its calls to `auc()` do not specify a package, so an appropriate AUC implementation must also be supplied before those lines will run. The script reports coefficients and metrics interactively; no fitted model or result tables were supplied.

This is a binary model, not a full delay distribution. It uses 2023–2024 for fitting and 2025 for testing. Weather medians are calculated before cross-validation, rather than separately within each fold. The construction and cutoff availability of its recent and cumulative airport-delay fields need verification before using those features in the final models. Preserve this contribution as a reference when adapting the workflow.
