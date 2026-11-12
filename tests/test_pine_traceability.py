"""Static safety and research trace checks; never substitute for TradingView."""
import csv
import json
from pathlib import Path
import pytest
from src.pine_audit import audit_source

PINE = Path("tradingview/indicators/xauusd_sd_detector.pine")


def test_limited_pine_source_safety():
    assert audit_source(PINE.read_text(encoding="utf-8")) == []


@pytest.mark.parametrize("old,new", [
    ("bias[1], d[1]", "bias, d[1]"),
    ("[high[1], low[1]]", "[high, low]"),
    ("if barstate.isconfirmed and timeframesOk", "if timeframesOk"),
    ('alertcondition(buyB and barstate.isconfirmed,', 'alertcondition(buyB,'),
    ("alert.freq_once_per_bar_close", "alert.freq_all"),
])
def test_audit_detects_causal_guard_regressions(old, new):
    source = PINE.read_text(encoding="utf-8")
    assert old in source
    assert audit_source(source.replace(old, new))


def test_traceability_sources_implementations_and_results():
    original = json.loads(Path("research/sources/catalog.json").read_text())
    extra = json.loads(Path("research/sources/pine_reference_sources.json").read_text())
    known = {s["id"] for s in original["sources"] + extra["sources"]}
    with Path("research/research_to_code.csv").open(encoding="utf-8", newline="") as stream:
        rows = list(csv.DictReader(stream))
    required = {"research_id", "source_ids", "source_title", "source_url", "finding",
                "evidence_limits", "hypothesis", "exact_rule", "pine_file", "code_anchor",
                "implementation_status", "validation_method", "observed_result", "decision_reason"}
    assert len(rows) >= 12
    assert required <= set(rows[0])
    assert len({r["research_id"] for r in rows}) == len(rows)
    pine = PINE.read_text()
    for row in rows:
        assert set(row["source_ids"].split(";")) <= known
        assert row["implementation_status"] in {"implemented", "testing", "rejected", "unavailable"}
        assert row["evidence_limits"] and row["observed_result"]
        assert "not tested" in row["observed_result"].lower()
        if row["implementation_status"] == "implemented":
            assert row["pine_file"] == PINE.as_posix()
            assert row["code_anchor"] in pine
        else:
            assert row["decision_reason"]


def test_no_strategy_claim_in_milestone_a():
    assert not Path("tradingview/strategies/xauusd_sd_backtest.pine").exists()
    doc = Path("docs/tradingview_indicator.md").read_text(encoding="utf-8")
    assert "Compilation: UNVERIFIED" in doc
    assert "Performance: NOT TESTED" in doc

@pytest.mark.parametrize("old,new", [
    ("string noteText", "string text"),
    ("string setupText", "string text"),
])
def test_audit_detects_text_identifier_error(old, new):
    source = PINE.read_text(encoding="utf-8")
    assert old in source
    assert any("CE10150" in error for error in audit_source(source.replace(old, new)))


def test_text_named_arguments_remain_valid():
    source = PINE.read_text(encoding="utf-8")
    assert 'text = "BUY\\nTOUCH"' in source
    assert 'text = (direction == 1' in source
    assert not any("CE10150" in error for error in audit_source(source))


def test_session_profile_and_confluence_are_explicit_and_causal():
    source = PINE.read_text(encoding="utf-8")
    assert 'input.string("Selected", "Sessions"' in source
    assert '"Chart market open" => session.ismarket' in source
    assert 'input.session("0800-1700", "London session hours"' in source
    assert 'input.session("0800-1700", "New York session hours"' in source
    assert 'input.bool(false, "Selected: Asian"' in source
    assert 'input.bool(true, "Selected: London"' in source
    assert 'input.bool(true, "Selected: New York"' in source
    assert 'string sessionGateStatus = sessionOk ? "Session filter: IN" : "Session filter: OUT"' in source
    assert 'sessionGateStatus + " | Respected: "' in source
    assert "entrySecs <= 3600" in source
    assert "float profileFloor = ta.lowest(low[1], profileBars)" in source
    assert "for offset = 1 to profileBars" in source
    assert '"High-confluence BUY"' in source
    assert '"High-confluence SELL"' in source
    assert "not a probability" in source


