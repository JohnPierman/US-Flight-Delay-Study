# Data

The full 2023–2025 model-ready dataset is large and is **not included** in a GitHub ZIP download. It normally lives in `data/processed/history/flights_model_ready/` as partitioned Parquet files. Its records exclude cancelled flights and flights without a consistent departure-delay label. See the [data dictionary](../previous_work/reports/data_dictionary.md) and [data limitations](../previous_work/reports/model_readiness.md).

Jared's smaller, separate `model_data.rds` is included in [linear_model/jared](../linear_model/jared/README.md). It was prepared for his binary LASSO, so it is not yet the validated input dataset for the final distribution models.

To rebuild the full dataset, install Python 3.11 or newer, open a terminal in the extracted repository folder, and run:

```powershell
python -m pip install -e ./previous_work
python previous_work/src/main.py --workspace .
```

This downloads substantial flight and weather data, can take a long time, and needs internet access and disk space. It writes into this `data` folder and creates a `reports` folder for pipeline status. See the [earlier instructions](../previous_work/README.md) for details; run earlier R analysis commands from `previous_work` and supply paths to the data explicitly. Do not assume a downloaded ZIP contains the full dataset.
