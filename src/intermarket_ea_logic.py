"""Reference rules and synthetic verification utilities for Intermarket_Liquidity_EA.mq5.

Implements the mechanical Blueprint definitions (PDH/PDL, completed session H/L,
sweep & rejection, breakout failure, FVG invalidation, anti-double-counting cooldown,
and causal leader->follower lead-lag matching) so behavior can be tested deterministically
offline alongside MT5 Strategy Tester runs.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Literal

import numpy as np
import pandas as pd


LevelType = Literal["PDH", "PDL", "SESSION_H", "SESSION_L", "FVG_BULL", "FVG_BEAR"]
EventCode = Literal[
    "HIGH_SWEEP_REJECT",
    "LOW_SWEEP_REJECT",
    "FAILED_BREAKOUT_HIGH",
    "FAILED_BREAKOUT_LOW",
    "FVG_INVALIDATED_BEAR",
    "FVG_INVALIDATED_BULL",
]


@dataclass
class LevelState:
    level_type: LevelType
    side: int  # +1 resistance/high, -1 support/low
    price: float | None = None
    available_time: pd.Timestamp | None = None
    period_key: pd.Timestamp | None = None
    breakout_active: bool = False
    bars_since_breakout: int = 0
    breakout_extreme: float | None = None
    cooldown_until: pd.Timestamp | None = None


@dataclass
class FvgZone:
    direction: int  # +1 bullish, -1 bearish
    top: float
    bottom: float
    born_time: pd.Timestamp
    age_bars: int = 0
    active: bool = True


@dataclass(frozen=True)
class DetectedEvent:
    symbol: str
    event_time: pd.Timestamp
    code: EventCode
    level_type: LevelType
    side: int
    level_price: float
    extreme_price: float


@dataclass(frozen=True)
class MatchedSignal:
    leader_event: DetectedEvent
    follower_event: DetectedEvent
    lag_minutes: float
    trade_direction: int  # +1 BUY, -1 SELL


def _level_group(level_type: LevelType) -> str:
    if level_type in ("PDH", "PDL"):
        return "PD"
    if level_type in ("SESSION_H", "SESSION_L"):
        return "SESSION"
    return "FVG"


def compute_wilder_atr(bars: pd.DataFrame, period: int = 14) -> pd.Series:
    """Compute causal Wilder ATR; row i uses bar i TR, so prior_atr is shift(1)."""
    high = bars["high"].astype(float)
    low = bars["low"].astype(float)
    prev_close = bars["close"].astype(float).shift(1)
    tr = pd.concat(
        [
            high - low,
            (high - prev_close).abs(),
            (low - prev_close).abs(),
        ],
        axis=1,
    ).max(axis=1)

    atr = pd.Series(np.nan, index=bars.index, dtype=float)
    if len(bars) < period:
        return atr
    seed = float(tr.iloc[:period].mean())
    atr.iloc[period - 1] = seed
    prev = seed
    for i in range(period, len(bars)):
        prev = (prev * (period - 1) + float(tr.iloc[i])) / period
        atr.iloc[i] = prev
    return atr


def _in_hour_window(hour: int, start_hour: int, end_hour: int) -> bool:
    if start_hour < end_hour:
        return start_hour <= hour < end_hour
    if start_hour > end_hour:
        return hour >= start_hour or hour < end_hour
    return True


def detect_symbol_events(
    bars: pd.DataFrame,
    symbol: str,
    *,
    atr_period: int = 14,
    sweep_tolerance_atr: float = 0.05,
    min_sweep_points: float = 0.0,
    breakout_buffer_atr: float = 0.10,
    failure_window_bars: int = 5,
    cooldown_bars: int = 15,
    include_session: bool = False,
    session_start_hour: int = 8,
    session_end_hour: int = 17,
    enable_sweep_reject: bool = True,
    enable_failed_breakout: bool = True,
    enable_fvg_invalidation: bool = False,
    min_fvg_atr: float = 0.25,
    fvg_max_age_bars: int = 120,
) -> list[DetectedEvent]:
    """Detect causal mechanical Blueprint events on completed M1 bars."""
    required = {"timestamp", "open", "high", "low", "close"}
    if missing := required - set(bars.columns):
        raise ValueError(f"Missing columns: {sorted(missing)}")

    df = bars.copy()
    df["timestamp"] = pd.to_datetime(df["timestamp"], utc=True)
    df = df.sort_values("timestamp", kind="stable").reset_index(drop=True)
    atr_series = compute_wilder_atr(df, period=atr_period)

    pdh = LevelState("PDH", 1)
    pdl = LevelState("PDL", -1)
    sess_h = LevelState("SESSION_H", 1)
    sess_l = LevelState("SESSION_L", -1)

    cur_day: pd.Timestamp | None = None
    cur_day_hi = -np.inf
    cur_day_lo = np.inf

    in_sess = False
    cur_sess_hi = -np.inf
    cur_sess_lo = np.inf
    cur_sess_valid = False

    fvgs: list[FvgZone] = []
    events: list[DetectedEvent] = []
    cooldown_delta = pd.Timedelta(minutes=cooldown_bars)

    for i in range(len(df)):
        row = df.iloc[i]
        t: pd.Timestamp = row["timestamp"]
        hi = float(row["high"])
        lo = float(row["low"])
        cl = float(row["close"])

        # Freeze completed previous-day high/low only when a new calendar day starts
        day_start = t.floor("D")
        if cur_day is None:
            cur_day = day_start
            cur_day_hi = hi
            cur_day_lo = lo
        elif day_start > cur_day:
            pdh = LevelState("PDH", 1, price=cur_day_hi, available_time=day_start, period_key=cur_day)
            pdl = LevelState("PDL", -1, price=cur_day_lo, available_time=day_start, period_key=cur_day)
            cur_day = day_start
            cur_day_hi = hi
            cur_day_lo = lo
        else:
            cur_day_hi = max(cur_day_hi, hi)
            cur_day_lo = min(cur_day_lo, lo)

        # Freeze completed session high/low only after session exits
        if include_session:
            active_now = _in_hour_window(t.hour, session_start_hour, session_end_hour)
            if active_now:
                if not in_sess:
                    in_sess = True
                    cur_sess_hi = hi
                    cur_sess_lo = lo
                    cur_sess_valid = True
                else:
                    cur_sess_hi = max(cur_sess_hi, hi)
                    cur_sess_lo = min(cur_sess_lo, lo)
            else:
                if in_sess and cur_sess_valid:
                    sess_h = LevelState("SESSION_H", 1, price=cur_sess_hi, available_time=t, period_key=t)
                    sess_l = LevelState("SESSION_L", -1, price=cur_sess_lo, available_time=t, period_key=t)
                    cur_sess_valid = False
                in_sess = False

        prior_atr = float(atr_series.iloc[i - 1]) if i > 0 and pd.notna(atr_series.iloc[i - 1]) else np.nan
        if not np.isfinite(prior_atr) or prior_atr <= 0.0:
            continue

        if enable_fvg_invalidation and i >= 2:
            surviving: list[FvgZone] = []
            for z in fvgs:
                z.age_bars += 1
                if z.age_bars > fvg_max_age_bars:
                    continue
                if z.direction == 1 and cl < z.bottom:
                    events.append(DetectedEvent(symbol, t, "FVG_INVALIDATED_BEAR", "FVG_BULL", 1, z.bottom, hi))
                    continue
                if z.direction == -1 and cl > z.top:
                    events.append(DetectedEvent(symbol, t, "FVG_INVALIDATED_BULL", "FVG_BEAR", -1, z.top, lo))
                    continue
                surviving.append(z)
            fvgs = surviving

            c1 = df.iloc[i - 2]
            c3 = row
            min_gap = min_fvg_atr * prior_atr
            if float(c3["low"]) > float(c1["high"]) and (float(c3["low"]) - float(c1["high"])) >= min_gap:
                fvgs.append(FvgZone(1, float(c3["low"]), float(c1["high"]), t))
            elif float(c3["high"]) < float(c1["low"]) and (float(c1["low"]) - float(c3["high"])) >= min_gap:
                fvgs.append(FvgZone(-1, float(c1["low"]), float(c3["high"]), t))

        tol = max(sweep_tolerance_atr * prior_atr, min_sweep_points)
        buf = breakout_buffer_atr * prior_atr

        tracked = [pdh, pdl] + ([sess_h, sess_l] if include_session else [])
        emitted_this_bar = False
        for lvl in tracked:
            if lvl.price is None or lvl.available_time is None or t <= lvl.available_time:
                continue

            if lvl.breakout_active:
                lvl.bars_since_breakout += 1
                if lvl.side == 1:
                    lvl.breakout_extreme = max(float(lvl.breakout_extreme), hi)
                    failed = cl <= lvl.price
                else:
                    lvl.breakout_extreme = min(float(lvl.breakout_extreme), lo)
                    failed = cl >= lvl.price

                if failed and lvl.bars_since_breakout <= failure_window_bars:
                    lvl.breakout_active = False
                    lvl.cooldown_until = t + cooldown_delta
                    if enable_failed_breakout and not emitted_this_bar:
                        code: EventCode = "FAILED_BREAKOUT_HIGH" if lvl.side == 1 else "FAILED_BREAKOUT_LOW"
                        events.append(
                            DetectedEvent(symbol, t, code, lvl.level_type, lvl.side, lvl.price, float(lvl.breakout_extreme))
                        )
                        emitted_this_bar = True
                    continue
                if lvl.bars_since_breakout > failure_window_bars:
                    lvl.breakout_active = False
                    lvl.cooldown_until = t + cooldown_delta
                continue

            if lvl.cooldown_until is not None and t <= lvl.cooldown_until:
                continue

            sweep_reject = (hi >= lvl.price + tol and cl <= lvl.price) if lvl.side == 1 else (
                lo <= lvl.price - tol and cl >= lvl.price
            )
            if sweep_reject:
                lvl.cooldown_until = t + cooldown_delta
                if enable_sweep_reject and not emitted_this_bar:
                    code = "HIGH_SWEEP_REJECT" if lvl.side == 1 else "LOW_SWEEP_REJECT"
                    ext = hi if lvl.side == 1 else lo
                    events.append(DetectedEvent(symbol, t, code, lvl.level_type, lvl.side, lvl.price, ext))
                    emitted_this_bar = True
                continue

            brk_close = (cl >= lvl.price + buf) if lvl.side == 1 else (cl <= lvl.price - buf)
            if brk_close:
                lvl.breakout_active = True
                lvl.bars_since_breakout = 0
                lvl.breakout_extreme = hi if lvl.side == 1 else lo

    return events


def match_leader_follower_events(
    leader_events: list[DetectedEvent],
    follower_events: list[DetectedEvent],
    *,
    min_lag_minutes: int = 1,
    max_lag_minutes: int = 30,
    require_same_level_group: bool = True,
    same_side: bool = True,
    consume_on_match: bool = True,
) -> list[MatchedSignal]:
    """Pair leader events with strictly subsequent follower events within [min_lag, max_lag]."""
    active_watches = list(leader_events)
    consumed: set[int] = set()
    matches: list[MatchedSignal] = []

    for f_ev in follower_events:
        expected_leader_side = f_ev.side if same_side else -f_ev.side
        best_idx = None
        best_time = None
        best_lag = 0.0

        for idx, l_ev in enumerate(active_watches):
            if idx in consumed:
                continue
            if l_ev.side != expected_leader_side:
                continue
            if require_same_level_group and _level_group(l_ev.level_type) != _level_group(f_ev.level_type):
                continue
            lag_min = (f_ev.event_time - l_ev.event_time).total_seconds() / 60.0
            if lag_min < min_lag_minutes or lag_min > max_lag_minutes:
                continue
            if best_time is None or l_ev.event_time > best_time:
                best_idx = idx
                best_time = l_ev.event_time
                best_lag = lag_min

        if best_idx is not None:
            if consume_on_match:
                consumed.add(best_idx)
            trade_dir = -1 if f_ev.side == 1 else 1
            matches.append(MatchedSignal(active_watches[best_idx], f_ev, best_lag, trade_dir))

    return matches


def summarize_blueprint_event_csv(csv_path: str | bytes, *, total_eligible_windows: int | None = None, baseline_follower_events: int | None = None) -> dict[str, float | int | None]:
    """Summarize Blueprint Section 11 metrics from an EA-exported intermarket_events_*.csv."""
    df = pd.read_csv(csv_path)
    if df.empty:
        return {
            "leader_events": 0,
            "matched_signals": 0,
            "conditional_probability": None,
            "baseline_probability": None,
            "risk_difference": None,
            "median_lag_minutes": None,
            "p25_lag_minutes": None,
            "p75_lag_minutes": None,
        }
    leader_n = int((df["record_type"] == "LEADER_EVENT").sum())
    matched = df.loc[df["record_type"] == "MATCHED_SIGNAL"].copy()
    matched_n = int(len(matched))
    cond_p = (matched_n / leader_n) if leader_n > 0 else None

    base_p = None
    risk_diff = None
    if total_eligible_windows and total_eligible_windows > 0 and baseline_follower_events is not None:
        base_p = baseline_follower_events / total_eligible_windows
        if cond_p is not None:
            risk_diff = cond_p - base_p

    lags = pd.to_numeric(matched["lead_lag_min"], errors="coerce").dropna() if not matched.empty else pd.Series(dtype=float)
    return {
        "leader_events": leader_n,
        "matched_signals": matched_n,
        "conditional_probability": cond_p,
        "baseline_probability": base_p,
        "risk_difference": risk_diff,
        "median_lag_minutes": float(lags.median()) if len(lags) else None,
        "p25_lag_minutes": float(lags.quantile(0.25)) if len(lags) else None,
        "p75_lag_minutes": float(lags.quantile(0.75)) if len(lags) else None,
    }

