# XAUUSD VWAP-EMA & Swing-Origin Limit EA (`v3.00`)

Updated Expert Advisor in [`mt5/Experts/XAUUSD_VWAP_EMA_Regime_EA.mq5`](../mt5/Experts/XAUUSD_VWAP_EMA_Regime_EA.mq5) (compiled [`XAUUSD_VWAP_EMA_Regime_EA.ex5`](../mt5/Experts/XAUUSD_VWAP_EMA_Regime_EA.ex5)), plus companion focused limit EA [`mt5/Experts/XAUUSD_Origin_Zone_Limit_EA.mq5`](../mt5/Experts/XAUUSD_Origin_Zone_Limit_EA.mq5) ([`XAUUSD_Origin_Zone_Limit_EA.ex5`](../mt5/Experts/XAUUSD_Origin_Zone_Limit_EA.ex5)).

---

## Why `v1.10` / `v2.00` Underperformed in Live & Tester Logs

1. **Market-chase VWAP/EMA pullbacks lost in trending/whipsaw M15 gold:**
   Tested over `4,502` clean real `GC=F` M15 bars (`0.08R` round-trip cost, split chronologically `60%` Dev / `40%` OOS):
   - Pure `v1.10` (`VWAP + EMA20/50 + Chandelier`): `105` trades, `37.1%` WR, PF `0.84`, `-8.68R`, MaxDD `20.77R`
   - `SSRN 6650958 Full` (`EMA200 + VWAP/EMA50 + Close-Only EMA50 Trail`): `111` trades, `11.7%` WR, PF `0.64`, `-18.59R`, MaxDD `29.94R`
   - `SSRN VWAP + EMA200 + Fixed 1.5R`: `70` trades, `37.1%` WR, PF `0.74`, `-12.38R`
2. **Premature Breakeven (`InpBreakEvenR = 1.00`) choked TP hits:**
   Moving SL to `+5` points at `+1.0R` turned winning pullbacks into breakeven scratches before reaching `1.5R` or `2.0R`:
   - `EMA20/50 Origin Limit (1.5R)`: `+18.12R` (`64.9%` WR, PF `2.29`) with `BE = 0.0` vs `+14.62R` (`56.8%` WR) with `BE = 1.0`
   - `Session 07-20 Origin Limit (2.0R)`: `+22.17R` (`50.7%` WR, PF `1.61`) with `BE = 0.0` vs `+7.74R` (`36.6%` WR, PF `1.21`) with `BE = 1.0`
3. **Partial TP (`50% @ 1R + 50% @ 2R`) reduced net expectancy:**
   - `Session 07-20` dropped from `+22.17R` (PF `1.61`) with single even `2.0R` TP to `+8.39R` (PF `1.25`) with partial TP.
4. **Terminal attachment issue (`20261204.log`):**
   An earlier EA instance was attached across multiple charts/timeframes (`XAUUSD M1`, `XAUUSD M15`, `EURUSD H1`, `EURUSD M15`). Only attach gold EAs to **one `XAUUSD, M15` chart**.

---

## Empirical Strategy Comparison (`4,502` Clean `GC=F` M15 Bars, `0.08R` Cost)

| Strategy Variant | All (N / WR / PF / Net R) | Dev 60% | OOS 40% |
|---|---|---|---|
| **Swing-Origin Limit + `EMA20/50/200` (`Even 1.5R, BE=0`)** *(v3.00 default)* | `37 / 64.9% / PF 2.29 / +18.12R` (`+EMA200`: `32 / 65.6% / PF 2.39 / +16.55R`) | `15 / 66.7% / PF 2.63 / +8.80R` | `17 / 64.7% / PF 2.20 / +7.75R` |
| **Swing-Origin Limit + `ATR[0.7, 1.85]` (`Even 1.5R, BE=0`)** | `38 / 65.8% / PF 2.39 / +19.54R` | `18 / 72.2% / PF 3.32 / +12.53R` | `20 / 60.0% / PF 1.81 / +7.01R` |
| **Swing-Origin Limit `Session 07-20 + ATR[0.7, 1.85]` (`Even 2.0R, BE=0`)** | `68 / 51.5% / PF 1.66 / +23.25R` | `37 / 51.4% / PF 1.55 / +10.77R` | `31 / 51.6% / PF 1.79 / +12.48R` |
| `Liquidity Sweep PDH/PDL + Asia H/L (1.5R)` | `98 / 40.8% / PF 0.86 / -8.70R` | `-8.60R` | `-0.10R` |
| `ORB Asian Breakout (1.5R, H1 Trend)` | `20 / 35.0% / PF 0.84 / -1.22R` | `+0.28R` | `-1.50R` |
| `Donchian-20 Breakout + H1 + ADX22 (2.0R)` | `42 / 26.2% / PF 0.51 / -15.96R` | `-6.62R` | `-9.34R` |

> **2x Stress Cost (`0.15R`) check:** `Swing-Origin Limit (EMA20/50 Even 1.5R)` retained `37` trades, `62.2%` WR, PF `2.04`, `+15.53R`.

---

## Key Upgrades in `v3.00`

1. **Default Engine (`STRAT_SWING_ORIGIN_LIMIT`):**
   Places **resting `BuyLimit` / `SellLimit` orders at the Swing-Origin Supply/Demand edge** created by a causal BOS (`InpPivotStrength = 2`, displacement `>= 0.70 * ATR`), filtered by `EMA(20/50/200)` + `ATR(14)/ATR(100) in [0.70, 1.85]`.
2. **Even Fixed-R Take Profit (`EXIT_EVEN_FIXED_TP` + `InpBreakEvenR = 0.00`):**
   Every trade uses an exact risk-based lot size (`InpRiskPercent = 0.50%`) and a symmetric even fixed-R target (`InpTakeProfitR = 1.50` default; `2.00` when using `STRAT_SESSION_ORIGIN_LIM`). Breakeven is disabled by default so winners are not prematurely stopped out before TP.
3. **One-Use-Per-Zone & Pending Limit Sync (`MarkZoneUsedById`):**
   Zones and limits are synced cleanly via MT5 magic number, expiring after `InpZoneMaxAgeBars = 96` (24 hours on M15), with optional replacement by fresher valid zones and same-bar fill/close protection (`g_tracked_tk` + historical deal scan).
4. **Safety Preserved:**
   `InpAllowOrders = true` (Demo only) and `InpAllowRealAccount = false` (locked on Real accounts until long-horizon Strategy Tester + forward demo validation).

---

## Deploying to MetaTrader 5

1. Copy BOTH updated files from `c:\Users\HP PC\Desktop\Trading\mt5\Experts\` into your MT5 terminal folder (`...\MQL5\Experts\`):
   - `XAUUSD_VWAP_EMA_Regime_EA.mq5` and `XAUUSD_VWAP_EMA_Regime_EA.ex5` (multi-mode optimized EA `v3.00`), OR
   - `XAUUSD_Origin_Zone_Limit_EA.mq5` and `XAUUSD_Origin_Zone_Limit_EA.ex5` (lightweight Swing-Origin Limit EA `v1.00`).
2. Restart MT5 or right-click **Expert Advisors -> Refresh** in Navigator.
3. Attach to **one `XAUUSD` chart on `M15`** only (remove from `EURUSD` / `M1` duplicate charts) and enable **Algo Trading**.
4. In Strategy Tester (`Every tick based on real ticks`), test `STRAT_SWING_ORIGIN_LIMIT` (`1.5R`, `BE=0`) and `STRAT_SESSION_ORIGIN_LIM` (`2.0R`, `BE=0`) over **1–2+ years** before considering live deployment.
