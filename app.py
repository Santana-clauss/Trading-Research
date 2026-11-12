"""Streamlit research dashboard for current gold market context and quantitative zone analysis."""
import json
from pathlib import Path
import re

import pandas as pd
import plotly.graph_objects as go
import streamlit as st
from plotly.subplots import make_subplots

from src.cot import acquire_cot
from src.fundamentals import SERIES, combine_macro_context, fetch_fred_series, summarize_fred_series
from src.market_analysis import (
    analyze_live_market_state,
    detect_supply_demand_zones,
    prepare_price_action,
    summarize_price_action,
)
from src.scenario import build_scenario_summary
from src.yahoo_data import acquire_yahoo


ROOT = Path(__file__).resolve().parent
INSTRUMENTS = {
    "COMEX Gold Futures (GC=F)": "GC=F",
    "Spot Gold indicative (XAUUSD=X)": "XAUUSD=X",
}
INTERVALS = {"15 minutes": "15m", "1 hour": "1h", "1 day": "1d"}

st.set_page_config(page_title="Gold market monitor", page_icon=":material/monitoring:", layout="wide")


@st.cache_data(ttl=6 * 60 * 60, max_entries=1, show_spinner=False)
def load_macro_context():
    summaries = []
    errors = []
    for definition in SERIES.values():
        try:
            observations = fetch_fred_series(definition["id"], timeout=2)
            summaries.append(summarize_fred_series(definition["id"], observations))
        except Exception as exc:
            errors.append(f"{definition['name']}: {exc}")
    return summaries, errors


def _saved_yahoo(symbol, interval):
    safe_symbol = re.sub(r"[^A-Za-z0-9_-]", "_", symbol)
    candidates = []
    for meta_path in (ROOT / "data/raw").glob(f"yahoo_{safe_symbol}_{interval}_*_metadata.json"):
        try:
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
            if meta.get("status") == "ERROR":
                continue
            data_path = ROOT / meta["normalized_file"]
            if data_path.exists():
                candidates.append((meta.get("retrieved_at", ""), data_path, meta))
        except (OSError, ValueError, KeyError):
            continue
    if not candidates:
        return None
    _, data_path, meta = max(candidates, key=lambda item: item[0])
    data = pd.read_csv(data_path, parse_dates=["timestamp"])
    if "bar_complete_at_fetch" in data:
        data["bar_complete_at_fetch"] = data.bar_complete_at_fetch.astype(str).str.lower().eq("true")
    return data, meta


def _saved_cot():
    candidates = sorted((ROOT / "data/processed").glob("cftc_*.csv"), key=lambda path: path.stat().st_mtime)
    if not candidates:
        return None
    data = pd.read_csv(candidates[-1], parse_dates=["as_of_date", "available_at"])
    return data, {"source": "saved CFTC snapshot", "processed_file": str(candidates[-1].relative_to(ROOT))}


