"""Synthetic tests for Intermarket Blueprint rules and MQL5 EA source/safety guards."""
from pathlib import Path
import pandas as pd
import pytest

from src.intermarket_ea_logic import (
    detect_symbol_events,
    match_leader_follower_events,
    summarize_blueprint_event_csv,
)


EA_SOURCE = Path("mt5/Experts/Intermarket_Liquidity_EA.mq5")
EA_BINARY = Path("mt5/Experts/Intermarket_Liquidity_EA.ex5")


def _make_m1_day(date_str: str, base_price: float, count: int = 30, range_size: float = 2.0) -> pd.DataFrame:
    ts = pd.date_range(f"{date_str} 00:00", periods=count, freq="1min", tz="UTC")
    rows = []
    for i, t in enumerate(ts):
        o = base_price + (i % 2) * 0.2
        c = base_price + ((i + 1) % 2) * 0.2
        h = max(o, c) + range_size * 0.5
        l = min(o, c) - range_size * 0.5
        rows.append({"timestamp": t, "open": o, "high": h, "low": l, "close": c})
    return pd.DataFrame(rows)


def test_compiled_intermarket_ea_and_safety_locks_present():
    assert EA_SOURCE.exists(), "Intermarket_Liquidity_EA.mq5 must exist."
    assert EA_BINARY.exists(), "Compiled Intermarket_Liquidity_EA.ex5 must exist."
    src = EA_SOURCE.read_text(encoding="utf-8")

    # Safety: live and demo real-money order submission locked by default
    assert "input bool   InpAllowDemoTrading    = false;" in src
    assert "input bool   InpAllowLiveTrading    = false;" in src
    assert 'const string LIVE_CONFIRM_PHRASE = "INTERMARKET LIVE";' in src
    assert "OrderCalcProfit(" in src
    assert "SYMBOL_TRADE_STOPS_LEVEL" in src
    # Closed-bar processing (never shift=0 for event triggers)
    assert "iTime(st.symbol, InpSignalTF, 1)" in src
    assert "CopyRates(st.symbol, InpSignalTF, 1," in src
    assert "bar.time <= st.levels[i].available_time" in src
    # Explicit USD quote check so XAGEUR/XAUEUR are never matched over XAGUSD/XAUUSD
    assert 'StringFind(upper, "XAGUSD") >= 0' in src
    assert 'StringFind(upper, "XAUUSD") >= 0' in src


def test_pdh_sweep_and_rejection_with_cooldown_prevents_double_counting():
    day1 = _make_m1_day("2026-01-05", base_price=20000.0, count=25, range_size=10.0)
    # Day 1 high is max(20000.2) + 5.0 = 20005.2
    day2 = _make_m1_day("2026-01-06", base_price=20000.0, count=30, range_size=4.0)

    # Bar 2 of day2 sweeps PDH (20005.2) and closes back below it
    day2.loc[2, "high"] = 20012.0
    day2.loc[2, "close"] = 20003.0
    # Bar 3 repeats a sweep immediately inside the 15-bar cooldown -> must NOT double-count
    day2.loc[3, "high"] = 20013.0
    day2.loc[3, "close"] = 20002.0

    bars = pd.concat([day1, day2], ignore_index=True)
    events = detect_symbol_events(bars, "US100", cooldown_bars=15, enable_failed_breakout=False)

    assert len(events) == 1
    assert events[0].code == "HIGH_SWEEP_REJECT"
    assert events[0].level_type == "PDH"
    assert events[0].event_time == day2.loc[2, "timestamp"]
    assert events[0].extreme_price == pytest.approx(20012.0)


def test_breakout_failure_detection_and_window_expiry():
    day1 = _make_m1_day("2026-01-05", base_price=40000.0, count=25, range_size=20.0)
    # Day 1 PDH = 40010.2
    day2 = _make_m1_day("2026-01-06", base_price=40000.0, count=25, range_size=6.0)

    # Bar 2 closes decisively above PDH (breakout close)
    day2.loc[2, "high"] = 40020.0
    day2.loc[2, "close"] = 40018.0
    # Bar 3 and 4 hold above PDH
    day2.loc[3, "high"] = 40022.0
    day2.loc[3, "close"] = 40016.0
    day2.loc[4, "high"] = 40019.0
    day2.loc[4, "close"] = 40015.0
    # Bar 5 closes back inside PDH (within 5-bar failure window)
    day2.loc[5, "close"] = 40008.0

    bars = pd.concat([day1, day2], ignore_index=True)
    events = detect_symbol_events(
        bars,
        "US30",
        failure_window_bars=5,
        enable_sweep_reject=False,
        enable_failed_breakout=True,
    )

    assert len(events) == 1
    assert events[0].code == "FAILED_BREAKOUT_HIGH"
    assert events[0].event_time == day2.loc[5, "timestamp"]
    assert events[0].extreme_price == pytest.approx(40022.0)