def test_recently_respected_zones_use_elapsed_time_and_volume_is_optional():
    source = PINE.read_text(encoding="utf-8")
    assert 'input.int(8, "Active zone lifetime (hours)"' in source
    assert 'input.int(24, "Keep recently respected zones visible (hours)"' in source
    assert "time_close - z.bornTime > zoneLifeMs" in source
    assert "time_close - other.bornTime > zoneLifeMs" in source
    assert "time_close - p.bornTime > zoneLifeMs" in source
    assert 'p.outcome := "Expired after "' in source
    assert "z.respectedTime := time_close" in source
    assert "(z.active or recentlyRespected)" in source
    assert "str.tostring(recentRespectedZones) + \" respected (\"" in source
    assert 'input.bool(false, "Require relative volume on zone-creation break"' in source
    assert "and zoneVolumeOk" in source
    assert 'input.bool(true, "Require fresh real-yield / broad-dollar alignment"' in source
    assert 'input.symbol("FRED:DFII10"' in source
    assert 'input.symbol("FRED:DTWEXBGS"' in source
    assert "close[macroLookback + 1]" in source
    assert "time_close - realYieldAt <= macroMaxAgeMs" in source
    assert "time_close - broadDollarAt <= macroMaxAgeMs" in source
    assert "macroGoldScore * z.direction > 0" in source
    assert "macroGoldScore * direction > 0" in source
    assert "macroGoldScore * z.direction > 0" in source
    doc = Path("docs/tradingview_indicator.md").read_text(encoding="utf-8")
    assert "not proof of institutional orders" in doc
    assert "Pine cannot fetch arbitrary external URLs" in doc
    assert "FRED" in doc and "throughout either selected session" in doc


def test_default_models_and_live_preview_keep_research_guards():
    source = PINE.read_text(encoding="utf-8")
    assert 'input.bool(true, "Auto adapt signal timeframe to chart"' in source
    assert 'input.timeframe("15", "Manual signal timeframe (when auto off)"' in source
    assert 'input.timeframe("60", "Manual higher timeframe (when auto off)"' in source
    assert 'input.bool(false, "Model A: Early touch' in source
    assert 'input.bool(false, "Model S: 1-bar liquidity sweep' in source
    assert 'input.bool(true, "Model B: Multi-bar confirmation' in source
    assert 'input.bool(false, "Model M: Momentum breakout' in source
    assert 'input.string("Rejection or Reclaim", "Confirmation candle"' in source
    assert 'input.bool(false, "Require directional completed HTF bias' in source
    assert 'input.bool(false, "Require entry-timeframe structure alignment"' in source
    assert "localDirection == z.direction and not localRange" in source
    assert "zoneSweep and rejectionCandle and not z.sentS" in source
    assert "bool liveSCandidate = enableFastSweep and liveZoneSweep and liveRejection" in source
    assert "bool liveBCandidate = enableConfirmed and liveAfterTouch and liveCandleOk" in source
    assert "liveSignalScore := " in source
    assert "Checklist " in source
    assert 'int maxPlans = input.int(1, "Retained level sets' in source
    assert "Waiting for confirmation; not a signal" in source
    assert "Intrabar; may disappear before close" in source
    assert "Observed Performance" not in source
    assert '(enableMomentumBreak ? "M " : "")' in source


def test_intrabar_preview_is_separate_from_confirmed_signal_alerts():
    source = PINE.read_text(encoding="utf-8")
    assert "barstate.islast and barstate.isrealtime and not barstate.isconfirmed and enableLiveSignalPreview" in source
    assert "liveZoneSweep" in source
    assert "Intrabar; may disappear before close" in source
    assert "alert.freq_once_per_bar)" in source
    assert '"LIVE BUY preview (may repaint)"' in source
    assert '"LIVE SELL preview (may repaint)"' in source
    assert "Intrabar signal may disappear before candle close." in source
    assert '"Confirmed BUY"' in source
    assert '"Confirmed SELL"' in source
