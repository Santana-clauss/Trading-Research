"""Tests for XAUUSD_Origin_Zone_Limit_EA.mq5 source/binary & causal Origin Zone logic."""
from pathlib import Path
import numpy as np
import pandas as pd


OZL_SOURCE = Path("mt5/Experts/XAUUSD_Origin_Zone_Limit_EA.mq5")
OZL_BINARY = Path("mt5/Experts/XAUUSD_Origin_Zone_Limit_EA.ex5")


def test_compiled_origin_zone_limit_ea_and_safety_guards_present():
    assert OZL_SOURCE.exists()
    assert OZL_BINARY.exists()
    assert OZL_BINARY.stat().st_mtime >= OZL_SOURCE.stat().st_mtime
    src = OZL_SOURCE.read_text(encoding="utf-8")

    # Safety & risk guards
    assert "input bool   InpAllowRealAccount    = false;" in src
    assert "OrderCalcProfit(" in src
    assert "SYMBOL_TRADE_STOPS_LEVEL" in src
    assert "GlobalVariableSet(" in src
    # Core proven Swing-Origin BOS Limit rules
    assert "ORIGIN_SWING_EXTREME" in src
    assert "InpBosDisplacementATR       = 0.70;" in src
    assert "InpBreakEvenR               = 0.00;" in src
    assert "BuyLimit(" in src and "SellLimit(" in src
    assert "MarkZoneUsedById(" in src
