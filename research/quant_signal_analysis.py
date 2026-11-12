import pandas as pd
import numpy as np

# Load real 15m Gold data
df = pd.read_csv('data/raw/yahoo_GC_F_15m_20261018T132351Z_463465ca_normalized.csv')
df = df.dropna(subset=['open', 'high', 'low', 'close']).copy()
df['timestamp'] = pd.to_datetime(df['timestamp'])
df = df.sort_values('timestamp').reset_index(drop=True)

highs, lows, closes, opens = df.high.values, df.low.values, df.close.values, df.open.values
n = len(df)

tr = pd.concat([df.high - df.low, (df.high - df.close.shift()).abs(), (df.low - df.close.shift()).abs()], axis=1).max(axis=1)
atr = tr.ewm(alpha=1/14, adjust=False).mean().shift(1).values
vol_ma = df.real_volume.rolling(20).mean().shift(1).values
rvol = (df.real_volume.values / np.where(vol_ma > 0, vol_ma, np.nan))
ema50 = df.close.ewm(span=50, adjust=False).mean().values

# Pivot 2/2
l, r = 2, 2
ph = np.full(n, np.nan)
pl = np.full(n, np.nan)
for i in range(l + r, n):
    w_h = highs[i - l - r : i + 1]
    w_l = lows[i - l - r : i + 1]
    if highs[i - r] == w_h.max() and (w_h == highs[i - r]).sum() == 1:
        ph[i] = highs[i - r]
    if lows[i - r] == w_l.min() and (w_l == lows[i - r]).sum() == 1:
        pl[i] = lows[i - r]

