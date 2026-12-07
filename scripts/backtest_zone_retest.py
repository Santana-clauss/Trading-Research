"""Causal exploratory backtest for the XAU/USD structure-zone strategy."""
from __future__ import annotations

import argparse
import json
import math
from pathlib import Path
from zoneinfo import ZoneInfo

import numpy as np
import pandas as pd


ROOT = Path(__file__).resolve().parents[1]
DEFAULT_DATA = ROOT / "data" / "raw" / "yahoo_GC_F_15m_20261111T093701Z_a8cdfa78_normalized.csv"
OUTPUT_DIR = ROOT / "results"


def _wilder_rma(values: pd.Series, length: int) -> pd.Series:
    source = values.to_numpy(dtype=float)
    result = np.full(len(source), np.nan)
    valid_indices = np.flatnonzero(np.isfinite(source))
    if len(valid_indices) < length:
        return pd.Series(result, index=values.index)
    seed_indices = valid_indices[:length]
    seed_index = seed_indices[-1]
    result[seed_index] = source[seed_indices].mean()
    previous = result[seed_index]
    for index in valid_indices[length:]:
        previous = (previous * (length - 1) + source[index]) / length
        result[index] = previous
    return pd.Series(result, index=values.index)


def _round_tick(price: float, tick_size: float, round_down: bool) -> float:
    scaled = price / tick_size
    ticks = math.floor(scaled + 1e-9) if round_down else math.ceil(scaled - 1e-9)
    return ticks * tick_size


def load_bars(path: Path) -> pd.DataFrame:
    data = pd.read_csv(path)
    if "timestamp" not in data:
        raise ValueError("Input must contain a timestamp column.")
    data["timestamp"] = pd.to_datetime(data["timestamp"], utc=True, errors="coerce")
    required = ["open", "high", "low", "close"]
    missing = set(required) - set(data.columns)
    if missing:
        raise ValueError(f"Input is missing OHLC columns: {sorted(missing)}")
    for column in required:
        data[column] = pd.to_numeric(data[column], errors="coerce")
    if data["timestamp"].isna().any():
        raise ValueError(f"Input contains {int(data['timestamp'].isna().sum())} invalid timestamps.")
    input_rows = len(data)
    missing_ohlc_rows = int(data[required].isna().any(axis=1).sum())
    data = data.dropna(subset=required).sort_values("timestamp")
    duplicate_rows = int(data["timestamp"].duplicated(keep="last").sum())
    data = data.drop_duplicates("timestamp", keep="last").reset_index(drop=True)
    invalid_geometry = (
        (data["high"] < data[["open", "close"]].max(axis=1))
        | (data["low"] > data[["open", "close"]].min(axis=1))
        | (data["high"] < data["low"])
    )
    if invalid_geometry.any():
        raise ValueError(
            f"Input contains {int(invalid_geometry.sum())} non-null bars with invalid OHLC geometry."
        )
    data.attrs["data_quality"] = {
        "input_rows": input_rows,
        "missing_ohlc_rows": missing_ohlc_rows,
        "duplicate_timestamp_rows": duplicate_rows,
        "usable_ohlc_rows": len(data),
        "missing_ohlc_percent": round(100 * missing_ohlc_rows / max(1, input_rows), 2),
    }
    if len(data) < 500:
        raise ValueError(f"Need at least 500 valid bars; found {len(data)}.")
    return data


def add_features(data: pd.DataFrame) -> pd.DataFrame:
    result = data.copy()
    previous_close = result["close"].shift()
    true_range = pd.concat(
        [
            result["high"] - result["low"],
            (result["high"] - previous_close).abs(),
            (result["low"] - previous_close).abs(),
        ],
        axis=1,
    ).max(axis=1)
    result["atr"] = _wilder_rma(true_range, 14)
    result["prior_atr"] = result["atr"].shift()
    result["ema50"] = result["close"].ewm(span=50, adjust=False).mean()
    result["ema200"] = result["close"].ewm(span=200, adjust=False).mean()

    up = result["high"].diff()
    down = -result["low"].diff()
    plus_dm = up.where((up > down) & (up > 0), 0.0).where(up.notna())
    minus_dm = down.where((down > up) & (down > 0), 0.0).where(down.notna())
    smoothed_tr = _wilder_rma(true_range, 14)
    plus_di = 100 * _wilder_rma(plus_dm, 14) / smoothed_tr
    minus_di = 100 * _wilder_rma(minus_dm, 14) / smoothed_tr
    dx = 100 * (plus_di - minus_di).abs() / (plus_di + minus_di).replace(0, np.nan)
    result["adx"] = _wilder_rma(dx, 14)
    return result


