# TradingView indicator: Milestone A

Compilation: UNVERIFIED in TradingView. No connected Pine compiler/browser session is available here. The source has local safety checks, which are NOT compilation or runtime validation.
Performance: NOT TESTED. No strategy, portfolio, fills or statistical edge is claimed.

The complete standalone script is tradingview/indicators/xauusd_sd_detector.pine. It needs no Python process, files, API key or library import. Existing Yahoo/CFTC tools and raw data remain unchanged. No strategy file is created in A; B/C require review first.

## Add it to your chart

1. Open your broker's XAU/USD feed in TradingView. Choose standard candles on an intraday chart, not Heikin Ashi, Renko or a tick/range chart. M15 remains the primary research interval.
2. Open Pine Editor, create a new indicator and replace the template with the ENTIRE local .pine file, including //@version=6.
3. Save as XAUUSD Candidate Zones Research A, then select Add to chart. This invokes TradingView's actual compiler.
4. Auto timeframe is on by default, so the current chart interval is the signal interval and the completed-bar context defaults to 60 minutes (1 hour). For comparable baseline research, use a standard-candle 15-minute chart. Manual mode remains available (15-minute signal / 60-minute context). Signals require a standard-candle intraday chart of 60 minutes or less, a strictly higher context interval, an enabled session window, and fresh directionally supportive macro data by default.
5. If compilation reports an error, record its exact message and line number. Do not interpret local Python checks as proof of compilation.
6. For a live intrabar preview alert, create a TradingView alert using **Any alert() function call** or **LIVE BUY preview (may repaint)** / **LIVE SELL preview (may repaint)**, with frequency **Once Per Bar**. Previews evaluate enabled retest models against active zones, completed HTF context, London/New York session hours, fresh macro alignment, volatility/volume gates, stop/target risk, and the checklist; they include Entry/SL/TP and a score marked "not probability." They may disappear before candle close. For confirmed, close-only alerts, use **Confirmed BUY** / **Confirmed SELL** with **Once Per Bar Close**. Model B is enabled by default. Models A, S, and M remain opt-in because their XAU/USD performance is unvalidated; M requires a completed structure break. Recreate existing alerts after updating the code because TradingView alerts snapshot script settings. Demand/Supply zone-test and sweep alerts are watch events only, not entries.
7. Alerts snapshot the script and inputs. Recreate alerts after changing settings. Alerts are notifications, not executed orders.

PowerShell copy command:

```powershell
Get-Content -LiteralPath .\tradingview\indicators\xauusd_sd_detector.pine -Raw | Set-Clipboard
```

No local compiler installation is required or claimed. TradingView access/market history depends on the user's account and selected feed.

## Exact structure and HTF rules

- The default structure preset uses left=2 and right=2 bars; Standard uses 3/3, Conservative 5/5, or Custom inputs. ta.pivothigh/low becomes available only on the right-confirmation candle. A circle is placed on the confirmation bar at that price, NEVER shifted backward to the original pivot.
- Known swing levels are tested before installing the newly confirmed pivots on a bar. A completed close strictly above an unbroken swing high is a bullish structure event; strictly below an unbroken swing low is bearish. Each level is consumed once. If contradictory levels would break simultaneously, neither direction is forced.
- A break opposite the last event direction is called CHoCH; an initial or same-direction break is BOS. These terms are this script's explicit price rules, not proof of institutional activity.
- The latest event sets structural direction. HTF becomes neutral if either swing side is not known, no event has occurred, the event is older than 48 HTF bars, or latest swing high <= previous swing high AND latest swing low >= previous swing low (a contraction proxy).
- Optional EMA50 agreement (off by default within the HTF gate) also neutralizes bullish structure if close <= EMA, or bearish structure if close >= EMA. Missing EMA blocks aligned signals.
- request.security uses ticker.standard for the current feed; EVERY returned HTF field is shifted [1] inside f_htf(), with lookahead_on and gaps_off. Only the preceding completed HTF observation is visible. No barstate.isconfirmed trick is used inside security.
- Auto timeframe mode is the default (`autoTf = true`): the signal timeframe follows the chart and the context timeframe follows the selected anchor (1H by default) or the dynamic mapping. Manual mode uses the 15-minute signal and 1-hour context by default. Signal charts above 60 minutes are blocked so a bar cannot open in a session window and issue a close-only signal hours after the window. Context is raised to a safe timeframe if it is not greater than the signal timeframe.
- Completed context updates at the next HTF opening; signals still wait for the entry-bar close. At an exact H1 boundary this can add up to one M15 bar of recognition delay. This conservative lag is deliberate.
- `requireHtf` is off by default, allowing signals while completed HTF bias is neutral. Turning it on requires a matching, non-neutral HTF bias and also activates its optional EMA gate. `strictHtfSync` remains on by default and blocks signals against a clearly directional HTF bias even while `requireHtf` is off. To require a matching directional HTF bias, enable `requireHtf`.
- `requireLocal` is off by default; enabling it additionally requires current entry-chart structure alignment and absence of the contraction proxy. These are heuristic range/conflict definitions, not a complete regime classifier.

