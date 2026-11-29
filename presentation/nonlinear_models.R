# Nonlinear model section: reproduce the comparison table and presentation plot.
# From the repository root: Rscript presentation/nonlinear_models.R
# To repeat the grouped five-fold fits first: Rscript presentation/nonlinear_models.R --refit
# The default uses the checked-in held-out results; it does not train models.

args <- commandArgs(trailingOnly = TRUE)
if (any(!args %in% "--refit")) stop("Usage: Rscript presentation/nonlinear_models.R [--refit]")
if (!file.exists("linear_model/candidate_variables.csv")) stop("Run this script from the repository root.")

result_dir <- "nonlinear_model/selected_input_results"
if ("--refit" %in% args) {
  # An independent run avoids overwriting the checked-in results. The first
  # script performs the linear subset search and fits the all-input forest.
  # The second tunes and evaluates only the selected forest and spline.
  # Both use grouped outer weeks, training-only tuning, and the same flights.
  # This is computationally intensive and needs the 36 local Parquet partitions.
  refit_dir <- "data/presentation_refit"
  benchmark_dir <- file.path(refit_dir, "best_first")
  result_dir <- file.path(refit_dir, "selected_models")
  dir.create(refit_dir, recursive = TRUE, showWarnings = FALSE)
  rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
  run_script <- function(path, arguments = character()) {
    status <- system2(rscript, c(shQuote(path), arguments))
    if (status != 0L) stop("Model fitting failed: ", path, " (exit ", status, ")")
  }
  Sys.setenv(STUDY_OUTPUT_DIR = benchmark_dir, STUDY_SMOKE = "0")
  run_script("linear_model/best_first_61.R", c("500", "150"))
  Sys.setenv(STUDY_BEST_FIRST_DIR = benchmark_dir, STUDY_COMPARISON_DIR = result_dir,
             STUDY_MODELS = "natural_spline,subset_forest")
  run_script("nonlinear_model/compare_selected_61.R")
}

scores <- read.csv(file.path(result_dir, "model_comparison.csv"), stringsAsFactors = FALSE)
ids <- c("all_input_forest", "subset_forest", "natural_spline")
if (anyDuplicated(scores$model) || any(!ids %in% scores$model)) stop("Expected model scores are missing or duplicated.")
scores <- scores[match(ids, scores$model), ]
labels <- c("Forest: all 61 inputs", "Forest: selected inputs", "Natural splines")

# AUC ranks flights for departure delay >= 15 minutes; Brier evaluates the
# corresponding probabilities; MAE is absolute error in signed delay minutes.
# AUC is the event/non-event-pair-weighted average of held-out fold AUCs.
table <- data.frame(Model = labels, AUC_at_15_min = round(scores$AUC, 4),
                    Brier_score = round(scores$Brier, 5), MAE_minutes = round(scores$MAE, 3))
print(table, row.names = FALSE)
out <- "presentation/nonlinear_results"
dir.create(out, recursive = TRUE, showWarnings = FALSE)
write.csv(table, file.path(out, "model_comparison.csv"), row.names = FALSE)

# AUC has no units and MAE is measured in minutes, so use separate panels.
png(file.path(out, "model_comparison.png"), width = 1600, height = 720, res = 140)
par(mfrow = c(1, 2), mar = c(8, 4.5, 3, 1), cex.axis = 0.85)
cols <- c("#24628a", "#4c8f96", "#d99b42")
plot_labels <- c("Forest: all 61", "Forest: selected", "Splines")
barplot(scores$AUC, names.arg = plot_labels, col = cols, ylim = c(0, 1), las = 2,
        ylab = "AUC (higher is better)", main = "Delay of at least 15 minutes")
barplot(scores$MAE, names.arg = plot_labels, col = cols, ylim = c(0, max(scores$MAE) * 1.15), las = 2,
        ylab = "MAE in minutes (lower is better)", main = "Departure delay prediction")
dev.off()
cat("\nSaved table and plot in ", out, "/\n", sep = "")
cat("Scores use 18,000 sampled flights and five grouped outer week folds.\n")
cat("The selected inputs are origin delay history, prior-arrival availability, and scheduled turnaround; hour and week are controls.\n")
cat("These are retrospective estimates; the historical availability of some predictors is unverified.\n")