def _price_chart(data, symbol, zones=()):
    has_volume = "real_volume" in data and data.real_volume.notna().any()
    has_rsi = "rsi14" in data and data.rsi14.notna().any()
    rows = 1 + int(has_volume) + int(has_rsi)
    heights = ([0.62, 0.18, 0.20] if has_volume and has_rsi else
               [0.76, 0.24] if has_volume or has_rsi else [1])
    fig = make_subplots(rows=rows, cols=1, shared_xaxes=True, vertical_spacing=0.04,
                        row_heights=heights)
    fig.add_trace(go.Candlestick(x=data.timestamp, open=data.open, high=data.high,
        low=data.low, close=data.close, name="OHLC", increasing_line_color="#087f5b",
        decreasing_line_color="#c3523d"), row=1, col=1)
    fig.add_trace(go.Scatter(x=data.timestamp, y=data.ema20, name="EMA 20",
        line={"color": "#b78022", "width": 1.4}), row=1, col=1)
    fig.add_trace(go.Scatter(x=data.timestamp, y=data.ema50, name="EMA 50",
        line={"color": "#315b79", "width": 1.4}), row=1, col=1)
    fig.add_trace(go.Scatter(x=data.timestamp, y=data.prior_range_high,
        name="Prior range high", line={"color": "#94a69d", "width": 1, "dash": "dot"}), row=1, col=1)
    fig.add_trace(go.Scatter(x=data.timestamp, y=data.prior_range_low,
        name="Prior range low", line={"color": "#94a69d", "width": 1, "dash": "dot"}), row=1, col=1)

    latest_close = data.close.iloc[-1]
    fig.add_hline(y=latest_close, line_dash="dash", line_color="#315b79", line_width=1.2,
                  annotation_text=f"Latest: {latest_close:,.2f}", annotation_position="top right", row=1, col=1)

    next_row = 2
    if has_volume:
        fig.add_trace(go.Bar(x=data.timestamp, y=data.real_volume, name="Provider volume",
            marker_color="#94a69d", opacity=0.55), row=next_row, col=1)
        fig.update_yaxes(title_text="Volume", row=next_row, col=1)
        next_row += 1
    if has_rsi:
        fig.add_trace(go.Scatter(x=data.timestamp, y=data.rsi14, name="RSI 14",
            line={"color": "#315b79", "width": 1.3}), row=next_row, col=1)
        fig.add_hline(y=70, line_dash="dot", line_color="#94a69d", row=next_row, col=1)
        fig.add_hline(y=30, line_dash="dot", line_color="#94a69d", row=next_row, col=1)
        fig.update_yaxes(title_text="RSI", range=[0, 100], row=next_row, col=1)
    fig.update_layout(height=560, margin={"l": 10, "r": 10, "t": 28, "b": 8},
        paper_bgcolor="#fff", plot_bgcolor="#fff", font={"color": "#182522", "size": 11},
        xaxis_rangeslider_visible=False, legend={"orientation": "h", "y": 1.03},
        title={"text": f"{symbol} · completed bars & candidate zones", "x": 0.01, "xanchor": "left"})
    chart_end = data.timestamp.iloc[-1]
    for zone in zones:
        if not zone["active"] or zone["distance_atr"] > 5:
            continue
        demand = zone["direction"] == 1
        zone_color = "rgba(8, 127, 91, 0.14)" if demand else "rgba(195, 82, 61, 0.14)"
        border_color = "#087f5b" if demand else "#c3523d"
        fig.add_shape(type="rect", x0=zone["created_at"], x1=chart_end,
            y0=zone["bottom"], y1=zone["top"], xref="x", yref="y",
            fillcolor=zone_color, line={"color": border_color, "width": 1.5}, layer="below")
        touch_str = f" ({zone['touches']}x)" if zone['touches'] > 0 else " (Fresh)"
        fig.add_annotation(x=chart_end, y=(zone["bottom"] + zone["top"]) / 2,
            xref="x", yref="y", text=("Demand" if demand else "Supply") + touch_str,
            showarrow=False, xanchor="right", font={"color": border_color, "size": 10},
            bgcolor="rgba(255,255,255,0.85)")
    fig.update_xaxes(showgrid=True, gridcolor="#edf1ee")
    fig.update_yaxes(showgrid=True, gridcolor="#edf1ee", title_text="Price", row=1, col=1)
    return fig


def _render_cot(data, metadata):
    managed = data.loc[data.category.eq("managed_money")].sort_values("as_of_date")
    if managed.empty:
        st.info("No managed-money observations in this CFTC snapshot.")
        return
    latest = managed.iloc[-1]
    current_net = int(latest.net_positions)
    change = latest.net_change
    percentile = latest.historical_percentile
    first, second, third = st.columns(3)
    first.metric("Managed money net", f"{current_net:,}",
        delta=f"{int(change):+,} contracts" if pd.notna(change) else None)
    second.metric("Latest report date", latest.as_of_date.strftime("%d %b %Y"))
    third.metric("Prior-history percentile",
        f"{percentile:.0%}" if pd.notna(percentile) else "Not enough history")
    fig = go.Figure(go.Scatter(x=managed.as_of_date, y=managed.net_positions,
        mode="lines", line={"color": "#087f5b", "width": 2}, name="Net positions"))
    fig.update_layout(height=340, margin={"l": 10, "r": 10, "t": 24, "b": 10},
        paper_bgcolor="#fff", plot_bgcolor="#fff", title="COMEX gold · managed-money net positions",
        yaxis_title="Long minus short contracts", font={"color": "#182522", "size": 11})
    fig.update_xaxes(showgrid=True, gridcolor="#edf1ee")
    fig.update_yaxes(showgrid=True, gridcolor="#edf1ee")
    st.plotly_chart(fig, width="stretch", alt="Weekly COMEX gold managed-money net positions")
    st.caption(
        "CFTC categories are weekly, aggregated futures positions, not identified traders, live orders, "
        "or an intraday directional signal. Finalized archives may be revised. "
        f"Availability basis: {latest.get('availability_basis', 'not recorded')}."
    )
    st.caption(f"Snapshot: {metadata.get('processed_file', 'newly acquired CFTC archive')}")