def add_structure(data: pd.DataFrame, left: int = 2, right: int = 2) -> pd.DataFrame:
    """Mark each pivot only on its right-confirmation bar."""
    result = data.copy()
    highs = result["high"].to_numpy()
    lows = result["low"].to_numpy()
    closes = result["close"].to_numpy()
    n = len(result)
    events = np.zeros(n, dtype=np.int8)
    swing_high = np.full(n, np.nan)
    swing_low = np.full(n, np.nan)
    current_high = current_low = np.nan
    high_used = low_used = False
    direction = 0

    for i in range(n):
        up = not np.isnan(current_high) and not high_used and closes[i] > current_high
        down = not np.isnan(current_low) and not low_used and closes[i] < current_low
        if up and not down:
            events[i] = 2 if direction == -1 else 1
            direction = 1
            high_used = True
        elif down and not up:
            events[i] = -2 if direction == 1 else -1
            direction = -1
            low_used = True

        pivot_index = i - right
        if pivot_index >= left:
            window_start = pivot_index - left
            high_window = highs[window_start : i + 1]
            low_window = lows[window_start : i + 1]
            if highs[pivot_index] == high_window.max() and np.count_nonzero(high_window == highs[pivot_index]) == 1:
                current_high = highs[pivot_index]
                high_used = False
            if lows[pivot_index] == low_window.min() and np.count_nonzero(low_window == lows[pivot_index]) == 1:
                current_low = lows[pivot_index]
                low_used = False
        swing_high[i] = current_high
        swing_low[i] = current_low

    result["structure_event"] = events
    result["swing_high"] = swing_high
    result["swing_low"] = swing_low
    return result


def london_ny_session(timestamps: pd.Series) -> np.ndarray:
    """Union of 08:00-17:00 London and New York local time, including DST."""
    london = timestamps.dt.tz_convert(ZoneInfo("Europe/London"))
    new_york = timestamps.dt.tz_convert(ZoneInfo("America/New_York"))

    def in_hours(local: pd.Series) -> pd.Series:
        minutes = local.dt.hour * 60 + local.dt.minute
        return (minutes >= 8 * 60) & (minutes < 17 * 60)

    return (in_hours(london) | in_hours(new_york)).to_numpy()


def _new_zone(data: pd.DataFrame, index: int, direction: int, lookback: int) -> dict | None:
    start = max(0, index - lookback)
    for base_index in range(index - 1, start - 1, -1):
        candle_open = data.at[base_index, "open"]
        candle_close = data.at[base_index, "close"]
        opposing = candle_close < candle_open if direction == 1 else candle_close > candle_open
        if opposing:
            top = float(data.at[base_index, "high"])
            bottom = float(data.at[base_index, "low"])
            departed = data.at[index, "close"] > top if direction == 1 else data.at[index, "close"] < bottom
            if top > bottom and departed:
                return {
                    "top": top,
                    "bottom": bottom,
                    "direction": direction,
                    "born": index,
                    "active": True,
                    "inside": False,
                    "touch_bar": None,
                    "signaled": False,
                }
            return None
    return None


def _is_rejection(data: pd.DataFrame, index: int, direction: int, zone: dict) -> bool:
    open_price = float(data.at[index, "open"])
    high = float(data.at[index, "high"])
    low = float(data.at[index, "low"])
    close = float(data.at[index, "close"])
    width = high - low
    if width <= 0:
        return False
    if direction == 1:
        lower_wick = min(open_price, close) - low
        return (close > open_price and lower_wick >= 0.35 * width and close >= low + 0.65 * width) or (
            close > zone["top"] and close > open_price
        )
    upper_wick = high - max(open_price, close)
    return (close < open_price and upper_wick >= 0.35 * width and close <= low + 0.35 * width) or (
        close < zone["bottom"] and close < open_price
    )


