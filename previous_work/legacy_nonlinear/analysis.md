# Nonlinear model: held-out analysis

## Question and data

How well can information available one hour before departure describe the distribution of signed departure delay? The response is actual minus scheduled departure in minutes, including early departures. The analysis samples 500 eligible, non-cancelled flights per month from each of 36 months in 2023–2025: 18,000 flights. It excludes records missing the response, scheduled time, distance, origin, airline, date, or identifier. This is a monthly balanced sample rather than all flights, so estimates need not equal flight-weighted population performance.

The forest uses local scheduled departure time, cyclic season terms, origin airport, reporting airline, distance, and origin wind and visibility, plus indicators for missing weather. Weather medians and pooling of rare airport and airline levels are learned separately within each training split. Temperature is excluded. Recent origin delay is also excluded because the available construction code has not established its historical cutoff availability. No prior-aircraft outcome is used. These choices define the current model; they are not a measured ranking of predictor importance.

## Method

Whole calendar weeks are assigned to five folds, balanced by year and quarter. Each outer fold is held out once. Inside each outer training set, a separate grouped fold selects the minimum leaf size from 25 and 100 by CRPS. The remaining training folds fit the tuning models; the selected size is then refit on all four outer training folds and scored on the untouched outer fold. Each forest has 64 trees. The assessment therefore evaluates the tuning procedure, not performance on fitting rows. A single inner validation fold is a modest tuning procedure; small score differences should not be overinterpreted.

Each tree's reached leaf contributes its empirical distribution of training delays, averaged across trees. CRPS assesses the entire distribution (lower is better). Brier scores assess the predicted probability of reaching a particular threshold (lower is better). The 90% interval is the 5th to 95th predicted percentile. A no-predictor baseline uses the empirical delay distribution of the other four folds.

## Results

### AUC for delay thresholds

AUC is the chance that a randomly selected flight reaching a delay threshold receives a higher predicted probability than a randomly selected flight that does not, with ties counted as half. AUC is calculated within each held-out fold and averaged using the number of delayed/not-delayed pairs as weights. A constant score has AUC 0.5; 1.0 indicates perfect ranking.

| Delay threshold | Flights reaching threshold | Held-out AUC |
|---|---:|---:|
| At least 5 minutes | 5,509 | 0.665 |
| At least 15 minutes | 3,776 | 0.660 |
| At least 30 minutes | 2,457 | 0.658 |
| At least 60 minutes | 1,347 | 0.653 |
| At least 90 minutes | 815 | 0.654 |
| At least 120 minutes | 548 | 0.626 |

These results show modest ranking ability. AUC does not measure whether the probabilities are numerically accurate or whether the predicted delay distribution is calibrated. The 120-minute threshold has fewer positive examples than the shorter thresholds; differences in AUC should not be treated as conclusive without uncertainty estimates. See [threshold_minute_errors.csv](results/threshold_minute_errors.csv) for the underlying estimates.

### Distribution checks

The forest was fitted to predict a full delay distribution and tuned by CRPS; it was not tuned by the AUCs above. AUC is the primary threshold-ranking measure, while CRPS and Brier score provide complementary distribution and probability checks.

| Held-out measure | Forest | No-predictor baseline |
|---|---:|---:|
| CRPS, minutes | 15.163 | 15.714 |
| Brier score, delay ≥ 15 minutes | 0.1567 | 0.1659 |

The forest's pooled mean absolute error for its predicted mean was 23.36 minutes and RMSE was 51.63 minutes. Its nominal 90% intervals covered 91.6% of held-out flights, with a mean width of 90.1 minutes. Fold CRPS ranged from 13.10 to 16.77 minutes, so performance varies across the held-out weeks. The size 25 leaf was selected in four outer fits and 100 in one; the final refit selected 25 using the pooled inner scores. The [fold scores](results/fold_scores.csv), [tuning scores](results/tuning.csv), and [calibration table](results/calibration_15.csv) provide details. The [calibration plot](results/calibration_15.png) uses held-out predictions; high-probability bins have few flights.

These results show an improvement over the simple baseline on this sample. An exploratory [matched point-prediction comparison](../../linear_model/results/comparison_notes.md) finds RMSEs of 51.63 minutes for the forest, 51.87 for ordinary linear regression, and 52.30 for the training-fold mean. The linear distribution model and full distribution comparison remain to be completed. The [illustrative density](results/example_density.png) is from the refitted model for a sampled flight and is not itself a validation result. For that example, the model assigns approximately 24.0% probability to a delay of at least 15 minutes and 14.7% to at least 30 minutes.

## Threshold probabilities

The table below selects flights by their **actual** delay and measures the error of the forest's unconditional mean prediction in minutes. These groups overlap; this is a retrospective assessment of delay length, not a forecast available at departure. The baseline predicts the mean delay in the other four folds. AUC assesses how well each event's held-out probability ranks flights that crossed the threshold above those that did not; 0.5 is chance and 1 is perfect.

| Actual delay | Flights | Forest RMSE (min) | Baseline RMSE (min) | AUC |
|---|---:|---:|---:|---:|
| At least 5 minutes | 5,509 | 89.3 | 90.8 | 0.665 |
| At least 15 minutes | 3,776 | 107.6 | 109.6 | 0.660 |
| At least 30 minutes | 2,457 | 133.1 | 135.7 | 0.658 |
| At least 60 minutes | 1,347 | 177.8 | 181.1 | 0.653 |
| At least 90 minutes | 815 | 223.8 | 227.5 | 0.654 |
| At least 120 minutes | 548 | 266.2 | 270.1 | 0.626 |

The forest systematically underpredicts delay within these groups: for flights actually delayed at least 120 minutes, the average actual delay is 228.8 minutes, while the average predicted mean is 17.5. That does not mean the model predicted zero chance of a severe delay. These subgroup RMSEs cannot score a binary probability in minutes; they answer a different question. The [full table](results/threshold_minute_errors.csv) includes the mean errors. Probability Brier scores remain available in [threshold_scores.csv](results/threshold_scores.csv).

## Jared's AUC selection

Jared's provided logistic LASSO selects using AUC for a 15-minute delay. It does not specify class weights or resampling. To test an analogous idea here, the same inner fold selected between the forest's two leaf sizes by 15-minute AUC instead of CRPS, with both approaches evaluated on the same untouched outer folds. AUC selection chose a different leaf size in three of five folds. The held-out flight-count-weighted mean fold AUC was 0.65925 for CRPS selection and 0.65917 for AUC selection. Pooled minute RMSE was 51.633 and 51.632 respectively; CRPS was 15.163 and 15.183. These tiny differences provide no evidence that AUC selection improves this comparison, so the distribution model retains CRPS tuning. Results are a limited comparison of two leaf sizes and a single inner validation fold, not a test of weighting or resampling. The [fold-level comparison](results/selection_comparison.csv) is available.

## Interpretation and limits

The folds mix historical weeks from all three years, so this measures retrospective generalization to held-out weeks, not forecasting a new year. Flight schedules and weather timestamps may not reflect actual delivery by the cutoff, and weather is missing for some flights. The sample excludes cancellations, some carriers, international flights, and records without consistent labels. Predictions are associations and do not show that any input causes a delay. A 90% interval with high overall coverage can still be miscalibrated for particular airports, seasons, or delay ranges; subgroup and future-period checks would be useful before operational use.
