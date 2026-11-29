# Source this file from the repository root after running fit_forest.R.
# Returns a discrete distribution and P(delay >= threshold) for each flight.
if (dir.exists("data/r-library")) .libPaths(c(normalizePath("data/r-library"), .libPaths()))
library(data.table)
library(Matrix)
source("previous_work/analysis/delay_forest.R")

predict_final_forest = function(newdata, threshold = 15,
                                model_path = "previous_work/legacy_nonlinear/results/final_forest.rds") {
  if (length(threshold) != 1L || !is.finite(threshold)) stop("Provide one finite threshold in minutes.")
  artifact = readRDS(model_path)
  d = copy(as.data.table(newdata))
  required = c("flight_day", "minute_of_day", "Origin", "Reporting_Airline", "Distance", "wind_speed_kt", "visibility_m")
  if (!all(required %in% names(d))) stop("Missing inputs: ", paste(setdiff(required, names(d)), collapse = ", "))
  if (!nrow(d) || anyNA(d$flight_day) || any(!is.finite(d$minute_of_day)) || any(!is.finite(d$Distance))) {
    stop("Supply at least one flight with a date, scheduled time, and distance.")
  }
  month = as.integer(format(as.Date(d$flight_day), "%m"))
  d[, `:=`(hour = minute_of_day / 60, season_sin = sin(2*pi*month/12), season_cos = cos(2*pi*month/12))]
  for (col in names(artifact$preprocessing$categories)) {
    levels = artifact$preprocessing$categories[[col]]
    value = as.character(d[[col]])
    value[is.na(value) | !value %in% levels] = "OTHER"
    set(d, j = paste0(col, "_group"), value = factor(value, levels = levels))
  }
  for (col in names(artifact$preprocessing$medians)) {
    value = d[[col]]
    missing = !is.finite(value)
    value[missing] = artifact$preprocessing$medians[[col]]
    set(d, j = paste0(col, "_missing"), value = as.integer(missing))
    set(d, j = col, value = value)
  }
  mass = forest_mass(artifact$model, d)
  list(delay_minutes = artifact$model$support, probability = mass,
       threshold = threshold,
       probability_at_least = as.numeric(Matrix::colSums(mass[artifact$model$support >= threshold, , drop = FALSE])))
}

# Smooth the discrete mass only for display; use the exact mass for probabilities.
plot_delay_density = function(prediction, flight = 1L, bandwidth = 2.5) {
  if (flight < 1L || flight > ncol(prediction$probability) || !is.finite(bandwidth) || bandwidth <= 0) {
    stop("Choose an existing flight and a positive bandwidth.")
  }
  weights = as.numeric(prediction$probability[, flight])
  keep = weights > 0
  smooth = density(prediction$delay_minutes[keep], weights = weights[keep], bw = bandwidth, n = 1024)
  cumulative = cumsum(weights)
  bounds = prediction$delay_minutes[c(which(cumulative >= 0.005)[1L], which(cumulative >= 0.995)[1L])]
  bounds = range(c(bounds + c(-3, 3) * bandwidth, prediction$threshold))
  plot(smooth, xlim = bounds, xlab = "Departure delay (minutes)", main = "Predicted departure delay density",
       sub = "Displayed range omits extreme tails; probability uses the full distribution")
  abline(v = prediction$threshold, col = "firebrick", lty = 2)
  legend("topright", sprintf("P(delay >= %g) = %.1f%%", prediction$threshold,
                             100 * prediction$probability_at_least[flight]), bty = "n")
  invisible(smooth)
}