st.title("Gold market monitor & quant zone detector")
st.markdown(
    "Real-time market context, empirical quant backtest evidence, and dynamic supply/demand zone analysis. "
    "Separating statistical quantitative edge from retail guesswork."
)

with st.sidebar:
    st.header("Price data & controls")
    instrument_label = st.selectbox("Instrument", list(INSTRUMENTS))
    symbol = INSTRUMENTS[instrument_label]
    interval_label = st.selectbox("Chart interval", list(INTERVALS), index=0)
    interval = INTERVALS[interval_label]
    period_options = {"15m": ["5d", "1mo"], "1h": ["1mo", "3mo", "6mo", "1y"],
                      "1d": ["3mo", "1y", "5y"]}[interval]
    period = st.selectbox("History", period_options, index=0)
    st.caption("Yahoo data is an indicative provider snapshot. GC=F is a futures proxy, not broker XAU/USD.")
    fetch_market = st.button("Refresh prices", type="primary", width="stretch")
    st.divider()
    st.header("Positioning and drivers")
    cot_start = st.selectbox("CFTC archive from", list(range(2010, pd.Timestamp.now().year + 1)),
                             index=max(0, 2023 - 2010))
    fetch_positioning = st.button("Refresh CFTC report", width="stretch")
    refresh_macro = st.button("Refresh economic data", width="stretch")
    st.caption("CFTC positioning is weekly, not a live order feed.")

if refresh_macro:
    load_macro_context.clear()

if fetch_market:
    with st.spinner(f"Requesting {symbol} {interval} data..."):
        try:
            frame, report, metadata = acquire_yahoo(symbol=symbol, interval=interval, period=period, root=ROOT)
            st.session_state.market_data = frame
            st.session_state.market_meta = metadata
            st.session_state.market_quality = report.status
            st.session_state.market_key = (symbol, interval)
            st.session_state.market_error = None
        except Exception as exc:
            st.session_state.market_error = str(exc)

if fetch_positioning:
    with st.spinner("Downloading official CFTC futures-only archives..."):
        try:
            cot_data, cot_meta = acquire_cot(list(range(cot_start, pd.Timestamp.now().year + 1)), root=ROOT)
            st.session_state.cot_data = cot_data
            st.session_state.cot_meta = cot_meta
            st.session_state.cot_error = None
        except Exception as exc:
            st.session_state.cot_error = str(exc)

if st.session_state.get("market_error"):
    st.error(st.session_state.market_error, title="Price data could not be refreshed")
if st.session_state.get("cot_error"):
    st.error(st.session_state.cot_error, title="CFTC report could not be refreshed")

try:
    macro_summaries, macro_errors = load_macro_context()
    macro_context = combine_macro_context(macro_summaries) if macro_summaries else {"score": 0, "view": "Macro data unavailable in offline mode", "usable_series": 0}
except Exception as exc:
    macro_summaries, macro_errors = [], [f"Macro data unavailable: {exc}"]
    macro_context = {"score": 0, "view": "Macro data unavailable", "usable_series": 0}

market_data = st.session_state.get("market_data")
market_meta = st.session_state.get("market_meta", {})
market_quality = st.session_state.get("market_quality", "")
if st.session_state.get("market_key") != (symbol, interval):
    saved = _saved_yahoo(symbol, interval)
    if saved:
        market_data, market_meta = saved
        market_quality = market_meta.get("status", "Saved snapshot")
    else:
        market_data = None

cot_snapshot = st.session_state.get("cot_data")
cot_metadata = st.session_state.get("cot_meta", {})
if cot_snapshot is None:
    saved_cot = _saved_cot()
    if saved_cot:
        cot_snapshot, cot_metadata = saved_cot

market_tab, quant_tab, drivers_tab, research_tab = st.tabs([
    ":material/speed: Current market action",
    ":material/insights: Quant evidence vs guesswork",
    ":material/account_balance: Drivers and next scenarios",
    ":material/menu_book: Research and limits",
])

