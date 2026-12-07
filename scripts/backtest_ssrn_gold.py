"""Offline empirical comparison of SSRN Gold frameworks on local M15 futures data.

Compares:
1) EA v1.10 baseline: EMA20/50 + VWAP pullback + ATR regime + Chandelier trail
2) SSRN 6650958 core: EMA200 regime + (VWAP or EMA50) pullback + EMA50 close-only trail
3) SSRN 6650958 + Fixed 1.5R / 2.0R target & BE protection
4) SSRN 6725880-inspired FVG + H1 EMA20/50 confluence pullback
"""
from __future__ import annotations

import math
from dataclasses import dataclass
from pathlib import Path
import numpy as np
import pandas as pd


DATA_PATH = Path("data/raw/yahoo_GC_F_15m_20261111T093701Z_a8cdfa78_normalized.csv")


def prepare_gold_m15(path: Path = DATA_PATH) -> pd.DataFrame:
    df = pd.read_csv(path)
    df["timestamp"] = pd.to_datetime(df["timestamp"], utc=True)
    for col in ("open", "high", "low", "close"):
        df[col] = pd.to_numeric(df[col], errors="coerce")
    df = df.dropna(subset=["open", "high", "low", "close"]).sort_values("timestamp").reset_index(drop=True)
    df["volume"] = pd.to_numeric(df["real_volume"], errors="coerce").fillna(1.0).clip(lower=1.0)

    df["ema20"] = df["close"].ewm(span=20, adjust=False).mean()
    df["ema50"] = df["close"].ewm(span=50, adjust=False).mean()
    df["ema200"] = df["close"].ewm(span=200, adjust=False).mean()

    prev_close = df["close"].shift(1)
    tr = pd.concat(
        [df["high"] - df["low"], (df["high"] - prev_close).abs(), (df["low"] - prev_close).abs()],
        axis=1,
    ).max(axis=1)
    df["atr14"] = tr.rolling(14, min_periods=14).mean()
    df["atr100"] = tr.rolling(100, min_periods=100).mean()
    df["atr_ratio"] = df["atr14"] / df["atr100"]

    # Session VWAP anchored per UTC date (causal: cumulative up to row i)
    tp = (df["high"] + df["low"] + df["close"]) / 3.0
    pv = tp * df["volume"]
    day_key = df["timestamp"].dt.floor("D")
    df["vwap"] = pv.groupby(day_key).cumsum() / df["volume"].groupby(day_key).cumsum()

    # Causal H1 EMA20/50 context joined after H1 bar close
    h1 = (
        df.set_index("timestamp")
        .resample("1h")
        .agg({"open": "first", "high": "max", "low": "min", "close": "last"})
        .dropna()
        .reset_index()
    )
    h1["h1_ema20"] = h1["close"].ewm(span=20, adjust=False).mean()
    h1["h1_ema50"] = h1["close"].ewm(span=50, adjust=False).mean()
    h1["h1_done_at"] = h1["timestamp"] + pd.Timedelta(hours=1)
    m15_done = pd.DataFrame({"m15_done_at": df["timestamp"] + pd.Timedelta(minutes=15), "idx": df.index})
    merged = pd.merge_asof(
        m15_done.sort_values("m15_done_at"),
        h1[["h1_done_at", "h1_ema20", "h1_ema50"]].sort_values("h1_done_at"),
        left_on="m15_done_at",
        right_on="h1_done_at",
        direction="backward",
    ).sort_values("idx")
    df["h1_ema20"] = merged["h1_ema20"].to_numpy()
    df["h1_ema50"] = merged["h1_ema50"].to_numpy()
    return df


