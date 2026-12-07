# XAU/USD Supply and Demand Zone Mapper

The standalone Pine v6 indicator is [XAUUSD_Supply_Demand_Zone_Mapper.pine](../tradingview/indicators/XAUUSD_Supply_Demand_Zone_Mapper.pine). It maps price-action candidate areas; it does not read an order book, identify participants, recommend trades, draw entries, or calculate stops/targets.

The default chart view is intentionally minimal: local supply and demand zones, with the M15 zone layer enabled. Demand is shaded green and supply red; retested zones use a lighter fill, and invalidated zones turn gray. Zone text, structure labels, the status table, liquidity levels, and H4/H1/M5 layers are available as settings and are off by default.

## Structure and zones

- External pivots default to 5/5 bars; internal pivots default to 2/2. A pivot is used only after its right-side confirmation bars have elapsed. HH/HL/LH/LL and BOS/CHoCH labels are placed when known, not backdated to imply an earlier signal.
- By default, local zones require an external structure break and a same-direction candle body at least 0.7 prior ATR. The base is the last opposing candle in the prior 20 bars. Full-candle and body boundaries are selectable. The optional “External then internal” mode permits an internal break only when no external break occurs on that bar.
- A strong displacement plus the opposing-candle base is a price-action pattern. An “OB-pattern candidate” label is shown only when displacement is at least 1 ATR and a sweep or FVG proxy is also present. Neither label verifies institutional orders.
- Zone state progresses through Fresh, retest/mitigation, multiple retests, invalidation, or expiry. Retest reduces the freshness score; a favorable close-location reaction can add the separate reaction points. Invalidated and expired zones stop extending. The retained local-zone count is capped.
- The minimum display score filters a higher-timeframe candidate using its initial score. A qualifying zone remains visible through retests even if its live score falls below the threshold.

## Heuristic score (0–100)

The score uses the specification’s experimental weights: structure break 20, displacement up to 20, sweep proxy 15, relative volume 10, FVG 10, higher-timeframe alignment 10, freshness 10, and retest reaction 5. At creation, structure and freshness points are present; other points require their corresponding clue. Retests reduce freshness. A reaction can add its points once. Missing volume contributes no volume points; volume is never fabricated. The score is a clue checklist, not a probability, expected return, or ranking proven to improve performance.

## Liquidity and timeframes

- Equal highs/lows are confirmed-pivot pairs within the configured prior-ATR tolerance. Prior day/week levels use completed TradingView feed bars. Session extrema use the selected session hours and IANA timezones.
- A sweep requires price to trade beyond and close back through a mapped reference. These are OHLC sweep proxies, not observed resting stops.
- M15 zones are enabled by default; H4, H1, and M5 layers are optional and off by default. Only the latest candidate on each side per selected timeframe is displayed when enabled. On an M15 chart, the local zones already use M15 data, so a separate M15 overlay is suppressed to avoid duplicate boxes. On chart intervals above M15, the M15 overlay is suppressed rather than relying on incomplete lower-timeframe sampling. H4/H1 context can still contribute to local zone scoring even when their boxes are hidden.
- H4/H1/M15/M5 zones use completed source-timeframe bars (`[1]` values with `lookahead_on`). This intentionally adds up to one source bar of recognition delay. Local zones update on confirmed chart bars.

## Use and validation

Apply the complete file to a standard-candle XAU/USD chart. Enable any optional overlays in the indicator settings; zone text can be enabled separately from the zones themselves. Set the minimum score and per-timeframe visibility to manage clutter. Alerts are available for newly formed local zones, local invalidation, and confirmed liquidity-sweep proxies; no trade alerts are included.

The script has not been compiled or replay-tested in TradingView from this workspace. Before relying on it, compile it in Pine Editor and inspect historical and live behavior on the intended broker feed. Compare zone creation/retest/invalidation rates, first-retest reactions, timeframes, and score buckets on data not used to tune the rules. OTC volume may be tick volume or unavailable, and futures data is not identical to spot XAU/USD.
