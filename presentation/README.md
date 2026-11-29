# Presentation and write-up

The [submitted proposal](Proposal.pdf) framed delay at 15 minutes. The final project predicts a distribution of departure delay minutes, so it can estimate the chance of leaving at least X minutes late for any threshold.

The [nonlinear model guide](../nonlinear_model/README.md) explains the three-model comparison and how to run it. The [linear model guide](../linear_model/README.md) covers the earlier comparison against linear regression.

## Nonlinear model results

![Predicted and observed departure delay distributions for three nonlinear models](delay_distributions.png)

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

See the [model equations](../nonlinear_model/README.md#model-equations) and [threshold results CSV](delay_thresholds.csv). To regenerate the figure and table, run `Rscript nonlinear_model/nonlinear_models.R --presentation` from the repository root after setting up the [local data and R packages](../nonlinear_model/README.md#run-the-study).

Keep the final presentation, report, contribution statement, and AI disclosure here.
