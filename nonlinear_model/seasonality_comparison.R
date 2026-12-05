# Compare seasonality controls on the same flights, folds, and event definition.
run_seasonality_comparison <- function() {
  forest_ids <- c(3L, 16L, 21L, 22L)
  # Map the predictors in Jared's Scaling LASSO.R to the common flight data.
  weather_ids <- c(23L, 26L, 29L, 31L, 33L, 25L, 28L)
  linear_ids <- c(1L, 3L, 5L, 6L, 16:19, weather_ids)
  sample <- load_grouped_sample(sort(union(forest_ids, linear_ids)))
  data <- sample$data
  fold <- sample$manifest$fold
  delay <- data[[response]]
  event <- delay >= 15
  hour <- pmin(23L, floor(data$departure_minutes / 60))
  day_angle <- 2 * pi * as.integer(format(as.IDate(data$scheduled_local_date), "%j")) / 365.25
  harmonic <- cbind(season_sin = sin(day_angle), season_cos = cos(day_angle))
  week_dummies <- model.matrix(~ factor(iso_week, levels = 1:53), data)[, -1L, drop = FALSE]
  missing_flags <- sapply(data[, variable_names[c(weather_ids, 16L)], with = FALSE], function(x) as.integer(!is.finite(x)))
  colnames(missing_flags) <- paste0("missing_", colnames(missing_flags))
  lambda <- exp(seq(log(0.3), log(0.0003), length.out = 60L))

  fit_lasso <- function(fitting, holdout, season) {
    # Use only the fitting flights to learn medians and pool rare categories.
    encoded <- encode(data, fitting, linear_ids)
    predictors <- encoded$x[, unlist(encoded$groups, use.names = FALSE), with = FALSE]
    raw <- as.data.frame(predictors)
    factor_columns <- vapply(raw, is.factor, logical(1))
    # A factor with no retained levels has no estimable indicator columns.
    raw <- raw[!factor_columns | vapply(raw, nlevels, integer(1)) > 1L]
    x <- Matrix::sparse.model.matrix(~ ., raw)[, -1L, drop = FALSE]
    time <- cbind(hour = hour, if (season == "fixed_effects") week_dummies else harmonic)
    x <- cbind(Matrix(time, sparse = TRUE), x, Matrix(missing_flags, sparse = TRUE))
    fit <- glmnet::glmnet(x[fitting, ], event[fitting], family = "binomial", alpha = 1,
                         lambda = lambda, penalty.factor = c(rep(0, ncol(time)), rep(1, ncol(x) - ncol(time))))
    predict(fit, x[holdout, ], s = lambda, type = "response")
  }

  tune_lasso <- function(fitting, season) {
    inner_folds <- sort(unique(fold[fitting]))
    inner_auc <- sapply(inner_folds, function(inner) {
      holdout <- fitting & fold == inner
      p <- fit_lasso(fitting & !holdout, holdout, season)
      apply(p, 2L, auc, event = event[holdout])
    })
    size <- vapply(inner_folds, function(inner) sum(fitting & fold == inner), integer(1))
    mean_auc <- apply(inner_auc, 1L, weighted.mean, w = size)
    best <- which.max(mean_auc)
    se <- sqrt(weighted.mean((inner_auc[best, ] - mean_auc[best])^2, size) / (length(inner_folds) - 1L))
    which(mean_auc >= mean_auc[best] - se)[1L]
  }

  fit_forest <- function(rows, season, outer) {
    encoded <- encode(data, rows$fit, forest_ids)
    if (season == "fixed_effects") {
      baseline <- attr(add_fixed_effects(encoded, data, rows$fit), "baseline")
    } else {
      time <- cbind(model.matrix(~ factor(hour, levels = 0:23)), harmonic)
      coefficients <- lm.fit(time[rows$fit, ], delay[rows$fit])$coefficients
      coefficients[is.na(coefficients)] <- 0
      baseline <- as.numeric(time %*% coefficients)
    }
    x <- encoded$x[, variable_names[forest_ids], with = FALSE]
    forest_predict(x, delay - baseline, rows, leaf = 25L, trees = final_trees,
                   model_seed = 2487L + outer, cutoffs = 15, baseline = baseline[rows$holdout])[, 2L]
  }

  by_fold <- rbindlist(lapply(1:5, function(outer) {
    message("Seasonality comparison: outer fold ", outer, "/5")
    # Match the earlier grouped forest fit, leaving the same fold in reserve.
    rows <- split_rows(fold, outer)
    actual <- event[rows$holdout]
    rbindlist(lapply(c("fixed_effects", "sin_cos"), function(season) {
      chosen <- tune_lasso(rows$fit, season)
      linear <- fit_lasso(rows$fit, rows$holdout, season)[, chosen]
      forest <- fit_forest(rows, season, outer)
      stopifnot(all(is.finite(c(linear, forest))), all(c(linear, forest) >= 0 & c(linear, forest) <= 1))
      data.table(fold = outer, model = c("jared_style_lasso", "four_input_forest"), seasonality = season,
                 n = length(actual), pairs = sum(actual) * sum(!actual),
                 AUC = c(auc(linear, actual), auc(forest, actual)),
                 Brier = c(mean((linear - actual)^2), mean((forest - actual)^2)),
                 lambda_1se = c(lambda[chosen], NA_real_))
    }))
  }))
  comparison <- by_fold[, .(n = sum(n), AUC = weighted.mean(AUC, pairs), Brier = weighted.mean(Brier, n)),
                        by = .(model, seasonality)]
  stopifnot(nrow(comparison) == 4L, all(comparison$n == nrow(data)))
  reference <- fread("nonlinear_model/results/grouped/model_comparison.csv")[model == "selected_forest"]
  fixed <- comparison[model == "four_input_forest" & seasonality == "fixed_effects"]
  stopifnot(isTRUE(all.equal(fixed$AUC, reference$AUC)), isTRUE(all.equal(fixed$Brier, reference$Brier)))
  out <- "nonlinear_model/results/seasonality"
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  fwrite(comparison, file.path(out, "comparison.csv"))
  fwrite(by_fold, file.path(out, "fold_scores.csv"))
  print(comparison)
}
