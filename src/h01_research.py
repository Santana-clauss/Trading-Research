"""Paper-only implementation of the three H01 entry hypotheses."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Literal

import numpy as np
import pandas as pd

from scripts.backtest_zone_retest import add_features, add_structure, _new_zone


Variant = Literal["A", "B", "C"]
VARIANTS: tuple[Variant, ...] = ("A", "B", "C")
BAR_SIZE = pd.Timedelta(minutes=15)


@dataclass
class Zone:
    top: float
    bottom: float
    direction: int
    born: int
    atr_at_birth: float
    active: bool = True
    touched_at: int | None = None
    confirmation_seen: bool = False
    signaled: bool = False
    order_cancelled: bool = False


def prepare_h01_data(candles: pd.DataFrame) -> pd.DataFrame:
    """Validate UTC M15 candle-open timestamps and add causal H01 features."""
    required = {"timestamp", "open", "high", "low", "close"}
    missing = required - set(candles.columns)
    if missing:
        raise ValueError(f"Missing market columns: {sorted(missing)}")
    data = candles.loc[:, ["timestamp", "open", "high", "low", "close"]].copy()
    data["timestamp"] = pd.to_datetime(data["timestamp"], utc=True, errors="coerce")
    if data["timestamp"].isna().any():
        raise ValueError("Invalid candle timestamp.")
    if data["timestamp"].duplicated().any():
        raise ValueError("Duplicate candle timestamps are not allowed.")
    data = data.sort_values("timestamp", kind="stable").reset_index(drop=True)
    if not (data["timestamp"].eq(data["timestamp"].dt.floor("15min"))).all():
        raise ValueError("Timestamps must label UTC M15 candle opens.")
    intervals = data["timestamp"].diff().dropna()
    if len(intervals) and (
        (intervals < BAR_SIZE).any()
        or (intervals % BAR_SIZE != pd.Timedelta(0)).any()
        or not intervals.eq(BAR_SIZE).any()
    ):
        raise ValueError("Input must contain M15 bars; gaps must be multiples of 15 minutes.")
    for column in ("open", "high", "low", "close"):
        data[column] = pd.to_numeric(data[column], errors="coerce")
    prices = data[["open", "high", "low", "close"]].to_numpy(dtype=float)
    if not np.isfinite(prices).all():
        raise ValueError("OHLC values must be finite.")
    if ((data["high"] < data[["open", "close"]].max(axis=1))
            | (data["low"] > data[["open", "close"]].min(axis=1))
            | (data["high"] < data["low"])).any():
        raise ValueError("Invalid OHLC candle geometry.")
    data = add_features(data)
    data = add_structure(data, left=3, right=3)
    return data


def completed_h1_context(
    m15_candles: pd.DataFrame,
    h1_candles: pd.DataFrame,
) -> pd.DataFrame:
    """Map broker H1 bars to M15 closes only after each H1 bar has completed."""
    required = {"timestamp", "open", "high", "low", "close"}
    if required - set(h1_candles.columns) or "timestamp" not in m15_candles:
        raise ValueError("H1 context needs timestamp and OHLC; M15 needs timestamps.")
    source = h1_candles.loc[:, ["timestamp", "open", "high", "low", "close"]].copy()
    source["timestamp"] = pd.to_datetime(source["timestamp"], utc=True, errors="coerce")
    if source["timestamp"].isna().any():
        raise ValueError("Invalid H1 candle timestamp.")
    if source["timestamp"].duplicated().any():
        raise ValueError("Duplicate H1 candle timestamps are not allowed.")
    source = source.sort_values("timestamp", kind="stable")
    if not source["timestamp"].eq(source["timestamp"].dt.floor("min")).all():
        raise ValueError("H1 timestamps must label candle opens with whole-minute precision.")
    intervals = source["timestamp"].diff().dropna()
    hour = pd.Timedelta(hours=1)
    if len(intervals) and (
        (intervals < hour).any()
        or (intervals % hour != pd.Timedelta(0)).any()
        or not intervals.eq(hour).any()
    ):
        raise ValueError("H1 input must contain hourly bars; gaps must be whole hours.")
    for column in ("open", "high", "low", "close"):
        source[column] = pd.to_numeric(source[column], errors="coerce")
    source_prices = source[["open", "high", "low", "close"]].to_numpy(dtype=float)
    if not np.isfinite(source_prices).all():
        raise ValueError("H1 OHLC values must be finite.")
    if ((source["high"] < source[["open", "close"]].max(axis=1))
            | (source["low"] > source[["open", "close"]].min(axis=1))
            | (source["high"] < source["low"])).any():
        raise ValueError("Invalid H1 OHLC candle geometry.")
    if source.empty:
        return pd.DataFrame({
            "h1_close": np.full(len(m15_candles), np.nan),
            "h1_ema50": np.full(len(m15_candles), np.nan),
            "h1_direction": np.zeros(len(m15_candles), dtype=int),
        })

    h1 = add_structure(add_features(source), left=3, right=3)
    h1["ema50"] = h1["close"].ewm(span=50, adjust=False, min_periods=50).mean()
    direction = np.sign(h1["structure_event"].to_numpy(dtype=float))
    h1["h1_direction"] = pd.Series(direction, index=h1.index).replace(0, np.nan).ffill().fillna(0).astype(int)
    h1["h1_completed_at"] = h1["timestamp"] + pd.Timedelta(hours=1)
    right = h1.loc[:, ["h1_completed_at", "close", "ema50", "h1_direction"]].rename(
        columns={"close": "h1_close", "ema50": "h1_ema50"}
    )
    left = pd.DataFrame({
        "row": np.arange(len(m15_candles)),
        "m15_close_at": pd.to_datetime(m15_candles["timestamp"], utc=True) + BAR_SIZE,
    }).sort_values("m15_close_at")
    aligned = pd.merge_asof(
        left,
        right.sort_values("h1_completed_at"),
        left_on="m15_close_at",
        right_on="h1_completed_at",
        direction="backward",
    ).sort_values("row")
    aligned["h1_direction"] = aligned["h1_direction"].fillna(0).astype(int)
    return aligned.loc[:, ["h1_close", "h1_ema50", "h1_direction"]].reset_index(drop=True)


def _touches_zone(row: pd.Series, zone: Zone) -> bool:
    return float(row["high"]) >= zone.bottom and float(row["low"]) <= zone.top


def _confirmation(row: pd.Series, direction: int) -> bool:
    return float(row["close"]) > float(row["open"]) if direction == 1 else float(row["close"]) < float(row["open"])


def _bracket(zone: Zone, entry_reference: float, atr: float, target_r: float) -> tuple[float, float, float] | None:
    buffer = 0.1 * atr
    stop = zone.bottom - buffer if zone.direction == 1 else zone.top + buffer
    risk = zone.direction * (entry_reference - stop)
    if not np.isfinite(risk) or risk <= 0:
        return None
    target = entry_reference + zone.direction * risk * target_r
    return float(stop), float(target), float(risk)


def _resolve_exit(position: dict, row: pd.Series, slippage_points: float) -> tuple[str, float] | None:
    direction = position["direction"]
    stop_hit = float(row["low"]) <= position["stop"] if direction == 1 else float(row["high"]) >= position["stop"]
    target_hit = float(row["high"]) >= position["target"] if direction == 1 else float(row["low"]) <= position["target"]
    if stop_hit:
        gap = float(row["open"]) <= position["stop"] if direction == 1 else float(row["open"]) >= position["stop"]
        return "stop", (float(row["open"]) if gap else position["stop"]) - direction * slippage_points
    if target_hit:
        gap = float(row["open"]) >= position["target"] if direction == 1 else float(row["open"]) <= position["target"]
        return "target", float(row["open"]) if gap else position["target"]
    if position["bars_held"] >= 32:
        return "time", float(row["close"]) - direction * slippage_points
    return None


def _record_trade(
    trades: list[dict],
    position: dict,
    data: pd.DataFrame,
    index: int,
    outcome: str,
    exit_price: float | None,
    round_trip_cost_r: float,
    risk_per_trade_pct: float,
) -> dict:
    gross_r = (
        position["direction"] * (exit_price - position["entry"]) / position["planned_risk"]
        if exit_price is not None
        else None
    )
    trade = {
        "variant": position["variant"],
        "direction": "BUY" if position["direction"] == 1 else "SELL",
        "signal_time": data.at[position["signal_bar"], "timestamp"],
        "entry_time": data.at[position["entry_bar"], "timestamp"] if position.get("entry_bar") is not None else None,
        "exit_time": data.at[index, "timestamp"] if exit_price is not None else None,
        "entry": position.get("entry"),
        "order_price": position.get("order_price"),
        "stop": position["stop"],
        "target": position["target"],
        "exit": exit_price,
        "outcome": outcome,
        "gross_r": gross_r,
        "net_r": gross_r - round_trip_cost_r if gross_r is not None else None,
        "risk_per_trade_pct": risk_per_trade_pct,
        "gross_pct": gross_r * risk_per_trade_pct if gross_r is not None else None,
        "net_pct": (gross_r - round_trip_cost_r) * risk_per_trade_pct if gross_r is not None else None,
        "zone_top": position["zone_top"],
        "zone_bottom": position["zone_bottom"],
    }
    trades.append(trade)
    return trade


def _daily_loss_limit_reached(realized_pct: dict, timestamp: pd.Timestamp, limit_pct: float) -> bool:
    return realized_pct.get(timestamp.date(), 0.0) <= -limit_pct


def run_h01_variant(
    data: pd.DataFrame,
    variant: Variant,
    *,
    round_trip_cost_r: float,
    slippage_points: float,
    target_r: float = 1.5,
    risk_per_trade_pct: float = 0.25,
    daily_loss_limit_pct: float = 1.0,
) -> list[dict]:
    """Replay one H01 variant; costs are explicit and returns are normalized to planned R."""
    if variant not in VARIANTS:
        raise ValueError(f"Unknown H01 variant: {variant}")
    required = {"timestamp", "open", "high", "low", "close", "prior_atr", "structure_event"}
    missing = required - set(data.columns)
    if missing:
        raise ValueError(f"Missing H01 feature columns: {sorted(missing)}")
    data = data.reset_index(drop=True)
    if not np.isfinite(round_trip_cost_r) or round_trip_cost_r < 0:
        raise ValueError("round_trip_cost_r must be supplied as a non-negative number.")
    if not np.isfinite(slippage_points) or slippage_points < 0:
        raise ValueError("slippage_points must be supplied as a non-negative number.")
    if not np.isfinite(target_r) or target_r <= 0:
        raise ValueError("target_r must be positive.")
    if not np.isfinite(risk_per_trade_pct) or risk_per_trade_pct <= 0:
        raise ValueError("risk_per_trade_pct must be positive.")
    if not np.isfinite(daily_loss_limit_pct) or daily_loss_limit_pct <= 0:
        raise ValueError("daily_loss_limit_pct must be positive.")

    zones: list[Zone] = []
    trades: list[dict] = []
    daily_realized_pct: dict = {}
    pending: dict | None = None
    position: dict | None = None
    last_signal_index = -1

    def record(outcome: str, exit_price: float | None, index: int) -> None:
        trade = _record_trade(
            trades,
            position if position is not None else pending,
            data,
            index,
            outcome,
            exit_price,
            round_trip_cost_r,
            risk_per_trade_pct,
        )
        if exit_price is not None:
            day = pd.Timestamp(data.at[index, "timestamp"]).date()
            daily_realized_pct[day] = daily_realized_pct.get(day, 0.0) + trade["net_pct"]

    for i, row in data.iterrows():
        exited_this_bar = False
        if pending is not None and i == pending["signal_bar"] + 1:
            if _daily_loss_limit_reached(daily_realized_pct, row["timestamp"], daily_loss_limit_pct):
                pending = None
            else:
                entry = float(row["open"]) + pending["direction"] * slippage_points
                position = {**pending, "variant": variant, "entry": entry, "entry_bar": i, "bars_held": 0}
            pending = None

        if position is not None:
            position["bars_held"] = i - position["entry_bar"] + 1
            resolved = _resolve_exit(position, row, slippage_points)
            if resolved is not None:
                outcome, exit_price = resolved
                record(outcome, exit_price, i)
                position = None
                exited_this_bar = True

        atr = row["prior_atr"]
        for zone in zones:
            if not zone.active:
                continue
            age = i - zone.born
            if age > 96:
                zone.active = False
                zone.order_cancelled = True
                continue

            touched = i > zone.born and _touches_zone(row, zone)
            if touched and zone.touched_at is None:
                zone.touched_at = i

            if variant == "A" and not zone.signaled and not zone.order_cancelled and i > zone.born:
                limit = zone.top if zone.direction == 1 else zone.bottom
                filled = float(row["low"]) <= limit if zone.direction == 1 else float(row["high"]) >= limit
                if filled:
                    zone.order_cancelled = True
                    loss_limit_hit = _daily_loss_limit_reached(
                        daily_realized_pct, row["timestamp"], daily_loss_limit_pct
                    )
                    if position is None and not exited_this_bar and not loss_limit_hit and np.isfinite(atr) and atr > 0:
                        entry = min(float(row["open"]), limit) if zone.direction == 1 else max(float(row["open"]), limit)
                        bracket = _bracket(zone, limit, zone.atr_at_birth, target_r)
                        if bracket is not None:
                            stop, target, risk = bracket
                            position = {
                                "direction": zone.direction,
                                "variant": variant,
                                "signal_bar": zone.born,
                                "entry": entry,
                                "order_price": limit,
                                "entry_bar": i,
                                "bars_held": 0,
                                "stop": stop,
                                "target": target,
                                "planned_risk": risk,
                                "zone_top": zone.top,
                                "zone_bottom": zone.bottom,
                            }
                            zone.signaled = True
                            last_signal_index = i
                            position["bars_held"] = 1
                            resolved = _resolve_exit(position, row, slippage_points)
                            if resolved is not None:
                                outcome, exit_price = resolved
                                record(outcome, exit_price, i)
                                position = None
                                exited_this_bar = True
                    continue

            broken = float(row["close"]) < zone.bottom if zone.direction == 1 else float(row["close"]) > zone.top
            if broken:
                zone.active = False
                zone.order_cancelled = True
                continue

            if (
                variant in ("B", "C")
                and not zone.signaled
                and not zone.confirmation_seen
                and zone.touched_at is not None
                and 1 <= i - zone.touched_at <= 3
                and _confirmation(row, zone.direction)
            ):
                zone.confirmation_seen = True
                eligible = (
                    position is None
                    and pending is None
                    and not exited_this_bar
                    and not _daily_loss_limit_reached(
                        daily_realized_pct, row["timestamp"], daily_loss_limit_pct
                    )
                    and i > last_signal_index
                    and np.isfinite(atr)
                    and atr > 0
                )
                if variant == "C" and eligible:
                    raw_direction = row.get("h1_direction", 0)
                    h1_direction = int(raw_direction) if pd.notna(raw_direction) else 0
                    h1_close = row.get("h1_close", np.nan)
                    h1_ema50 = row.get("h1_ema50", np.nan)
                    aligned = (
                        h1_direction == zone.direction
                        and np.isfinite(h1_close)
                        and np.isfinite(h1_ema50)
                        and (h1_close > h1_ema50 if zone.direction == 1 else h1_close < h1_ema50)
                    )
                    if not aligned:
                        continue
                elif variant == "C":
                    continue
                if not eligible:
                    continue
                bracket = _bracket(zone, float(row["close"]), float(atr), target_r)
                if bracket is None:
                    continue
                stop, target, risk = bracket
                pending = {
                    "direction": zone.direction,
                    "variant": variant,
                    "signal_bar": i,
                    "signal_close": float(row["close"]),
                    "stop": stop,
                    "target": target,
                    "planned_risk": risk,
                    "zone_top": zone.top,
                    "zone_bottom": zone.bottom,
                }
                zone.signaled = True
                last_signal_index = i
                break

        if not pd.isna(atr) and atr > 0:
            event = int(row["structure_event"])
            direction = 1 if event > 0 else -1 if event < 0 else 0
            if direction:
                candidate = _new_zone(data, i, direction, 10)
                if candidate is not None:
                    zones.append(Zone(
                        top=float(candidate["top"]),
                        bottom=float(candidate["bottom"]),
                        direction=direction,
                        born=i,
                        atr_at_birth=float(atr),
                    ))

    if position is not None:
        _record_trade(
            trades, position, data, len(data) - 1, "open_position_at_end", None,
            round_trip_cost_r, risk_per_trade_pct,
        )
    if pending is not None:
        _record_trade(
            trades, pending, data, len(data) - 1, "pending_entry_at_end", None,
            round_trip_cost_r, risk_per_trade_pct,
        )
    if variant == "A":
        for zone in zones:
            if zone.active and not zone.signaled and not zone.order_cancelled:
                entry_reference = zone.top if zone.direction == 1 else zone.bottom
                bracket = _bracket(zone, entry_reference, zone.atr_at_birth, target_r)
                if bracket is None:
                    continue
                stop, target, risk = bracket
                _record_trade(trades, {
                    "variant": variant,
                    "direction": zone.direction,
                    "signal_bar": zone.born,
                    "entry": None,
                    "order_price": entry_reference,
                    "entry_bar": None,
                    "stop": stop,
                    "target": target,
                    "planned_risk": risk,
                    "zone_top": zone.top,
                    "zone_bottom": zone.bottom,
                }, data, len(data) - 1, "unfilled_limit_at_end", None,
                    round_trip_cost_r, risk_per_trade_pct)
    return trades


def run_h01_comparison(
    candles: pd.DataFrame,
    h1_candles: pd.DataFrame,
    *,
    round_trip_cost_r: float,
    slippage_points: float,
    target_r: float = 1.5,
    risk_per_trade_pct: float = 0.25,
    daily_loss_limit_pct: float = 1.0,
) -> pd.DataFrame:
    """Compare A/B/C on identical M15 bars using broker-provided completed H1 context."""
    data = prepare_h01_data(candles)
    h1 = completed_h1_context(data, h1_candles)
    for column in h1:
        data[column] = h1[column].to_numpy()
    results = []
    for variant in VARIANTS:
        results.extend(run_h01_variant(
            data,
            variant,
            round_trip_cost_r=round_trip_cost_r,
            slippage_points=slippage_points,
            target_r=target_r,
            risk_per_trade_pct=risk_per_trade_pct,
            daily_loss_limit_pct=daily_loss_limit_pct,
        ))
    return pd.DataFrame(results)
