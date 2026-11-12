"""Rigorous quantitative backtest of XAU/USD Supply & Demand models on real gold data."""
import math
import numpy as np
import pandas as pd
from pathlib import Path


def load_cleaned_data(filepath):
    df = pd.read_csv(filepath)
    df["timestamp"] = pd.to_datetime(df["timestamp"], utc=True)
    df = df.sort_values("timestamp").reset_index(drop=True)
    valid = (np.isfinite(df[["open", "high", "low", "close"]]).all(axis=1)
             & (df.low <= df[["open", "close"]].min(axis=1))
             & (df.high >= df[["open", "close"]].max(axis=1))
             & (df.high >= df.low))
    df = df.loc[valid].copy().reset_index(drop=True)
    return df


def compute_indicators(df):
    high = df.high
    low = df.low
    close = df.close
    prev_close = close.shift(1)
    tr = pd.concat([high - low, (high - prev_close).abs(), (low - prev_close).abs()], axis=1).max(axis=1)
    df["atr14"] = tr.ewm(alpha=1/14, adjust=False, min_periods=14).mean()
    df["ema20"] = close.ewm(span=20, adjust=False).mean()
    df["ema50"] = close.ewm(span=50, adjust=False).mean()
    if "real_volume" in df.columns:
        df["volume"] = df["real_volume"]
    elif "volume" not in df.columns:
        df["volume"] = 1.0
    vol_mean = df.volume.rolling(20, min_periods=5).mean().shift(1)
    df["rel_vol"] = (df.volume / vol_mean).fillna(1.0)
    return df


def compute_structure(df, left=2, right=2):
    n = len(df)
    highs = df.high.values
    lows = df.low.values
    closes = df.close.values
    
    swing_hi = np.full(n, np.nan)
    swing_lo = np.full(n, np.nan)
    events = np.zeros(n, dtype=int)  # 1: bull BOS, 2: bull CHoCH, -1: bear BOS, -2: bear CHoCH
    directions = np.zeros(n, dtype=int)
    
    cur_hi = np.nan
    cur_lo = np.nan
    hi_used = False
    lo_used = False
    cur_dir = 0
    
    for i in range(n):
        c = closes[i]
        up = not np.isnan(cur_hi) and not hi_used and c > cur_hi
        down = not np.isnan(cur_lo) and not lo_used and c < cur_lo
        ev = 0
        if up and not down:
            ev = 2 if cur_dir == -1 else 1
            cur_dir = 1
            hi_used = True
        elif down and not up:
            ev = -2 if cur_dir == 1 else -1
            cur_dir = -1
            lo_used = True
        
        events[i] = ev
        directions[i] = cur_dir
        
        # Check pivot confirmation at i - right
        p_idx = i - right
        if p_idx >= left:
            h_win = highs[p_idx - left : i + 1]
            l_win = lows[p_idx - left : i + 1]
            if highs[p_idx] == h_win.max() and np.count_nonzero(h_win == highs[p_idx]) == 1:
                cur_hi = highs[p_idx]
                hi_used = False
            if lows[p_idx] == l_win.min() and np.count_nonzero(l_win == lows[p_idx]) == 1:
                cur_lo = lows[p_idx]
                lo_used = False
        
        swing_hi[i] = cur_hi
        swing_lo[i] = cur_lo
        
    df["structure_event"] = events
    df["structure_dir"] = directions
    df["swing_hi"] = swing_hi
    df["swing_lo"] = swing_lo
    return df


