import pandas as pd
import pytest

from src.h01_research import (
    completed_h1_context,
    prepare_h01_data,
    run_h01_comparison,
    run_h01_variant,
    _resolve_exit,
)


def _bars(periods=8):
    timestamps = pd.date_range("2026-01-05 00:00", periods=periods, freq="15min", tz="UTC")
    closes = [100.0 + index for index in range(periods)]
    return pd.DataFrame({
        "timestamp": timestamps,
        "open": [value - 0.2 for value in closes],
        "high": [value + 1.0 for value in closes],
        "low": [value - 1.0 for value in closes],
        "close": closes,
    })


def _h1_bars(periods=2):
    timestamps = pd.date_range("2026-01-05 00:00", periods=periods, freq="h", tz="UTC")
    closes = [103.0 + index for index in range(periods)]
    return pd.DataFrame({
        "timestamp": timestamps,
        "open": [value - 0.2 for value in closes],
        "high": [value + 1.0 for value in closes],
        "low": [value - 1.0 for value in closes],
        "close": closes,
    })


def test_h1_context_is_unavailable_until_the_hour_is_complete():
    bars = _bars()
    h1 = _h1_bars()

    context = completed_h1_context(bars, h1)

    assert pd.isna(context.loc[2, "h1_close"])
    assert context.loc[3, "h1_close"] == h1.loc[0, "close"]
    assert context.loc[4, "h1_close"] == h1.loc[0, "close"]


def test_h1_completion_uses_broker_bar_open_not_utc_hour_bucket():
    bars = _bars()
    h1 = _h1_bars(1)
    h1["timestamp"] += pd.Timedelta(minutes=30)

    context = completed_h1_context(bars, h1)

    assert pd.isna(context.loc[4, "h1_close"])
    assert context.loc[5, "h1_close"] == h1.loc[0, "close"]


def test_h1_bar_is_not_used_before_its_completion_time():
    bars = _bars(3)
    h1 = _h1_bars(1)

    context = completed_h1_context(bars, h1)

    assert context["h1_close"].isna().all()
    assert context["h1_direction"].eq(0).all()


def test_timeframe_inputs_are_not_silently_mislabeled():
    m15 = _bars()

    with pytest.raises(ValueError, match="hourly bars"):
        completed_h1_context(m15, _bars())
    with pytest.raises(ValueError, match="M15 bars"):
        prepare_h01_data(m15.iloc[::4].reset_index(drop=True))


def test_h01_comparison_runs_all_variants_without_live_orders():
    bars = prepare_h01_data(_bars())

    result = run_h01_comparison(
        bars,
        _h1_bars(),
        round_trip_cost_r=0.0,
        slippage_points=0.0,
    )

    assert result.empty


def test_ambiguous_stop_and_target_bar_resolves_to_stop():
    position = {
        "direction": 1,
        "stop": 99.0,
        "target": 101.0,
        "bars_held": 1,
    }
    candle = pd.Series({"open": 100.0, "high": 102.0, "low": 98.0, "close": 100.5})

    assert _resolve_exit(position, candle, 0.1) == ("stop", 98.9)


def _zone_retest_bars():
    timestamps = pd.date_range("2026-01-05 00:00", periods=20, freq="15min", tz="UTC")
    bars = pd.DataFrame({
        "timestamp": timestamps,
        "open": [100.0] * 20,
        "high": [101.0] * 20,
        "low": [99.5] * 20,
        "close": [100.5] * 20,
        "prior_atr": [1.0] * 20,
        "structure_event": [0] * 20,
        "h1_close": [100.0] * 20,
        "h1_ema50": [99.0] * 20,
        "h1_direction": [1] * 20,
    })
    bars.loc[9, ["open", "high", "low", "close"]] = [101.0, 102.0, 99.0, 100.0]
    bars.loc[10, ["open", "high", "low", "close", "structure_event"]] = [102.0, 104.0, 101.0, 103.0, 1]
    bars.loc[11, ["open", "high", "low", "close"]] = [102.0, 103.0, 101.0, 101.5]
    bars.loc[12, ["open", "high", "low", "close", "h1_close", "h1_ema50", "h1_direction"]] = [
        101.5, 103.5, 101.0, 103.0, 98.0, 99.0, -1
    ]
    bars.loc[13, ["open", "high", "low", "close", "h1_close", "h1_ema50", "h1_direction"]] = [
        103.0, 105.0, 102.5, 104.0, 101.0, 100.0, 1
    ]
    return bars


def test_b_records_an_open_paper_position_at_end_of_data():
    trades = run_h01_variant(
        _zone_retest_bars(),
        "B",
        round_trip_cost_r=0.0,
        slippage_points=0.0,
    )

    assert len(trades) == 1
    assert trades[0]["outcome"] == "open_position_at_end"
    assert trades[0]["entry_time"] == pd.Timestamp("2026-01-05 03:15", tz="UTC")
    assert trades[0]["net_r"] is None


def test_a_models_near_edge_limit_from_the_bar_after_bos():
    trades = run_h01_variant(
        _zone_retest_bars(),
        "A",
        round_trip_cost_r=0.0,
        slippage_points=0.0,
    )

    assert len(trades) == 1
    assert trades[0]["order_price"] == 102.0
    assert trades[0]["entry"] == 102.0
    assert trades[0]["outcome"] == "open_position_at_end"


def test_c_does_not_skip_to_later_directional_candle_after_h1_rejects_first():
    trades = run_h01_variant(
        _zone_retest_bars(),
        "C",
        round_trip_cost_r=0.0,
        slippage_points=0.0,
    )

    assert trades == []


def test_daily_realized_loss_limit_blocks_new_paper_entries():
    bars = _zone_retest_bars()
    bars.loc[14, ["open", "high", "low", "close"]] = [100.0, 110.0, 98.0, 100.5]
    bars.loc[15, ["open", "high", "low", "close"]] = [101.0, 102.0, 99.0, 100.0]
    bars.loc[16, ["open", "high", "low", "close", "structure_event"]] = [102.0, 104.0, 101.0, 103.0, 1]
    bars.loc[17, ["open", "high", "low", "close"]] = [102.0, 103.0, 101.0, 101.5]
    bars.loc[18, ["open", "high", "low", "close"]] = [101.5, 103.5, 101.0, 103.0]

    trades = run_h01_variant(
        bars,
        "B",
        round_trip_cost_r=0.0,
        slippage_points=0.0,
        risk_per_trade_pct=0.25,
        daily_loss_limit_pct=0.2,
    )

    assert len(trades) == 1
    assert trades[0]["outcome"] == "stop"
    assert trades[0]["net_pct"] == pytest.approx(-0.25)


def test_h01_rejects_negative_cost_or_misaligned_timeframe():
    with pytest.raises(ValueError, match="non-negative"):
        run_h01_comparison(
            _bars(),
            _h1_bars(),
            round_trip_cost_r=-0.1,
            slippage_points=0.0,
        )

    bad_time = _bars()
    bad_time.loc[0, "timestamp"] += pd.Timedelta(minutes=1)
    with pytest.raises(ValueError, match="M15 candle opens"):
        prepare_h01_data(bad_time)
