# Run from the repository root. See README.md for optional smoke-run arguments.
if (dir.exists("data/r-library")) .libPaths(c("data/r-library", .libPaths()))
library(data.table)
library(Matrix)
setDTthreads(4)

args <- commandArgs(trailingOnly = TRUE)
presentation_mode <- identical(args, "--presentation")
grouped_mode <- identical(args, "--grouped")
seasonality_mode <- identical(args, "--seasonality")
curve_mode <- identical(args, "--threshold-curve")
if (presentation_mode || grouped_mode || seasonality_mode || curve_mode) args <- character()
forward_models <- c("logistic", "forest", "splines")
fixed_effects <- length(args) > 0L && args[1L] == "--fixed-forward"
forward_mode <- length(args) > 0L && args[1L] %in% c("--forward", "--fixed-forward")
if (forward_mode) {
  args <- args[-1L]
  if (length(args) > 1L || any(!args %in% forward_models)) {
    stop("Usage: Rscript nonlinear_model/nonlinear_models.R --forward [logistic|forest|splines]")
  }
  if (length(args)) forward_models <- args
  args <- character()
}
if (length(args) && (length(args) != 5 || anyNA(suppressWarnings(as.integer(args[1:4]))))) {
  stop("Usage: Rscript nonlinear_model/nonlinear_models.R [development_n test_n folds budget output_dir]")
}
run_sizes <- if (length(args)) as.integer(args[1:4]) else c(500000L, 500000L, 20L, 150L)
development_n <- run_sizes[1]
test_n <- run_sizes[2]
k <- run_sizes[3]
budget <- run_sizes[4]
out <- if (length(args)) args[5] else "data/random_folds_500k"
stopifnot(k >= 3L, development_n >= 50L * k, test_n >= 50L, budget >= 62L)
checkpoints <- file.path(out, "checkpoints")
checkpoint <- function(name, calculate, compress = TRUE) {
  path <- file.path(checkpoints, paste0(name, ".rds"))
  if (file.exists(path)) return(readRDS(path))
  value <- calculate()
  temporary <- tempfile(tmpdir = checkpoints)
  saveRDS(value, temporary, compress = compress)
  if (!file.rename(temporary, path)) stop("Could not save checkpoint: ", path)
  value
}
threads <- max(1L, min(6L, parallel::detectCores(logical = FALSE)))
seed <- 487L
thresholds <- c(5, 15, 30, 60, 90, 120)
response <- "departure_delay_minutes"
bootstrap_fraction <- 0.25
tuning_trees <- 16L
final_trees <- 64L

inventory <- fread("linear_model/candidate_variables.csv")
candidates <- inventory[role == "candidate"][order(as.integer(id))]
controls <- inventory[role == "required control"]
stopifnot(nrow(candidates) == 61L, identical(controls$id, c("C1", "C2")))
variable_names <- paste0("v", candidates$id)

# Draw global row numbers across the full dataset. Partition boundaries are only
# used to locate rows in the files, so months are sampled in proportion to size.
if (!grouped_mode && !seasonality_mode && !curve_mode) {
  dir.create(checkpoints, recursive = TRUE, showWarnings = FALSE)
  paths <- sort(list.files("data/model_61/monthly", "[.]parquet$", full.names = TRUE))
  if (length(paths) != 36L) stop("Rebuild the 36 monthly files first. See data_prep/README.md.")
  run_config <- list(sizes = run_sizes, seed = seed, paths = paths,
                     size = file.info(paths)$size, mtime = file.info(paths)$mtime,
                     inventory = tools::md5sum("linear_model/candidate_variables.csv"))
  if (!identical(checkpoint("config", function() run_config), run_config)) {
    stop("Inputs or run settings changed. Choose a fresh output directory.")
  }
  counts <- vapply(paths, function(path) arrow::ParquetFileReader$create(path)$num_rows, numeric(1))
  offsets <- c(0, cumsum(counts))
  set.seed(seed)
  row_ids <- sample.int(sum(counts), development_n + test_n)
  partitions <- findInterval(row_ids - 1L, offsets)
  columns <- c("flight_id", response, controls$variable, candidates$variable)
  flights <- checkpoint("sample", function() rbindlist(lapply(seq_along(paths), function(i) {
    positions <- which(partitions == i)
    if (!length(positions)) return(NULL)
    month <- as.data.table(arrow::read_parquet(paths[i], col_select = tidyselect::all_of(columns)))
    stopifnot(nrow(month) == counts[i])
    month[row_ids[positions] - offsets[i]][, draw_position := positions]
  })), compress = FALSE)
  setorder(flights, draw_position)
  setnames(flights, c(controls$variable, candidates$variable), c("departure_minutes", "iso_week", variable_names))
  stopifnot(!anyDuplicated(flights$flight_id), all(is.finite(flights[[response]])),
            all(is.finite(flights$departure_minutes)), all(is.finite(flights$iso_week)))

  # Fold 0 is the untouched test set. Each development flight gets one randomly
  # assigned fold, irrespective of its date, route, carrier, or delay.
  flights[, fold := c(sample(rep(seq_len(k), length.out = development_n)), rep(0L, test_n))]
  if (!forward_mode && !presentation_mode) fwrite(flights[, .(flight_id, fold)], file.path(out, "flight_folds.csv"))
  message("Sampled ", nrow(flights), " flights from ", sum(counts),
          ". Development: ", development_n, " in ", k, " random folds. Test: ", test_n, ".")
  development <- flights[fold != 0L]
}

