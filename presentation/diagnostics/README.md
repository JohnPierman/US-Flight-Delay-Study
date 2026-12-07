# Flight-delay diagnostics

These R figures recreate the repository's [original data investigation](../../previous_work/README.md#exploratory-summary) using all 20,420,136 eligible, non-cancelled U.S. domestic flights in the 2023–2025 [model dataset](../../data/README.md).

![Dashboard showing the distribution, monthly mean, and hourly mean of departure delay](dashboard.png)

| Figure | What it shows |
| --- | --- |
| [Departure delay distribution](delay_distribution.png) | Share of all eligible flights in each 2-minute bin from −30 minutes up to 120 minutes. About 3% of flights fall outside the display. Negative delays mean early departures. |
| [Monthly mean departure delay](seasonality.png) | One mean for each of the 36 consecutive months from January 2023 to December 2025. |
| [Mean delay by scheduled hour](time_of_day.png) | Mean delay by the airport's scheduled local departure hour. Hours with fewer than 1,000 eligible flights are omitted. |

## Reproduce the figures

Build the 36 monthly Parquet partitions using the [data rebuild instructions](../../data_prep/README.md). Install `arrow`, `data.table`, and `tidyselect` in an R installation with Cairo PNG support. Run from the repository root.

```sh
Rscript presentation/diagnostics/plot_diagnostics.R
```
