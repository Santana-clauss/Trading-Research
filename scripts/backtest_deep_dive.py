"""Deep dive backtest into institutional high-probability XAU/USD setups."""
import numpy as np
import pandas as pd
from scripts.backtest_sd_strategy import load_cleaned_data, compute_indicators, compute_structure


def run_deep_dive():
    d15 = load_cleaned_data("data/raw/yahoo_GC_F_15m_20261111T093701Z_a8cdfa78_normalized.csv")
    d1h = load_cleaned_data("data/raw/yahoo_GC_F_1h_20261111T093832Z_1f50e42e_normalized.csv")
    
    d15 = compute_indicators(d15)
    d15 = compute_structure(d15, left=2, right=2)
    d1h = compute_indicators(d1h)
    d1h = compute_structure(d1h, left=2, right=2)
    
    n = len(d15)
    timestamps = d15.timestamp.values
    highs = d15.high.values
    lows = d15.low.values
    opens = d15.open.values
    closes = d15.close.values
    atrs = d15.atr14.values
    rel_vols = d15.rel_vol.values
    events = d15.structure_event.values
    ema20 = d15.ema20.values
    ema50 = d15.ema50.values
    
    # Session masks (London 08-17 UTC, NY 13-22 UTC)
    hours = pd.to_datetime(timestamps).hour
    is_london_ny = (hours >= 7) & (hours <= 20)
    
    # 1H HTF alignment
    h_ts = d1h.timestamp.values
    h_dirs = d1h.structure_dir.values
    htf_bias_arr = np.zeros(n, dtype=int)
    h_idx = 0
    for i in range(n):
        t = timestamps[i]
        while h_idx + 1 < len(h_ts) and h_ts[h_idx + 1] <= t:
            h_idx += 1
        htf_bias_arr[i] = h_dirs[h_idx]
        
    experiments = []

    # Let's test combinations of:
    # 1. Entry Style:
    #    - 'Zone_Limit': Limit at near edge of zone (FIXED price)
    #    - 'Sweep_Wick_Stop': Liquidity sweep with stop below sweep wick
    #    - 'Confirmed_Tight_Stop': Rejection close with stop below rejection candle
    #    - 'Confirmed_Zone_Stop': Rejection close with stop below zone far edge
    # 2. Session: London/NY vs All
    # 3. Target R: 1.5R, 2.0R, 2.5R, 3.0R
    # 4. Confluence: EMA trend alignment, HTF alignment, Volume expansion
    
    for entry_style in ["Zone_Limit", "Sweep_Wick_Stop", "Confirmed_Tight_Stop", "Confirmed_Zone_Stop"]:
        for session_filter in [True, False]:
            for htf_filter in [True, False]:
                for ema_filter in [True, False]:
                    for target_r in [1.5, 2.0, 2.5, 3.0]:
                        trades = []
                        zones = []
                        last_signal = -999
                        
                        for i in range(50, n):
                            prior_atr = atrs[i - 1]
                            if np.isnan(prior_atr) or prior_atr <= 0:
                                continue
                            
                            c = closes[i]
                            o = opens[i]
                            h = highs[i]
                            l = lows[i]
                            ev = events[i]
                            rv = rel_vols[i]
                            htf_bias = htf_bias_arr[i]
                            in_session = is_london_ny[i]
                            
                            if session_filter and not in_session:
                                continue
                                
                            # Update existing zones
                            for z in zones:
                                if not z["active"]:
                                    continue
                                if z["dir"] == 1 and c < z["bottom"]:
                                    z["active"] = False
                                elif z["dir"] == -1 and c > z["top"]:
                                    z["active"] = False
                                if not z["active"]:
                                    continue
                                overlap = i > z["born"] and h >= z["bottom"] and l <= z["top"]
                                new_visit = overlap and not z["inside"]
                                if new_visit:
                                    z["touches"] += 1
                                    z["touch_bar"] = i
                                z["inside"] = overlap
                                
                            # Zone creation on structure break
                            disp_ok = abs(c - o) >= 0.7 * prior_atr
                            same_dir = (ev > 0 and c > o) or (ev < 0 and c < o)
                            if ev != 0 and disp_ok and same_dir:
                                z_dir = 1 if ev > 0 else -1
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
                                            "top": top, "bottom": bottom, "dir": z_dir,
                                            "born": i, "active": True, "touches": 0,
                                            "touch_bar": None, "inside": False, "signaled": False
                                        })
                                        if len(zones) > 40:
                                            zones.pop(0)

                            if (i - last_signal) < 3:
                                continue
                                
                            sig_dir = 0
                            entry_p = np.nan
                            stop_p = np.nan
                            
                            for z in reversed(zones):
                                if not z["active"] or z["touches"] == 0 or z["signaled"]:
                                    continue
                                if z["touches"] > 2:
                                    continue
                                z_dir = z["dir"]
                                
                                if htf_filter and htf_bias != 0 and htf_bias != z_dir:
                                    continue
                                if ema_filter:
                                    ema_ok = (z_dir == 1 and c > ema20[i] and ema20[i] > ema50[i]) or \
                                             (z_dir == -1 and c < ema20[i] and ema20[i] < ema50[i])
                                    if not ema_ok:
                                        continue
                                
                                buf = 0.25 * prior_atr
                                
                                if entry_style == "Zone_Limit":
                                    # Fixed limit entry at zone edge
                                    if z["touch_bar"] == i:
                                        sig_dir = z_dir
                                        entry_p = z["top"] if z_dir == 1 else z["bottom"]
                                        stop_p = (z["bottom"] - buf) if z_dir == 1 else (z["top"] + buf)
                                        z["signaled"] = True
                                        break
                                elif entry_style == "Sweep_Wick_Stop":
                                    # Far-edge sweep & close back inside
                                    sweep = (z_dir == 1 and l < z["bottom"] and c >= z["bottom"] and (c - l) >= 0.4 * (h - l)) or \
                                            (z_dir == -1 and h > z["top"] and c <= z["top"] and (h - c) >= 0.4 * (h - l))
                                    if sweep and z["touch_bar"] == i:
                                        sig_dir = z_dir
                                        entry_p = c
                                        stop_p = (l - 0.1 * prior_atr) if z_dir == 1 else (h + 0.1 * prior_atr)
                                        z["signaled"] = True
                                        break
                                elif entry_style == "Confirmed_Tight_Stop":
                                    # Rejection candle with stop below rejection candle
                                    after_touch = z["touch_bar"] is not None and 1 <= (i - z["touch_bar"]) <= 3
                                    if after_touch:
                                        rng = h - l
                                        rejection = ((z_dir == 1 and (c - l) >= 0.4 * rng and c > o) or
                                                     (z_dir == -1 and (h - c) >= 0.4 * rng and c < o))
                                        if rejection:
                                            sig_dir = z_dir
                                            entry_p = c
                                            stop_p = (l - 0.1 * prior_atr) if z_dir == 1 else (h + 0.1 * prior_atr)
                                            z["signaled"] = True
                                            break
                                elif entry_style == "Confirmed_Zone_Stop":
                                    after_touch = z["touch_bar"] is not None and 1 <= (i - z["touch_bar"]) <= 3
                                    if after_touch:
                                        rng = h - l
                                        rejection = ((z_dir == 1 and (c - l) >= 0.4 * rng and c > o) or
                                                     (z_dir == -1 and (h - c) >= 0.4 * rng and c < o))
                                        if rejection:
                                            sig_dir = z_dir
                                            entry_p = c
                                            stop_p = (z["bottom"] - buf) if z_dir == 1 else (z["top"] + buf)
                                            z["signaled"] = True
                                            break

                            if sig_dir != 0 and not np.isnan(entry_p) and not np.isnan(stop_p):
                                risk = (entry_p - stop_p) if sig_dir == 1 else (stop_p - entry_p)
                                if risk > 0.10:
                                    target_p = entry_p + sig_dir * risk * target_r
                                    won = None
                                    pnl_r = 0.0
                                    for f_bar in range(i + 1, min(i + 150, n)):
                                        f_h = highs[f_bar]
                                        f_l = lows[f_bar]
                                        hit_stop = f_l <= stop_p if sig_dir == 1 else f_h >= stop_p
                                        hit_target = f_h >= target_p if sig_dir == 1 else f_l <= target_p
                                        if hit_stop and hit_target:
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
                                        trades.append({"pnl_r": pnl_r, "won": won})
                                        last_signal = i

                        if len(trades) >= 10:
                            wins = sum(1 for t in trades if t["won"])
                            losses = len(trades) - wins
                            win_rate = 100.0 * wins / len(trades)
                            total_pnl = sum(t["pnl_r"] for t in trades)
                            pf = (wins * target_r / losses) if losses > 0 else 999.0
                            experiments.append({
                                "entry_style": entry_style,
                                "session": session_filter,
                                "htf": htf_filter,
                                "ema": ema_filter,
                                "target_r": target_r,
                                "trades": len(trades),
                                "wins": wins,
                                "win_rate": round(win_rate, 1),
                                "pf": round(pf, 2),
                                "total_pnl_r": round(total_pnl, 1),
                                "ev_r": round(total_pnl / len(trades), 3)
                            })
                            
    exp_df = pd.DataFrame(experiments)
    exp_df = exp_df.sort_values("pf", ascending=False).reset_index(drop=True)
    print("\n=== TOP 25 STATISTICAL CONFIGURATIONS BY PROFIT FACTOR ===")
    print(exp_df.head(25).to_string())
    exp_df.to_csv("results/deep_dive_results.csv", index=False)
    print("\nSaved to results/deep_dive_results.csv")


if __name__ == "__main__":
    run_deep_dive()