# Fit preprocessing on fitting rows only. Control variables are always present.
# For the linear search, categorical dummy columns are added as a single group.
encode <- function(data, fit_rows, vars) {
  angle <- 2 * pi * (data$iso_week - 1) / (365.2425 / 7)
  encoded <- list(hour = data$departure_minutes / 60, week_sin = sin(angle), week_cos = cos(angle))
  groups <- setNames(vector("list", length(vars)), vars)
  for (id in vars) {
    name <- variable_names[id]
    x <- data[[name]]
    kind <- candidates$type[id]
    if (grepl("categorical", kind, fixed = TRUE)) {
      x <- as.character(x)
      x[is.na(x) | x == ""] <- "__MISSING__"
      counts <- sort(table(x[fit_rows]), decreasing = TRUE)
      keep <- head(names(counts)[counts >= 25L], 50L)
      if (length(keep) == length(counts) && length(keep) > 1L) keep <- head(keep, -1L)
      x[!x %in% keep] <- "__OTHER__"
      encoded[[name]] <- factor(x, levels = c("__OTHER__", keep))
      groups[[as.character(id)]] <- name
    } else {
      x <- as.numeric(x)
      missing <- !is.finite(x)
      if (kind == "cyclic numeric") {
        x[missing] <- NA_real_
        radians <- x * pi / 180
        center <- atan2(mean(sin(radians[fit_rows]), na.rm = TRUE),
                        mean(cos(radians[fit_rows]), na.rm = TRUE))
        if (!is.finite(center)) center <- 0
        radians[missing] <- center
        names <- paste0(name, c("_sin", "_cos"))
        encoded[names] <- list(sin(radians), cos(radians))
        groups[[as.character(id)]] <- names
      } else {
        center <- median(x[fit_rows & !missing])
        if (!is.finite(center)) center <- 0
        x[missing] <- center
        encoded[[name]] <- x
        groups[[as.character(id)]] <- name
      }
    }
  }
  list(x = as.data.table(encoded), groups = groups)
}

split_rows <- function(fold, validation, calibration = NULL) {
  holdout <- fold == validation
  if (is.null(calibration)) calibration <- min(setdiff(seq_len(k), validation))
  calibrate <- fold == calibration
  list(fit = !holdout & !calibrate, calibration = calibrate, holdout = holdout)
}

auc <- function(probability, event) {
  positives <- as.numeric(sum(event))
  pairs <- positives * sum(!event)
  if (!pairs) return(NA_real_)
  (sum(rank(probability)[event]) - positives * (positives + 1) / 2) / pairs
}

scores <- function(actual, estimate, probability) {
  event <- actual >= 15
  data.table(n = length(actual), pairs = as.numeric(sum(event)) * sum(!event),
             AUC = auc(probability, event), Brier = mean((probability - event)^2),
             MAE = mean(abs(actual - estimate)), MSE = mean((actual - estimate)^2))
}

# Build only the design columns needed for this search wave. Sparse indicator
# columns are inexpensive to keep, and each fold is discarded before the next.
linear_design <- function(encoded, fit) {
  lapply(encoded$x, function(x) {
    if (is.factor(x)) {
      level <- as.integer(x) - 1L
      i <- which(level > 0L)
      sparseMatrix(i = i, j = level[i], x = 1, dims = c(length(x), nlevels(x) - 1L))
    } else {
      spread <- sd(x[fit])
      if (!is.finite(spread) || spread == 0) spread <- 1
      matrix((x - mean(x[fit])) / spread, ncol = 1L)
    }
  })
}

linear_scores <- function(design, columns, actual, rows) {
  intercept <- matrix(1, nrow = length(actual), ncol = 1L)
  parts <- design[columns]
  if (any(vapply(parts, inherits, logical(1), "sparseMatrix"))) {
    # Use sparse crossproducts for wide airport and airline indicator blocks.
    x <- do.call(cbind, c(list(Matrix(intercept, sparse = TRUE)), parts))
    train <- x[rows$fit, , drop = FALSE]
    gram <- as.matrix(crossprod(train))
    rhs <- as.numeric(crossprod(train, actual[rows$fit]))
    coef <- lm.fit(gram, rhs, tol = 1e-8)$coefficients
  } else {
    x <- do.call(cbind, c(list(intercept), parts))
    coef <- lm.fit(x[rows$fit, , drop = FALSE], actual[rows$fit])$coefficients
  }
  coef[is.na(coef)] <- 0
  calibration <- as.numeric(x[rows$calibration, , drop = FALSE] %*% coef)
  estimate <- as.numeric(x[rows$holdout, , drop = FALSE] %*% coef)
  residuals <- sort(actual[rows$calibration] - calibration)
  probability <- 1 - findInterval(15 - estimate, residuals, left.open = TRUE) / length(residuals)
  scores(actual[rows$holdout], estimate, probability)
}