## Zone rules and lifecycle

A directional BOS OR CHoCH candle must have a same-direction body or volume expansion and, by default, abs(close-open) >= 0.5 * PRIOR ATR14 (or range >= 1.2 * 0.5 * ATR or relative volume >= 1.2). The prior ATR excludes the break candle. The threshold can be independently disabled.

Zone origin detection (`baseDetection`):
- `Origin swing base` (default): Identifies the origin of the displacement impulse in the preceding search window (the accumulation base at the swing low for demand, or distribution base at the swing high for supply).
- `Last opposing candle`: Scans backwards for the last candle of opposing color before the break.
- `Fair Value Gap (FVG)`: Detects a 3-bar imbalance gap created during the displacement break.
- Full high/low boundaries are default; Body is the alternative. Require positive width and a break close beyond the near edge.

The zone exists at the completed break candle, not at its historical origin. Box left edge is creation time. It cannot be retested on its creation candle. Active zones expire after 8 elapsed hours by default (configurable), independent of chart timeframe. Unresolved Entry/SL/TP reference lines also stop extending and are marked expired after the same period; they are not still-live trade calls. Up to 40 newest zones are retained in signal state; the oldest is pruned at the cap.

A touch is high >= bottom AND low <= top on a later bar. A retest episode increments only when overlap changes from false to true. Consecutive overlapping bars count once. At least one non-overlap bar is required to start another episode. Gap-through bars with no overlap do not get a fictional touch.

For display and monitoring, a zone is marked RESPECTED when a candle tests the zone without invalidating the far boundary, and shows either:
1. In-bar rejection: a long lower wick into demand with close in upper range or reclaim above top; or upper wick into supply with close in lower range or reclaim below bottom.
2. Post-touch departure: within the confirmation window, price departs away from the zone in the trade direction (closing above demand top/touch high for demand, or below supply bottom/touch low for supply).
This is a closed-bar price-action definition, not proof of institutional orders. The most recent respected zones remain visible for 24 elapsed hours from that rejection by default (configurable), even if later invalidated/expired; their box ends on the invalidation/expiry bar and is visually distinguished from an active zone with clear tags ("RESPECTED DEMAND (24h)" / "RESPECTED SUPPLY (24h)"). Display selects the newest eligible zones, up to 3 per side by default (configurable, maximum 20). The status table reports the number of retained zones respected within the configured lookback (24 hours by default).

Close invalidation (default) requires a strict close beyond the far boundary; Wick uses strict high/low beyond it. Equality at the boundary is not invalidation. A zone is still eligible at exactly its configured lifetime and expires only after that elapsed time. Oldest zones are pruned when maxZones=40 is exceeded, including active zones if necessary; this bounds script resources.

By default, repeatVisit is enabled (`repeatVisit = true`) and `firstOnly = false` to allow zones to rearm when revisited after price leaves and returns. If all gates fail on a touch, the default Model B does not pretend to have signalled that earlier touch.

