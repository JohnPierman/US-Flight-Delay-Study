# Read the exact flights and outer folds used by the best-first linear study.
load_grouped_sample <- function(input_ids = seq_len(nrow(candidates))) {
  manifest <- fread("linear_model/best_first_results/flight_folds.csv")
  stopifnot(!anyDuplicated(manifest$flight_id), identical(sort(unique(manifest$fold)), 1:5),
            all(manifest[, uniqueN(fold), by = week_start]$V1 == 1L))
  fields <- candidates$variable[input_ids]
  wanted <- c("flight_id", "scheduled_local_date", response, controls$variable, fields)
  months <- split(manifest$flight_id, substr(manifest$flight_id, 1L, 7L))
  data <- rbindlist(lapply(names(months), function(month) {
    file <- file.path("data/model_61/monthly", paste0(month, ".parquet"))
    part <- as.data.table(arrow::read_parquet(file, col_select = tidyselect::all_of(wanted)))
    part[flight_id %chin% months[[month]]]
  }))
  stopifnot(!anyDuplicated(data$flight_id), setequal(data$flight_id, manifest$flight_id))
  data <- data[match(manifest$flight_id, flight_id)]
  stopifnot(all(as.IDate(data$scheduled_local_date) == as.IDate(manifest$flight_day)))
  setnames(data, c(controls$variable, fields), c("departure_minutes", "iso_week", variable_names[input_ids]))
  list(data = data, manifest = manifest)
}

run_grouped_comparison <- function() {
  linear_dir <- "linear_model/best_first_results"
  result_dir <- "nonlinear_model/results/grouped"

  # These specifications were selected in the previous random-fold analysis.
  # Refit their parameters on each grouped training split.
  selected <- fread("data/fixed_effects_results.csv")[split == "test"]
  inputs_for <- function(name) {
    ids <- selected[model == name, candidate_ids]
    stopifnot(length(ids) == 1L)
    as.integer(strsplit(ids, "-", fixed = TRUE)[[1L]])
  }
  inputs <- list(selected_forest = inputs_for("forest"),
                 full_forest = seq_len(nrow(candidates)), natural_splines = inputs_for("splines"))
  cutoffs <- c(0, 5, 15, 30, 60, 120)

  sample <- load_grouped_sample()
  data <- sample$data
  manifest <- sample$manifest
  actual <- data[[response]]

  linear <- fread(file.path(linear_dir, "held_out_predictions.csv"))[model == "best_first_linear"]
  stopifnot(!anyDuplicated(linear$flight_id), setequal(linear$flight_id, manifest$flight_id))
  linear <- linear[match(manifest$flight_id, flight_id)]
  stopifnot(identical(linear$fold, manifest$fold), all(linear$actual == actual))

  # Reuse the linear model's three fitting folds and separate calibration fold.
  assessed <- lapply(1:5, function(outer) {
    message("Grouped outer fold ", outer, "/5")
    rows <- split_rows(manifest$fold, outer)
    observed <- actual[rows$holdout]
    fits <- lapply(names(inputs), function(name) {
      encoded <- add_fixed_effects(encode(data, rows$fit, sort(inputs[[name]])), data, rows$fit)
      baseline <- attr(encoded, "baseline")
      x <- encoded$x[, !c("hour_fe", "week_fe"), with = FALSE]
      adjusted <- actual - baseline
      if (name == "natural_splines") {
        spline_predict(x, adjusted, rows, degrees = 5L, cutoffs = cutoffs, baseline = baseline[rows$holdout])
      } else {
        forest_predict(x, adjusted, rows, leaf = 25L, trees = final_trees, model_seed = 2487L + outer,
                       cutoffs = cutoffs, baseline = baseline[rows$holdout])
      }
    })
    scored <- rbindlist(lapply(seq_along(fits), function(i) {
      prediction <- fits[[i]]
      stopifnot(all(is.finite(prediction)), all(prediction[, -1L] >= 0 & prediction[, -1L] <= 1))
      cbind(model = names(inputs)[i], scores(observed, prediction[, 1L], prediction[, match(15, cutoffs) + 1L]))
    }))
    linear_fold <- linear[rows$holdout]
    scored <- rbind(scored, cbind(model = "best_first_linear", scores(observed, linear_fold$mean, linear_fold$p15)))
    scored[, fold := outer]
    threshold <- rbindlist(lapply(seq_along(fits), function(i) {
      prediction <- fits[[i]]
      rbindlist(lapply(seq_along(cutoffs), function(j) {
        event <- observed >= cutoffs[j]
        p <- prediction[, j + 1L]
        data.table(model = names(inputs)[i], cutoff_minutes = cutoffs[j], n = length(event),
                   count = sum(event), probability_sum = sum(p), probability_error = sum(abs(p - event)),
                   delay_error = sum(abs(prediction[event, 1L] - observed[event])))
      }))
    }))
    list(scores = scored, threshold = threshold)
  })

  by_fold <- rbindlist(lapply(assessed, `[[`, "scores"))
  comparison <- by_fold[, .(n = sum(n), AUC = weighted.mean(AUC, pairs), Brier = weighted.mean(Brier, n),
                            MAE = weighted.mean(MAE, n), RMSE = sqrt(weighted.mean(MSE, n))), by = model]
  stopifnot(all(comparison$n == nrow(manifest)))
  reference <- fread(file.path(linear_dir, "performance.csv"))[model == "best_first_linear"]
  metrics <- c("AUC", "Brier", "MAE", "RMSE")
  stopifnot(isTRUE(all.equal(comparison[model == "best_first_linear", ..metrics], reference[, ..metrics])))

  thresholds <- rbindlist(lapply(assessed, `[[`, "threshold"))[, .(
    n_test = sum(n), n_actual_at_or_above = sum(count), predicted_probability = sum(probability_sum) / sum(n),
    observed_probability = sum(count) / sum(n), probability_mae = sum(probability_error) / sum(n),
    delay_mae_minutes_actual_at_or_above = sum(delay_error) / sum(count)
  ), by = .(model, cutoff_minutes)]
  dir.create(result_dir, recursive = TRUE, showWarnings = FALSE)
  fwrite(comparison, file.path(result_dir, "model_comparison.csv"))
  fwrite(thresholds, file.path(result_dir, "delay_thresholds.csv"))
  fwrite(by_fold[, .(fold, model, n, AUC, Brier, MAE, RMSE = sqrt(MSE))], file.path(result_dir, "fold_scores.csv"))
  print(comparison)
}