# This is the previous best-first strategy: evaluate controls and all single
# candidates first, then expand the highest-AUC evaluated subset. The 150-model
# budget counts distinct subsets. All subsets use the same 20 validation folds.
best_first <- function() {
  seen <- data.table()
  subsets <- list()
  expanded <- character()
  key <- function(ids) if (length(ids)) paste(sort(ids), collapse = "-") else "controls"
  evaluate <- function(wave) {
    variables <- sort(unique(unlist(wave)))
    fold_scores <- rbindlist(lapply(seq_len(k), function(fold) checkpoint(
      sprintf("search_%03d_%02d", nrow(seen), fold), function() {
      message("Subset search: ", length(wave), " candidates, fold ", fold, "/", k)
      rows <- split_rows(development$fold, fold)
      encoded <- encode(development, rows$fit, variables)
      design <- linear_design(encoded, rows$fit)
      rbindlist(lapply(seq_along(wave), function(i) {
        columns <- c("hour", "week_sin", "week_cos", unlist(encoded$groups[as.character(wave[[i]])]))
        cbind(data.table(candidate = i), linear_scores(design, columns, development[[response]], rows))
      }))
    })))
    pooled <- fold_scores[, .(AUC = weighted.mean(AUC, pairs, na.rm = TRUE),
                             Brier = weighted.mean(Brier, n), MAE = weighted.mean(MAE, n),
                             RMSE = sqrt(weighted.mean(MSE, n))), by = candidate]
    pooled[, c("subset", "inputs") := list(vapply(wave, key, ""), lengths(wave))]
    seen <<- rbindlist(list(seen, pooled[, .(subset, inputs, AUC, Brier, MAE, RMSE)]))
    subsets <<- c(subsets, setNames(wave, vapply(wave, key, "")))
    fwrite(seen, file.path(out, "search_trace.csv"))
  }
  evaluate(c(list(integer()), as.list(seq_len(nrow(candidates)))))
  singles <- as.integer(seen[inputs == 1L][order(-AUC, as.integer(subset)), subset])
  while (nrow(seen) < budget) {
    parent <- seen[!subset %in% expanded][order(-AUC, inputs)][1, subset]
    if (is.na(parent)) break
    expanded <- c(expanded, parent)
    vars <- subsets[[parent]]
    children <- lapply(setdiff(singles, vars), function(id) sort(c(vars, id)))
    children <- children[!vapply(children, key, "") %in% seen$subset]
    if (length(children)) evaluate(head(children, budget - nrow(seen)))
  }
  subsets[[seen[order(-AUC, inputs)][1, subset]]]
}