Box status/extension updates dynamically on every tick of the live candle (`barstate.islast`), highlighting real-time retests and sweeps as they occur. Historic signal markers are not relocated or deleted by zone invalidation. Pruned old drawings disappear by the documented cap, not by hindsight selection.

## Entry rules

The default signal path is Model B only. Entries are evaluated on a confirmed standard-candle close of the configured signal timeframe; a live zone-test label is only a watch state and never previews entry/SL/TP levels.

Model B requires a later bar (not the touch bar) within `confirmBars` after the first touch. The default `Rejection or Reclaim` rule accepts a directional rejection-wick candle or a directional close beyond the zone edge; `Reclaim + retest break` remains available as a stricter option requiring a close beyond the first touch bar's extreme too. `requireLocal` is off by default. `requireHtf` is also off by default, but `strictHtfSync` still blocks entries against a clearly directional completed HTF bias while allowing neutral HTF states. The session default is `All`; volatility, volume and body filters remain optional.

Models A (touch), S (sweep) and M (momentum break) remain optional research variants, but are disabled by default. A is a close-observed overlap, not an intrabar limit fill. S requires a far-edge sweep and recovery on the signal bar. M is a separate structure-break hypothesis. Do not combine variants when comparing results; change one setting at a time and record the configuration.

The live bar may display a single `DEMAND/SUPPLY TEST IN PROGRESS` label when an eligible zone is currently overlapped. If the default Model B conditions temporarily pass before close, it instead displays a `LIVE BUY/SELL PREVIEW` label with provisional Entry/SL/TP/R and sends an intrabar alert. This preview can disappear before close; the non-repainting confirmed marker and level set appear only if all conditions still pass at close.

Supported confirmation rules (`confirmRule`) remain configurable: `Rejection or Reclaim` (default), `Reclaim + retest break`, `Market Structure Shift (MSS)`, `Directional close`, and `Reclaim near edge`.

Signals are spaced by at least `minSignalBars = 3` and default to one per visit. Signal tooltips default off to avoid duplicate badges. One Entry/SL/TP set is retained by default; prior signal drawings are removed when a newer setup is stored.

## Hypothetical price levels

- BUY SL = floor_to_chart_tick(bottom - max(prior ATR*stopAtr, chart tick*1)), where `stopAtr` defaults to 0.2 ATR (calibrated to absorb gold liquidity wicks).
- SELL SL = ceil_to_chart_tick(top + max(prior ATR*stopAtr, chart tick*1)), where `stopAtr` defaults to 0.2 ATR.
- No universal gold pip or lot/contract conversion is used. No position sizing or monetary risk is presented.
- Require a stop distance of at least one tick and the signal bar low>SL for a BUY or high<SL for a SELL. This rejects signals whose proposed stop was already crossed during their setup bar.
- Fixed target = entry +/- targetR * risk, rounded toward entry to a chart tick (default 1.5R, configurable).
- Nearest opposing zone mode chooses the closest near edge AHEAD of entry among currently valid retained opposite zones. If no opposing zone has formed yet, it automatically falls back to Fixed R rather than cancelling the signal. Same-bar broken/expired zones are excluded.
- Planned gross price R = direction*(target-entry)/abs(entry-stop); require positive reward and plannedR>=minimumR. It is not net of spread/slippage/fees.
- Level lines: Blue entry, red SL, and green TP lines (width 2) begin at a confirmed signal and project right with compact labels. While active, labels track forward. Once a later closed bar crosses a level, the lines freeze and the label says `TP observed` or `SL observed`; if both are crossed in one OHLC bar, stop observation takes priority.
- Crossings are display observations only, not fills, win/loss counts, P&L, or a backtest. Performance remains NOT TESTED. Signals from the close do not test exits against earlier prices in the same signal candle.

## Filters and displays

