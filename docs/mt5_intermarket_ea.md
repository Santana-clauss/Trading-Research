# Intermarket Liquidity MT5 Expert Advisor (Blueprint System B)

`mt5/Experts/Intermarket_Liquidity_EA.mq5` (compiled binary `mt5/Experts/Intermarket_Liquidity_EA.ex5`) implements the multi-symbol **Intermarket Intelligence System** specified in `docs/Intermarket_Trading_Hypothesis_Research_Blueprint.pdf` across **US100**, **US30**, **XAUUSD**, and **XAGUSD**.

## Key Fixes & Architecture

1. **Multi-Symbol Leader -> Follower Engine (`OnTick`)**:
   - Attach the EA to the **Follower** chart (`XAUUSD`, `XAGUSD`, `US30`, or `US100` — unsupported symbols such as `EURUSD` are rejected unless `InpLeaderSymbol` is set explicitly).
   - With `InpLeaderSymbol = "AUTO"`, `XAUUSD` pairs with `XAGUSD` (explicitly matching USD-quoted symbols so `XAGEUR`/`XAUEUR` are never selected), and `US30` pairs with `US100` / `NAS100` / `USTEC`. You can also test any of the 12 ordered pairs (e.g., `US100` -> `XAUUSD`) by entering the exact broker leader symbol.
2. **Zero-Look-Ahead Level Definitions**:
   - **PDH / PDL** and **PWH / PWL**: frozen from strictly completed previous daily/weekly bars.
   - **Completed Session H/L** (Asia, London, New York): tracked bar-by-bar and frozen only after each session closes.
   - **Confirmed M15 Swings** (`3/3` pivots): only published after the right confirmation bars close.
   - Default `InpLevelFamily = LVL_ALL_LIQUIDITY` enables all of the above (`LVL_PDH_PDL` remains selectable for strict Blueprint Section 20 testing).
3. **Mechanical Events & Anti-Double-Counting**:
   - Volatility-normalized sweeps (`InpSweepToleranceATR * ATR14` with `InpMinSweepPoints` floor) and rejections.
   - Breakout Failure within `InpFailureWindowBars`.
   - 3-candle FVG lifecycle & invalidation mode (`EVT_FAM_FVG_INVALIDATE`).
   - Per-level cooldown (`InpEventCooldownBars`) prevents consecutive bars from firing duplicate triggers.
4. **Causal Lead-Lag Matching & Next-Bar Open Entry**:
   - Enforces `InpMinLeadLagMinutes` (default `1` minute to exclude simultaneous macro spikes) through `InpMaxLeadLagMinutes` (default `30` minutes).
   - Executes `ENTRY_NEXT_OPEN` at the opening tick immediately following the confirmed closed bar, with `OrderCalcProfit` % equity risk sizing, `SYMBOL_TRADE_STOPS_LEVEL` validation, `InpMinStopATR` cushion, daily realized loss limit, and optional CSV export (`MQL5/Files/intermarket_events_<symbol>.csv`).
5. **Same-Side Re-entry After a Full Close**:
   - `InpReopenAfterClose = true` reopens a fully closed managed position in the same direction and volume, including closures from SL, TP, time exit, or manual close. Partial closes do not trigger a re-entry.
   - The replacement SL/TP keep the original price distances from the new entry. Re-entry still obeys the EA's risk-per-trade, daily loss, max-trades, max-open-positions, spread, session, rollover, and broker stop-distance guards. Rejected re-entries are reported in the Journal.
6. **Safe Demo / Live Guards**:
   - Strategy Tester executes trades automatically.
   - On live/demo charts, `InpAllowDemoTrading = false` and `InpAllowLiveTrading = false` by default; the EA stays attached in **Safe Monitor Only** mode (chart lines, dashboard, alerts, and Journal logs active) until you explicitly set `InpAllowDemoTrading = true` (Demo) or `InpAllowLiveTrading = true` + `InpLiveConfirmation = "INTERMARKET LIVE"` (Live).

## Installation & Testing in MetaTrader 5

1. Copy the updated `mt5/Experts/Intermarket_Liquidity_EA.mq5` and `mt5/Experts/Intermarket_Liquidity_EA.ex5` into your MT5 Terminal data folder under `MQL5\Experts\`, then right-click **Expert Advisors -> Refresh** in MT5 Navigator.
2. Make sure `US100` (or `NAS100`/`USTEC`), `US30`, `XAUUSD`, and `XAGUSD` are visible in **Market Watch** and have M1 history downloaded.
3. **For live/demo order placement**: attach to `XAUUSD`, `XAGUSD`, `US30`, or `US100` (`M1` chart recommended), enable **Algo Trading**, and set `InpAllowDemoTrading = true` on a Demo account.
4. **For Strategy Tester**: select **M1** timeframe, **Every tick** or **1 minute OHLC**, choose at least **1–3+ months** (or chronological Development / Validation / Final Holdout splits per Blueprint Section 15), and optionally enable `InpExportEventCSV = true` to inspect Blueprint Section 11 event/match statistics via `src/intermarket_ea_audit` (`summarize_blueprint_event_csv` in `src/intermarket_ea_logic.py`).