# Forecast delay with the empirical distribution of fitting flights in each
# terminal leaf. During evaluation, cache the mean and requested tail masses
# for each leaf to avoid allocating a full distribution for every held-out row.
forest_predict <- function(data, actual, rows, leaf, trees, model_seed, cutoffs, plot_breaks = NULL, baseline = NULL) {
  fitting <- as.data.frame(data[rows$fit])
  holdout <- as.data.frame(data[rows$holdout])
  y <- actual[rows$fit]
  forest <- ranger::ranger(x = fitting, y = y, num.trees = trees,
                           min.node.size = 2L * leaf, min.bucket = leaf,
                           respect.unordered.factors = "order", num.threads = threads,
                           sample.fraction = bootstrap_fraction, seed = model_seed,
                           oob.error = FALSE, verbose = FALSE)
  train_nodes <- predict(forest, fitting, type = "terminalNodes", num.threads = threads)$predictions
  values <- cbind(y, outer(y, cutoffs, ">="))
  leaf_stats <- lapply(seq_len(trees), function(t) {
    node <- train_nodes[, t] + 1L
    totals <- rowsum(values, node)
    ids <- as.integer(rownames(totals))
    means <- matrix(NA_real_, nrow = max(ids), ncol = ncol(values))
    means[ids, ] <- totals / tabulate(node, nbins = max(ids))[ids]
    means
  })
  leaf_residuals <- if (!is.null(baseline)) lapply(seq_len(trees), function(t) {
    node <- train_nodes[, t] + 1L
    span <- max(y) - min(y) + 4
    counts <- tabulate(node)
    list(sorted = sort(node * span + y), span = span, counts = counts,
         before = c(0, head(cumsum(counts), -1L)), lower = min(y) - 1, upper = max(y) + 1)
  })
  if (is.null(plot_breaks) || !is.null(baseline)) {
    rm(train_nodes)
  } else {
    test_visits <- lapply(leaf_stats, function(stats) numeric(nrow(stats)))
  }
  mixture_mass <- if (!is.null(plot_breaks) && !is.null(baseline)) numeric(length(plot_breaks) - 1L)
  if (!is.null(mixture_mass)) set.seed(model_seed + 812L)
  result <- matrix(0, nrow = nrow(holdout), ncol = ncol(values))
  batch_size <- 25000L
  for (first in seq.int(1L, nrow(holdout), by = batch_size)) {
    batch <- first:min(first + batch_size - 1L, nrow(holdout))
    nodes <- predict(forest, holdout[batch, , drop = FALSE], type = "terminalNodes",
                     num.threads = threads)$predictions
    for (t in seq_len(trees)) {
      contribution <- leaf_stats[[t]][nodes[, t] + 1L, , drop = FALSE]
      if (!is.null(baseline)) {
        lookup <- leaf_residuals[[t]]
        node <- nodes[, t] + 1L
        for (j in seq_along(cutoffs)) {
          query <- pmin(lookup$upper, pmax(lookup$lower, cutoffs[j] - baseline[batch]))
          below <- findInterval(node * lookup$span + query, lookup$sorted, left.open = TRUE) - lookup$before[node]
          contribution[, j + 1L] <- 1 - below / lookup$counts[node]
        }
      }
      result[batch, ] <- result[batch, , drop = FALSE] + contribution
      if (!is.null(mixture_mass)) {
        lookup <- leaf_residuals[[t]]
        node <- nodes[, t] + 1L
        index <- lookup$before[node] + floor(runif(length(node)) * lookup$counts[node]) + 1L
        simulated <- lookup$sorted[index] - node * lookup$span + baseline[batch]
        mixture_mass <- mixture_mass + binned_mass(simulated, plot_breaks, rep(1 / (trees * nrow(holdout)), length(batch)))
      } else if (!is.null(plot_breaks)) {
        test_visits[[t]] <- test_visits[[t]] + tabulate(nodes[, t] + 1L, nbins = length(test_visits[[t]]))
      }
    }
  }
  prediction <- result / trees
  if (!is.null(baseline)) prediction[, 1L] <- prediction[, 1L] + baseline
  if (is.null(plot_breaks)) return(prediction)
  if (!is.null(baseline)) return(list(prediction = prediction, mass = mixture_mass))

  # Pool the test distributions by counting test visits per leaf, then spread
  # each leaf's mass equally over the fitting flights that reached it.
  weights <- numeric(length(y))
  for (t in seq_len(trees)) {
    node <- train_nodes[, t] + 1L
    visits <- tabulate(node, nbins = length(test_visits[[t]]))
    weights <- weights + test_visits[[t]][node] / visits[node]
  }
  weights <- weights / (trees * nrow(holdout))
  stopifnot(abs(sum(weights) - 1) < 1e-8)
  list(prediction = prediction, mass = binned_mass(y, plot_breaks, weights))
}

spline_predict <- function(data, actual, rows, degrees, cutoffs, plot_breaks = NULL, baseline = NULL) {
  fit <- copy(data[rows$fit])
  fit[, actual := actual[rows$fit]]
  # Apply splines where there are enough distinct values to place knots.
  # Keep categorical inputs, indicators, and cyclic controls as ordinary terms.
  smooth <- names(fit)[vapply(fit, function(x) {
    is.numeric(x) && uniqueN(x) > degrees + 1L
  }, logical(1))]
  smooth <- setdiff(smooth, c("actual", "week_sin", "week_cos",
                             names(fit)[grepl("_(sin|cos)$", names(fit))]))
  # A variable can have many distinct values but a large point mass. Use a
  # linear term if empirical knot positions would coincide.
  terms <- setdiff(names(fit), "actual")
  for (name in smooth) {
    x <- fit[[name]]
    knots <- quantile(x, seq_len(degrees - 1L) / degrees, names = FALSE)
    if (!anyDuplicated(c(min(x), knots, max(x)))) {
      term <- paste0("splines::ns(", name, ", df = ", degrees, ")")
      terms[terms == name] <- term
    }
  }
  # A declared "other" level can be absent in fitting data. Encode the same
  # levels explicitly in the numeric design so prediction never sees new levels.
  predictors <- setdiff(names(data), c(smooth, "week_sin", "week_cos"))
  categorical <- predictors[vapply(data[, ..predictors], is.factor, logical(1))]
  for (name in categorical) {
    terms <- setdiff(terms, name)
    for (level in seq_len(nlevels(data[[name]]) - 1L) + 1L) {
      terms <- c(terms, paste0("I(as.integer(", name, ") == ", level, ")"))
    }
  }
  formula <- if (length(terms)) reformulate(terms, response = "actual") else actual ~ 1
  model <- lm(formula, data = fit)
  calibration <- suppressWarnings(predict(model, data[rows$calibration]))
  residuals <- sort(actual[rows$calibration] - calibration)
  estimate <- suppressWarnings(predict(model, data[rows$holdout]))
  if (!is.null(baseline)) estimate <- estimate + baseline
  probabilities <- vapply(cutoffs, function(cutoff) {
    1 - findInterval(cutoff - estimate, residuals, left.open = TRUE) / length(residuals)
  }, numeric(length(estimate)))
  prediction <- cbind(estimate, probabilities)
  if (is.null(plot_breaks)) return(prediction)

  # The mean CDF across test flights gives the mixture mass in each plot bin.
  cdf <- vapply(plot_breaks, function(edge) {
    mean(findInterval(edge - estimate, residuals, left.open = TRUE)) / length(residuals)
  }, numeric(1))
  list(prediction = prediction, mass = diff(cdf))
}

