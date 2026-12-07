"""Checks for XAUUSD_VWAP_EMA_Regime_EA.mq5 and local SSRN Gold M15 simulation."""
from pathlib import Path
import pandas as pd

from scripts.backtest_ssrn_gold import prepare_gold_m15, simulate


VWAP_EA_SOURCE = Path("mt5/Experts/XAUUSD_VWAP_EMA_Regime_EA.mq5")
VWAP_EA_BINARY = Path("mt5/Experts/XAUUSD_VWAP_EMA_Regime_EA.ex5")


def test_compiled_vwap_ea_and_ssrn_guards_present():
    assert VWAP_EA_SOURCE.exists()
    assert VWAP_EA_BINARY.exists()
    assert VWAP_EA_BINARY.stat().st_mtime >= VWAP_EA_SOURCE.stat().st_mtime
    src = VWAP_EA_SOURCE.read_text(encoding="utf-8")

    # Safety & account separation
    assert "input bool   InpAllowRealAccount    = false;" in src
    assert "OrderCalcProfit(" in src
    assert "SYMBOL_TRADE_STOPS_LEVEL" in src
    assert "GlobalVariableSet(" in src
    # SSRN 6650958 + Swing-Origin BOS Limit + Even TP v3.00 guards
    assert "CopyRates(_Symbol, InpTF, 1, 500, r);" in src
    assert "InpEmaMacro            = 200;" in src
    assert "EXIT_EVEN_FIXED_TP    = 0" in src
    assert "EXIT_EMA50_CLOSE_ONLY" in src
    assert "STRAT_SWING_ORIGIN_LIMIT = 0" in src
    assert "InpTakeProfitR         = 1.50;" in src
    assert "InpBreakEvenR          = 0.00;" in src
    assert "SyncOriginLimitEntry(" in src
    assert "MarkZoneUsedById(" in src
    assert 'StringFind(up, "XAGUSD") >= 0' in src


def test_ssrn_gold_backtest_runs_on_synthetic_data():
    ts = pd.date_range("2026-01-01 00:00", periods=260, freq="15min", tz="UTC")
    closes = [2600.0 + (i * 0.25 if i < 220 else (220 - i) * 0.1) for i in range(260)]
    df = pd.DataFrame({
        "timestamp": ts,
        "open": [c - 0.1 for c in closes],
        "high": [c + 0.8 for c in closes],
        "low": [c - 0.8 for c in closes],
        "close": closes,
        "real_volume": [100.0] * 260,
    })
    df["ema20"] = df["close"].ewm(span=20, adjust=False).mean()
    df["ema50"] = df["close"].ewm(span=50, adjust=False).mean()
    df["ema200"] = df["close"].ewm(span=200, adjust=False).mean()
    df["atr14"] = 1.5
    df["atr100"] = 1.5
    df["atr_ratio"] = 1.0
    df["vwap"] = df["close"] - 0.2
    df["h1_ema20"] = df["ema20"]
    df["h1_ema50"] = df["ema50"]

    res = simulate(df, name="synthetic", use_ema200=True, exit_mode="fixed_r", fixed_tp_r=1.5)
    assert "win_rate" in res and "pf" in res and "exp_r" in res
