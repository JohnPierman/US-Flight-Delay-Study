# Recreate the original exploratory plots. Run from the repository root.
if (dir.exists("data/r-library")) .libPaths(c(normalizePath("data/r-library"), .libPaths()))
library(arrow)
library(data.table)

out <- "presentation/diagnostics"
months <- seq(as.Date("2023-01-01"), as.Date("2025-12-01"), by = "month")
files <- file.path("data/model_61/monthly", paste0(format(months, "%Y-%m"), ".parquet"))
if (!all(file.exists(files))) stop("Build the monthly Parquet files first. See data_prep/README.md.")

edges <- seq(-30, 120, by = 2)
monthly <- lapply(files, function(file) {
  message("Reading ", basename(file))
  flights <- as.data.table(read_parquet(file, col_select = tidyselect::all_of(
    c("departure_delay_minutes", "Scheduled local departure time"))))
  setnames(flights, c("delay", "schedule"))
  stopifnot(all(is.finite(flights$delay)), all(is.finite(flights$schedule)),
            all(flights$schedule >= 0 & flights$schedule < 1440))

  list(
    n = nrow(flights),
    mean = mean(flights$delay),
    bins = flights[delay >= min(edges) & delay < max(edges),
                   tabulate(findInterval(delay, edges), nbins = length(edges) - 1L)],
    hourly = flights[, .(n = .N, total_delay = sum(delay)),
                     by = .(hour = schedule %/% 60L)]
  )
})
total <- sum(vapply(monthly, `[[`, numeric(1), "n"))
month_mean <- vapply(monthly, `[[`, numeric(1), "mean")
bin_count <- Reduce(`+`, lapply(monthly, `[[`, "bins"))
share <- 100 * bin_count / total

hourly <- merge(
  data.table(hour = 0:23),
  rbindlist(lapply(monthly, `[[`, "hourly"))[,
    .(n = sum(n), mean_delay = sum(total_delay) / sum(n)), by = hour],
  by = "hour", all.x = TRUE
)
stopifnot(sum(hourly$n, na.rm = TRUE) == total)
# Keep the original 1,000-flight threshold and break the line at omitted hours.
hourly[is.na(n) | n < 1000, mean_delay := NA_real_]

ink <- "#14283F"
muted <- "#4D4D4D"
blue <- "#176B91"
red <- "#8B0000"
gridline <- "#EBEBEB"

configure <- function(fig = c(0, 1, 0, 1), overlay = FALSE) {
  par(fig = fig, mar = c(3.15, 3.65, 1.9, .75), mgp = c(2, .5, 0),
      tcl = 0, family = "sans", fg = ink, bg = "white")
  if (overlay) par(new = TRUE)
}

panel <- function(title, xlim, ylim, xlab, ylab, xat, yat, xlabels = xat) {
  plot.new()
  plot.window(xlim, ylim, xaxs = "i", yaxs = "i")
  abline(h = yat, v = xat, col = gridline, lwd = 1.1)
  axis(1, at = xat, labels = xlabels, col = NA, col.axis = muted, cex.axis = .79)
  axis(2, at = yat, las = 1, col = NA, col.axis = muted, cex.axis = .79)
  mtext(xlab, side = 1, line = 1.9, col = ink, cex = .85)
  mtext(ylab, side = 2, line = 2.35, col = ink, cex = .85)
  mtext(title, side = 3, line = .55, adj = 0, col = ink, font = 2, cex = 1.04)
}

delay_plot <- function() {
  x <- head(edges, -1L)
  yticks <- pretty(c(0, max(share)), n = 5)
  panel("Departure delay distribution", range(edges), range(yticks),
        "Departure delay (min)", "Eligible flights per 2-min bin (%)",
        c(-30, 0, 30, 60, 90, 120), yticks)
  rect(x, 0, tail(edges, -1L), share, col = ifelse(x < 0, blue, red),
       border = "white", lwd = .55)
  abline(v = 0, col = ink, lwd = 1.05)
}

season_plot <- function() {
  ticks <- seq(0, 30, by = 6)
  yticks <- pretty(range(month_mean), n = 4)
  labels <- format(months[ticks + 1L], "%b %Y")
  panel("Monthly mean departure delay", c(-.7, 35.7), range(yticks),
        "Departure month", "Mean delay (min)", ticks, yticks, labels)
  lines(0:35, month_mean, col = blue, type = "o", pch = 16, lwd = 2.4, cex = .48)
}

hour_plot <- function() {
  ticks <- seq(0, 22, by = 4)
  yticks <- pretty(range(hourly$mean_delay, na.rm = TRUE), n = 4)
  panel("Mean delay by scheduled hour", c(-.35, 23.35), range(yticks),
        "Scheduled departure hour (local)", "Mean delay (min)", ticks, yticks,
        sprintf("%02d:00", ticks))
  lines(hourly$hour, hourly$mean_delay, col = blue, type = "o",
        pch = 16, lwd = 2.4, cex = .55)
}

plots <- list(delay_distribution = delay_plot, seasonality = season_plot,
              time_of_day = hour_plot)
for (name in names(plots)) {
  height <- if (name == "delay_distribution") 660 else 442
  png(file.path(out, paste0(name, ".png")), width = 1050, height = height,
      res = 175, pointsize = 15, type = "cairo", bg = "white")
  configure()
  plots[[name]]()
  invisible(dev.off())
}

png(file.path(out, "dashboard.png"), width = 2100, height = 1182, res = 175,
    pointsize = 15, type = "cairo", bg = "white")
frames <- list(c(.021, .50, .21, .80), c(.515, .978, .53, .91), c(.515, .978, .09, .47))
for (i in seq_along(plots)) {
  configure(frames[[i]], i > 1L)
  plots[[i]]()
}
invisible(dev.off())

cat(sprintf("%s eligible flights across %d months. %.2f%% outside the histogram window.\n",
            format(total, big.mark = ",", scientific = FALSE), length(months), 100 - sum(share)))
print(data.table(month = months, mean_delay = month_mean)[order(-mean_delay)][1:3])
print(hourly)