The indicator automatically uses the selected TradingView chart's OHLCV feed, plus completed higher-timeframe and daily values via request.security. Zone state and confirmed signals update on completed entry bars. A separate realtime preview can appear on the forming bar and may disappear before close. A closed market provides no new bars, and loaded history/data availability is controlled by TradingView and the selected broker feed. Pine cannot fetch arbitrary external URLs or use a local Python/yfinance file. Users must separately create a TradingView alert to receive notifications.

`Selected` is the default session setting: 08:00-17:00 Europe/London and 08:00-17:00 America/New_York are enabled; Asia is off. Signals may qualify throughout either selected session, not only near the open. These full-session windows are configurable researcher choices, not a proven optimal or guaranteed-high-liquidity interval. The session gate applies to confirmed and preview entries; candidate zones can form outside these hours but signals cannot. Windows use IANA timezones and adjust for DST. Pine checks bar-open membership; signal charts are limited to 60 minutes so a qualifying close cannot arrive hours after a session window ends. The user can select other sessions or `All`; `Chart market open` uses the symbol's `session.ismarket`, which is not an independent liquidity or broker-availability detector. Sessions do not apply an exchange holiday calendar. Overlapping selected sessions form a union. Shading is display-only.

**Released macro gate (on by default):** requests the completed daily TradingView FRED symbols `FRED:DFII10` (10-year inflation-adjusted Treasury yield) and `FRED:DTWEXBGS` (broad trade-weighted U.S. dollar), compares the latest completed observation with 20 prior observations, and ignores a series if its latest observation is older than seven calendar days. A real-yield fall of at least 0.10 percentage points or broad-dollar fall of at least 0.25 index points contributes +1 gold-supportive point; rises of those sizes contribute -1. By default, a signal requires at least one usable series and a nonzero combined macro score aligned with its direction. If neither symbol supplies a fresh usable series, the HUD reports missing/stale context and the macro gate blocks signals; users may change the symbols or explicitly turn the gate off. The HUD shows actual comparison deltas, observation dates, and macro direction. This is delayed released macro context—not a calendar-event filter, a forecast, COT, or a claim that either factor mechanically determines gold.

This same released-series logic is implemented in the research dashboard's `src/fundamentals.py`. It uses public FRED observations; the Pine indicator requests the TradingView-hosted FRED symbols rather than reading a local file or making an arbitrary HTTP request. Symbol availability, release timing, and provider revisions must still be verified on the user's TradingView feed.

Optional ATR-percent filter: 100*prior ATR/prior close within inclusive min/max. It is a simple volatility proxy, not a fitted regime model.
Optional relative volume: current completed feed volume / mean of the previous 20 volumes >= the configured threshold (1.2 by default). Missing/zero current volume or missing/zero denominator BLOCKS signals when enabled. A separate option applies the same threshold to the structure-break candle before creating a zone; it defaults off so feeds without meaningful volume still show price-action candidates. It never invents centralized spot volume, trade aggressor direction or OFI. Both volume gates default off.
The default signal model is B (post-touch confirmation). Models A (first touch without a closed-bar rejection), S (far-edge sweep and recovery), and M (structure-break displacement) are opt-in hypotheses because their XAU/USD performance is unvalidated. Live previews are explicitly provisional; confirmed signals still require the entry candle to close. These are deterministic OHLCV rules, not validated predictions.
Prior-bars volume-profile proxy (hidden by default): previous 96 bars only, 24 configurable price rows, with each candle's chart-reported volume spread uniformly across its high-low range. POC is the highest-volume row; VAH/VAL enclose the configured 70% value area. This is NOT TradingView's built-in lower-timeframe volume profile and does not know the within-bar traded-price distribution. It is feed-dependent and particularly weak for OTC XAU/USD tick volume. The proxy is context, not an institutional-flow signal. The separate high-confluence ranking gives one point each for matching HTF direction, local structure direction, a confirmed retest, close on the favorable side of profile POC, close outside the profile value area in the signal direction, EMA20/EMA50 alignment, and relative volume. The default display threshold is 4/7. Macro alignment is a separate required gate, not folded into the checklist. Neither is a win probability or expected return.
Body fraction applies to the signal candle; departure/body ATR applies to the structure-break candle.
Distance filter defaults off. These settings genuinely gate signals when enabled; they are not decorative.
Previous-day high/low display uses completed daily [1] values; it does NOT gate signals. A day means this feed's bar boundary, not a universal gold session.
Display toggles for zones, pivots, structure, markers, reason labels, levels, shading, prior-day levels and table are independent of signal qualification.

