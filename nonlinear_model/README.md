# Nonlinear flight delay models

The models predict the distribution of signed departure delay in minutes using information intended to be available one hour before departure. Negative values mean early departures. For any cutoff X, the distribution provides the probability of departure at least X minutes late.

The [2×2 seasonality comparison](results/seasonality/README.md) crosses the four-input forest and Jared-style linear LASSO with ISO-week fixed effects and annual sine/cosine controls on identical held-out flights.

## Matched five-fold comparison

The [grouped results](results/grouped/model_comparison.csv) use the same 18,000 flights and five outer folds as the [best-first linear evaluation](../linear_model/best_first_results/README.md). Each Monday–Sunday week belongs entirely to one fold. The sample has 500 flights per month across 2023–2025. This is a retrospective comparison across years. Jared's original binary LASSO evaluation, with 2025 held out, is a separate historical result.

For each outer fold, the models share three fitting folds, a fourth fold reserved for residual calibration, and the same held-out flights. The forest estimates probabilities directly from leaf distributions. The spline and linear models use the calibration fold. The nonlinear models retain additive scheduled local hour and ISO week fixed effects, fitted on the training rows. The linear model retains its sine and cosine week terms and its training-only subset search.

The four-input forest is our main nonlinear specification. The grouped run refits the two forest specifications and the spline specification from the earlier study. That earlier study informed the input choices, so this comparison evaluates the specified models under weekly holdouts and does not independently validate their selection procedure. The [fold scores](results/grouped/fold_scores.csv) show each held-out week group's metrics, and the [threshold table](results/grouped/delay_thresholds.csv) pools the nonlinear forecasts across all held-out flights. AUC is averaged across folds using the number of positive–negative pairs as weights.

| Model | 15-min AUC | 15-min Brier | MAE (min) | RMSE (min) |
| --- | ---: | ---: | ---: | ---: |
| Four-input forest | 0.7626 | 0.14581 | 21.88 | 49.82 |
| 61-input forest | 0.7535 | 0.14868 | 21.99 | 50.17 |
| Four-input natural splines | 0.7608 | 0.17511 | 22.78 | 50.27 |
| Best-first linear | 0.7723 | 0.16179 | 21.67 | 50.20 |

From the repository root, run `Rscript nonlinear_model/nonlinear_models.R --grouped` with the rebuilt Parquet partitions available. The script matches flight IDs, folds, dates, and observed delays to the existing linear evaluation and checks its recomputed linear metrics against the saved results.

Run `Rscript nonlinear_model/nonlinear_models.R --threshold-curve` to regenerate the [first-slide curve](results/grouped/threshold_curve.csv). It uses the same fixed-effects four-input forest and held-out flights. The script evaluates the forest probabilities on a dense cutoff grid, includes anchors at 0.5-percentage-point intervals on both lines, and connects the observed whole-minute rates by linear interpolation. At the six comparison cutoffs, both lines agree with the threshold table.

## Historical random-holdout results on 500,000 test flights

| Model | Candidate inputs | AUC at 15 min | Brier at 15 min | Overall MAE | Overall RMSE |
| --- | ---: | ---: | ---: | ---: | ---: |
| Forest with all 61 inputs | 61 | 0.7975 | 0.13023 | 20.80 min | 52.68 min |
| Forest with selected inputs | 4 | 0.7888 | 0.13185 | 21.22 min | 52.93 min |
| Natural splines with selected inputs | 4 | 0.7754 | 0.16423 | 22.43 min | 53.61 min |

The full forest leads on these metrics. AUC assesses ranking of flights delayed at least 15 minutes. Brier measures squared probability error. MAE and RMSE measure errors in predicted delay minutes. The [unrounded results](results/model_comparison.csv) use the same 500,000 test flights.

## Inputs

Each model uses jointly estimated **hour-of-day and ISO week-of-year fixed effects** as a time baseline. The four-input forest uses prior arrival known by the cutoff, scheduled aircraft turnaround, previous three-hour average origin departure delay, and reporting airline. The four-input spline uses prior arrival known, turnaround, earlier same-day cumulative origin departure delay, and airline. The full forest uses all 61 candidates in the [input inventory](../linear_model/candidate_variables.csv).

