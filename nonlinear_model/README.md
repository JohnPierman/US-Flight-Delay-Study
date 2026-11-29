# Nonlinear flight delay models

## Results on 500,000 test flights

| Model | AUC at 15 min | Brier at 15 min | MAE (min) | RMSE (min) |
| --- | ---: | ---: | ---: | ---: |
| Forest with all 61 inputs | **0.8012** | **0.12955** | **20.60** | **52.68** |
| Forest with selected inputs | 0.7899 | 0.13156 | 20.91 | 53.12 |
| Natural splines | 0.7758 | 0.16104 | 22.08 | 53.64 |

The full forest had the highest AUC and lowest Brier score at every tested threshold. Compared with splines, it improved 15-minute AUC by 2.54 percentage points and reduced MAE by 1.48 minutes (6.7%). Compared with the selected forest, it improved AUC by 1.12 percentage points and reduced MAE by 0.31 minutes. See the [scores for all six thresholds](results/threshold_scores.csv).

## What the script does

1. Draws one million distinct flights uniformly from the full dataset. The first 500,000 go into development and the rest go into the final test. It assigns individual development flights to 20 random folds of 25,000.
2. Starts the best-first linear search with the time controls and all 61 individual candidates. It expands the best subsets until it evaluates 150, ordered by validation AUC for a delay of at least 15 minutes. AUC is averaged across folds with weights equal to the number of event and non-event pairs. Each validation uses its own fold, a separate calibration fold, and fitting rows from the other 18 folds.
3. Tunes the all-input forest, selected-input forest, and natural splines on the same folds. All three account for scheduled local departure hour and cyclic ISO week. Each forest tree grows on a 25% bootstrap of the fitting rows, then all fitting rows contribute to its leaf distributions. Tuning uses 16 trees and the final fit uses 64. Splines use a fitted delay plus residuals estimated on the separate calibration fold.
4. Fits the chosen models using development data, then scores them on the 500,000 test flights. It reports AUC and Brier score for delays of at least 5, 15, 30, 60, 90, and 120 minutes. MAE and RMSE measure errors in signed delay minutes.

Both forests selected a minimum leaf size of 25. The spline selected five degrees of freedom.

Random folds measure performance on held-out flights drawn from the same years. Flights from the same day, airport, or aircraft rotation can occur in different folds. Historical predictor availability at the one-hour cutoff remains unverified.

## Selected inputs

The highest validation AUC among the 150 subsets was **0.7730**. This selected the same three inputs as the earlier run:

- Earlier same-day cumulative origin departure delay
- Whether the previous aircraft arrival was known by the prediction cutoff
- Scheduled aircraft turnaround time

These are development-fold scores from the linear subset search. See the [full 150-subset trace](results/search_trace.csv) and the [input inventory](../linear_model/candidate_variables.csv) for the candidate IDs.

| Metric | Best candidate IDs | Score |
| --- | --- | ---: |
| AUC at 15 min | 18, 21, 22 | 0.7730 |
| Brier score | 35 | 0.15845 |
| MAE | 18, 21, 34 | 21.684 min |
| RMSE | 3, 18, 21 | 53.765 min |

## Run the study

Install the R packages `arrow`, `data.table`, `Matrix`, `ranger`, and `tidyselect`, and follow the [data rebuild guide](../data_prep/README.md). From the repository root, run:

```powershell
Rscript nonlinear_model/nonlinear_models.R
```

Results and checkpoints are written locally to `data/random_folds_500k/`. Run the same command to resume if interrupted.