# One-step screens use two folds; shortlisted additions are validated on all
# 20 folds. Training subsamples are fixed within each fold and stage.
# Fit the additive week/hour baseline jointly using cell counts and means.
# Weighted cell least squares equals least squares on all fitting flights.
add_fixed_effects <- function(encoded, data, fitting) {
  hour <- factor(pmin(23L, floor(data$departure_minutes / 60)), levels = 0:23)
  week <- factor(data$iso_week, levels = 1:53)
  cells <- data.table(hour, week, delay = data[[response]])[fitting,
    .(delay = mean(delay), n = .N), by = .(hour, week)]
  matrix <- model.matrix(~ hour + week, cells)
  fitted <- lm.wfit(matrix, cells$delay, cells$n)
  coefficients <- fitted$coefficients
  coefficients[is.na(coefficients)] <- 0
  # Avoid allocating a million-by-76 matrix for prediction.
  hour_effect <- c(0, coefficients[2:24])
  week_effect <- c(0, coefficients[25:76])
  baseline <- coefficients[1L] + hour_effect[as.integer(hour)] + week_effect[as.integer(week)]
  encoded$x[, c("hour", "week_sin", "week_cos") := NULL]
  encoded$x[, hour_fe := hour]
  encoded$x[, week_fe := week]
  attr(encoded, "baseline") <- baseline
  encoded
}