The smaller subsets came from separate [forward searches with fixed effects](../data/README.md#search-with-week-and-hour-fixed-effects). One million flights were sampled randomly across 2023–2025. The searches used 500,000 development flights in 20 random folds, and the reported scores use the remaining 500,000 flights. Flights from the same day or aircraft rotation can appear in different folds. Historical availability of some inputs at the cutoff remains unverified.

## Model equations

For each training split, estimate the additive fixed effects jointly using its fitting flights. Here $h_i$ is the scheduled local departure hour and $w_i$ is ISO week of year.

$$
Y_i = \alpha + \lambda_{h_i} + \delta_{w_i} + R_i,
\qquad b_i = \widehat{\alpha} + \widehat{\lambda}_{h_i} + \widehat{\delta}_{w_i},
\qquad r_i = Y_i-b_i.
$$

The nonlinear model learns the remaining delay $r_i$ using the candidate inputs. Its forecast is shifted back by $b_i$. Week and hour set the baseline and are included throughout input selection.

### Distribution forest

Each of 64 regression trees is grown on a 25% bootstrap of the fitting flights, with a minimum terminal leaf size of 25. All fitting flights contribute residual delays to the leaf they reach. For a flight with inputs $x$, let $L_t(x)$ be the fitting flights in its leaf in tree $t$.

$$
\widehat P(Y \ge c \mid x,h,w) = \frac{1}{64}\sum_{t=1}^{64}
\frac{\sum_{j\in L_t(x)} \mathbf{1}\{r_j \ge c-b(h,w)\}}{|L_t(x)|},
\qquad
\widehat Y(x,h,w) = b(h,w) + \frac{1}{64}\sum_{t=1}^{64}
\frac{\sum_{j\in L_t(x)} r_j}{|L_t(x)|}.
$$

### Natural splines with calibrated residuals

The spline model fits remaining delay by ordinary least squares. Its natural cubic spline basis $B_j$ has five degrees of freedom for eligible numeric inputs; categorical inputs are indicator terms. If suitable distinct knots cannot be placed, the numeric term is linear.

$$
\widehat m(x) = \widehat{\beta}_0 + z^{\mathsf T}\widehat{\gamma} +
\sum_{j\in S} B_j(x_j)^{\mathsf T}\widehat{\beta}_j,
\qquad
\widehat Y(x,h,w) = b(h,w) + \widehat m(x).
$$

On a separate calibration fold $C$, calculate $e_j = r_j-\widehat m(x_j)$. Then

$$
\widehat P(Y \ge c \mid x,h,w) = \frac{1}{|C|}\sum_{j\in C}
\mathbf{1}\{e_j \ge c-b(h,w)-\widehat m(x)\}.
$$

Numeric missing values and categorical grouping are learned from fitting flights. The models use the existing leaf size and spline degrees of freedom; those settings were not newly tuned for this fixed-effects comparison.

## Historical random-holdout figures and threshold results

![Predicted and observed departure delay distributions](results/delay_distributions.png)

The curves average predicted distributions over the test flights. The dashed curve shows observed delays. The forest curves approximate the average distribution with one randomly sampled leaf residual per tree and test flight, using a fixed seed. All curves use the same three-minute Gaussian smoother. The figure crops the horizontal axis, while the threshold tables use the full distributions.

For each cutoff, predicted is the average forecast probability, observed is the proportion that reached the cutoff, and probability MAE is the average absolute error against each flight's 0/1 outcome in percentage points. Delay MAE is the average absolute error in minutes among flights whose actual delay reached the cutoff. Zero minutes includes on-time flights.

### Forest with all 61 inputs

| Late by at least | Predicted | Observed | Probability MAE | Delay MAE |
| ---: | ---: | ---: | ---: | ---: |
| 0 min | 49.9% | 42.0% | 41.2 pp | 31.8 min |
| 5 min | 36.3% | 30.7% | 35.5 pp | 39.1 min |
| 15 min | 21.8% | 20.9% | 26.9 pp | 51.1 min |
| 30 min | 13.7% | 13.8% | 19.9 pp | 70.5 min |
| 60 min | 7.3% | 7.4% | 12.2 pp | 112.2 min |
| 120 min | 2.9% | 3.0% | 5.4 pp | 201.0 min |

### Forest with four inputs

| Late by at least | Predicted | Observed | Probability MAE | Delay MAE |
| ---: | ---: | ---: | ---: | ---: |
| 0 min | 51.0% | 42.0% | 41.3 pp | 32.3 min |
| 5 min | 37.7% | 30.7% | 35.8 pp | 39.7 min |
| 15 min | 22.4% | 20.9% | 26.8 pp | 51.7 min |
| 30 min | 13.8% | 13.8% | 19.7 pp | 70.6 min |
| 60 min | 7.3% | 7.4% | 12.1 pp | 111.3 min |
| 120 min | 2.9% | 3.0% | 5.4 pp | 199.5 min |

### Natural splines with four inputs

| Late by at least | Predicted | Observed | Probability MAE | Delay MAE |
| ---: | ---: | ---: | ---: | ---: |
| 0 min | 57.5% | 42.0% | 41.0 pp | 32.9 min |
| 5 min | 49.4% | 30.7% | 38.9 pp | 39.8 min |
| 15 min | 34.9% | 20.9% | 32.2 pp | 51.6 min |
| 30 min | 19.2% | 13.8% | 22.8 pp | 71.7 min |
| 60 min | 6.8% | 7.4% | 12.6 pp | 115.4 min |
| 120 min | 2.5% | 3.0% | 5.3 pp | 206.0 min |

The [threshold CSV](results/delay_thresholds.csv) contains unrounded values and observed counts.

## Reproduce the historical random-holdout results

Install the R packages `arrow`, `data.table`, `Matrix`, `ranger`, and `tidyselect`, then follow the [data rebuild guide](../data_prep/README.md). From the repository root run:

```powershell
Rscript nonlinear_model/nonlinear_models.R --presentation
```

This generates the figure and both results CSVs. Local checkpoints allow an interrupted run to resume. Run `Rscript nonlinear_model/nonlinear_models.R --fixed-forward` to repeat the fixed-effects input searches. The R script also retains the earlier search workflow.