The table distinguishes chart/entry/HTF, completed HTF bias, closed chart structure, latest hypothetical setup and observed level state, active/retained/recently respected zone counts, session/ATR/volume gates, released macro deltas/dates and macro-gate status, profile proxy levels, the high-confluence count/threshold and feed limitations. Historical markers remain visible as historical events; their chart presence does not mean a new alert is being issued. It explicitly reports performance as NOT TESTED.

## Research decisions and data boundaries

The curated source catalog includes official Pine references and FRED series metadata in research/sources/catalog.json. Every implemented or considered feature is mapped in research/research_to_code.csv.

S01 gold price-discovery evidence motivates fixed session comparisons, not a guaranteed London/New York edge. S10 provides released real-yield and broad-dollar observations; these are context, not deterministic predictors, and the chosen lookback/thresholds need out-of-sample ablation. S06 multi-month momentum motivates testing trend context, but its horizon does not validate H1/M15 rules. S02 equity OFI evidence is used to AVOID mislabelling chart volume; optional relative volume is a new unsigned-volume hypothesis. S07 stop-policy research motivates explicit risk tests, not these exact stop parameters. S08 motivates fixed definitions, a small baseline and honest uncertainty. Numeric zone/ATR/EMA/rejection thresholds remain researcher-chosen hypotheses. The elapsed-time zone lifecycle and explicit rejection marker are deterministic visualization rules, not validated trading advantages (R22).

LibraryCOT is a genuine supported TradingView access route, not technically impossible. It is NOT imported or used here: symbol/category mapping, actual release availability and archive revisions must be audited before a causal weekly gate. Existing Python COT remains available externally. No arbitrary local Python/yfinance CSV can be read by this standalone indicator.

Actual order-book event OFI, cancellations and depth are not recoverable from ordinary OHLCV. Pine has specialist supported footprint capabilities for some symbols/accounts, but that is not automatically a complete book or available on this broker XAU/USD feed. A uses none of it. Historical broker spreads, commissions and slippage are also NOT inferred from candle range; no fake cost filter is offered.

Equal highs/lows, prior-session extrema and liquidity-sweep gates are feasible price proxies but deferred due insufficient direct evidence and added selection complexity. Prior-day levels are the descriptive alternative. No claim of actual hidden institutional orders, stops or trader identity is made. No additional default filters are justified by their names.

## Visual acceptance checklist (must be run in TradingView)

Record each observation, feed, settings and script hash in research/pine_validation_runs.csv. The CSV initially has only a header: no compilation/trade results were invented.