run_forward <- function(model) {
  out <- file.path("data", if (fixed_effects) "fixed_effects_selection" else "forward_selection", model)
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  checkpoint <- function(name, calculate) {
    path <- file.path(out, paste0(name, ".rds"))
    if (file.exists(path)) return(readRDS(path))
    result <- calculate()
    temporary <- tempfile(tmpdir = out)
    saveRDS(result, temporary)
    if (!file.rename(temporary, path)) stop("Could not save forward checkpoint: ", path)
    result
  }
  actual <- development[[response]]
  all_ids <- seq_len(nrow(candidates))
  minimum_gain <- 0.001

  predict_probability <- function(encoded, design, ids, y, rows, trees, model_seed) {
    columns <- c(if (!fixed_effects) c("hour", "week_sin", "week_cos"),
                 unlist(encoded$groups[as.character(sort(ids))]))
    if (fixed_effects && model == "logistic") columns <- c("hour_fe", "week_fe", columns)
    x <- encoded$x[, ..columns]
    if (!length(columns)) x <- data.table(constant = rep(0, length(y)))
    if (model == "logistic") {
      parts <- design[columns]
      parts[[1L]] <- Matrix(parts[[1L]], sparse = TRUE)
      if (fixed_effects) parts <- c(parts, list(Matrix(0, nrow = length(y), ncol = 1L, sparse = TRUE)))
      matrix <- do.call(cbind, parts)
      fit <- glmnet::glmnet(matrix[rows$fit, , drop = FALSE], y[rows$fit] >= 15,
                           family = "binomial", alpha = 0, lambda = 0.001,
                           penalty.factor = if (fixed_effects) c(
                             rep(0, sum(vapply(parts[1:2], ncol, integer(1)))),
                             rep(1, ncol(matrix) - sum(vapply(parts[1:2], ncol, integer(1))))) else rep(1, ncol(matrix)),
                           standardize = FALSE)
      p <- as.numeric(predict(fit, matrix[rows$holdout, , drop = FALSE], type = "response"))
      return(cbind(estimate = NA_real_, probability = p))
    }
    baseline <- if (fixed_effects) attr(encoded, "baseline")
    if (fixed_effects) y <- y - baseline
    if (model == "forest") {
      forest_predict(x, y, rows, leaf = 25L, trees = trees, model_seed = model_seed, cutoffs = 15,
                     baseline = if (fixed_effects) baseline[rows$holdout])
    } else {
      spline_predict(x, y, rows, degrees = 5L, cutoffs = 15,
                     baseline = if (fixed_effects) baseline[rows$holdout])
    }
  }

  evaluate <- function(stage, step, current, additions) {
    screening <- stage == "screen"
    validation_folds <- if (screening) c(2L, 3L) else seq_len(k)
    needed <- sort(unique(c(current, additions[additions != 0L])))
    by_fold <- lapply(validation_folds, function(fold) checkpoint(
      sprintf("%02d_%s_%02d", step, stage, fold), function() {
        rows <- split_rows(development$fold, fold)
        set.seed(10000L + fold)
        draw <- function(allowed, n) {
          ids <- which(allowed)
          sort(ids[sample.int(length(ids), min(n, length(ids)))])
        }
        fit <- draw(rows$fit, if (screening) 12000L else 50000L)
        calibration <- draw(rows$calibration, if (screening) 5000L else 10000L)
        validation <- draw(rows$holdout, if (screening) 6000L else Inf)
        subset <- c(fit, calibration, validation)
        local_rows <- split_rows(development$fold[subset], fold)
        encoded <- encode(development[subset], local_rows$fit, needed)
        if (fixed_effects) encoded <- add_fixed_effects(encoded, development[subset], local_rows$fit)
        design <- if (model == "logistic") linear_design(encoded, local_rows$fit)
        event <- actual[validation] >= 15
        rbindlist(lapply(additions, function(input) {
          ids <- c(current, if (input != 0L) input)
          prediction <- predict_probability(encoded, design, ids, actual[subset], local_rows,
                                            if (screening) 8L else 16L, seed + fold)
          probability <- prediction[, 2L]
          data.table(input = input, auc = auc(probability, event),
                     pairs = as.numeric(sum(event)) * sum(!event),
                     n = length(event), brier = mean((probability - event)^2))
        }))
      }))
    rbindlist(by_fold)[, .(AUC = weighted.mean(auc, pairs, na.rm = TRUE),
                           Brier = weighted.mean(brier, n), n = sum(n)), by = input][order(-AUC, input)]
  }

  chosen <- integer()
  history <- list()
  current_auc <- evaluate("confirm", 0L, chosen, 0L)$AUC
  for (step in seq_along(all_ids)) {
    message(model, " forward step ", step, " (", length(chosen), " inputs), screening")
    screening <- evaluate("screen", step, chosen, setdiff(all_ids, chosen))
    finalists <- head(screening$input, 3L)
    message(model, " confirming inputs ", paste(finalists, collapse = ", "))
    confirmed <- evaluate("confirm", step, chosen, finalists)
    accepted <- confirmed$AUC[1L] - current_auc >= minimum_gain
    confirmed[, `:=`(step = step, previous = if (length(chosen)) paste(chosen, collapse = "-") else "controls",
                     gain = AUC - current_auc, accepted = accepted & seq_len(.N) == 1L)]
    history[[step]] <- confirmed
    fwrite(rbindlist(history), file.path(out, "forward_trace.csv"))
    message(model, " best addition ", confirmed$input[1L], " AUC ", round(confirmed$AUC[1L], 5),
            if (accepted) " accepted" else " below improvement threshold")
    if (!accepted) break
    chosen <- c(chosen, confirmed$input[1L])
    current_auc <- confirmed$AUC[1L]
  }

  # Fit selected inputs on development data, retaining one calibration fold
  # for splines. Score the same test flights used in the earlier comparison.
  rows <- if (model == "splines") split_rows(flights$fold, 0L, 1L) else
    list(fit = flights$fold != 0L, holdout = flights$fold == 0L)
  result <- checkpoint("test", function() {
    encoded <- encode(flights, rows$fit, chosen)
    if (fixed_effects) encoded <- add_fixed_effects(encoded, flights, rows$fit)
    design <- if (model == "logistic") linear_design(encoded, rows$fit)
    actual <- flights[[response]]
    prediction <- predict_probability(encoded, design, chosen, actual, rows, 64L, seed + k + 1L)
    test <- scores(actual[rows$holdout], prediction[, 1L], prediction[, 2L])
    data.table(model = model, selected = paste(chosen, collapse = "-"), n = test$n,
               validation_AUC = current_auc, AUC = test$AUC, Brier = test$Brier,
               MAE = test$MAE, RMSE = sqrt(test$MSE))
  })
  fwrite(result, file.path(out, "test_scores.csv"))
  print(result)
}

if (forward_mode) {
  for (model in forward_models) run_forward(model)
  quit(save = "no")
}

binned_mass <- function(values, breaks, weights = rep(1 / length(values), length(values))) {
  bin <- findInterval(values, breaks)
  keep <- bin >= 1L & bin < length(breaks)
  mass <- numeric(length(breaks) - 1L)
  if (any(keep)) {
    totals <- rowsum(weights[keep], bin[keep])
    mass[as.integer(rownames(totals))] <- totals[, 1L]
  }
  mass
}

