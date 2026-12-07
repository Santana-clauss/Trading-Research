"""Chronological In-Sample (60%) + Out-of-Sample (40%) test of 5 research gold strategies."""
from __future__ import annotations

from pathlib import Path
import numpy as np
import pandas as pd


DATA_PATH = Path("data/raw/yahoo_GC_F_15m_20261111T093701Z_a8cdfa78_normalized.csv")


def load_clean_gold() -> pd.DataFrame:
    df = pd.read_csv(DATA_PATH)
    df["timestamp"] = pd.to_datetime(df["timestamp"], utc=True)
    for col in ("open", "high", "low", "close"):
        df[col] = pd.to_numeric(df[col], errors="coerce")
    df = df.dropna(subset=["open", "high", "low", "close"]).sort_values("timestamp").reset_index(drop=True)
    df["volume"] = pd.to_numeric(df["real_volume"], errors="coerce").fillna(1.0).clip(lower=1.0)

    # Indicators (strictly causal)
    c = df["close"]
    h = df["high"]
    l = df["low"]
    prev_c = c.shift(1)
    tr = pd.concat([h - l, (h - prev_c).abs(), (l - prev_c).abs()], axis=1).max(axis=1)
    df["atr14"] = tr.ewm(alpha=1 / 14, adjust=False).mean()
    df["atr50"] = tr.ewm(alpha=1 / 50, adjust=False).mean()

    df["ema20"] = c.ewm(span=20, adjust=False).mean()
    df["ema50"] = c.ewm(span=50, adjust=False).mean()
    df["ema200"] = c.ewm(span=200, adjust=False).mean()

    # RSI(2) & RSI(14)
    for p in (2, 14):
        d = c.diff()
        up = d.clip(lower=0).ewm(alpha=1 / p, adjust=False).mean()
        dn = (-d.clip(upper=0)).ewm(alpha=1 / p, adjust=False).mean()
        df[f"rsi{p}"] = 100.0 - 100.0 / (1.0 + up / dn.replace(0, np.nan))

    # ADX(14)
    up_m = h.diff()
    dn_m = -l.diff()
    plus_dm = np.where((up_m > dn_m) & (up_m > 0), up_m, 0.0)
    minus_dm = np.where((dn_m > up_m) & (dn_m > 0), dn_m, 0.0)
    atr_s = df["atr14"].replace(0, np.nan)
    plus_di = 100.0 * pd.Series(plus_dm, index=df.index).ewm(alpha=1 / 14, adjust=False).mean() / atr_s
    minus_di = 100.0 * pd.Series(minus_dm, index=df.index).ewm(alpha=1 / 14, adjust=False).mean() / atr_s
    dx = 100.0 * (plus_di - minus_di).abs() / (plus_di + minus_di).replace(0, np.nan)
    df["adx14"] = dx.ewm(alpha=1 / 14, adjust=False).mean()

    # Bollinger(20, 2) & Donchian(20)
    sma20 = c.rolling(20).mean()
    std20 = c.rolling(20).std()
    df["bb_up"] = sma20 + 2.0 * std20
    df["bb_dn"] = sma20 - 2.0 * std20
    df["bb_mid"] = sma20
    df["bb_width"] = (df["bb_up"] - df["bb_dn"]) / c
    df["don_hi20"] = h.shift(1).rolling(20).max()
    df["don_lo20"] = l.shift(1).rolling(20).min()

    # H1 EMA50 & EMA200 causal merge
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
    m15_done = pd.DataFrame({"done": df["timestamp"] + pd.Timedelta(minutes=15), "idx": df.index})
    m = pd.merge_asof(
        m15_done.sort_values("done"),
        h1[["h1_done_at", "h1_ema20", "h1_ema50"]].sort_values("h1_done_at"),
        left_on="done",
        right_on="h1_done_at",
        direction="backward",
    ).sort_values("idx")
    df["h1_ema20"] = m["h1_ema20"].to_numpy()
    df["h1_ema50"] = m["h1_ema50"].to_numpy()
    return df