1. Compile and add to a standard M15 XAU/USD chart. Record exact editor warnings/errors and script version. Confirm no runtime errors after loading sufficient history. The default 08:00-17:00 London/New York sessions use IANA timezone/DST handling and bar-open membership.
2. Bar Replay: before a right-confirmation bar closes, no pivot should be available. After close, its dot is on the confirmation candle, not on the old pivot.
3. Step through a BOS/CHoCH. The box begins at the closed break candle, and no touch entry appears on that candle. Verify the chosen prior opposing candle and displacement arithmetic.
4. During a forming H1 candle, its unfinished high/low/close must not influence HTF bias. Record closed-bar signals; reload with identical data/settings and compare timestamps.
5. Verify adjacent overlap bars remain a single episode; leave and revisit to get touch2. Check firstOnly blocks it. Verify no model repeats during the same visit.
6. Enable A only, then B only. B must occur strictly after touch, not on it. Check the default `Rejection or Reclaim` rule and the stricter `Reclaim + retest break` option, the confirmation window, neutral/conflicting HTF handling, and missing-volume behavior.
7. Check long SL below zone, short SL above; gross R after tick rounding; reject prior stop crosses and missing opposing-zone target. Step into later simultaneous SL/TP OHLC range: stop observation wins, without a claimed fill.
8. Verify that only completed FRED observations are used; check the displayed observation dates, stale/missing-series behavior, 20-observation deltas and directional gate. Compare macro gate on/off only as a predeclared out-of-sample ablation.
9. Toggle every signal filter separately and keep dates/data fixed. Toggle visuals independently: they must not change signal qualification. No signal means inspect session, macro, warmup, bias, touch counts and gate table rather than lowering thresholds until attractive.
10. Verify session boundaries around March/November DST changes, retaining IANA zones. Compare bars using bar-open membership.
11. Switch to H1 with default settings: session-open signal evaluation remains available, using a safe higher HTF. Charts above H1 are blocked.
12. Create a paper alert using Any BUY/SELL setup or a direction-specific/high-confluence alert with Once Per Bar Close; confirm no open-bar trigger. The script cannot create a running TradingView alert itself. Recreate alerts after settings change.
13. Compare the prior-bars POC/VAH/VAL proxy with the platform's built-in profile on the same session. Differences are expected because this proxy allocates each bar's volume uniformly through its high-low range rather than using lower-timeframe trades. Confirm profile values at each signal use only earlier bars and inspect both exchange-volume futures and OTC tick-volume feeds separately.

## Local checks and later performance validation

```powershell
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m pip check
.\.venv\Scripts\python.exe -B -m src.pine_audit
.\.venv\Scripts\python.exe -B -m pytest -q -p no:cacheprovider
Get-FileHash -LiteralPath .\tradingview\indicators\xauusd_sd_detector.pine -Algorithm SHA256
```

The audit only checks a narrow set of delimiters/timing guards and known request forms; it is NOT a Pine grammar parser/compiler, simulated Pine execution or profitability test. Source mutation tests verify it catches removed timing safeguards. Python tests also validate traceability and preserve existing downloader/parser/COT coverage. TradingView compilation and replay remain manual acceptance steps.

For existing data tools (not dependencies of this indicator):

```powershell
.\.venv\Scripts\python.exe -m src.yahoo_data --interval 1h --period 1mo
.\.venv\Scripts\python.exe -m src.yahoo_data --interval 15m --period 1mo
.\.venv\Scripts\python.exe -m src.data_loader --input data/raw/xauusd_m15.csv --timeframe 15min
.\.venv\Scripts\python.exe -m src.cot --year 2023 2024 2025
```

Set the broker timezone in config.json before naive broker CSV validation. Yahoo GC=F differs from spot/CFD feeds and has limited intraday retention. Existing real Yahoo snapshots failed OHLC checks and were preserved; no cleaning or redownload is part of A.

research/pine_ablation_plan.csv defines later A/B, HTF/EMA, freshness, session, ATR/displacement, volume, body, distance, confirmation and target comparisons. Each starts from a frozen baseline; the combination is predefined rather than selected from the best historical curve. All observed performance fields remain NOT TESTED until Milestone C. Compare identical feeds/periods/costs, record every parameter set and failure, use chronological untouched holdouts and purged/embargoed walk-forward folds. Account for serial dependence and multiple comparisons; no significance claim from win rate or screenshots.

Known remaining limits: actual Pine compilation/replay unverified; chart feed revisions and loaded-history start can change recalculated pivots/EMA; bounded drawings prune old zones/levels; OHLC paths and actual spreads/fills unknown; A close-touch is not an intrabar limit fill; neutral states can be conservative; source papers do not establish these thresholds; no strategy or performance test is included in A.

## Compiler correction: CE10150

The user-reported text identifier compiler error was corrected by renaming the function parameter to noteText and the local setup-label variable to setupText. Drawing function text= named arguments remain unchanged. Latest full offline suite: 81 passed; source audit passed. Successful TradingView recompilation remains UNVERIFIED; replace the entire editor source with the corrected local file and compile again.

