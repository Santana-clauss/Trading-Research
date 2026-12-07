# XAU/USD Confirmed Trading Signals

The independent Pine v6 indicator is [XAUUSD_Trading_Signals.pine](../tradingview/indicators/XAUUSD_Trading_Signals.pine). It calculates its own pivots and structure; it does not read or draw supply/demand zones and does not depend on the zone mapper.

## Signal sequence

1. A confirmed swing low or high is swept and price closes back through that level.
2. Within the setup window, price closes through the opposing confirmed swing level with a same-direction candle body at least 0.7 prior ATR. This is the structure shift/displacement confirmation.
3. Within the retest window, price revisits that broken level without exceeding the configured penetration and closes with a directional rejection candle.
4. The confirmed bar must also pass the selected session, ADX, ATR, volume, EMA, higher-timeframe, cooldown, stop-width, and quality filters.

The previous structure bias classifies the setup as a potential reversal or continuation. The classification and 8–12 score describe rule confluence, not win probability. Pivots wait for their right-side confirmation bars; signals are emitted only after the confirmation bar closes.

## Levels, filters, and alerts

- Entry is the signal bar close reference. The stop is beyond the sweep extreme plus the larger of the prior-ATR buffer or minimum tick buffer. Setups with stops wider than the configured ATR limit are rejected. TP1 and TP2 are fixed R multiples (defaults 1R and 1.5R).
- The reference account equity and risk percentage display a notional risk budget only; the indicator does not calculate broker position size or place orders. Contract point values and account currencies differ by feed.
- ADX and ATR filters and London/New York sessions are enabled by default. EMA direction, completed higher-timeframe EMA bias, and relative volume add optional filters or score confluence. Volume is a feed proxy and may be tick volume or unavailable.
- Setup expiry, retest window, cooldown, and a per-window signal cap constrain signal timing. The table shows observed signal spacing in the loaded chart history; that historical average is not a forecast or signal-time guarantee.
- Create separate TradingView alerts for **New BUY signal**, **New SELL signal**, **Signal stop reached**, **Signal TP1 reached**, and **Signal TP2 reached**. Choose **Once Per Bar Close**. Stop/target alerts are based on chart OHLC touches; when one candle touches both stop and target, the script conservatively records the stop first.

## Validation

The indicator is not a strategy and has no verified win rate or performance claim. Compile it in TradingView Pine Editor, then use Bar Replay on standard XAU/USD candles to confirm the sweep → shift → retest sequence, setup expiry, filters, levels, and alerts. Compare results across timeframes, sessions, and market regimes with realistic spread/slippage. Use a separate strategy script to calculate trade statistics; do not treat chart markers or the quality score as backtest evidence.