def simulate(
    df: pd.DataFrame,
    *,
    name: str,
    use_ema200: bool = False,
    allow_ema50_pullback: bool = False,
    use_fvg: bool = False,
    use_h1_filter: bool = False,
    exit_mode: str = "chandelier",  # "chandelier", "ema50_close", "fixed_r"
    fixed_tp_r: float = 0.0,
    be_r: float = 1.0,
    stop_atr: float = 1.5,
    trail_atr: float = 2.0,
    pullback_atr: float = 0.5,
    max_hold_bars: int = 48,
    round_trip_cost_r: float = 0.08,
) -> dict:
    trades_r: list[float] = []
    pos: dict | None = None
    active_fvgs: list[dict] = []  # {"dir": int, "top": float, "bottom": float, "age": int}

    opens = df["open"].to_numpy(dtype=float)
    highs = df["high"].to_numpy(dtype=float)
    lows = df["low"].to_numpy(dtype=float)
    closes = df["close"].to_numpy(dtype=float)
    ema20_arr = df["ema20"].to_numpy(dtype=float)
    ema50_arr = df["ema50"].to_numpy(dtype=float)
    ema200_arr = df["ema200"].to_numpy(dtype=float)
    atr_arr = df["atr14"].to_numpy(dtype=float)
    ratio_arr = df["atr_ratio"].to_numpy(dtype=float)
    vwap_arr = df["vwap"].to_numpy(dtype=float)
    h1_20_arr = df["h1_ema20"].to_numpy(dtype=float)
    h1_50_arr = df["h1_ema50"].to_numpy(dtype=float)
    hours = df["timestamp"].dt.hour.to_numpy(dtype=int)

    for i in range(205, len(df) - 1):
        atr = atr_arr[i]
        if not np.isfinite(atr) or atr <= 0:
            continue

        o1, h1, l1, c1 = opens[i], highs[i], lows[i], closes[i]
        nxt_open = opens[i + 1]

        # Update active FVGs on bar i
        if use_fvg:
            surviving = []
            for z in active_fvgs:
                z["age"] += 1
                if z["age"] <= 24:
                    if (z["dir"] == 1 and c1 >= z["bottom"]) or (z["dir"] == -1 and c1 <= z["top"]):
                        surviving.append(z)
            active_fvgs = surviving
            min_gap = 0.20 * atr
            if l1 > highs[i - 2] + min_gap:
                active_fvgs.append({"dir": 1, "top": l1, "bottom": highs[i - 2], "age": 0})
            elif h1 < lows[i - 2] - min_gap:
                active_fvgs.append({"dir": -1, "top": lows[i - 2], "bottom": h1, "age": 0})

        if pos is not None:
            pos["bars"] += 1
            d = pos["dir"]
            if d == 1:
                pos["peak"] = max(pos["peak"], h1)
            else:
                pos["peak"] = min(pos["peak"], l1)

            stop_hit = (l1 <= pos["sl"]) if d == 1 else (h1 >= pos["sl"])
            tp_hit = (pos["tp"] > 0 and ((h1 >= pos["tp"]) if d == 1 else (l1 <= pos["tp"])))
            if stop_hit:
                gross_r = d * (pos["sl"] - pos["entry"]) / pos["risk"]
                trades_r.append(gross_r - round_trip_cost_r)
                pos = None
                continue
            if tp_hit:
                gross_r = d * (pos["tp"] - pos["entry"]) / pos["risk"]
                trades_r.append(gross_r - round_trip_cost_r)
                pos = None
                continue

            if exit_mode == "ema50_close":
                ema50 = ema50_arr[i]
                if pos["bars"] >= 2 and ((d == 1 and c1 < ema50) or (d == -1 and c1 > ema50)):
                    gross_r = d * (nxt_open - pos["entry"]) / pos["risk"]
                    trades_r.append(gross_r - round_trip_cost_r)
                    pos = None
                    continue

            if pos["bars"] >= max_hold_bars:
                gross_r = d * (nxt_open - pos["entry"]) / pos["risk"]
                trades_r.append(gross_r - round_trip_cost_r)
                pos = None
                continue

            be_armed = True
            if be_r > 0:
                trig = pos["entry"] + d * be_r * pos["risk"]
                be_armed = (pos["peak"] >= trig) if d == 1 else (pos["peak"] <= trig)
                if be_armed:
                    pos["sl"] = max(pos["sl"], pos["entry"]) if d == 1 else min(pos["sl"], pos["entry"])
            if be_armed and exit_mode == "chandelier" and trail_atr > 0:
                cand = pos["peak"] - d * trail_atr * atr
                if (d == 1 and cand > pos["sl"]) or (d == -1 and cand < pos["sl"]):
                    pos["sl"] = cand
            continue

        hour = int(hours[i])
        if hour < 7 or hour >= 20:
            continue
        ratio = ratio_arr[i]
        if not np.isfinite(ratio) or ratio < 0.70 or ratio > 1.80:
            continue

        ema20 = ema20_arr[i]
        ema50 = ema50_arr[i]
        ema200 = ema200_arr[i]
        vwap = vwap_arr[i]

        bull = ema20 > ema50 and c1 > ema50 and (not use_ema200 or c1 > ema200)
        bear = ema20 < ema50 and c1 < ema50 and (not use_ema200 or c1 < ema200)
        if use_h1_filter:
            h1_20, h1_50 = h1_20_arr[i], h1_50_arr[i]
            bull = bull and (h1_20 > h1_50)
            bear = bear and (h1_20 < h1_50)

        band = pullback_atr * atr
        if use_fvg:
            fvg_long = any(z["dir"] == 1 and l1 <= z["top"] and c1 >= z["bottom"] for z in active_fvgs)
            fvg_short = any(z["dir"] == -1 and h1 >= z["bottom"] and c1 <= z["top"] for z in active_fvgs)
            pb_long = ((l1 <= vwap + band and c1 > vwap) or fvg_long)
            pb_short = ((h1 >= vwap - band and c1 < vwap) or fvg_short)
        elif allow_ema50_pullback:
            pb_long = ((l1 <= vwap + band and c1 > vwap) or (l1 <= ema50 + band and c1 > ema50))
            pb_short = ((h1 >= vwap - band and c1 < vwap) or (h1 >= ema50 - band and c1 < ema50))
        else:
            pb_long = (l1 <= vwap + band and c1 > vwap)
            pb_short = (h1 >= vwap - band and c1 < vwap)

        long_sig = bull and pb_long and (c1 > o1)
        short_sig = bear and pb_short and (c1 < o1)
        if not (long_sig or short_sig):
            continue

        d = 1 if long_sig else -1
        entry = nxt_open
        sl = entry - d * stop_atr * atr
        risk = abs(entry - sl)
        tp = (entry + d * fixed_tp_r * risk) if fixed_tp_r > 0 else 0.0
        pos = {"dir": d, "entry": entry, "sl": sl, "tp": tp, "risk": risk, "peak": entry, "bars": 0}

    n = len(trades_r)
    if n == 0:
        return {"model": name, "trades": 0, "win_rate": 0.0, "pf": 0.0, "exp_r": 0.0, "net_r": 0.0, "max_dd_r": 0.0}
    wins = [r for r in trades_r if r > 0]
    losses = [r for r in trades_r if r <= 0]
    pf = sum(wins) / abs(sum(losses)) if losses and sum(losses) < 0 else float("inf")
    eq = np.cumsum(trades_r)
    peak = np.maximum.accumulate(np.insert(eq, 0, 0.0))[1:]
    max_dd = float(np.max(peak - eq))
    return {
        "model": name,
        "trades": n,
        "win_rate": round(100.0 * len(wins) / n, 1),
        "pf": round(pf, 2),
        "exp_r": round(float(np.mean(trades_r)), 3),
        "net_r": round(float(np.sum(trades_r)), 2),
        "max_dd_r": round(max_dd, 2),
    }


