# Structure-zone retest strategy (research)

`tradingview/strategies/xauusd_zone_retest_quant.pine` is a separate Pine v6 strategy, not a replacement for the existing signal-only indicator. It submits simulated strategy orders, draws each candidate demand/supply zone and labels the reference entry, stop, and target. Use it on standard 15-minute candles. TradingView compilation and broker-feed behavior still require manual verification.

Paste the complete file into TradingView's Pine Editor, save it as a new strategy, and add it to a standard 15-minute chart for the same instrument/feed being evaluated. Inspect Strategy Tester and the displayed levels before creating an alert; use **Any alert() function call** for the close-confirmed setup alert. Pine compilation has not been verified in TradingView from this workspace.

## Frozen rule set

- Confirm 2/2 swing pivots only after the right-side confirmation bars have closed. A close through an unused confirmed swing is BOS/CHoCH.
- Require a same-direction break candle body of at least 0.7 prior ATR. Define the zone from the most recent opposing candle in the previous 20 bars; only retain a zone if the break closes beyond it.
- Consider only the first retest. Require a directional rejection/reclaim within two bars and an 08:00-17:00 local London or New York session by default. EMA50/EMA200 alignment and ADX(14) >= 18 are optional gates; enabling them can leave long quiet periods and is not proven to improve the edge.
- Put the stop beyond the far zone edge plus 0.15 prior ATR; reject a stop already crossed by the signal candle, wider than 4 ATR, or no wider than four chart ticks (the configured round-trip slippage floor). Default target is 1R. Close after 32 bars if neither bracket level is reached.
- Signal is known at the candle close and the strategy order fills at the next bar open in TradingView's emulator. Stop and target are fixed from the signal-close reference, so a gap can change realized R. Both touched in one OHLC bar is conservatively treated as a stop by the Python backtest; TradingView's emulator uses its own intrabar assumptions.
- The Pine defaults include two ticks of slippage and 0.002% commission per order. These are placeholders, not a claim about a user's broker; set realistic values before interpreting results.

## Reproducible local research

```powershell
.\.venv\Scripts\python.exe -B -m scripts.backtest_zone_retest
.\.venv\Scripts\python.exe -B -m pytest -q -p no:cacheprovider tests\test_zone_retest_backtest.py
```

The backtest writes:

- `results/zone_retest_backtest_summary.csv`: fixed price-action, one-filter ablations, and combined-filter comparisons at 1R, 1.5R, and 2R, split chronologically into 70% development and 30% holdout. Includes Wilson 95% win-rate intervals, net R, expectancy, drawdown, signal gaps/frequency, and quiet-day rate.
- `results/zone_retest_backtest_trades.csv`: timestamped simulated entries, exits, brackets, outcome and net R.
- `results/zone_retest_backtest_metadata.json`: data range, assumptions, and limitations.

Terminal open positions and unfilled next-bar entries are recorded in the metadata and excluded from closed-trade win/loss statistics. R returns are normalized to the signal-close planned risk; gaps can change actual realized R.

The supplied Yahoo `GC=F` snapshot is a gold-futures proxy with approximately 60 days of 15-minute data, not a broker's XAU/USD CFD feed. It contains null-OHLC rows (mostly provider placeholders outside the trading session); the run records their count and removes them rather than fabricating candles. This is too little history to certify a persistent edge, especially across volatility regimes. The 70/30 chronological split and tested variants are exploratory; after comparing rows, the later segment is no longer an untouched holdout. Results are descriptive, not an invitation to select the best row. The backtest uses causal confirmed pivots, a completed-bar signal, next-open entry, explicit costs, stop-first ambiguous-bar resolution, and a time exit. It does not simulate spread variation, queue priority, partial fills, financing, or portfolio sizing. Download several years of the target broker's data and reserve a new future period as an untouched test before relying on any result.

No parameter set can promise a 90% win rate. The default session-only 1R reference produced a 55.0% win rate on 20 exploratory later-period trades (Wilson 95% interval 34.21%-74.18%); it is nowhere near 90% and the sample is too small to establish an edge. Use net expectancy, profit factor, drawdown, signal frequency, and stability—not hit rate alone. A setup is not a trade recommendation.

The Pine table reports average and maximum elapsed hours between confirmed signals in loaded chart history and the current wait since the last signal. In this snapshot the session-only 1R preset produced a median 15.75-hour interval and 63.65-hour 90th-percentile interval in the exploratory later segment, with no signals on 45.45% of calendar days. The Python output also reports signals per 30 calendar days and maximum signal-free stretches. The optional ADX gate can suppress range signals, but the tested data does not establish that it improves expectancy; enabling it reduced signal cadence. Quiet periods are exposed rather than hidden by weakening the filters.