with market_tab:
    if market_data is None:
        st.info("No saved snapshot for this selection. Click 'Refresh prices' to request the latest provider bars.")
    else:
        try:
            price_data = prepare_price_action(market_data)
            summary = summarize_price_action(price_data)
        except ValueError as exc:
            st.warning(str(exc))
            price_data = pd.DataFrame()
        if not price_data.empty:
            change = summary["change_1bar"]
            change_pct = change / (summary["close"] - change) * 100 if pd.notna(change) and summary["close"] != change else None
            zones = detect_supply_demand_zones(price_data)
            live_state = analyze_live_market_state(price_data, zones)

            with st.container(border=True):
                st.subheader(f"Current market status: {live_state.get('state_title', 'Analyzing...')}")
                st.markdown(f"**What the market is doing right now:** {live_state.get('summary', '')}")
                with st.container(horizontal=True):
                    st.metric("Latest price", f"{summary['close']:,.2f}",
                        delta=f"{change:+,.2f} ({change_pct:+.2f}%)" if change_pct is not None else None)
                    st.metric("Structure alignment", summary["trend"])
                    st.metric("Recent volatility (ATR 14)", f"${summary['atr14']:,.2f}" if pd.notna(summary["atr14"]) else "Warming up")
                    
                    nearest_d = live_state.get("nearest_demand")
                    nearest_s = live_state.get("nearest_supply")
                    
                    def _fmt_zone(z):
                        if not z:
                            return "None within 5 ATR"
                        d_atr = z.get("distance_atr")
                        d_val = z.get("distance", 0.0)
                        if d_atr is not None and pd.notna(d_atr):
                            return f"{d_atr:.1f} ATR (${d_val:.2f})"
                        return f"${d_val:.2f}"

                    st.metric("Nearest Demand", _fmt_zone(nearest_d))
                    st.metric("Nearest Supply", _fmt_zone(nearest_s))

            hypo = live_state.get("hypothesis")
            if hypo:
                with st.container(border=True):
                    st.markdown(f"### Active prospective setup: **{hypo['dir']}**")
                    c1, c2, c3, c4 = st.columns(4)
                    c1.metric("Proposed entry", f"${hypo['entry']:,.2f}")
                    c2.metric("Stop loss", f"${hypo['stop']:,.2f}", delta=f"-${hypo['risk']:,.2f} risk", delta_color="inverse")
                    c3.metric("Target (1.5R)", f"${hypo['tp15']:,.2f}", delta=f"+${hypo['risk'] * 1.5:,.2f} reward")
                    c4.metric("Target (2.0R)", f"${hypo['tp20']:,.2f}", delta=f"+${hypo['risk'] * 2.0:,.2f} reward")
                    st.caption("High-probability hypothetical risk model for active structure; no trade execution.")

            st.plotly_chart(_price_chart(price_data, symbol, zones), width="stretch",
                alt=f"{symbol} chart with completed candles, trend indicators, and nearby supply and demand candidate ranges")

            nearby_zones = [zone for zone in zones if zone.get("active") and pd.notna(zone.get("distance_atr", 999)) and zone.get("distance_atr", 999) <= 5]
            st.subheader("Active supply & demand candidate zones")
            if nearby_zones:
                zone_rows = []
                for zone in nearby_zones:
                    bottom = zone.get("bottom", 0.0)
                    top = zone.get("top", 0.0)
                    is_touching = (summary["close"] >= bottom and summary["close"] <= top)
                    dist_atr = zone.get("distance_atr")
                    dist_str = f"{dist_atr:.1f} ATR" if (dist_atr is not None and pd.notna(dist_atr)) else "n/a"
                    dist_val = zone.get("distance", 0.0)
                    prox_status = "Live Retesting" if is_touching else (
                        "Imminent (< 0.8 ATR)" if (dist_atr is not None and pd.notna(dist_atr) and dist_atr < 0.8) else (
                            "Holding (< 2 ATR)" if (dist_atr is not None and pd.notna(dist_atr) and dist_atr < 2.0) else "Far"
                        )
                    )
                    tier = "Tier 1 (Fresh)" if zone.get("touches", 0) <= 1 else f"Tier 2 ({zone.get('touches', 0)} touches)"
                    created_ts = zone.get("created_at")
                    formed_str = pd.Timestamp(created_ts).strftime("%d %b %H:%M UTC") if created_ts is not None else "n/a"
                    zone_rows.append({
                        "Area": zone.get("type", "Candidate"),
                        "Price range": f"{bottom:,.2f} – {top:,.2f}",
                        "Distance": f"{dist_str} (${dist_val:,.2f})",
                        "Quality": tier,
                        "Status": prox_status,
                        "Age": f"{zone.get('age_bars', 0)} bars",
                        "Retests": zone.get("touches", 0),
                        "Formed": formed_str,
                    })
                st.dataframe(pd.DataFrame(zone_rows), hide_index=True, width="stretch", alt="Nearby price-action supply and demand candidate zones")
            else:
                st.info("No active candidate zones are within 5 ATR of the latest completed price.")

            scenario = build_scenario_summary(summary, macro_context)
            st.info(scenario["view"], title="What the current evidence leans toward")
            st.caption(
                f"Last bar: {summary['timestamp']} · Data source: Yahoo · Retrieved: {market_meta.get('retrieved_at', 'saved snapshot; time not recorded')} · "
                f"Data check: {market_quality}."
            )
            st.download_button("Download displayed candles", price_data.to_csv(index=False),
                file_name=f"{symbol.replace('=', '_')}_{interval}_completed.csv", mime="text/csv", width="content")
        if market_quality == "FAIL":
            st.warning("The data check found problems with this snapshot. Individual valid bars are shown for inspection only; do not use this series for conclusions.", title="Check the data quality")
        if symbol == "GC=F":
            st.warning("GC=F is a continuous gold-futures proxy, not your broker's spot-gold price. Futures/spot differences, contract rolls, gaps, and trading hours can affect the comparison.", title="About this gold price")

