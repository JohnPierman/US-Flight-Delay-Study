# Flight delay project

Our question: **Using information available one hour before departure, what is the distribution of a flight's departure delay?** From that distribution we can estimate the chance of leaving at least any chosen number of minutes late. The main analysis concerns eligible, non-cancelled domestic flights in 2023–2025.

## Start here

Download the repository using GitHub's **Code → Download ZIP**, extract it, and open the extracted folder. You do not need Git to read the material. Each of the four working folders has its own instructions:

1. [Data](data/README.md): what is available and how to obtain the full dataset.
2. [Linear model](linear_model/README.md): Jared's contribution and the planned continuous-delay model.
3. [Nonlinear model](nonlinear_model/README.md): the planned forest and the existing exploratory code.
4. [Presentation and write-up](presentation/README.md): proposal and the intended final deliverables.

The final comparison still needs to be built and evaluated. Jared's included LASSO predicts the probability of a delay of at least 15 minutes; it is valuable prior work but does not produce the full delay distribution. The earlier continuous-delay models were exploratory and used different cohorts and inputs. Do not report their results as the final comparison.

## Agreed model direction

Use signed departure delay in minutes as the response. Compare a linear regression with an empirically calibrated residual distribution against a quantile regression forest on the same flights, inputs, and grouped five-fold assignments over 2023–2025. Select and tune using training data only and evaluate on held-out weeks. These grouped results are **retrospective**; they are not a future-year test.

Candidate input groups are scheduled departure time, season, origin airport, airline, distance, recent origin-airport delay, and origin wind and visibility. Treat missing weather consistently. Verify how recent delay was calculated and whether it was available at the cutoff before using it. Temperature is not planned as a main input; the earlier heat diagnostics found little incremental value. Decide the final specification after checking selection and predictive performance, not by treating this list as a measured ranking.

For a threshold X, calculate P(delay ≥ X) from the predicted distribution. The forest gives discrete probability mass on observed delay values; a smoothed density can be drawn for presentation, but threshold probabilities should use the underlying distribution. The linear model requires a separately calibrated residual distribution; a fitted mean alone is not a probability density.

## Earlier work

[Previous work](previous_work/README.md) preserves the data-building pipeline, exploratory analyses, diagnostics, tests, and their original descriptions. They have not been deleted, but are not the final model. [docs](docs/index.html) retains the existing public explorer and its assets; it shows historical exploratory models, not the final comparison. Existing local data remain in `data/` and are not included in the GitHub download, apart from Jared's separate sample in `linear_model/jared/`.
