# XAUUSD VWAP/EMA Regime EA v2.00

Source: [`XAUUSD_VWAP_EMA_Regime_EA_V2.mq5`](../mt5/Experts/XAUUSD_VWAP_EMA_Regime_EA_V2.mq5). The original EA is unchanged.

## What changed

- Keeps the existing signal engines and adds a capped multi-position option. `InpMaxOpenPositions` defaults to 3, but only on a hedging account. On netting/exchange accounts, v2 forces the cap to 1 because MT5 combines same-symbol deals into one position; independent per-trade stops cannot be represented there.
- Sizes each new entry to the smaller of `InpRiskPercent` and the remaining `InpMaxPortfolioRiskPct` budget. The combined budget includes open positions and this EA's working orders, measured from their stop prices using `OrderCalcProfit`. If an existing managed position/order has no stop or its risk cannot be calculated, v2 declines another entry.
- Adds `EXIT_PROFIT_LOCK_TRAIL` as the default exit. It starts moving each position's stop to at least `InpProfitLockR` after reaching `InpProfitLockStartR`, then trails the favorable price peak by `InpProfitTrailATR` after `InpProfitTrailStartR`. Stops only tighten; the EA stores each position's original risk and favorable peak separately so the R thresholds remain stable through trailing and terminal restarts.
- Checks the trade-server return code after stop modifications and close requests, and logs failed requests. Broker stop-distance rules still apply.
- Does not use partial take-profit by default. Existing repository research reported that an early breakeven move and a 50% partial exit reduced expectancy for tested variants; those small historical samples are not a forecast and do not test this v2 exit.

## Default risk behavior

The defaults allow up to three concurrent positions on hedging accounts, with a 0.50% equity risk budget per entry and 1.00% combined stop-risk cap. The existing five-entry daily limit still applies. These limits reduce exposure; they do not prevent losses from gaps, slippage, rejected stop changes, outages, or correlated trades. A stop price is not a guaranteed fill price.

V2 only opens on a valid existing strategy signal/zone. A profitable close does not cause an unconditional immediate re-entry; another valid signal and all risk/session filters must pass.

## Research and validation

MT5 documents `CTrade::PositionClosePartial` as hedging-only and says a `true` method return is not proof of server execution; check `ResultRetcode()`. Netting accounts hold one position per symbol, while hedging accounts may hold multiple positions. V2 therefore uses ticket-based position management and does not rely on partial-close support.

- [MQL5: `CTrade::PositionModify`](https://www.mql5.com/en/docs/standardlibrary/tradeclasses/ctrade/ctradepositionmodify)
- [MQL5: `CTrade::PositionClosePartial`](https://www.mql5.com/en/docs/standardlibrary/tradeclasses/ctrade/ctradepositionclosepartial)
- [MQL5: Account properties and margin modes](https://www.mql5.com/en/docs/constants/environment_state/accountinformation)
- [Repository strategy research and earlier exit comparisons](./mt5_xauusd_vwap_ea.md)

Before any live use, compile in MetaEditor and compare the old EA and v2 under identical MT5 Strategy Tester settings, using **Every tick based on real ticks**, broker-specific XAUUSD symbol data, realistic commission/spread/swap, and multiple in-sample and out-of-sample periods. Inspect net expectancy, profit factor, maximum drawdown, worst losing streak, total exposure, and trade count—not just win rate. Also run a demo forward test. The v2 profit-lock defaults have not been independently backtested here; no profit is guaranteed.

Attach only one copy per XAUUSD symbol/magic-number combination. Keep `InpAllowRealAccount=false` until independent testing and demo validation are complete.