def score_trades(trades: list[tuple[int, float]]) -> dict:
    if not trades:
        return dict(n=0, wr=0.0, pf=0.0, exp=0.0, net=0.0, dd=0.0)
    rs = [r for _, r in trades]
    wins = [x for x in rs if x > 0]
    losses = [x for x in rs if x <= 0]
    pf = sum(wins) / abs(sum(losses)) if losses and sum(losses) < 0 else (99.0 if wins else 0.0)
    eq = np.cumsum(rs)
    pk = np.maximum.accumulate(np.insert(eq, 0, 0.0))[1:]
    return dict(
        n=len(rs),
        wr=round(100.0 * len(wins) / len(rs), 1),
        pf=round(pf, 2),
        exp=round(float(np.mean(rs)), 3),
        net=round(float(np.sum(rs)), 2),
        dd=round(float(np.max(pk - eq)), 2),
    )


def eval_split(trades: list[tuple[int, float]], split_idx: int) -> tuple[dict, dict, dict]:
    dev = [t for t in trades if t[0] < split_idx]
    oos = [t for t in trades if t[0] >= split_idx]
    return score_trades(trades), score_trades(dev), score_trades(oos)


def run_orb_asian_breakout(df: pd.DataFrame, *, tp_r=1.5, stop_mode="range", max_range_atr=6.0, trend_filter=True, cost_r=0.08):
    """Strategy 1: Asian Box (00-07 UTC) Breakout during London/NY (07-16 UTC)."""
    trades = []
    pos = None
    ts = df["timestamp"]
    opens, highs, lows, closes = df["open"].to_numpy(), df["high"].to_numpy(), df["low"].to_numpy(), df["close"].to_numpy()
    atr = df["atr14"].to_numpy()
    ema200 = df["ema200"].to_numpy()
    h1_20, h1_50 = df["h1_ema20"].to_numpy(), df["h1_ema50"].to_numpy()

    cur_day = None
    box_hi, box_lo, box_valid, traded_today = -np.inf, np.inf, False, False

    for i in range(205, len(df) - 1):
        d = ts.iloc[i].date()
        hr = ts.iloc[i].hour
        if d != cur_day:
            cur_day = d
            box_hi, box_lo, box_valid, traded_today = -np.inf, np.inf, False, False

        if 0 <= hr < 7:
            box_hi = max(box_hi, highs[i])
            box_lo = min(box_lo, lows[i])
            box_valid = True

        if pos is not None:
            pos["bars"] += 1
            dir_ = pos["dir"]
            if (lows[i] <= pos["sl"]) if dir_ == 1 else (highs[i] >= pos["sl"]):
                trades.append((pos["idx"], -1.0 - cost_r)); pos = None; continue
            if (highs[i] >= pos["tp"]) if dir_ == 1 else (lows[i] <= pos["tp"]):
                trades.append((pos["idx"], tp_r - cost_r)); pos = None; continue
            if hr >= 20 or pos["bars"] >= 48:
                trades.append((pos["idx"], dir_ * (opens[i + 1] - pos["e"]) / pos["r"] - cost_r)); pos = None; continue
            continue

        if box_valid and not traded_today and 7 <= hr < 15 and np.isfinite(atr[i]) and atr[i] > 0:
            rng = box_hi - box_lo
            if rng <= 0.5 * atr[i] or rng > max_range_atr * atr[i]:
                continue
            bull_ok = not trend_filter or (closes[i] > ema200[i] and h1_20[i] > h1_50[i])
            bear_ok = not trend_filter or (closes[i] < ema200[i] and h1_20[i] < h1_50[i])
            if closes[i] > box_hi and bull_ok:
                e = opens[i + 1]
                sl = box_lo - 0.1 * atr[i] if stop_mode == "range" else e - 1.5 * atr[i]
                r = e - sl
                if r > 0:
                    pos = {"idx": i, "dir": 1, "e": e, "sl": sl, "tp": e + tp_r * r, "r": r, "bars": 0}
                    traded_today = True
            elif closes[i] < box_lo and bear_ok:
                e = opens[i + 1]
                sl = box_hi + 0.1 * atr[i] if stop_mode == "range" else e + 1.5 * atr[i]
                r = sl - e
                if r > 0:
                    pos = {"idx": i, "dir": -1, "e": e, "sl": sl, "tp": e - tp_r * r, "r": r, "bars": 0}
                    traded_today = True
    return trades