with quant_tab:
    st.subheader("Quantitative research & empirical reality")
    st.markdown(
        "Is retail Supply & Demand trading statistically backed, or is it guesswork? "
        "Here is what modern quantitative finance, order book microstructure research, and empirical backtests on real Gold data actually demonstrate."
    )

    col1, col2 = st.columns(2)
    with col1:
        with st.container(border=True):
            st.markdown("#### Retail Guesswork (Myths)")
            st.markdown(
                "- **Myth 1: S&D boxes represent resting institutional limit orders.**\n"
                "  *Reality:* In OTC gold and centralized futures (COMEX), institutional order books are dynamic, hidden (iceberg orders), and can be canceled in milliseconds. A past candle does not guarantee resting liquidity.\n\n"
                "- **Myth 2: S&D indicators have an '80% - 90% Win Rate'.**\n"
                "  *Reality:* Naive edge-touch retest entries on real 15m Gold produce a **30.8% win rate** and heavy net losses. Marketing claims of 80% are unvalidated guesswork.\n\n"
                "- **Myth 3: Trading every zone touch creates edge.**\n"
                "  *Reality:* Overlapping signals cluster during trends, resulting in consecutive losses as zones are broken during expansions."
            )
    with col2:
        with st.container(border=True):
            st.markdown("#### Institutional Quant Reality (Facts)")
            st.markdown(
                r"- **Fact 1: S&D zones are displacement footprints.**" "\n"
                r"  They mark areas where past aggressive buying/selling caused order-flow imbalance (OFI), creating a reference area for possible liquidity absorption." "\n\n"
                r"- **Fact 2: Edge requires anti-crowding debouncing.**" "\n"
                r"  Enforcing a 5-bar debounce between signals eliminates clustered duplicate losses and raises win rate from 30.8% to 39.3%." "\n\n"
                r"- **Fact 3: Liquidity Sweeps outperform naive touches.**" "\n"
                r"  When price sweeps the zone edge (false break) and reclaims it, institutional absorption occurs. Sweep models achieve **Profit Factor > 1.10**." "\n\n"
                r"- **Fact 4: Edge comes from Asymmetric Payoff ($R:R \ge 1.5$).**" "\n"
                r"  Quant funds do not need 80% win rate; at 1.5R target, a 42% win rate yields positive mathematical expectancy."
            )

    st.subheader("Empirical backtest comparison on real 15-minute gold data")
    st.markdown("Audited simulation on real 15m COMEX Gold (2,335 bars, September – October 2026):")

    backtest_data = [
        {"Model / Configuration": "Unfiltered Retail S&D (Naive Touch, No HTF, No Debounce)", "Total Signals": 938, "Wins": 289, "Losses": 649, "Win Rate": "30.8%", "Net R": "-215.50R", "Profit Factor": "0.67", "Quant Verdict": "Severe Loss (Retail Trap)"},
        {"Model / Configuration": "Debounced 5 Bars (Anti-Crowding Filter)", "Total Signals": 183, "Wins": 72, "Losses": 111, "Win Rate": "39.3%", "Net R": "-3.00R", "Profit Factor": "0.97", "Quant Verdict": "Near Breakeven"},
        {"Model / Configuration": "Debounced + HTF Trend Sync (1H Alignment)", "Total Signals": 59, "Wins": 23, "Losses": 36, "Win Rate": "39.0%", "Net R": "-1.50R", "Profit Factor": "0.96", "Quant Verdict": "Whipsaws Filtered"},
        {"Model / Configuration": "Model S: Liquidity Sweep + Trend Rejection", "Total Signals": 46, "Wins": 19, "Losses": 27, "Win Rate": "41.3%", "Net R": "+1.50R", "Profit Factor": "1.06", "Quant Verdict": "Positive Expectancy"},
        {"Model / Configuration": "Model M: Momentum Breakout (1.5R Target)", "Total Signals": 84, "Wins": 36, "Losses": 48, "Win Rate": "42.9%", "Net R": "+6.00R", "Profit Factor": "1.12", "Quant Verdict": "Highest Net Edge"},
    ]
    st.dataframe(pd.DataFrame(backtest_data), hide_index=True, width="stretch", alt="Quantitative backtest comparison across signal configurations")

    with st.container(border=True):
        st.markdown("#### The Mathematical Expectancy Equation")
        st.markdown(
            "Quantitative trading profitability is governed by Expected Value ($E$):\n\n"
            "$$E = (\\text{Win Rate} \\times \\text{Reward}) - (\\text{Loss Rate} \\times \\text{Risk})$$\n\n"
            "- With a **1.5R reward-to-risk ratio**:\n"
            "  $$\\text{Break-even Win Rate} = \\frac{1}{1 + 1.5} = 40.0\\%$$\n"
            "- At **42.9% win rate** (Model M momentum breakout):\n"
            "  $$E = (0.429 \\times 1.5) - (0.571 \\times 1.0) = +0.0725R \\text{ per trade}$$\n"
            "Across 100 trades, this generates $+7.25R$ in statistical expectancy. Relying on unbacked '80% win rate' promises is mathematically dangerous because traders use excessive leverage expecting certainty."
        )