make_presentation <- function() {
  cutoffs <- c(0, 5, 15, 30, 60, 120)
  breaks <- -52:173
  titles <- c("Forest / all 61 inputs", "Forest / four selected inputs", "Splines / four selected inputs")
  model_ids <- c("full_forest", "selected_forest", "natural_splines")
  forward_results <- fread("data/fixed_effects_results.csv")[split == "test"]
  chosen <- function(name) as.integer(strsplit(forward_results$candidate_ids[forward_results$model == name], "-", fixed = TRUE)[[1]])
  selections <- list(seq_len(nrow(candidates)), chosen("forest"), chosen("splines"))
  all_actual <- flights[[response]]
  actual <- all_actual[flights$fold == 0L]
  fits <- lapply(seq_along(model_ids), function(i) {
    message("Preparing curves and threshold forecasts: ", titles[i])
    checkpoint(paste0("presentation_fixed_v1_", model_ids[i]), function() {
      # Forests fit all development flights; splines retain a calibration fold.
      rows <- if (i != 3L) list(fit = flights$fold != 0L, holdout = flights$fold == 0L) else
        split_rows(flights$fold, validation = 0L, calibration = 1L)
      encoded <- add_fixed_effects(encode(flights, rows$fit, sort(selections[[i]])), flights, rows$fit)
      baseline <- attr(encoded, "baseline")
      x <- encoded$x[, setdiff(names(encoded$x), c("hour_fe", "week_fe")), with = FALSE]
      adjusted <- all_actual - baseline
      if (i == 3L) {
        spline_predict(x, adjusted, rows, degrees = 5L, cutoffs = cutoffs, plot_breaks = breaks, baseline = baseline[rows$holdout])
      } else {
        forest_predict(x, adjusted, rows, leaf = 25L, trees = final_trees, model_seed = seed + k + 1L,
                       cutoffs = cutoffs, plot_breaks = breaks, baseline = baseline[rows$holdout])
      }
    })
  })
  model_comparison <- rbindlist(lapply(seq_along(fits), function(i) {
    prediction <- fits[[i]]$prediction
    scored <- scores(actual, prediction[, 1L], prediction[, match(15, cutoffs) + 1L])
    scored[, .(model = model_ids[i], n, AUC, Brier, MAE, RMSE = sqrt(MSE))]
  }))
  fwrite(model_comparison, "nonlinear_model/results/model_comparison.csv")
  results <- rbindlist(lapply(seq_along(fits), function(i) {
    prediction <- fits[[i]]$prediction
    stopifnot(nrow(prediction) == length(actual), all(is.finite(prediction)),
              all(prediction[, -1] >= 0 & prediction[, -1] <= 1))
    rbindlist(lapply(seq_along(cutoffs), function(j) {
      delayed <- actual >= cutoffs[j]
      p <- prediction[, j + 1L]
      data.table(model = model_ids[i], cutoff_minutes = cutoffs[j], n_test = length(actual),
                 n_actual_at_or_above = sum(delayed), predicted_probability = mean(p),
                 observed_probability = mean(delayed), probability_mae = mean(abs(p - delayed)),
                 delay_mae_minutes_actual_at_or_above = mean(abs(prediction[delayed, 1L] - actual[delayed])))
    }))
  }))
  fwrite(results, "nonlinear_model/results/delay_thresholds.csv")

  # Apply the same three-minute Gaussian smoother to one-minute masses on
  # both curves. The display window is cropped without rescaling either curve.
  kernel <- dnorm(-12:12, sd = 3)
  smooth_mass <- function(mass) as.numeric(stats::filter(mass, kernel / sum(kernel), sides = 2))
  observed <- smooth_mass(binned_mass(actual, breaks))
  predicted <- lapply(fits, function(fit) smooth_mass(fit$mass))
  minute <- head(breaks, -1L) + 0.5
  visible <- minute > -35 & minute < 150
  top <- max(unlist(c(list(observed[visible]), lapply(predicted, function(y) y[visible])))) * 100
  colors <- c("#146C94", "#16776B", "#A35226")
  ink <- "#172C43"
  png("nonlinear_model/results/delay_distributions.png", width = 1920, height = 840, res = 150, bg = "white")
  par(mfrow = c(1, 3), oma = c(2.2, 1.4, 4, 0.8), mar = c(4, 4.2, 3, 0.7),
      family = "sans", col.axis = ink, col.lab = ink, fg = ink)
  for (i in seq_along(fits)) {
    x <- minute[visible]
    y <- 100 * predicted[[i]][visible]
    plot(x, y, type = "n", xlim = c(-35, 150), ylim = c(0, top * 1.10), axes = FALSE,
         xlab = "Departure delay (minutes)", ylab = if (i == 1L) "Density (% per minute)" else "")
    horizontal <- pretty(c(0, top))
    abline(h = horizontal, col = "#DFE7ED", lwd = 1)
    abline(v = 0, col = "#98A6B3", lwd = 1)
    polygon(c(x[1L], x, tail(x, 1L)), c(0, y, 0),
            col = adjustcolor(colors[i], alpha.f = 0.22), border = NA)
    lines(x, y, col = colors[i], lwd = 2.6)
    lines(x, 100 * observed[visible], col = ink, lty = 2, lwd = 2.2)
    axis(1, at = c(-30, 0, 30, 60, 90, 120, 150), cex.axis = 0.9, col.ticks = "#98A6B3")
    axis(2, at = horizontal, las = 1, cex.axis = 0.9, col.ticks = "#98A6B3")
    title(titles[i], cex.main = 1.02, col.main = ink)
    legend("topright", c("Predicted", "Observed"), col = c(colors[i], ink), lty = c(1, 2),
           lwd = c(2.6, 2.2), bty = "n", text.col = ink, cex = 0.86)
  }
  mtext("Predicted and observed departure delays", side = 3, line = 1.55, outer = TRUE,
        font = 2, cex = 1.5, col = ink)
  mtext("500,000 held-out flights | Smoothed one-minute bins | Negative values indicate early departures",
        side = 3, line = 0.35, outer = TRUE, cex = 0.95, col = ink)
  invisible(dev.off())
  message("Wrote nonlinear_model/results/delay_distributions.png and nonlinear_model/results/delay_thresholds.csv")
}