def run_rsi2_regime_pullback(df: pd.DataFrame, *, rsi_buy=15.0, rsi_sell=85.0, adx_min=20.0, stop_atr=2.0, exit_mode="rsi_revert", tp_r=1.5, cost_r=0.08):
    """Strategy 2: Connors RSI(2) Pullback inside EMA200 + H1 Trend + ADX Regime."""
    trades = []
    pos = None
    opens, highs, lows, closes = df["open"].to_numpy(), df["high"].to_numpy(), df["low"].to_numpy(), df["close"].to_numpy()
    atr = df["atr14"].to_numpy()
    ema50, ema200 = df["ema50"].to_numpy(), df["ema200"].to_numpy()
    h1_20, h1_50 = df["h1_ema20"].to_numpy(), df["h1_ema50"].to_numpy()
    rsi2 = df["rsi2"].to_numpy()
    adx = df["adx14"].to_numpy()
    hours = df["timestamp"].dt.hour.to_numpy()

    for i in range(205, len(df) - 1):
        if pos is not None:
            pos["bars"] += 1
            d = pos["dir"]
            if (lows[i] <= pos["sl"]) if d == 1 else (highs[i] >= pos["sl"]):
                trades.append((pos["idx"], -1.0 - cost_r)); pos = None; continue
            if pos["tp"] > 0 and ((highs[i] >= pos["tp"]) if d == 1 else (lows[i] <= pos["tp"])):
                trades.append((pos["idx"], tp_r - cost_r)); pos = None; continue
            if exit_mode == "rsi_revert" and pos["bars"] >= 1:
                if (d == 1 and rsi2[i] >= 75.0) or (d == -1 and rsi2[i] <= 25.0):
                    trades.append((pos["idx"], d * (opens[i + 1] - pos["e"]) / pos["r"] - cost_r)); pos = None; continue
            if pos["bars"] >= 32:
                trades.append((pos["idx"], d * (opens[i + 1] - pos["e"]) / pos["r"] - cost_r)); pos = None; continue
            continue

        if hours[i] < 7 or hours[i] >= 20:
            continue
        if not np.isfinite(atr[i]) or atr[i] <= 0 or not np.isfinite(rsi2[i]) or not np.isfinite(adx[i]):
            continue
        if adx[i] < adx_min:
            continue
        bull_reg = closes[i] > ema200[i] and h1_20[i] > h1_50[i]
        bear_reg = closes[i] < ema200[i] and h1_20[i] < h1_50[i]
        if bull_reg and rsi2[i] <= rsi_buy and closes[i] > opens[i]:
            e = opens[i + 1]; sl = e - stop_atr * atr[i]; r = e - sl
            tp = e + tp_r * r if exit_mode == "fixed_r" else 0.0
            pos = {"idx": i, "dir": 1, "e": e, "sl": sl, "tp": tp, "r": r, "bars": 0}
        elif bear_reg and rsi2[i] >= rsi_sell and closes[i] < opens[i]:
            e = opens[i + 1]; sl = e + stop_atr * atr[i]; r = sl - e
            tp = e - tp_r * r if exit_mode == "fixed_r" else 0.0
            pos = {"idx": i, "dir": -1, "e": e, "sl": sl, "tp": tp, "r": r, "bars": 0}
    return trades