def main():
    df = prepare_gold_m15()
    configs = [
        ("1. v1.10 Baseline (VWAP+EMA20/50+Chandelier)", dict(use_ema200=False, allow_ema50_pullback=False, exit_mode="chandelier", fixed_tp_r=0.0, be_r=1.0)),
        ("2. SSRN 6650958 Full (EMA200+VWAP/EMA50+EMA50Close)", dict(use_ema200=True, allow_ema50_pullback=True, exit_mode="ema50_close", fixed_tp_r=0.0, be_r=1.0)),
        ("3. SSRN 6650958 + Fixed 1.5R TP + BE", dict(use_ema200=True, allow_ema50_pullback=True, exit_mode="fixed_r", fixed_tp_r=1.5, be_r=1.0)),
        ("4. SSRN 6650958 + Fixed 2.0R TP + BE", dict(use_ema200=True, allow_ema50_pullback=True, exit_mode="fixed_r", fixed_tp_r=2.0, be_r=1.0)),
        ("5. SSRN Hybrid (EMA200+H1+VWAP/EMA50+1.0R BE+1.5R TP)", dict(use_ema200=True, use_h1_filter=True, allow_ema50_pullback=True, exit_mode="fixed_r", fixed_tp_r=1.5, be_r=1.0)),
        ("6. SSRN FVG Hybrid (EMA200+H1+VWAP/FVG+1.5R TP)", dict(use_ema200=True, use_h1_filter=True, use_fvg=True, exit_mode="fixed_r", fixed_tp_r=1.5, be_r=1.0)),
        ("7. High-WR Conservative (EMA200+H1+VWAP/EMA50+1.2R TP+BE)", dict(use_ema200=True, use_h1_filter=True, allow_ema50_pullback=True, exit_mode="fixed_r", fixed_tp_r=1.2, be_r=0.8)),
    ]
    rows = [simulate(df, name=name, **kw) for name, kw in configs]
    res = pd.DataFrame(rows)
    print(res.to_string(index=False))


if __name__ == "__main__":
    main()
