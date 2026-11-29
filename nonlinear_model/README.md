# Nonlinear flight delay models

The models use information intended to be available one hour before departure to predict the distribution of **signed departure delay in minutes**. A negative delay means the flight left early, zero means it left on time, and a positive delay means it left late. The distribution gives the chance of a flight leaving at least as many minutes late as a chosen cutoff.

## Results on 500,000 test flights

These are the three models in the presentation figure and tables. Every row uses the same 500,000 test flights.

| Model | Inputs | AUC at 15 min | Brier at 15 min | Overall MAE (min) | Overall RMSE (min) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Forest with all inputs | 61 | **0.8012** | 0.12955 | 20.60 | **52.68** |
| Forest with six selected inputs | 6 | 0.7983 | **0.12894** | **20.54** | 52.69 |
| Natural splines with four selected inputs | 4 | 0.7781 | 0.16064 | 22.11 | 53.57 |

AUC measures how well a model ranks flights that leave at least 15 minutes late. Brier is the mean squared error of that probability forecast. Overall MAE and RMSE measure errors in predicted delay minutes across all test flights. The six-input forest was within 0.29 AUC percentage points of the 61-input forest and had similar errors in minutes.

## Model inputs

All three models include scheduled local departure hour and cyclic ISO week as controls. The counts in the table exclude those controls. The all-input forest uses the 61 variables in the [input inventory](../linear_model/candidate_variables.csv). The smaller forest and spline each use the variables chosen by their own [forward-selection search](../data/README.md#forward-selection).

| Input | Six-input forest | Four-input splines |
| --- | :---: | :---: |
| Reporting airline | Yes | Yes |
| Earlier same-day cumulative departure delay at the origin airport | Yes | Yes |
| Whether the previous aircraft arrival was known at the prediction cutoff | Yes | Yes |
| Scheduled aircraft turnaround time | Yes | Yes |
| Average departure delay at the origin airport over the previous three hours | Yes | |
| Scheduled flight duration | Yes | |

## How the models were evaluated

One million distinct flights were randomly sampled from 2023–2025. Half were assigned to 20 random development folds for input selection and tuning. The other half were held out for the reported test scores. Folds were assigned by flight, so flights from the same week or aircraft rotation could be in different folds. The results describe performance within these years, and historical availability of some inputs at the cutoff remains unverified.

## Model equations

Let $Y$ be signed departure delay in minutes and $x$ the encoded flight inputs. The time controls are included in every model and stay in the model during input selection.

- **Time of day:** Convert scheduled local departure time to hours since midnight, including fractions of an hour. The forest can split on this value. The spline model uses a natural cubic spline of departure hour, so its effect can vary smoothly over the day.
- **Week of year:** Encode ISO week $w$ as the sine and cosine of $2\pi(w-1)/(365.2425/7)$, so the last and first weeks of the year are close together. The forest can split on either column. The spline model includes both columns as ordinary additive terms in $z$.

Imputation and grouping of rare categorical levels use fitting rows.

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

The [threshold results CSV](results/delay_thresholds.csv) includes unrounded values and the number of observed delays at each cutoff.

## Run the study

Install the R packages `arrow`, `data.table`, `Matrix`, `ranger`, and `tidyselect`, then follow the [data rebuild guide](../data_prep/README.md). From the repository root, run:

```powershell
Rscript nonlinear_model/nonlinear_models.R --presentation
```

This generates the [distribution figure](results/delay_distributions.png) and [threshold CSV](results/delay_thresholds.csv) in this folder. Run the same command again to resume from local checkpoints.

To repeat input selection, use `--forward forest` or `--forward splines`. The command without a flag reproduces the earlier three-input best-first comparison. Its [150-subset trace](results/search_trace.csv) and [threshold scores](results/threshold_scores.csv) are retained as reference files.
