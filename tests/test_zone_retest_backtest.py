import pandas as pd

from scripts.backtest_zone_retest import _metrics, _new_zone, _round_tick, _wilder_rma, add_structure


def test_pivots_only_appear_after_right_hand_confirmation():
    bars = pd.DataFrame(
        {
            "open": [1, 2, 3, 2, 1],
            "high": [2, 3, 5, 3, 2],
            "low": [0, 1, 2, 1, 0],
            "close": [1, 2, 3, 2, 1],
        }
    )

    result = add_structure(bars, left=2, right=2)

    assert pd.isna(result.at[3, "swing_high"])
    assert result.at[4, "swing_high"] == 5


def test_metrics_report_wait_time_and_net_win_rate():
    timestamps = pd.date_range("2026-01-01", periods=5, freq="h", tz="UTC")
    trades = pd.DataFrame(
        {
            "signal_time": [timestamps[0], timestamps[2], timestamps[4]],
            "net_r": [1.0, -1.0, 0.5],
            "hold_minutes": [15, 30, 45],
        }
    )

    metrics = _metrics(trades, pd.Series(timestamps), pd.Series([timestamps[0], timestamps[2], timestamps[4]]))

    assert metrics["trades"] == 3
    assert metrics["signals"] == 3
    assert metrics["win_rate_pct"] == 66.67
    assert metrics["median_signal_gap_hours"] == 2.0
    assert metrics["p90_signal_gap_hours"] == 2.0
    assert metrics["expectancy_r"] == 0.1667


def test_wilder_rma_uses_simple_average_seed():
    result = _wilder_rma(pd.Series([1.0, 2.0, 3.0, 4.0]), 3)

    assert pd.isna(result.iloc[1])
    assert result.iloc[2] == 2.0
    assert result.iloc[3] == 2.0 + (4.0 - 2.0) / 3.0


def test_zone_origin_skips_doji_and_tick_rounding_is_directional():
    bars = pd.DataFrame(
        {
            "open": [10.0, 10.0, 11.0],
            "high": [10.5, 10.4, 12.0],
            "low": [9.5, 9.0, 10.8],
            "close": [10.0, 9.5, 11.5],
        }
    )

    zone = _new_zone(bars, 2, 1, 2)

    assert zone["top"] == 10.4
    assert zone["bottom"] == 9.0
    assert _round_tick(10.3, 0.1, round_down=True) == 10.3
    assert _round_tick(10.31, 0.1, round_down=False) == 10.4