See the [forward-selection comparison](../data/README.md#forward-selection) for model-specific subsets and the `--forward` option.

## Model equations

Let $Y$ be signed departure delay in minutes, and let $x$ contain the flight inputs measured at the prediction cutoff. Positive $Y$ is late. All models include scheduled local departure hour and the sine and cosine of $2\pi(w-1)/(365.2425/7)$, where $w$ is ISO week. Missing numeric values are filled using fitting rows, and rare categorical levels are grouped using fitting-row counts. The [Data guide](../data/README.md#forward-selection) lists the six forest inputs and four spline inputs in the presentation.

### Distribution forest

Each regression tree splits on signed delay using squared error. In the final fit there are $T=64$ trees, each grown on a bootstrap sample equal to 25% of the fitting rows, with a minimum terminal leaf size of 25. Let $L_t(x)$ be the fitting flights that end up in the same leaf as $x$ in tree $t$. All fitting flights can contribute to their leaf distributions.

$$
\widehat P(Y\ge c\mid x)=\frac{1}{T}\sum_{t=1}^{T}
\frac{\sum_{j\in L_t(x)}\mathbf{1}\{Y_j\ge c\}}{|L_t(x)|},
\qquad
\widehat Y(x)=\frac{1}{T}\sum_{t=1}^{T}
\frac{\sum_{j\in L_t(x)}Y_j}{|L_t(x)|}.
$$

Replacing the tail indicator with $\mathbf{1}\{a\le Y_j<b\}$ gives the predicted mass in a delay bin $[a,b)$. The R code counts test flights visiting each leaf to compute the average bin mass without storing a distribution for every flight.

### Natural splines with calibrated residuals

The spline model fits delay by ordinary least squares. Let $z$ be the encoded inputs used as ordinary terms and $S$ the inputs with spline terms. The vector $B_j$ is a natural cubic spline basis with five degrees of freedom, estimated from the fitting rows. The curve is linear outside its boundary knots. Eligible numeric inputs use a linear term if the knots would coincide. Indicators, factor columns, and cyclic week terms enter as ordinary terms.

$$
\widehat m(x)=\widehat\beta_0+z^\mathsf{T}\widehat\gamma+
\sum_{j\in S} B_j(x_j)^\mathsf{T}\widehat\beta_j.
$$

On a separate calibration fold $C$, compute $r_j=Y_j-\widehat m(X_j)$. The distribution for a new flight shifts these residuals by its fitted location. The point prediction used for delay MAE is $\widehat m(x)$.

$$
\widehat P(Y\ge c\mid x)=\frac{1}{|C|}\sum_{j\in C}
\mathbf{1}\{r_j\ge c-\widehat m(x)\}.
$$

The figure averages each model's bin masses across the same 500,000 test flights and overlays the observed delay distribution. Both curves use the same three-minute Gaussian smoother for display. The threshold table uses the original tail probabilities. See the [presentation results](#presentation-results).

## Presentation results

![Predicted and observed departure delay distributions for three nonlinear models](results/delay_distributions.png)

The solid curves average the predictive distributions over the same 500,000 test flights. The dashed curve is the observed delay distribution. Both use the same smoothing for display. The figure crops the horizontal axis, and the probabilities below include the full delay distribution.

For each cutoff, **predicted** is the average forecast probability of leaving at least that many minutes late. **Observed** is the share of test flights that did. **Probability MAE** averages `|forecast probability − observed 0/1 outcome|` across all test flights and is shown in percentage points. **Delay MAE** is the mean absolute error in predicted minutes among flights whose actual delay reached the cutoff.

The 0-minute cutoff includes on-time departures. At 15 minutes, both forests forecast 20.8% on average, close to the observed 20.9%. The spline forecasts 34.0% and spreads more probability away from the observed peak near zero.

### Forest with all 61 inputs

| Late by at least | Predicted | Observed | Probability MAE | Delay MAE |
| ---: | ---: | ---: | ---: | ---: |
| 0 min | 41.8% | 42.0% | 39.6 pp | 31.4 min |
| 5 min | 30.5% | 30.7% | 33.6 pp | 38.9 min |
| 15 min | 20.8% | 20.9% | 26.7 pp | 51.2 min |
| 30 min | 13.7% | 13.8% | 20.0 pp | 71.0 min |
| 60 min | 7.4% | 7.4% | 12.3 pp | 113.3 min |
| 120 min | 3.0% | 3.0% | 5.5 pp | 202.5 min |

### Forest with six inputs

| Late by at least | Predicted | Observed | Probability MAE | Delay MAE |
| ---: | ---: | ---: | ---: | ---: |
| 0 min | 41.8% | 42.0% | 38.9 pp | 31.7 min |
| 5 min | 30.5% | 30.7% | 32.9 pp | 39.4 min |
| 15 min | 20.8% | 20.9% | 26.1 pp | 51.6 min |
| 30 min | 13.7% | 13.8% | 19.6 pp | 70.6 min |
| 60 min | 7.4% | 7.4% | 12.1 pp | 111.6 min |
| 120 min | 3.0% | 3.0% | 5.5 pp | 199.9 min |

### Natural splines with four inputs

| Late by at least | Predicted | Observed | Probability MAE | Delay MAE |
| ---: | ---: | ---: | ---: | ---: |
| 0 min | 57.1% | 42.0% | 40.6 pp | 32.7 min |
| 5 min | 48.8% | 30.7% | 38.3 pp | 39.7 min |
| 15 min | 34.0% | 20.9% | 31.7 pp | 51.6 min |
| 30 min | 18.2% | 13.8% | 22.5 pp | 72.0 min |
| 60 min | 6.7% | 7.4% | 12.5 pp | 116.1 min |
| 120 min | 2.5% | 3.0% | 5.3 pp | 206.8 min |

See the [model equations](#model-equations) and [threshold results CSV](results/delay_thresholds.csv). To regenerate the figure and table, run `Rscript nonlinear_model/nonlinear_models.R --presentation` from the repository root after setting up the [local data and R packages](#run-the-study).

## Earlier benchmark

The earlier run assessed 18,000 flights using grouped weeks. Its scores use a different validation design.

| Model | AUC at 15 min | Brier score | MAE (min) |
| --- | ---: | ---: | ---: |
| Forest with all 61 inputs | **0.7930** | 0.13303 | 20.780 |
| Forest with selected inputs | 0.7878 | **0.13266** | **20.772** |
| Bagged trees | 0.7846 | 0.13322 | 20.783 |
| Natural splines | 0.7764 | 0.16120 | 21.863 |
| Boosted trees | 0.7733 | 0.16216 | 21.048 |
| Nearest neighbours | 0.7631 | 0.16360 | 20.978 |
| Single regression tree | 0.7611 | 0.16332 | 21.126 |

[Earlier fold scores for the selected forest and spline](../previous_work/legacy_nonlinear/selected_18k_fold_scores.csv) and [best-first linear results](../linear_model/best_first_results/README.md) are available for reference.