## Historical chart display

Signals are evaluated on all loaded historical closed bars as well as new closed bars. They are not restricted to barstate.islast or realtime. Only the compact table is last-bar-only.

Historical BUY/SELL shapes remain across loaded history. Historical entry/SL/TP dots default off to reduce clutter; enable `showHistoricalLevels` to show them. Use the Data Window to inspect a signal's exact reference prices and planned R.

Archived historical zone boxes default off; if enabled, they are gray and explicitly labelled not monitored, and do not re-enter signal or target selection. Oldest archives are pruned at the configured cap. Retained signal level sets are capped separately; historical dots are plot series and do not consume line objects.

The status table now counts BUY and SELL signals in the LOADED chart history, not trades, wins or future predictions. A zero count can mean insufficient history, mismatched chart/entry timeframe or no qualifying setups. Use standard M15 XAU/USD with Entry15 and HTF60 for the default configuration. Enabling more historical drawing retention does not weaken filters or invent setups.

Scroll left after adding the script. Loaded history depends on TradingView and account/feed availability; max_bars_back controls series-reference buffers, not a last-1000-bars calculation window. Historical alerts are not replayed as notifications. Use Bar Replay to inspect when each signal became known. Successful TradingView recompilation remains unverified locally.


## BUY / SELL display clarification

Qualified entry markers use green BUY and red SELL labels. TOUCH identifies optional model A, SWEEP model S, CONFIRMED model B, and BREAKOUT model M. The default configuration enables only confirmed model B. Zones say BUY AREA - demand (not entry) or SELL AREA - supply (not entry); those areas are candidates, not entry instructions. The table explains entry markers and blue entry/red stop/green target price levels. Replace the entire Pine Editor source to load the updated defaults; successful TradingView compilation remains unverified locally.


## Readable chart defaults (supersedes earlier defaults)

Newest two active zones per side are visible; hidden zones remain eligible for signals and opposing targets. Archives, pivots, structure/reason labels and historical price dots default off. One level set and a compact table remain. Detailed table is optional. Confirmed zone status records a past signal.

Touch A defaults off. B defaults to Rejection or Reclaim: a later directional candle within the confirmation window must show a rejection wick or close beyond the zone edge. The stricter Reclaim + retest break option additionally requires closing beyond the first retest candle extreme. Retest extremes stay fixed during the visit. Entry-timeframe structure alignment and mandatory HTF-bias alignment default off; strict HTF sync still blocks entries against a known directional bias. London and New York 08:00-17:00 local sessions are selected by default, with Asian off; qualifying setups can occur throughout those sessions. A fresh, directionally supportive FRED real-yield/broad-dollar context is also required by default. Active zones and unresolved plan lines expire after 8 hours. These are transparent research filters, not validated signals or evidence of improved performance; performance is NOT TESTED.

Replace full Pine source and reset indicator settings to load new defaults; recreate alerts. Replay checks: no touch-only or same-touch-bar B entry; later qualifying close produces one marker; invalid/expired zones cannot signal; visual toggles do not change signals. Compilation: UNVERIFIED locally.


## Heuristic scores and research limits

The script has no XAU/USD outcome dataset, validated trading edge, or measured win-rate evidence. Previously shown numeric "respect rates," expectancy figures, and claims of institutional orders were not supported by a reproducible study and have been removed. The indicator's scores must not be interpreted as probabilities or evidence of hidden orders.

The zone score is a hand-specified 0-100 ranking index (freshness 25, displacement 10-25, prior-extrema sweep 5 or 20, HTF state 0/8/20, prior-bars POC overlap 0/10). Tier labels only bucket that index; a score of 70/100 does not mean a 70% chance of success. The separate 0-7 setup checklist is also descriptive, not calibrated.

The default closed-bar retest model is a falsifiable starting hypothesis, not a highest-probability guarantee. The code does not calculate a valid strategy win rate: OHLC level crossings do not model order fills, spreads, slippage, commissions, gaps, or intrabar event order. No performance number is displayed as a result.