def _session_mask(data: pd.DataFrame) -> np.ndarray:
    return london_ny_session(data["timestamp"])


FILTERS = {
    "price_action": (False, False, False),
    "trend": (True, False, False),
    "adx_only": (False, True, False),
    "session_only": (False, False, True),
    "trend_adx": (True, True, False),
    "adx_london_ny": (False, True, True),
    "trend_adx_london_ny": (True, True, True),
}


def run_backtest(
    data: pd.DataFrame,
    filter_name: str,
    target_r: float,
    *,
    signal_log: list[dict] | None = None,
    terminal_state: dict | None = None,
    stop_atr: float = 0.15,
    max_hold_bars: int = 32,
    confirmation_bars: int = 2,
    displacement_atr: float = 0.7,
    adx_minimum: float = 18.0,
    slippage_ticks: float = 2.0,
    tick_size: float = 0.1,
    commission_percent: float = 0.002,
) -> list[dict]:
    """Simulate next-open entries; ambiguous same-bar stop/target resolves to stop."""
    if filter_name not in FILTERS:
        raise ValueError(f"Unknown filter preset: {filter_name}")
    if target_r <= 0 or max_hold_bars < 1:
        raise ValueError("target_r and max_hold_bars must be positive.")
    use_trend, use_adx, use_session = FILTERS[filter_name]
    session = _session_mask(data) if use_session else np.ones(len(data), dtype=bool)
    zones: list[dict] = []
    trades: list[dict] = []
    pending: dict | None = None
    position: dict | None = None
    last_signal_index = -10_000
    cooldown_bars = 3
    slip = slippage_ticks * tick_size

    for i in range(len(data)):
        row = data.iloc[i]
        exited_this_bar = False

        if pending is not None and i == pending["signal_bar"] + 1:
            direction = pending["direction"]
            fill = float(row["open"]) + direction * slip
            position = {**pending, "entry": fill, "entry_bar": i}
            pending = None

        if position is not None:
            direction = position["direction"]
            stop_hit = row["low"] <= position["stop"] if direction == 1 else row["high"] >= position["stop"]
            target_hit = row["high"] >= position["target"] if direction == 1 else row["low"] <= position["target"]
            stop_gap = row["open"] <= position["stop"] if direction == 1 else row["open"] >= position["stop"]
            target_gap = row["open"] >= position["target"] if direction == 1 else row["open"] <= position["target"]
            exit_price = None
            outcome = ""
            if stop_hit and (target_hit or stop_hit):
                exit_price = float(row["open"]) - direction * slip if stop_gap else position["stop"] - direction * slip
                outcome = "stop"
            elif target_hit:
                exit_price = position["target"] if not target_gap else float(row["open"])
                outcome = "target"
            elif i - position["entry_bar"] >= max_hold_bars:
                exit_price = float(row["close"]) - direction * slip
                outcome = "time"

            if exit_price is not None:
                commission_rate = commission_percent / 100.0
                fees = (position["entry"] + exit_price) * commission_rate
                gross = direction * (exit_price - position["entry"])
                net_r = (gross - fees) / position["planned_risk"]
                trades.append(
                    {
                        "filter": filter_name,
                        "target_r": target_r,
                        "direction": "BUY" if direction == 1 else "SELL",
                        "signal_time": data.at[position["signal_bar"], "timestamp"],
                        "entry_time": data.at[position["entry_bar"], "timestamp"],
                        "exit_time": row["timestamp"],
                        "signal_close": position["signal_close"],
                        "entry": position["entry"],
                        "stop": position["stop"],
                        "target": position["target"],
                        "exit": exit_price,
                        "outcome": outcome,
                        "planned_risk": position["planned_risk"],
                        "net_r": net_r,
                        "hold_minutes": (
                            row["timestamp"] - data.at[position["entry_bar"], "timestamp"]
                        ).total_seconds()
                        / 60,
                        "zone_top": position["zone_top"],
                        "zone_bottom": position["zone_bottom"],
                    }
                )
                position = None
                exited_this_bar = True

        # Existing zones are processed before today's new BOS zone.
        close = float(row["close"])
        high = float(row["high"])
        low = float(row["low"])
        atr = row["prior_atr"]
        if not pd.isna(atr) and atr > 0:
            for zone in zones:
                if not zone["active"]:
                    continue
                age = i - zone["born"]
                broken = close < zone["bottom"] if zone["direction"] == 1 else close > zone["top"]
                if broken or age > 96:
                    zone["active"] = False
                    continue
                overlap = i > zone["born"] and high >= zone["bottom"] and low <= zone["top"]
                new_visit = overlap and not zone["inside"]
                if new_visit and zone["touch_bar"] is None:
                    zone["touch_bar"] = i
                zone["inside"] = overlap

            event = int(row["structure_event"])
            direction = 1 if event > 0 else -1 if event < 0 else 0
            body = abs(close - float(row["open"]))
            same_direction = direction == 1 and close > row["open"] or direction == -1 and close < row["open"]
            if (
                direction
                and same_direction
                and body >= displacement_atr * atr
            ):
                zone = _new_zone(data, i, direction, 20)
                if zone is not None:
                    zones.append(zone)

            can_signal = (
                position is None
                and pending is None
                and not exited_this_bar
                and session[i]
                and i - last_signal_index >= cooldown_bars
                and np.isfinite(row["ema50"])
                and np.isfinite(row["ema200"])
                and np.isfinite(row["adx"])
            )
            if can_signal:
                for zone in reversed(zones):
                    if not zone["active"] or zone["signaled"] or zone["touch_bar"] is None:
                        continue
                    direction = zone["direction"]
                    age = i - zone["touch_bar"]
                    if not 0 <= age <= confirmation_bars or not _is_rejection(data, i, direction, zone):
                        continue
                    trend_ok = close > row["ema50"] > row["ema200"] if direction == 1 else close < row["ema50"] < row["ema200"]
                    if use_trend and not trend_ok:
                        continue
                    if use_adx and row["adx"] < adx_minimum:
                        continue

                    reference_entry = close
                    raw_stop = zone["bottom"] - atr * stop_atr if direction == 1 else zone["top"] + atr * stop_atr
                    stop = _round_tick(raw_stop, tick_size, round_down=direction == 1)
                    risk = direction * (reference_entry - stop)
                    stop_untouched = low > stop if direction == 1 else high < stop
                    if risk <= 2 * slip or not stop_untouched:
                        continue
                    raw_target = reference_entry + direction * risk * target_r
                    target = _round_tick(raw_target, tick_size, round_down=direction == 1)
                    zone["signaled"] = True
                    last_signal_index = i
                    pending = {
                        "signal_bar": i,
                        "direction": direction,
                        "signal_close": reference_entry,
                        "stop": stop,
                        "target": target,
                        "planned_risk": risk,
                        "zone_top": zone["top"],
                        "zone_bottom": zone["bottom"],
                    }
                    if signal_log is not None:
                        signal_log.append(
                            {
                                "signal_time": data.at[i, "timestamp"],
                                "direction": "BUY" if direction == 1 else "SELL",
                            }
                        )
                    break

    if terminal_state is not None:
        terminal_state.update(
            {
                "open_position_at_end": position is not None,
                "pending_entry_at_end": pending is not None,
            }
        )
    return trades


