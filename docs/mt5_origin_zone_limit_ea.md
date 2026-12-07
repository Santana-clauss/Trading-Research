# XAUUSD Swing-Origin BOS Supply/Demand Limit EA (`XAUUSD_Origin_Zone_Limit_EA.mq5`)

## Why Replace `XAUUSD_VWAP_EMA_Regime_EA`?

Testing across **4,502 clean M15 Gold futures bars** (`yahoo_GC_F_15m_20261111T093701Z_a8cdfa78_normalized.csv`, Sep–Nov 2026) with `0.08R` spread/slippage cost and strict chronological **60% Development / 40% Out-of-Sample** splits showed that:
- Chasing market-close VWAP pullbacks (`v1.10`: **37.1% WR, PF 0.84, -8.68R**), Donchian breakouts (**26.2% WR, PF 0.51, -15.96R**), and Asian ORB breakouts without trend (**27.6% WR, PF 0.50, -11.32R**) all struggled in late-2026 gold price action.
- By contrast, **resting Limit Orders (`BuyLimit` / `SellLimit`) at the Swing-Origin Supply/Demand Base** after a causal `2/2` BOS displacement (`>= 0.70 * prior ATR`) stayed positive in **both** chronological Development and Out-of-Sample periods, even at **2x cost (`0.15R`)**:

| Preset (`ORIGIN_SWING_EXTREME`, `BE = 0.0`) | All (`n`, WR, PF, Net R) | Dev 60% (`n`, WR, PF, Net R) | OOS 40% (`n`, WR, PF, Net R) |
|---|---|---|---|
| **EMA20/50 Trend + 1.5R (`0.08R` cost)** *(Default)* | 37, **64.9%**, **2.29**, **+18.12R** | 18, 72.2%, 3.32, +12.53R | 19, **57.9%**, **1.65**, **+5.59R** |
| **EMA20/50 Trend + 1.5R (`0.15R` 2x cost)** | 37, **62.2%**, **2.04**, **+15.53R** | 18, 72.2%, 2.96, +11.27R | 19, **52.6%**, **1.46**, **+4.26R** |
| **Session 07–20 + 2.0R (`0.08R` cost)** | 69, **50.7%**, **1.61**, **+22.17R** | 37, 51.4%, 1.55, +10.77R | 32, **50.0%**, **1.67**, **+11.40R** |
| **Session 07–20 + 2.0R (`0.15R` 2x cost)** | 69, **50.7%**, **1.45**, **+17.34R** | 37, 51.4%, 1.40, +8.18R | 32, **50.0%**, **1.51**, **+9.16R** |

## Mechanical Rules (`XAUUSD_Origin_Zone_Limit_EA.mq5`)

1. **Causal `2/2` Pivots**: Swing highs/lows confirm strictly after 2 closed right-hand M15 bars.
2. **BOS Displacement**: First completed close beyond an unused pivot with body `>= 0.70 * prior ATR(14)` in the break direction.
3. **Swing-Origin Zone**: Marks Demand at `[low[m], max(high[m], high[m-1])]` around the lowest impulse origin bar `m` in the prior 20 bars (mirror for Supply).
4. **Pending Limit Sync**: Places a resting `BuyLimit` at `z.top` (or `SellLimit` at `z.bottom`) with SL beyond the far boundary (`0.25 * ATR` buffer) and TP at `1.5R` (default, `InpBreakEvenR = 0.0` so normal retests don't prematurely stop out winners). Automatically cancels unfilled limits if the zone breaks, expires (`96` bars), or EMA/session gates fail.
5. **Safety**: Strategy Tester + Demo trading enabled (`InpAllowOrders = true`); Real accounts remain locked (`InpAllowRealAccount = false`).