def run_bollinger_mr(df: pd.DataFrame, *, adx_max=22.0, rsi_lo=32.0, rsi_hi=68.0, stop_atr=1.5, tp_mode="mid_or_r", tp_r=1.2, hours_range=(0, 24), cost_r=0.08):
    """Strategy 3: Low-ADX Mean Reversion at Bollinger Band + RSI(14) Exhaustion."""
    trades = []
    pos = None
    opens, highs, lows, closes = df["open"].to_numpy(), df["high"].to_numpy(), df["low"].to_numpy(), df["close"].to_numpy()
    atr = df["atr14"].to_numpy()
    bb_up, bb_dn, bb_mid = df["bb_up"].to_numpy(), df["bb_dn"].to_numpy(), df["bb_mid"].to_numpy()
    rsi14 = df["rsi14"].to_numpy()
    adx = df["adx14"].to_numpy()
    hours = df["timestamp"].dt.hour.to_numpy()

    for i in range(205, len(df) - 1):
        if pos is not None:
            pos["bars"] += 1
            d = pos["dir"]
            if (lows[i] <= pos["sl"]) if d == 1 else (highs[i] >= pos["sl"]):
                trades.append((pos["idx"], -1.0 - cost_r)); pos = None; continue
            if pos["tp"] > 0 and ((highs[i] >= pos["tp"]) if d == 1 else (lows[i] <= pos["tp"])):
                trades.append((pos["idx"], d * (pos["tp"] - pos["e"]) / pos["r"] - cost_r)); pos = None; continue
            if tp_mode == "bb_mid" and ((d == 1 and highs[i] >= bb_mid[i]) or (d == -1 and lows[i] <= bb_mid[i])):
                trades.append((pos["idx"], d * (bb_mid[i] - pos["e"]) / pos["r"] - cost_r)); pos = None; continue
            if pos["bars"] >= 24:
                trades.append((pos["idx"], d * (opens[i + 1] - pos["e"]) / pos["r"] - cost_r)); pos = None; continue
            continue

        if hours[i] < hours_range[0] or hours[i] >= hours_range[1]:
            continue
        if not np.isfinite(atr[i]) or atr[i] <= 0 or not np.isfinite(adx[i]) or adx[i] > adx_max:
            continue
        if closes[i] <= bb_dn[i] and rsi14[i] <= rsi_lo and closes[i] > opens[i]:
            e = opens[i + 1]; sl = min(lows[i], e - stop_atr * atr[i]) - 0.1 * atr[i]; r = e - sl
            tp = bb_mid[i] if tp_mode == "bb_mid" else e + tp_r * r
            if tp_mode == "bb_mid" and (tp - e) < 0.8 * r: continue
            pos = {"idx": i, "dir": 1, "e": e, "sl": sl, "tp": tp if tp_mode != "bb_mid" else 0.0, "r": r, "bars": 0}
        elif closes[i] >= bb_up[i] and rsi14[i] >= rsi_hi and closes[i] < opens[i]:
            e = opens[i + 1]; sl = max(highs[i], e + stop_atr * atr[i]) + 0.1 * atr[i]; r = sl - e
            tp = bb_mid[i] if tp_mode == "bb_mid" else e - tp_r * r
            if tp_mode == "bb_mid" and (e - tp) < 0.8 * r: continue
            pos = {"idx": i, "dir": -1, "e": e, "sl": sl, "tp": tp if tp_mode != "bb_mid" else 0.0, "r": r, "bars": 0}
    return trades


