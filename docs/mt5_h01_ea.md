# H01 MT5 Expert Advisor

`mt5/Experts/H01_XAUUSD_EA.mq5` is a native MQL5 Expert Advisor for an XAUUSD broker symbol, including symbols with a suffix after `XAUUSD`. Attach it to an M15 chart. It implements one selectable H01 variant per run:

- **A:** resting limit at the near zone edge after BOS.
- **B:** first directional candle close after the first zone touch, entered on the next bar.
- **C:** B plus the last completed H1 structure and EMA50 alignment.

The EA uses the research register's 3/3 confirmed pivots, 1-ATR BOS body, last opposing candle within 10 bars, first retest, 96-bar zone expiry, 0.1 prior-ATR stop buffer, 1.5R target, and a 32-M15-bar time exit. Stops move to entry after +1R. Risk sizing uses `OrderCalcProfit` and account equity, rounds volume down to the broker step, and skips trades below minimum volume.

## Safety and execution

- Strategy Tester is allowed by default; run A/B/C as separate passes with identical settings.
- Demo and live order submission are disabled by default. Demo requires `InpAllowDemoTrading=true`. Live requires both `InpAllowLiveTrading=true` and `InpLiveConfirmation=IC MARKETS XAUUSD LIVE`. This inherited confirmation phrase is broker-specific; it does not authorize HFM live trading. Keep both live controls disabled.
- The EA allows at most one position or pending order for its symbol and magic number. The 1% daily cutoff uses the MT5 broker-server calendar day and this EA's matching symbol/magic realized deal P/L, including recorded commission and swap; it is not account-wide or a guaranteed maximum-loss control.
- Broker stop-distance rules, execution slippage, commissions, financing and real-tick quality can change results. Confirm the exact IC Markets symbol and account contract settings in MT5.
- History initialization requests 2,000 closed M15 bars and retries every five seconds until the series is synchronized and at least 500 bars are available. No new entries are evaluated until ATR and structure initialization succeeds. Open-position breakeven/time-exit management continues while history is loading.
- Active zone state is held in memory and is rebuilt from the live stream, not restored on reattachment. The EA no longer cancels pending entry orders on initialization or unload; existing orders can remain at the broker while the EA is stopped, so inspect/remove them manually if needed. While stopped, zone invalidation and expiry cannot be monitored, but broker-attached SL/TP remain in place.

## Compile and backtest

1. Open `mt5/Experts/H01_XAUUSD_EA.mq5` in MetaEditor and compile. Resolve any compiler diagnostics before using it.
2. In MT5 Strategy Tester choose the exact HFM XAUUSD symbol, **Every tick based on real ticks**, M15, and the same date range for each variant.
3. Set `InpVariant` to A, B and C in separate runs. Use the actual account currency, leverage, deposit, commission and broker spread settings. Save each tester report and export the deal list.
4. Review data completeness, trade count, costs, drawdown and chronological development/validation/final holdout results before any demo run. The research register's 60/20/20 split leaves only 9.6 months of validation plus final holdout in a two-year sample, below its 12-month out-of-sample pilot floor; at least 30 months of history is needed to meet that time floor, and sample-size requirements may still fail. Do not select or tune a strategy based on the final holdout.
5. Only after reviewing those results, compile and demo-test with `InpAllowDemoTrading=true`. Keep both live controls disabled.

No IC Markets tick export or two-year Strategy Tester report is currently present in this workspace. Therefore no two-year result or profitability claim is made. The Python paper runner remains a separate CSV research tool; it does not verify MT5 fills or EA behavior.