def run_simulation(debounce_bars=5, one_signal_per_visit=True, strict_htf=True, min_score=4):
    zones = []
    signals = []
    swing_hi, swing_lo = np.nan, np.nan
    hi_used, lo_used = False, False
    last_signal_bar = -999
    
    for i in range(10, n):
        a = atr[i]
        if np.isnan(a) or a <= 0:
            continue
        
        # Structure break
        up = not np.isnan(swing_hi) and not hi_used and closes[i] > swing_hi
        dn = not np.isnan(swing_lo) and not lo_used and closes[i] < swing_lo
        
        if up and not dn:
            hi_used = True
            lowest_val = lows[i-1]
            lowest_idx = i-1
            for off in range(1, min(15, i)):
                if lows[i - off] < lowest_val:
                    lowest_val = lows[i - off]
                    lowest_idx = i - off
            had_sweep = not np.isnan(swing_lo) and lowest_val < swing_lo
            zones.append({
                'top': max(highs[lowest_idx], closes[lowest_idx]),
                'bot': lowest_val,
                'dir': 1,
                'born': i,
                'touches': 0,
                'inside': False,
                'had_sweep': had_sweep,
                'active': True,
                'signaled_in_visit': False
            })
            
        if dn and not up:
            lo_used = True
            highest_val = highs[i-1]
            highest_idx = i-1
            for off in range(1, min(15, i)):
                if highs[i - off] > highest_val:
                    highest_val = highs[i - off]
                    highest_idx = i - off
            had_sweep = not np.isnan(swing_hi) and highest_val > swing_hi
            zones.append({
                'top': highest_val,
                'bot': min(lows[highest_idx], closes[highest_idx]),
                'dir': -1,
                'born': i,
                'touches': 0,
                'inside': False,
                'had_sweep': had_sweep,
                'active': True,
                'signaled_in_visit': False
            })
            
        if not np.isnan(ph[i]):
            swing_hi = ph[i]
            hi_used = False
        if not np.isnan(pl[i]):
            swing_lo = pl[i]
            lo_used = False
            
        # Retests
        for z in zones[-15:]:
            if not z['active']:
                continue
            if (z['dir'] == 1 and closes[i] < z['bot']) or (z['dir'] == -1 and closes[i] > z['top']):
                z['active'] = False
                continue
                
            overlap = i > z['born'] and highs[i] >= z['bot'] and lows[i] <= z['top']
            new_visit = overlap and not z['inside']
            if new_visit:
                z['touches'] += 1
                z['signaled_in_visit'] = False
            z['inside'] = overlap
            
            if overlap:
                if one_signal_per_visit and z['signaled_in_visit']:
                    continue
                if (i - last_signal_bar) < debounce_bars:
                    continue
                    
                htf_ok = (z['dir'] == 1 and closes[i] > ema50[i]) or (z['dir'] == -1 and closes[i] < ema50[i])
                if strict_htf and not htf_ok:
                    continue
                    
                # Rejection test
                rng = highs[i] - lows[i]
                if rng <= 0:
                    continue
                lower_wick = (closes[i] - lows[i]) if closes[i] >= opens[i] else (opens[i] - lows[i])
                upper_wick = (highs[i] - closes[i]) if closes[i] <= opens[i] else (highs[i] - opens[i])
                rejection = (lower_wick >= 0.35 * rng) if z['dir'] == 1 else (upper_wick >= 0.35 * rng)
                
                score = (2 if z['touches'] == 1 else 0) + (2 if z['had_sweep'] else 0) + (2 if htf_ok else 0) + (1 if rejection else 0)
                if score < min_score:
                    continue
                    
                stop = z['bot'] - 0.1 * a if z['dir'] == 1 else z['top'] + 0.1 * a
                risk = (closes[i] - stop) * z['dir']
                if risk <= 0:
                    continue
                    
                signals.append({
                    'bar': i,
                    'dir': z['dir'],
                    'entry': closes[i],
                    'stop': stop,
                    'tgt': closes[i] + z['dir'] * risk * 1.5,
                    'risk': risk,
                    'score': score
                })
                z['signaled_in_visit'] = True
                last_signal_bar = i
                break
    
    # Evaluate
    wins, losses = 0, 0
    pnl_r = []
    for s in signals:
        d = s['dir']
        out = None
        for j in range(s['bar'] + 1, min(n, s['bar'] + 48)):
            hit_stop = lows[j] <= s['stop'] if d == 1 else highs[j] >= s['stop']
            hit_tgt = highs[j] >= s['tgt'] if d == 1 else lows[j] <= s['tgt']
            if hit_stop:
                out = -1.0
                break
            if hit_tgt:
                out = 1.5
                break
        if out is None:
            final_move = (closes[min(n-1, s['bar'] + 48)] - s['entry']) * d
            out = 1.5 if final_move > 0 else -1.0
        pnl_r.append(out)
        if out > 0:
            wins += 1
        else:
            losses += 1
            
    tot = wins + losses
    win_rate = (wins / tot * 100) if tot > 0 else 0
    net_r = sum(pnl_r)
    profit_factor = (wins * 1.5) / max(1, losses * 1.0)
    return tot, wins, losses, win_rate, net_r, profit_factor

# Compare Configurations
print("Comparing Configurations on Real 15m Gold Data:")
configs = [
    ("Unfiltered (Crowded, No HTF, No Debounce)", 0, False, False, 0),
    ("Debounced 5 Bars (No Consecutive Signals)", 5, True, False, 0),
    ("Debounced + HTF Trend Sync", 5, True, True, 2),
    ("Institutional High-Confluence (Debounced + HTF Sync + Score >= 4)", 6, True, True, 4),
    ("Tier 1 Strict (Debounced + HTF Sync + Virgin + Sweep + Score >= 5)", 8, True, True, 5),
]

for name, db, ospv, shtf, ms in configs:
    tot, w, l, wr, nr, pf = run_simulation(db, ospv, shtf, ms)
    print(f"\n[{name}]")
    print(f"  Total Signals: {tot} | Wins: {w} | Losses: {l}")
    print(f"  Win Rate: {wr:.1f}% | Net R: {nr:+.2f}R | Profit Factor: {pf:.2f}")