def run_donchian_breakout(df: pd.DataFrame, *, stop_atr=2.0, tp_r=2.0, adx_min=22.0, cost_r=0.08):
    """Strategy 4: 20-Bar Donchian Volatility Breakout + H1 Trend + ADX."""
    trades = []
    pos = None
    opens, highs, lows, closes = df["open"].to_numpy(), df["high"].to_numpy(), df["low"].to_numpy(), df["close"].to_numpy()
    atr = df["atr14"].to_numpy()
    don_hi, don_lo = df["don_hi20"].to_numpy(), df["don_lo20"].to_numpy()
    h1_20, h1_50 = df["h1_ema20"].to_numpy(), df["h1_ema50"].to_numpy()
    adx = df["adx14"].to_numpy()
    hours = df["timestamp"].dt.hour.to_numpy()

    for i in range(205, len(df) - 1):
        if pos is not None:
            pos["bars"] += 1
            d = pos["dir"]
            if (lows[i] <= pos["sl"]) if d == 1 else (highs[i] >= pos["sl"]):
                trades.append((pos["idx"], -1.0 - cost_r)); pos = None; continue
            if (highs[i] >= pos["tp"]) if d == 1 else (lows[i] <= pos["tp"]):
                trades.append((pos["idx"], tp_r - cost_r)); pos = None; continue
            if pos["bars"] >= 48:
                trades.append((pos["idx"], d * (opens[i + 1] - pos["e"]) / pos["r"] - cost_r)); pos = None; continue
            continue

        if hours[i] < 7 or hours[i] >= 20:
            continue
        if not np.isfinite(atr[i]) or atr[i] <= 0 or adx[i] < adx_min:
            continue
        if closes[i] > don_hi[i] and h1_20[i] > h1_50[i]:
            e = opens[i + 1]; sl = e - stop_atr * atr[i]; r = e - sl
            pos = {"idx": i, "dir": 1, "e": e, "sl": sl, "tp": e + tp_r * r, "r": r, "bars": 0}
        elif closes[i] < don_lo[i] and h1_20[i] < h1_50[i]:
            e = opens[i + 1]; sl = e + stop_atr * atr[i]; r = sl - e
            pos = {"idx": i, "dir": -1, "e": e, "sl": sl, "tp": e - tp_r * r, "r": r, "bars": 0}
    return trades


def run_liquidity_sweep_pdhl_asian(df: pd.DataFrame, *, tp_r=1.5, cost_r=0.08):
    """Strategy 5: Sweep & Reject of Completed Asian High/Low or PDH/PDL."""
    trades = []
    pos = None
    ts = df["timestamp"]
    opens, highs, lows, closes = df["open"].to_numpy(), df["high"].to_numpy(), df["low"].to_numpy(), df["close"].to_numpy()
    atr = df["atr14"].to_numpy()

    cur_day = None
    day_hi, day_lo = -np.inf, np.inf
    pdh, pdl = np.nan, np.nan
    box_hi, box_lo, box_done = -np.inf, np.inf, False
    cd_hi, cd_lo = -999, -999

    for i in range(205, len(df) - 1):
        d = ts.iloc[i].date()
        hr = ts.iloc[i].hour
        if d != cur_day:
            if cur_day is not None:
                pdh, pdl = day_hi, day_lo
            cur_day = d
            day_hi, day_lo = highs[i], lows[i]
            box_hi, box_lo, box_done = -np.inf, np.inf, False
        else:
            day_hi = max(day_hi, highs[i])
            day_lo = min(day_lo, lows[i])

        if 0 <= hr < 7:
            box_hi = max(box_hi, highs[i]); box_lo = min(box_lo, lows[i])
        elif hr >= 7 and np.isfinite(box_hi):
            box_done = True

        if pos is not None:
            pos["bars"] += 1
            dir_ = pos["dir"]
            if (lows[i] <= pos["sl"]) if dir_ == 1 else (highs[i] >= pos["sl"]):
                trades.append((pos["idx"], -1.0 - cost_r)); pos = None; continue
            if (highs[i] >= pos["tp"]) if dir_ == 1 else (lows[i] <= pos["tp"]):
                trades.append((pos["idx"], tp_r - cost_r)); pos = None; continue
            if pos["bars"] >= 32:
                trades.append((pos["idx"], dir_ * (opens[i + 1] - pos["e"]) / pos["r"] - cost_r)); pos = None; continue
            continue

        if not np.isfinite(atr[i]) or atr[i] <= 0 or hr < 7 or hr >= 20:
            continue
        tol = 0.08 * atr[i]
        hi_lvls = [x for x in (pdh, box_hi if box_done else np.nan) if np.isfinite(x)]
        lo_lvls = [x for x in (pdl, box_lo if box_done else np.nan) if np.isfinite(x)]

        if i - cd_hi > 12 and any(highs[i] >= lv + tol and closes[i] <= lv for lv in hi_lvls):
            e = opens[i + 1]; sl = highs[i] + 0.15 * atr[i]; r = sl - e
            if r >= 0.4 * atr[i]:
                pos = {"idx": i, "dir": -1, "e": e, "sl": sl, "tp": e - tp_r * r, "r": r, "bars": 0}
                cd_hi = i
        elif i - cd_lo > 12 and any(lows[i] <= lv - tol and closes[i] >= lv for lv in lo_lvls):
            e = opens[i + 1]; sl = lows[i] - 0.15 * atr[i]; r = e - sl
            if r >= 0.4 * atr[i]:
                pos = {"idx": i, "dir": 1, "e": e, "sl": sl, "tp": e + tp_r * r, "r": r, "bars": 0}
                cd_lo = i
    return trades


