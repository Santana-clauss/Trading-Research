# XAU/USD structure-zone retest: exploratory backtest

## Bottom line

No tested setup came close to a 90% win rate. The working Pine defaults (London/New York session gate, no EMA/ADX gate, 1R target) had a **55.0%** win rate on only **20** trades in the later 30% of this dataset. Its Wilson 95% interval is **34.21%-74.18%**. That is a research baseline, not evidence of a reliable edge.

The later segment was compared across multiple filters and targets; it is therefore **not an untouched holdout**. The full sample is only about two months of Yahoo gold-futures proxy data, not the user's broker XAU/USD feed. No real-money use is justified by these numbers.

## Data and method

- Source: `GC=F` 15-minute Yahoo snapshot, 2026-09-02 through 2026-11-11.
- 5,686 source rows; 4,502 had usable OHLC. The other 1,184 rows had null prices and were excluded, not imputed. No duplicate timestamps or non-null invalid OHLC geometry remained.
- Structure: 2-left/2-right pivots, made available only after right-side confirmation; BOS close; 0.7 prior-ATR directional body; last opposing candle zone; first retest and directional rejection/reclaim within two bars.
- Order model: signal at close, entry at the next bar open; 2 adverse ticks per market execution; 0.002% commission per side; stop-first if both bracket prices occur in one OHLC bar; one position at a time; 32-bar time stop.
- Chronological split: first 70% of bars for development, last 30% for comparison. All tested rows and individual trades are in the linked CSVs.
- Returns are net R relative to signal-close planned risk. The Pine broker emulator may differ on intrabar order sequencing and gaps. Actual spread, contract sizing, slippage, and broker commission must be supplied for a valid broker-specific test.

## Working-default cadence and results

| Period | Trades | Wins | Profit factor | Net expectancy | Median gap | 90th pct gap | Signals / 30d | No-signal days |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Development (70%) | 40 | 55.0% | 1.159 | +0.071R/trade | 16.75h | 77.05h | 24.00 | 54.0% |
| Later comparison (30%) | 20 | 55.0% | 1.271 | +0.114R/trade | 15.75h | 63.65h | 27.27 | 45.45% |
| Whole sample | 60 | 55.0% | 1.195 | +0.085R/trade | 16.75h | 74.00h | 25.35 | 50.7% |

On the later segment, the latest signal was 44.25 hours before the data ended. The maximum historical signal-free stretch was 75.75 hours. This is roughly 0.8-0.9 setups per calendar day on average, **not** a promise of one signal every day; nearly half of calendar days had none.

## What helped and what did not

- The session-only 1R reference is the most cadence-friendly candidate with positive results in both portions of this small sample. Its modest 55% hit rate is far from 90%; a 1R target also limits the payoff per winner.
- A trend-only gate reduced frequency and was negative in both portions.
- ADX/session at 1.5R looked strong in the later segment (14 trades, 57.14% wins, PF 2.197, +0.417R/trade) but was weak in development (32 trades, 37.5% wins, PF 0.744, -0.155R/trade). That reversal is a warning about regime dependence/selection, not a basis to enable it by default.
- The fully filtered trend+ADX+session setup produced only five later-segment trades at 1.5R, with a 40% win rate and a 79.5-hour median gap. It is too sparse and not supported as the default.

## Reproducibility and next test

Run `.\.venv\Scripts\python.exe -B -m scripts.backtest_zone_retest` to regenerate the CSVs and metadata. The current strategy source is `tradingview/strategies/xauusd_zone_retest_quant.pine`; TradingView compilation was not available here and remains unverified.

Before calling any configuration profitable: rerun on several years of the exact broker feed; include its tick size, spread, commission, and realistic fills; keep all design/selection data separate from a genuinely future holdout; compare Pine Strategy Tester fills with the Python trade ledger; and paper-trade. Do not optimize toward 90% or select the best row from this small matrix.
