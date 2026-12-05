# Average P(delay >= cutoff) across the same five held-out week groups.
run_threshold_curve <- function() {
  inputs <- c(3L, 16L, 21L, 22L)
  sample <- load_grouped_sample(inputs)
  data <- sample$data
  actual <- data[[response]]
  cutoffs <- c(seq(0, 30, by = 0.1), seq(30.5, 120, by = 0.5))
  probability_sums <- lapply(1:5, function(outer) {
    message("Threshold curve: outer fold ", outer, "/5")
    rows <- split_rows(sample$manifest$fold, outer)
    encoded <- add_fixed_effects(encode(data, rows$fit, inputs), data, rows$fit)
    baseline <- attr(encoded, "baseline")
    x <- encoded$x[, variable_names[inputs], with = FALSE]
    predictions <- forest_predict(x, actual - baseline, rows, leaf = 25L, trees = final_trees,
                                  model_seed = 2487L + outer, cutoffs = cutoffs,
                                  baseline = baseline[rows$holdout])
    colSums(predictions[, -1L, drop = FALSE])
  })
  estimate <- Reduce(`+`, probability_sums) / length(actual)
  # Departure delay is recorded to the minute. Connect the exact whole-minute
  # observed rates for display rather than implying fractional-minute records.
  minutes <- 0:120
  observed <- vapply(minutes, function(cutoff) mean(actual >= cutoff), numeric(1))
  observed_line <- approx(minutes, observed, xout = cutoffs)$y
  stopifnot(all(diff(estimate) <= 1e-12), all(diff(observed) <= 0))

  existing <- fread("nonlinear_model/results/grouped/delay_thresholds.csv")[model == "selected_forest"]
  indices <- match(existing$cutoff_minutes, cutoffs)
  stopifnot(isTRUE(all.equal(estimate[indices], existing$predicted_probability)),
            isTRUE(all.equal(observed_line[indices], existing$observed_probability)))

  # Invert each curve at half-percentage-point levels, then use the union of
  # those cutoffs and the exact whole-minute anchors for linear interpolation.
  probability_levels <- seq(0, 1, by = 0.005)
  cutoff_at_level <- function(probability, cutoff) {
    approx(probability, cutoff, xout = probability_levels, ties = "ordered")$y
  }
  chart_cutoffs <- sort(unique(round(c(minutes,
    cutoff_at_level(rev(estimate), rev(cutoffs)),
    cutoff_at_level(rev(observed), rev(minutes))), 8)), na.last = NA)
  curve <- data.table(cutoff_minutes = chart_cutoffs,
                      predicted_probability = approx(cutoffs, estimate, xout = chart_cutoffs)$y,
                      observed_probability = approx(minutes, observed, xout = chart_cutoffs)$y)
  stopifnot(all(is.finite(as.matrix(curve))))
  fwrite(curve, "nonlinear_model/results/grouped/threshold_curve.csv")
  message("Wrote ", nrow(curve), " chart points, including the 0.5-percentage-point anchors.")
}