def main():
    df = load_clean_gold()
    split_idx = int(len(df) * 0.60)
    print(f"Bars: {len(df)} | Dev: {df['timestamp'].iloc[0]} -> {df['timestamp'].iloc[split_idx-1]} | OOS: {df['timestamp'].iloc[split_idx]} -> {df['timestamp'].iloc[-1]}\n")

    tests = [
        ("1A. ORB Asian Breakout (1.5R, Range SL, H1 Trend)", run_orb_asian_breakout(df, tp_r=1.5, stop_mode="range", trend_filter=True)),
        ("1B. ORB Asian Breakout (1.5R, ATR SL, No Trend)", run_orb_asian_breakout(df, tp_r=1.5, stop_mode="atr", trend_filter=False)),
        ("2A. Connors RSI(2)<15/>85 + EMA200+H1+ADX20 (RSI Exit)", run_rsi2_regime_pullback(df, rsi_buy=15, rsi_sell=85, adx_min=20, exit_mode="rsi_revert")),
        ("2B. Connors RSI(2)<20/>80 + EMA200+H1+ADX20 (1.5R TP)", run_rsi2_regime_pullback(df, rsi_buy=20, rsi_sell=80, adx_min=20, exit_mode="fixed_r", tp_r=1.5)),
        ("2C. Connors RSI(2)<10/>90 + EMA200+H1 (1.2R TP)", run_rsi2_regime_pullback(df, rsi_buy=10, rsi_sell=90, adx_min=15, exit_mode="fixed_r", tp_r=1.2)),
        ("3A. Low-ADX BB Exhaustion -> BB Mid (24h)", run_bollinger_mr(df, adx_max=22, tp_mode="bb_mid", hours_range=(0, 24))),
        ("3B. Asian Low-ADX BB Exhaustion (1.5R, 0-9h)", run_bollinger_mr(df, adx_max=25, tp_mode="fixed_r", tp_r=1.5, hours_range=(0, 9))),
        ("4A. Donchian-20 Breakout + H1 Trend + ADX22 (2.0R)", run_donchian_breakout(df, tp_r=2.0, adx_min=22)),
        ("5A. Liquidity Sweep/Reject PDH/PDL + Asia H/L (1.5R)", run_liquidity_sweep_pdhl_asian(df, tp_r=1.5)),
        ("5B. Liquidity Sweep/Reject PDH/PDL + Asia H/L (2.0R)", run_liquidity_sweep_pdhl_asian(df, tp_r=2.0)),
    ]

    rows = []
    for name, tr in tests:
        tot, dev, oos = eval_split(tr, split_idx)
        rows.append({
            "strategy": name,
            "all_n": tot["n"], "all_wr": tot["wr"], "all_pf": tot["pf"], "all_netR": tot["net"],
            "dev_n": dev["n"], "dev_wr": dev["wr"], "dev_pf": dev["pf"], "dev_netR": dev["net"],
            "oos_n": oos["n"], "oos_wr": oos["wr"], "oos_pf": oos["pf"], "oos_netR": oos["net"],
        })
    print(pd.DataFrame(rows).to_string(index=False))


if __name__ == "__main__":
    main()
