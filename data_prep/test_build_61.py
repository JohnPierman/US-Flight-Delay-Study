"""Targeted timing checks for features that could otherwise leak outcomes."""
from datetime import datetime, timezone
import unittest
import polars as pl
from build_61 import aircraft_links, cutoff_local_dates, rolling_events


def t(hour, minute=0):
    return datetime(2024, 1, 10, hour, minute, tzinfo=timezone.utc)


class FeatureTiming(unittest.TestCase):
    def setUp(self):
        self.history = pl.DataFrame([
            {"flight_id": "prior", "Tail_Number": "N1", "Origin": "BBB", "Dest": "AAA",
             "origin_timezone": "UTC", "scheduled_departure_utc": t(7), "scheduled_arrival_utc": t(9),
             "actual_departure_utc": t(8, 30), "actual_arrival_utc": t(9, 10),
             "departure_delay_minutes": 10.0, "ArrDelay": 10.0, "Cancelled": 0, "Diverted": 0},
            {"flight_id": "other", "Tail_Number": "N2", "Origin": "AAA", "Dest": "CCC",
             "origin_timezone": "UTC", "scheduled_departure_utc": t(9), "scheduled_arrival_utc": t(12),
             "actual_departure_utc": t(8, 30), "actual_arrival_utc": t(12),
             "departure_delay_minutes": 10.0, "ArrDelay": 0.0, "Cancelled": 0, "Diverted": 0},
            {"flight_id": "at_cutoff", "Tail_Number": "N3", "Origin": "AAA", "Dest": "CCC",
             "origin_timezone": "UTC", "scheduled_departure_utc": t(10), "scheduled_arrival_utc": t(13),
             "actual_departure_utc": t(11), "actual_arrival_utc": t(13),
             "departure_delay_minutes": 60.0, "ArrDelay": 0.0, "Cancelled": 0, "Diverted": 0},
            {"flight_id": "target", "Tail_Number": "N1", "Origin": "AAA", "Dest": "CCC",
             "origin_timezone": "UTC", "scheduled_departure_utc": t(12), "scheduled_arrival_utc": t(15),
             "actual_departure_utc": t(10, 45), "actual_arrival_utc": t(15),
             "departure_delay_minutes": -75.0, "ArrDelay": 0.0, "Cancelled": 0, "Diverted": 0},
        ]).with_columns((pl.col("scheduled_departure_utc")-pl.duration(hours=1)).alias("prediction_cutoff_utc"))

    def test_prior_arrival_is_masked_when_after_cutoff(self):
        before = aircraft_links(self.history).filter(pl.col("flight_id") == "target").row(0, named=True)
        self.assertTrue(before["_prior_known"])
        self.assertEqual(before["_prior_delay"], 10)
        changed = self.history.with_columns(pl.when(pl.col("flight_id") == "prior").then(pl.lit(t(11, 1)))
                                            .otherwise(pl.col("actual_arrival_utc")).alias("actual_arrival_utc"))
        after = aircraft_links(changed).filter(pl.col("flight_id") == "target").row(0, named=True)
        self.assertFalse(after["_prior_known"])
        self.assertIsNone(after["_prior_delay"])
        self.assertEqual(before["_turn_minutes"], after["_turn_minutes"])

    def test_rolling_features_exclude_cutoff_and_target(self):
        target = cutoff_local_dates(self.history.filter(pl.col("flight_id") == "target"))
        result = rolling_events(self.history, target).row(0, named=True)
        self.assertEqual(result["_recent_count"], 1)
        self.assertEqual(result["_recent_mean"], 10)
        self.assertEqual(result["_day_count_out"], 1)
        self.assertEqual(result["_day_delay_out"], 10)


if __name__ == "__main__":
    unittest.main()
