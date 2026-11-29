# Presentation and write-up

[Proposal.pdf](Proposal.pdf) is the submitted proposal. The project direction has since been refined to predict the full distribution of delay minutes, rather than only whether delay reaches 15 minutes. Explain this change in the final report.

Put the final presentation, report, and contribution and AI disclosure statements here when they are ready. The project description asks for a reproducible, well-commented R script and the necessary data, as well as a consistent comparison of at least one linear and one nonlinear model. Keep the story focused on the main question; the earlier heat and aircraft-rotation analyses are exploratory background rather than separate presentation sections.

No final presentation or report has been created yet. The newer [61-variable cross-validated linear and forest comparison](../linear_model/best_first_results/README.md) is available. The earlier [nonlinear analysis](../nonlinear_model/analysis.md) used a smaller input set.

## Nonlinear model section

From the repository root, run `Rscript presentation/nonlinear_models.R` to produce a three-model comparison table and chart in `presentation/nonlinear_results/`. This quick default reads the saved cross-validation results and requires only base R. It compares the forest with all 61 candidates, the forest with the selected inputs, and natural splines.

To repeat the model fitting and five-fold evaluation, first rebuild the local data and install the packages listed in the [model comparison instructions](../nonlinear_model/selected_input_results/README.md), then run `Rscript presentation/nonlinear_models.R --refit`. This repeats the budgeted linear subset search and full-input forest before tuning and evaluating the two selected-input models. It is computationally intensive and saves the independent fit under `data/presentation_refit/`, without replacing the saved benchmark results. The existing comparison assumes the search selects the same three inputs in each fold and stops if that changes.

The comparison is retrospective, based on 18,000 sampled flights and grouped weeks across 2023–2025. The full forest uses all 61 inputs; the other models use three selected inputs and the same time controls. The small differences in Brier score and MAE between forests have no uncertainty intervals. See the [full methods and limitations](../nonlinear_model/selected_input_results/README.md) before presenting the results.