def run_backtest_grid(df_15m, df_1h=None):
    """Run full matrix backtest across models and filters."""
    n = len(df_15m)
    timestamps = df_15m.timestamp.values
    highs = df_15m.high.values
    lows = df_15m.low.values
    opens = df_15m.open.values
    closes = df_15m.close.values
    atrs = df_15m.atr14.values
    rel_vols = df_15m.rel_vol.values
    events = df_15m.structure_event.values
    struct_dirs = df_15m.structure_dir.values
    
    # 1H HTF bias alignment mapping
    htf_bias_arr = np.zeros(n, dtype=int)
    if df_1h is not None:
        df_1h = compute_indicators(df_1h)
        df_1h = compute_structure(df_1h, left=2, right=2)
        h_ts = df_1h.timestamp.values
        h_dirs = df_1h.structure_dir.values
        # Forward fill completed 1h bias
        h_idx = 0
        for i in range(n):
            t = timestamps[i]
            while h_idx + 1 < len(h_ts) and h_ts[h_idx + 1] <= t:
                h_idx += 1
            htf_bias_arr[i] = h_dirs[h_idx]

    results = []

    # Test parameters
    for model in ["A_limit", "B_confirmed", "S_sweep", "M_break"]:
        for htf_filter in [True, False]:
            for vol_filter in [True, False]:
                for stop_atr in [0.2, 0.3, 0.5]:
                    for target_r in [1.5, 2.0, 2.5]:
                        trades = []
                        zones = []
                        last_signal_bar = -999
                        
                        for i in range(50, n):
                            prior_atr = atrs[i - 1]
                            if np.isnan(prior_atr) or prior_atr <= 0:
                                continue
                            
                            c = closes[i]
                            o = opens[i]
                            h = highs[i]
                            l = lows[i]
                            t = timestamps[i]
                            rv = rel_vols[i]
                            ev = events[i]
                            htf_bias = htf_bias_arr[i]
                            
                            # Update existing zones
                            for z in zones:
                                if not z["active"]:
                                    continue
                                # Check invalidation
                                if z["dir"] == 1 and c < z["bottom"]:
                                    z["active"] = False
                                elif z["dir"] == -1 and c > z["top"]:
                                    z["active"] = False
                                
                                if not z["active"]:
                                    continue
                                    
                                # Retest detection
                                overlap = i > z["born"] and h >= z["bottom"] and l <= z["top"]
                                new_visit = overlap and not z["inside"]
                                if new_visit:
                                    z["touches"] += 1
                                    z["touch_bar"] = i
                                    z["touch_h"] = h
                                    z["touch_l"] = l
                                z["inside"] = overlap
                            
                            # Zone creation on structure break
                            disp_ok = abs(c - o) >= 0.7 * prior_atr
                            same_dir = (ev > 0 and c > o) or (ev < 0 and c < o)
                            if ev != 0 and disp_ok and same_dir:
                                z_dir = 1 if ev > 0 else -1
                                # Search base in prior 20 bars
                                found_base = None
                                search_w = min(20, i)
                                if z_dir == 1:
                                    min_val = lows[i - search_w : i].min()
                                    min_idx = i - search_w + np.argmin(lows[i - search_w : i])
                                    top = max(highs[min_idx], highs[min_idx - 1] if min_idx > 0 else highs[min_idx])
                                    bottom = min_val
                                else:
                                    max_val = highs[i - search_w : i].max()
                                    max_idx = i - search_w + np.argmax(highs[i - search_w : i])
                                    top = max_val
                                    bottom = min(lows[max_idx], lows[max_idx - 1] if max_idx > 0 else lows[max_idx])
                                
                                if top > bottom:
                                    departed = c > top if z_dir == 1 else c < bottom
                                    if departed:
                                        zones.append({
                                            "top": top,
                                            "bottom": bottom,
                                            "dir": z_dir,
                                            "born": i,
                                            "active": True,
                                            "touches": 0,
                                            "touch_bar": None,
                                            "touch_h": None,
                                            "touch_l": None,
                                            "inside": False,
                                            "signaled": False
                                        })
                                        if len(zones) > 40:
                                            zones.pop(0)

                            # Evaluate entry signals
                            if (i - last_signal_bar) < 3:
                                continue
                                
                            sig_dir = 0
                            entry_p = np.nan
                            stop_p = np.nan
                            
                            # Model M: Momentum breakout
                            if model == "M_break":
                                if ev != 0 and disp_ok and same_dir:
                                    m_dir = 1 if ev > 0 else -1
                                    if not htf_filter or htf_bias == m_dir or htf_bias == 0:
                                        if not vol_filter or rv >= 1.2:
                                            sig_dir = m_dir
                                            entry_p = c
                                            buf = stop_atr * prior_atr
                                            stop_p = (l - buf) if sig_dir == 1 else (h + buf)
                            else:
                                # Scan zones for Retest setups
                                for z in reversed(zones):
                                    if not z["active"] or z["touches"] == 0 or z["signaled"]:
                                        continue
                                    if z["touches"] > 2:  # Only test 1st and 2nd touches for freshness
                                        continue
                                    
                                    z_dir = z["dir"]
                                    if htf_filter and htf_bias != 0 and htf_bias != z_dir:
                                        continue
                                    if vol_filter and rv < 1.0:
                                        continue
                                        
                                    buf = stop_atr * prior_atr
                                    st = (z["bottom"] - buf) if z_dir == 1 else (z["top"] + buf)
                                    
                                    if model == "A_limit":
                                        # Model A: Early touch at zone near-edge
                                        new_visit = z["touch_bar"] == i
                                        if new_visit:
                                            sig_dir = z_dir
                                            entry_p = z["top"] if z_dir == 1 else z["bottom"]
                                            stop_p = st
                                            z["signaled"] = True
                                            break
                                    elif model == "S_sweep":
                                        # Model S: Sweep far edge and close recover
                                        sweep = (z_dir == 1 and l < z["bottom"] and c >= z["bottom"] and c >= o) or \
                                                (z_dir == -1 and h > z["top"] and c <= z["top"] and c <= o)
                                        if sweep and z["touch_bar"] == i:
                                            sig_dir = z_dir
                                            entry_p = c
                                            stop_p = (l - buf) if z_dir == 1 else (h + buf)
                                            z["signaled"] = True
                                            break
                                    elif model == "B_confirmed":
                                        # Model B: Confirmation candle after touch
                                        after_touch = z["touch_bar"] is not None and 1 <= (i - z["touch_bar"]) <= 4
                                        if after_touch:
                                            # Rejection wick or directional close
                                            rng = h - l
                                            rejection = False
                                            if rng > 0:
                                                if z_dir == 1:
                                                    rejection = ((c - l) >= 0.35 * rng and c >= o) or (c > z["top"])
                                                else:
                                                    rejection = ((h - c) >= 0.35 * rng and c <= o) or (c < z["bottom"])
                                            if rejection:
                                                sig_dir = z_dir
                                                entry_p = c
                                                stop_p = st
                                                z["signaled"] = True
                                                break

                            if sig_dir != 0 and not np.isnan(entry_p) and not np.isnan(stop_p):
                                risk = (entry_p - stop_p) if sig_dir == 1 else (stop_p - entry_p)
                                if risk > 0.10:
                                    target_p = entry_p + sig_dir * risk * target_r
                                    # Simulate trade outcome forward
                                    won = None
                                    pnl_r = 0.0
                                    for f_bar in range(i + 1, min(i + 120, n)):
                                        f_h = highs[f_bar]
                                        f_l = lows[f_bar]
                                        hit_stop = f_l <= stop_p if sig_dir == 1 else f_h >= stop_p
                                        hit_target = f_h >= target_p if sig_dir == 1 else f_l <= target_p
                                        if hit_stop and hit_target:
                                            # Conservative: Stop wins in same bar conflict
                                            won = False
                                            pnl_r = -1.0
                                            break
                                        elif hit_stop:
                                            won = False
                                            pnl_r = -1.0
                                            break
                                        elif hit_target:
                                            won = True
                                            pnl_r = target_r
                                            break
                                    if won is not None:
                                        trades.append({
                                            "bar": i,
                                            "dir": sig_dir,
                                            "entry": entry_p,
                                            "stop": stop_p,
                                            "target": target_p,
                                            "won": won,
                                            "pnl_r": pnl_r
                                        })
                                        last_signal_bar = i

                        if len(trades) >= 10:
                            wins = sum(1 for tr in trades if tr["won"])
                            losses = len(trades) - wins
                            win_rate = 100.0 * wins / len(trades)
                            total_pnl = sum(tr["pnl_r"] for tr in trades)
                            ev = total_pnl / len(trades)
                            gross_win = wins * target_r
                            gross_loss = losses * 1.0
                            profit_factor = (gross_win / gross_loss) if gross_loss > 0 else 999.0
                            
                            results.append({
                                "model": model,
                                "htf": htf_filter,
                                "vol": vol_filter,
                                "stop_atr": stop_atr,
                                "target_r": target_r,
                                "trades": len(trades),
                                "wins": wins,
                                "losses": losses,
                                "win_rate": round(win_rate, 1),
                                "profit_factor": round(profit_factor, 2),
                                "ev_r": round(ev, 3),
                                "total_pnl_r": round(total_pnl, 1)
                            })
                            
    res_df = pd.DataFrame(results)
    if not res_df.empty:
        res_df = res_df.sort_values("profit_factor", ascending=False).reset_index(drop=True)
    return res_df


if __name__ == "__main__":
    p15 = Path("data/raw/yahoo_GC_F_15m_20261111T093701Z_a8cdfa78_normalized.csv")
    p1h = Path("data/raw/yahoo_GC_F_1h_20261111T093832Z_1f50e42e_normalized.csv")
    print(f"Loading {p15} and {p1h}...")
    d15 = load_cleaned_data(p15)
    d1h = load_cleaned_data(p1h)
    print(f"Loaded {len(d15)} 15m candles and {len(d1h)} 1h candles.")
    d15 = compute_indicators(d15)
    d15 = compute_structure(d15, left=2, right=2)
    results = run_backtest_grid(d15, d1h)
    print(f"\nCompleted backtest matrix! Found {len(results)} configurations with >= 10 trades.\n")
    print("=== TOP 20 CONFIGURATIONS BY PROFIT FACTOR ===")
    print(results.head(20).to_string())
    results.to_csv("results/backtest_sd_results.csv", index=False)
    print("\nSaved full results to results/backtest_sd_results.csv")