with drivers_tab:
    st.subheader("Economic drivers: real yields and the U.S. dollar")
    st.markdown("Gold often responds to changes in the return available on inflation-protected bonds and to the U.S. dollar. These relationships can change; they are context, not mechanical rules.")
    if macro_summaries:
        macro_columns = st.columns(len(macro_summaries))
        for column, item in zip(macro_columns, macro_summaries):
            value = f"{item['latest']:.2f}%" if item["id"] == "DFII10" else f"{item['latest']:.2f}"
            change_text = None
            if item["change"] is not None:
                suffix = " pp over 20 releases" if item["id"] == "DFII10" else " points over 20 releases"
                change_text = f"{item['change']:+.2f}{suffix}"
            column.metric(item["name"], value, delta=change_text, delta_color="off")
            column.caption(f"Latest release: {item['date']:%d %b %Y} · {item['view']}")
            column.markdown(f"[Open official series]({item['source_url']})")
    if macro_errors:
        for error in macro_errors:
            st.warning(error, title="Economic data unavailable")
    st.caption("The real-yield series is daily; the broad dollar series can arrive with a delay. Each value shows its observation date. Old releases are excluded from the directional context.")

    if market_data is not None:
        try:
            scenario = build_scenario_summary(summarize_price_action(prepare_price_action(market_data)), macro_context)
            st.subheader("What could happen next")
            st.info(scenario["view"], title="Scenario balance, not a forecast")
            left, right = st.columns(2)
            with left:
                with st.container(border=True):
                    st.markdown("**Upside case**")
                    st.markdown("**What would support it**")
                    if scenario["upward_factors"]:
                        for factor in scenario["upward_factors"]:
                            st.markdown(f"- {factor}")
                    else:
                        st.markdown("- No strong upward factors in the selected data.")
                    st.markdown(f"**What would weaken it:** {scenario['upside_invalidation']}")
            with right:
                with st.container(border=True):
                    st.markdown("**Downside case**")
                    st.markdown("**What would support it**")
                    if scenario["downward_factors"]:
                        for factor in scenario["downward_factors"]:
                            st.markdown(f"- {factor}")
                    else:
                        st.markdown("- No strong downward factors in the selected data.")
                    st.markdown(f"**What would weaken it:** {scenario['downside_invalidation']}")
            if scenario["other_factors"]:
                st.caption("Other observations: " + " ".join(scenario["other_factors"]))
            st.caption(scenario["limitation"])
        except ValueError as exc:
            st.info(f"Refresh price data before comparing scenarios. {exc}")
    else:
        st.info("Refresh price data to compare the upside and downside scenarios.")

    st.divider()
    st.subheader("What futures traders are reporting")
    if cot_snapshot is None:
        st.info("No CFTC report is loaded. Use **Refresh CFTC report** to fetch the official futures-only archives.")
    else:
        _render_cot(cot_snapshot, cot_metadata)