if (grouped_mode || seasonality_mode || curve_mode) {
  source("nonlinear_model/grouped_comparison.R")
  if (seasonality_mode) {
    source("nonlinear_model/seasonality_comparison.R")
    run_seasonality_comparison()
  } else if (curve_mode) {
    source("nonlinear_model/threshold_curve.R")
    run_threshold_curve()
  } else {
    run_grouped_comparison()
  }
  quit(save = "no")
}

if (presentation_mode) {
  make_presentation()
  quit(save = "no")
}

selected <- best_first()
selected_inputs <- candidates[as.integer(id) %in% selected, .(id, variable, type)]
fwrite(selected_inputs, file.path(out, "selected_inputs.csv"))
message("Selected: ", paste(selected_inputs$variable, collapse = "; "))

models <- list(full_forest = seq_len(nrow(candidates)), selected_forest = selected, natural_splines = selected)
grids <- list(full_forest = c(25L, 100L), selected_forest = c(25L, 100L), natural_splines = c(3L, 5L))
predict_model <- function(model, encoded, actual, rows, setting, trees, model_seed, cutoffs) {
  predictors <- c("hour", "week_sin", "week_cos", unlist(encoded$groups[as.character(models[[model]])]))
  x <- encoded$x[, ..predictors]
  if (model == "natural_splines") spline_predict(x, actual, rows, setting, cutoffs) else
    forest_predict(x, actual, rows, setting, trees, model_seed, cutoffs)
}

tuning <- list()
for (fold in seq_len(k)) {
  message("Model tuning: fold ", fold, "/", k)
  rows <- split_rows(development$fold, fold)
  actual <- development[[response]]
  encoded <- encode(development, rows$fit, models$full_forest)
  tuning[[fold]] <- rbindlist(lapply(names(models), function(model) {
    rbindlist(lapply(grids[[model]], function(setting) {
      checkpoint(sprintf("tune_%s_%d_%02d_%d_%g", model, setting, fold,
                         tuning_trees, bootstrap_fraction), function() {
        message("  ", model, " setting ", setting)
        prediction <- predict_model(model, encoded, actual, rows, setting, tuning_trees, seed + fold, 15)
        cbind(data.table(fold = fold, model = model, setting = setting),
              scores(actual[rows$holdout], prediction[, 1], prediction[, 2]))
      })
    }))
  }))
  fwrite(rbindlist(tuning), file.path(out, "tuning.csv"))
}
tuned <- rbindlist(tuning)[, .(AUC = weighted.mean(AUC, pairs, na.rm = TRUE)), by = .(model, setting)]
winners <- tuned[order(-AUC, setting), .SD[1L], by = model]
fwrite(winners, file.path(out, "model_settings.csv"))
rm(development, encoded)
gc()

# Final fitting and calibration use development rows. Test outcomes enter only
# this scoring step, after the subset and every hyperparameter have been chosen.
rows <- split_rows(flights$fold, validation = 0L, calibration = 1L)
encoded <- encode(flights, rows$fit, models$full_forest)
actual <- flights[[response]]
comparison <- list()
threshold_scores <- list()
for (model in names(models)) {
  message("Final test: ", model)
  setting <- winners$setting[match(model, winners$model)]
  prediction <- checkpoint(sprintf("test_%s_%d_%d_%g", model, setting, final_trees, bootstrap_fraction), function() {
    predict_model(model, encoded, actual, rows, setting, final_trees, seed + k + 1L, thresholds)
  })
  stopifnot(all(is.finite(prediction)), all(prediction[, -1] >= 0), all(prediction[, -1] <= 1))
  y <- actual[rows$holdout]
  comparison[[model]] <- scores(y, prediction[, 1], prediction[, match(15, thresholds) + 1L])[
    , .(model = model, n, AUC, Brier, MAE, RMSE = sqrt(MSE))]
  threshold_scores[[model]] <- rbindlist(lapply(seq_along(thresholds), function(i) {
    event <- y >= thresholds[i]
    probability <- prediction[, i + 1L]
    data.table(model = model, minutes = thresholds[i], n = length(y),
               events = sum(event), AUC = auc(probability, event), Brier = mean((probability - event)^2))
  }))
}
fwrite(rbindlist(comparison), file.path(out, "model_comparison.csv"))
fwrite(rbindlist(threshold_scores), file.path(out, "threshold_scores.csv"))
print(rbindlist(comparison))
message("Results saved in ", out)
