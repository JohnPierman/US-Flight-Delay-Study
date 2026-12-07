# Flight delay project

Our question: **Using information available one hour before departure, what is the distribution of a flight's departure delay?** From that distribution we can estimate the chance of leaving at least any chosen number of minutes late. The main analysis concerns eligible, non-cancelled domestic flights in 2023–2025.

## Start here

Download the repository using GitHub's **Code → Download ZIP**, extract it, and open the extracted folder. You do not need Git to read the material. Each of the four working folders has its own instructions:

1. [Data](data/README.md): what is available and how to obtain the full dataset.
2. [Linear model](linear_model/README.md): Jared's contribution and the planned continuous-delay model.
3. [Nonlinear model](nonlinear_model/README.md): one script and the results for the three-model comparison.
4. [Presentation and write-up](presentation/README.md): proposal and the intended final deliverables.

The larger random-fold study tested 150 subsets on 500,000 development flights and compared three nonlinear models on another 500,000 flights. See the [test results](nonlinear_model/README.md#results-on-500000-test-flights) and [complete subset search](nonlinear_model/results/search_trace.csv). The earlier [best-first linear and forest comparison](linear_model/best_first_results/README.md) used held-out weeks.

The complete local 2023–2025 CSV is `data/flights_2023_2025_61_variables.csv`. It contains 20,420,136 flights and is not tracked by Git. [Data rebuild instructions](data_prep/README.md) explain how to regenerate it. The file is too large for a normal Excel worksheet; use the monthly Parquet partitions or a suitable data tool.

## Agreed model direction

The response is signed departure delay in minutes. The earlier linear and forest comparison shares the same flights and grouped folds. The larger nonlinear study uses its own random sample and shared test flights.

The nonlinear comparison includes a forest with all 61 candidate inputs, a forest with the selected inputs, and natural splines. All three account for local departure hour and ISO week. The script uses 20 random flight folds for model selection and a separate test sample.

For a threshold X, calculate P(delay ≥ X) from the predicted distribution. The forest gives discrete probability mass on observed delay values; a smoothed density can be drawn for presentation, but threshold probabilities should use the underlying distribution. The linear model requires a separately calibrated residual distribution; a fitted mean alone is not a probability density.

## Full-dataset diagnostics

The [departure-delay dashboard](presentation/diagnostics/README.md) recreates three figures from the original investigation in R using all 20,420,136 eligible flights from 2023–2025. View the [delay histogram](presentation/diagnostics/delay_distribution.png), [monthly mean delay](presentation/diagnostics/seasonality.png), and [mean delay by scheduled local hour](presentation/diagnostics/time_of_day.png).

## Earlier work

[Previous work](previous_work/README.md) preserves the data-building pipeline, exploratory analyses, diagnostics, tests, and their original descriptions. They have not been deleted, but are not the final model. [docs](docs/index.html) retains the existing public explorer and its assets; it shows historical exploratory models, not the final comparison. Existing local data remain in `data/` and are not included in the GitHub download, apart from Jared's separate sample in `linear_model/jared/`.