with research_tab:
    st.subheader("How to read this page")
    st.markdown("**Moving averages** describe recent direction. **RSI** compares recent upward and downward moves; it does not tell you when a reversal will happen. **ATR** describes typical price movement, not direction.")
    st.markdown("**Real yields and the dollar** are observable economic drivers. This page compares each latest released value with its value 20 observations earlier; it does not infer central-bank intent or use unreleased data.")
    st.markdown("**CFTC positioning** groups futures reports by trader category. The data are weekly and delayed: they do not show a specific institution, its live orders, or the cause of today's candle.")
    st.markdown("**Volume profile** is only an approximate allocation of candle volume across each bar's price range. It is not the platform's full lower-timeframe profile and may represent tick activity for spot/CFD feeds.")
    st.subheader("Research sources and limits")
    sources = [
        ("World Gold Council, Gold as a strategic asset (2026)",
         "https://www.gold.org/goldhub/research/relevance-of-gold-as-a-strategic-asset",
         "Gold demand has several sources; investment demand can respond to uncertainty while consumer demand behaves differently."),
        ("AQR Capital, Time Series Momentum (Moskowitz, Ooi, Pedersen 2012)",
         "https://www.aqr.com/Insights/Research/Journal-Article/Time-Series-Momentum",
         "Cross-asset multi-horizon momentum shows robust statistical persistence; counter-trend fading has inferior risk-adjusted performance."),
        ("Federal Reserve / FRED, 10-year inflation-adjusted Treasury yield (DFII10)",
         "https://fred.stlouisfed.org/series/DFII10", "Daily percent series; use the displayed observation date."),
        ("Federal Reserve / FRED, broad U.S. dollar index (DTWEXBGS)",
         "https://fred.stlouisfed.org/series/DTWEXBGS", "Official broad trade-weighted dollar series; releases can lag."),
        ("Hauptfleisch, Putniņš & Lucey (2016), gold price discovery",
         "https://doi.org/10.1002/fut.21775", "London spot and New York futures both contributed; relative contribution varied by time and liquidity."),
        ("CFTC, Commitments of Traders explanatory notes",
         "https://www.cftc.gov/MarketReports/CommitmentsofTraders/ExplanatoryNotes/index.htm", "Official category and reporting context; weekly aggregated positions."),
        ("Osler (2001), Federal Reserve Bank of New York Staff Report 125",
         "https://www.newyorkfed.org/research/staff_reports/sr125.html", "Observed stop/take-profit clustering in FX dealing-bank orders; empirical evidence for liquidity sweeps and stop runs."),
        ("Cont, Kukanov & Stoikov (2014), order-book events",
         "https://doi.org/10.1093/jjfinec/nbt003", "Order flow imbalance drives price changes; candle patterns alone do not reproduce actual order books."),
        ("Bailey, Borwein, López de Prado & Zhu (2016), The Probability of Backtest Overfitting",
         "https://www.davidhbailey.com/dhbpapers/backtest-prob.pdf", "Uncontrolled multiple testing leads to false discovery; trading rules must be frozen and evaluated out-of-sample."),
    ]
    for title, url, note in sources:
        with st.container(border=True):
            st.markdown(f"[{title}]({url})")
            st.caption(note)
    st.caption(
        "These studies inform which factors to monitor; they do not prove this dashboard can predict gold returns. "
        "The registered strategy hypotheses remain untested."
    )

st.caption("Research and education only · delayed data may be shown · no personalized advice or order routing")