def test_session_levels_freeze_only_after_session_completes_no_lookahead():
    # Build bars spanning 08:00..18:00 UTC on one day (London 08-17)
    ts = pd.date_range("2026-01-05 08:00", periods=600, freq="1min", tz="UTC")
    bars = pd.DataFrame({
        "timestamp": ts,
        "open": 2600.0,
        "high": 2601.0,
        "low": 2599.0,
        "close": 2600.0,
    })
    # Spike inside London at 10:00 UTC -> creates London High = 2620.0
    idx_1000 = 120
    bars.loc[idx_1000, "high"] = 2620.0
    # At 11:00 UTC (session STILL active), sweeping 2620 must NOT emit SESSION_H event yet
    idx_1100 = 180
    bars.loc[idx_1100, "high"] = 2625.0
    bars.loc[idx_1100, "close"] = 2615.0
    # At 17:00 UTC session completes (available_time=17:00, Session H = 2625.0)
    # At 17:05 UTC (after completion), sweeping 2625 and closing <= 2625 SHOULD trigger SESSION_H sweep
    idx_1705 = 545
    bars.loc[idx_1705, "high"] = 2630.0
    bars.loc[idx_1705, "close"] = 2618.0

    events = detect_symbol_events(
        bars,
        "XAUUSD",
        include_session=True,
        session_start_hour=8,
        session_end_hour=17,
        enable_failed_breakout=False,
    )
    sess_events = [e for e in events if e.level_type == "SESSION_H"]
    assert len(sess_events) == 1
    assert sess_events[0].event_time == bars.loc[idx_1705, "timestamp"]
    assert sess_events[0].level_price == pytest.approx(2625.0)


def test_cross_market_matcher_blocks_same_minute_spike_and_matches_causal_lag():
    day1_l = _make_m1_day("2026-01-05", base_price=20000.0, count=20, range_size=8.0)
    day2_l = _make_m1_day("2026-01-06", base_price=20000.0, count=40, range_size=4.0)
    # Leader (US100) sweeps PDH at 00:05
    day2_l.loc[5, "high"] = 20012.0
    day2_l.loc[5, "close"] = 20001.0

    day1_f = _make_m1_day("2026-01-05", base_price=40000.0, count=20, range_size=10.0)
    day2_f = _make_m1_day("2026-01-06", base_price=40000.0, count=40, range_size=6.0)
    # Follower (US30) has a same-minute sweep at 00:05 (blocked by min_lag=1) AND a delayed sweep at 00:25 (20 min lag)
    day2_f.loc[5, "high"] = 40015.0
    day2_f.loc[5, "close"] = 40001.0
    day2_f.loc[25, "high"] = 40018.0
    day2_f.loc[25, "close"] = 40002.0

    l_events = detect_symbol_events(pd.concat([day1_l, day2_l], ignore_index=True), "US100")
    f_events = detect_symbol_events(pd.concat([day1_f, day2_f], ignore_index=True), "US30")

    matches = match_leader_follower_events(
        l_events,
        f_events,
        min_lag_minutes=1,
        max_lag_minutes=30,
        require_same_level_group=True,
        same_side=True,
    )

    assert len(matches) == 1
    assert matches[0].lag_minutes == pytest.approx(20.0)
    assert matches[0].trade_direction == -1  # high-side contagion => SELL follower


def test_fvg_invalidation_lifecycle_emits_event_on_close_beyond_far_edge():
    ts = pd.date_range("2026-01-06 00:00", periods=30, freq="1min", tz="UTC")
    df = pd.DataFrame({
        "timestamp": ts,
        "open": 30.0,
        "high": 30.2,
        "low": 29.8,
        "close": 30.0,
    })
    # Build bullish 3-candle FVG around bar 18..20: c1=18 (high=30.2), c2=19 (impulse), c3=20 (low=31.0)
    df.loc[18, ["open", "high", "low", "close"]] = [30.0, 30.2, 29.9, 30.1]
    df.loc[19, ["open", "high", "low", "close"]] = [30.1, 31.5, 30.1, 31.4]
    df.loc[20, ["open", "high", "low", "close"]] = [31.4, 31.8, 31.0, 31.6]
    # Bars 21-22 pull back into/above FVG without invalidating c1.high (30.2)
    df.loc[21, ["open", "high", "low", "close"]] = [31.5, 31.6, 30.9, 31.2]
    df.loc[22, ["open", "high", "low", "close"]] = [31.2, 31.3, 30.8, 31.0]
    # Close decisively below c1.high (30.2) at bar 23 -> invalidates bullish FVG
    df.loc[23, ["open", "high", "low", "close"]] = [30.8, 30.9, 29.8, 29.9]

    events = detect_symbol_events(
        df,
        "XAGUSD",
        enable_sweep_reject=False,
        enable_failed_breakout=False,
        enable_fvg_invalidation=True,
        min_fvg_atr=0.25,
    )
    assert len(events) == 1
    assert events[0].code == "FVG_INVALIDATED_BEAR"
    assert events[0].event_time == ts[23]


def test_blueprint_csv_summary_calculates_section_11_statistics(tmp_path):
    csv_path = tmp_path / "intermarket_events_US30.csv"
    pd.DataFrame([
        {"record_type": "LEADER_EVENT", "event_id": 1, "lead_lag_min": 0.0},
        {"record_type": "LEADER_EVENT", "event_id": 2, "lead_lag_min": 0.0},
        {"record_type": "LEADER_EVENT", "event_id": 3, "lead_lag_min": 0.0},
        {"record_type": "LEADER_EVENT", "event_id": 4, "lead_lag_min": 0.0},
        {"record_type": "MATCHED_SIGNAL", "event_id": 1, "lead_lag_min": 8.0},
        {"record_type": "MATCHED_SIGNAL", "event_id": 3, "lead_lag_min": 16.0},
    ]).to_csv(csv_path, index=False)

    summary = summarize_blueprint_event_csv(
        str(csv_path),
        total_eligible_windows=100,
        baseline_follower_events=20,
    )
    assert summary["leader_events"] == 4
    assert summary["matched_signals"] == 2
    assert summary["conditional_probability"] == pytest.approx(0.50)
    assert summary["baseline_probability"] == pytest.approx(0.20)
    assert summary["risk_difference"] == pytest.approx(0.30)
    assert summary["median_lag_minutes"] == pytest.approx(12.0)

