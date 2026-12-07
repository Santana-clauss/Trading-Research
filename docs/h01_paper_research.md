# H01 paper research runner

This is the first safe implementation step for the requested MT5 bot. It replays broker-exported M15 and H1 candles and compares the book's three H01 entry variants. It does **not** connect to MT5, submit, modify, or close broker orders, or calculate account-currency position size. No live execution is implemented.

## Frozen H01 rules

- Use standard M15 candles with UTC candle-open timestamps. Confirm 3/3 pivots only after the right bars close; detect the first close through each unbroken pivot.
- A BOS zone requires a same-direction body at least 1 prior-bar ATR. The zone is the full range of the last opposing candle in the previous 10 bars, and must be departed by the BOS close.
- Invalidate on a completed close past the far edge. Expire after 96 bars. Allow only the first zone touch.
- **A:** place a paper limit at the near zone edge after BOS close; it can fill from the next bar. **B:** after the touch, require the first same-direction candle close within the next three bars, then paper-enter at the next bar open. **C:** B plus the last completed H1 structure direction and H1 close/EMA50 alignment.
- Use a stop beyond the far edge by 0.1 prior ATR, a 1.5R target, stop-first resolution when both bracket levels occur in one OHLC bar, and a 32-bar time exit. Permit one open position per variant.

Use H1 bars exported directly from the same broker/feed as M15; do not reconstruct them in UTC because broker-hour boundaries can differ. The H1 structure and EMA context are joined to an M15 decision only when the H1 bar completion time is at or before that decision. The runner reports R-multiples, not lots or dollars; broker contract size, tick value, account currency, spread, and commission are not assumed.

The paper ledger defaults to 0.25% nominal risk per trade (a fixed percentage of starting equity) and a 1% daily realized-loss cutoff, with one open position per variant. Each of A/B/C has an independent ledger, so comparing all three can represent up to three hypothetical positions. The daily cutoff uses UTC dates and realized results only; open losses and gaps can exceed it. These are research controls, not guaranteed account-level risk limits or a live kill switch.

## Run

Export standard M15 and H1 candles for the same broker symbol/feed and preserve the original files. Validate both CSVs and confirm their timestamp convention/timezone first. The runner expects timestamps already converted to UTC and labeling candle opens.

```powershell
$roundTripCostR = [double](Read-Host 'Measured round-trip cost in R')
$slippagePoints = [double](Read-Host 'Measured market slippage in price units')
.\.venv\Scripts\python.exe -B -m scripts.run_h01_paper_research `
  --input data/raw/xauusd_m15.csv `
  --h1-input data/raw/xauusd_h1.csv `
  --output results/h01_paper_trades.csv `
  --round-trip-cost-r $roundTripCostR `
  --slippage-points $slippagePoints
```

Supply measured broker costs; do not copy costs from the Yahoo futures proxy or another broker. Output paths must be new; results are never overwritten. The CSV labels closed trades separately from open positions, next-bar entries, and unfilled limit orders at the end of the data. Unresolved rows are not closed-trade performance.

MetaTrader 5 and MetaEditor are installed locally, but the Python MT5 bridge and IC Markets history exports are not present. This CSV runner still cannot validate live execution or broker fills. The project blueprint also requires broker costs, multi-year data, chronological validation, and demo execution before any live deployment. Results from the currently available short Yahoo `GC=F` snapshot are not broker XAUUSD evidence and must not be used to enable live trading.

## Verification

```powershell
.\.venv\Scripts\python.exe -B -m pytest -q -p no:cacheprovider tests\test_h01_research.py
```

Tests use synthetic candles to check completed-H1 timing, stop-first resolution, first-confirmation behavior, daily paper loss gating, and input guards. They are software checks, not strategy results.