def _metrics(
    trades: pd.DataFrame,
    timestamps: pd.Series,
    signal_times: pd.Series | None = None,
) -> dict:
    timestamps = pd.Series(timestamps).dropna()
    signal_times = pd.Series(signal_times if signal_times is not None else [], dtype="datetime64[ns, UTC]")
    signal_times = signal_times.dropna().sort_values()
    first_day = timestamps.min().floor("D") if len(timestamps) else None
    last_day = timestamps.max().floor("D") if len(timestamps) else None
    calendar_days = max(1, (last_day - first_day).days + 1) if len(timestamps) else 0
    active_days = signal_times.dt.floor("D").drop_duplicates()
    all_days = pd.date_range(first_day, last_day, freq="D", tz="UTC") if calendar_days else []
    zero_days_pct = (
        100 * (len(all_days) - len(active_days)) / len(all_days)
        if len(all_days)
        else None
    )
    signal_gaps = signal_times.diff().dt.total_seconds().dropna() / 3600
    current_wait = (
        (timestamps.max() - signal_times.iloc[-1]).total_seconds() / 3600
        if len(timestamps) and len(signal_times)
        else None
    )
    signal_free_gaps = list(signal_gaps)
    if len(timestamps) and len(signal_times):
        signal_free_gaps.extend(
            [
                max(0.0, (signal_times.iloc[0] - timestamps.min()).total_seconds() / 3600),
                max(0.0, current_wait),
            ]
        )
    elif len(timestamps):
        signal_free_gaps.append((timestamps.max() - timestamps.min()).total_seconds() / 3600)
    max_signal_free = max(signal_free_gaps) if signal_free_gaps else None
    if trades.empty:
        return {
            "trades": 0,
            "signals": int(len(signal_times)),
            "win_rate_pct": None,
            "win_rate_95ci_low": None,
            "win_rate_95ci_high": None,
            "profit_factor": None,
            "expectancy_r": None,
            "net_r": 0.0,
            "max_drawdown_r": 0.0,
            "median_signal_gap_hours": round(float(signal_gaps.median()), 2) if len(signal_gaps) else None,
            "p90_signal_gap_hours": round(float(signal_gaps.quantile(0.9)), 2) if len(signal_gaps) else None,
            "max_signal_free_hours": round(float(max_signal_free), 2) if max_signal_free is not None else None,
            "signals_per_30_calendar_days": round(30 * len(signal_times) / calendar_days, 2) if calendar_days else 0.0,
            "zero_signal_days_pct": round(float(zero_days_pct), 2) if zero_days_pct is not None else None,
            "current_wait_hours": round(float(current_wait), 2) if current_wait is not None else None,
            "median_hold_minutes": None,
        }
    results = trades.sort_values("signal_time")
    returns = results["net_r"].astype(float)
    wins = returns[returns > 0]
    losses = returns[returns < 0]
    win_rate = float((returns > 0).mean())
    sample_size = len(returns)
    z_score = 1.96
    ci_denominator = 1 + z_score**2 / sample_size
    ci_center = (win_rate + z_score**2 / (2 * sample_size)) / ci_denominator
    ci_margin = (
        z_score
        * np.sqrt(
            win_rate * (1 - win_rate) / sample_size
            + z_score**2 / (4 * sample_size**2)
        )
        / ci_denominator
    )
    equity = returns.cumsum()
    drawdown = equity - equity.cummax().clip(lower=0)
    return {
        "trades": int(len(results)),
        "signals": int(len(signal_times)),
        "win_rate_pct": round(100 * win_rate, 2),
        "win_rate_95ci_low": round(100 * max(0.0, ci_center - ci_margin), 2),
        "win_rate_95ci_high": round(100 * min(1.0, ci_center + ci_margin), 2),
        "profit_factor": round(wins.sum() / abs(losses.sum()), 3) if len(losses) else None,
        "expectancy_r": round(returns.mean(), 4),
        "net_r": round(returns.sum(), 2),
        "max_drawdown_r": round(float(drawdown.min()), 2),
        "median_signal_gap_hours": round(float(signal_gaps.median()), 2) if len(signal_gaps) else None,
        "p90_signal_gap_hours": round(float(signal_gaps.quantile(0.9)), 2) if len(signal_gaps) else None,
        "max_signal_free_hours": round(float(max_signal_free), 2) if max_signal_free is not None else None,
        "signals_per_30_calendar_days": round(30 * len(signal_times) / calendar_days, 2) if calendar_days else 0.0,
        "zero_signal_days_pct": round(float(zero_days_pct), 2) if zero_days_pct is not None else None,
        "current_wait_hours": round(float(current_wait), 2) if current_wait is not None else None,
        "median_hold_minutes": round(float(results["hold_minutes"].median()), 1),
    }