Before making a performance claim, freeze the rule and data feed, run an explicit strategy/backtest with costs and realistic fill assumptions, compare one filter at a time, and retain an untouched chronological holdout or walk-forward evaluation. Record failed variants and account for multiple comparisons, serial dependence and parameter selection. See `research/pine_ablation_plan.csv`; all performance fields remain NOT TESTED.

### 4. Clean Chart Mode & Visual Decluttering

To eliminate visual noise and keep charts pristine:
- **Clean Chart Mode (`cleanChartMode = true`, default)**:
  - Caps visible zones to the newest eligible zones per side, up to `visibleZonesPerSide`.
  - Filters the display using the heuristic score floor; hidden zones remain available to signal logic.
- **Right Edge Zone Labels (`zoneLabelStyle = "Right edge summary"`)**:
  - Uses compact tags such as `DEMAND TIER 1 (score 85/100) | Fresh [2740.50 - 2743.20]`.
- **Decluttered Profile Steplines**:
  - Profile POC/VAH/VAL steplines default to off (`showProfile = false`), preserving a clean price chart.
- **Live watch and signal preview labels**:
  - Shows a zone-test-in-progress watch label when a zone is being tested without a qualifying model.
  - When an enabled signal model qualifies intrabar, shows its model, provisional entry/SL/TP, and 0-7 checklist score. It is explicitly a repaintable preview, not a confirmed signal or fill.
- The default keeps one confirmed Entry/SL/TP set; signal tooltip labels and historical level dots default off.

### 5. Interactive Signal Badges & Tooltips (Click / Hover)

Signal tooltips are optional and default off (`showSignalTooltips = false`) to avoid duplicate chart labels. When enabled, they show:
- Clicking or hovering over any signal marker on the chart opens an interactive tooltip detailing:
  - Exact reference **Entry Price**
  - Planned **Stop Loss** (and risk distance)
  - Planned **Take Profit** (and reward distance)
  - Planned **Risk/Reward Multiple** (e.g. 1.50R)
  - **Execution Model**: Model A (Early Touch), Model S (Fast 1-Bar Sweep), or Model B (Confirmed Reclaim)
  - **Heuristic Zone Score** (/100; not a probability)
  - **Checklist Score** (/7; not a probability)
  - **HTF Context** and a feed-based candle/volume classification
- Retained across chart history (up to 100 recent signals).

### 6. Nearest candidate supply and demand levels

To reduce chart clutter:
- The script scans active zones and highlights the nearest candidate demand below price and supply above price.
- **On-Chart Projections (`showNearestLevels = true`)**:
  - Automatically draws dashed projection lines with price tags directly to the right edge:
    `KEY DEMAND [score 85/100]: $2740.50 - $2743.20`
    `KEY SUPPLY [score 80/100]: $2765.00 - $2768.50`
  - In the HUD table, active distances and exact price ranges are updated as chart data updates.

### 7. Multi-timeframe alignment: default 15m signal / 1H context

The default signal timeframe follows the chart and the completed higher-timeframe context is 1 hour. The compact and detailed tables show the effective intervals; manual mode provides a fixed 15-minute signal interval.

**Default alignment rules**:
- `requireHtf` is disabled by default, so neutral completed HTF bias does not by itself block signals. Enable it to require matching, non-neutral higher-timeframe structure.
- `strictHtfSync = true` (default):
  - When 1H HTF bias is **Bearish**: 15m and all lower timeframes are **strictly blocked from generating BUY signals**. Only SELL setups entering supply are permitted.
  - When 1H HTF bias is **Bullish**: 15m and all lower timeframes are **strictly blocked from generating SELL signals**. Only BUY setups entering demand are permitted.
  - When HTF bias is **Neutral**, signals are allowed by default; enabling `requireHtf` blocks them until a directional bias is established.
- `htfAnchor`: When auto timeframe mode is enabled, selects a 1H, 4H, daily, or dynamically mapped context interval.