def run_experiments(data: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame, dict]:
    cut = int(len(data) * 0.70)
    split_time = data.at[cut, "timestamp"]
    summaries = []
    all_trades = []
    terminal_states = {}
    for filter_name in FILTERS:
        for target_r in (1.0, 1.5, 2.0):
            signal_log: list[dict] = []
            final_state: dict = {}
            trades = pd.DataFrame(
                run_backtest(
                    data,
                    filter_name,
                    target_r,
                    signal_log=signal_log,
                    terminal_state=final_state,
                )
            )
            terminal_states[f"{filter_name}_target_{target_r:g}R"] = final_state
            if not trades.empty:
                all_trades.append(trades)
            signals = pd.DataFrame(signal_log)
            signal_times = signals["signal_time"] if not signals.empty else pd.Series(dtype="datetime64[ns, UTC]")
            for period, selected, period_timestamps, period_signals in (
                ("all", trades, data["timestamp"], signal_times),
                (
                    "train_70pct",
                    trades[trades["signal_time"] < split_time] if not trades.empty else trades,
                    data.loc[data["timestamp"] < split_time, "timestamp"],
                    signal_times[signal_times < split_time],
                ),
                (
                    "holdout_30pct",
                    trades[trades["signal_time"] >= split_time] if not trades.empty else trades,
                    data.loc[data["timestamp"] >= split_time, "timestamp"],
                    signal_times[signal_times >= split_time],
                ),
            ):
                summary = _metrics(selected, period_timestamps, period_signals)
                summaries.append(
                    {
                        "filter": filter_name,
                        "target_r": target_r,
                        "period": period,
                        **summary,
                    }
                )
    summary_frame = pd.DataFrame(summaries)
    trade_frame = pd.concat(all_trades, ignore_index=True) if all_trades else pd.DataFrame()
    meta = {
        "input_bars": len(data),
        "data_quality": data.attrs.get("data_quality", {}),
        "terminal_states": terminal_states,
        "first_bar_utc": data["timestamp"].min().isoformat(),
        "last_bar_utc": data["timestamp"].max().isoformat(),
        "holdout_start_utc": split_time.isoformat(),
        "train_fraction": 0.70,
        "holdout_fraction": 0.30,
        "data_note": "Yahoo GC=F futures proxy; not broker XAU/USD; limited ~60-day 15-minute history.",
        "fill_note": "Close signal, next-bar-open entry, 2 ticks adverse slippage each side; ambiguous stop/target bars resolve to stop.",
        "commission_note": "0.002 percent of reference price per side; replace with actual broker contract/feed costs.",
        "strategy_note": "Causal confirmed 2/2 pivots, 0.7 ATR displacement, last opposing candle zone, first retest rejection, fixed bracket, no HTF lookahead.",
        "selection_note": "Fixed filter presets and R targets are descriptive comparisons; selecting a row after review creates multiple-comparison bias.",
    }
    return summary_frame, trade_frame, meta


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, default=DEFAULT_DATA)
    parser.add_argument("--output-dir", type=Path, default=OUTPUT_DIR)
    args = parser.parse_args()
    data = add_structure(add_features(load_bars(args.input)))
    summary, trades, meta = run_experiments(data)
    args.output_dir.mkdir(parents=True, exist_ok=True)
    summary_path = args.output_dir / "zone_retest_backtest_summary.csv"
    trades_path = args.output_dir / "zone_retest_backtest_trades.csv"
    meta_path = args.output_dir / "zone_retest_backtest_metadata.json"
    summary.to_csv(summary_path, index=False)
    trades.to_csv(trades_path, index=False)
    meta_path.write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(meta, indent=2))
    print("\nSummary (holdout rows):")
    if not summary.empty:
        print(
            summary.loc[summary["period"] == "holdout_30pct"]
            .sort_values(["filter", "target_r"])
            .to_string(index=False)
        )
    print(f"\nWrote {summary_path}, {trades_path}, and {meta_path}")


if __name__ == "__main__":
    main()
