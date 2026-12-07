"""Replay the three frozen H01 entry hypotheses on validated M15 history."""
import argparse
import json
from pathlib import Path
import sys

import pandas as pd

from scripts.backtest_zone_retest import load_bars
from src.h01_research import run_h01_comparison


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True, type=Path, help="Validated broker M15 candle CSV.")
    parser.add_argument("--h1-input", required=True, type=Path, help="Same-broker H1 candle CSV for variant C.")
    parser.add_argument("--output", required=True, type=Path, help="New CSV path; existing files are not overwritten.")
    parser.add_argument("--round-trip-cost-r", required=True, type=float,
                        help="Explicit total round-trip cost normalized to each trade's planned risk.")
    parser.add_argument("--slippage-points", required=True, type=float,
                        help="Explicit market-execution slippage in symbol price units.")
    parser.add_argument("--target-r", type=float, default=1.5)
    parser.add_argument("--risk-per-trade-pct", type=float, default=0.25)
    parser.add_argument("--daily-loss-limit-pct", type=float, default=1.0)
    args = parser.parse_args(argv)
    try:
        if not args.output.parent.exists():
            raise ValueError(f"Output directory does not exist: {args.output.parent}")
        candles = load_bars(args.input)
        h1_candles = load_bars(args.h1_input)
        trades = run_h01_comparison(
            candles,
            h1_candles,
            round_trip_cost_r=args.round_trip_cost_r,
            slippage_points=args.slippage_points,
            target_r=args.target_r,
            risk_per_trade_pct=args.risk_per_trade_pct,
            daily_loss_limit_pct=args.daily_loss_limit_pct,
        )
        closed = trades.loc[trades["outcome"].isin(["stop", "target", "time"])] if not trades.empty else trades
        columns = [
            "variant", "direction", "signal_time", "entry_time", "exit_time",
            "entry", "order_price", "stop", "target", "exit", "outcome",
            "gross_r", "net_r", "risk_per_trade_pct", "gross_pct", "net_pct",
            "zone_top", "zone_bottom",
        ]
        trades.reindex(columns=columns).to_csv(args.output, index=False, mode="x")
        print(json.dumps({
            "status": "PAPER_RESEARCH_ONLY",
            "input": str(args.input),
            "h1_input": str(args.h1_input),
            "output": str(args.output),
            "closed_trades": int(len(closed)),
            "by_variant": {
                variant: int(closed["variant"].eq(variant).sum()) if not closed.empty else 0
                for variant in ("A", "B", "C")
            },
            "live_orders_submitted": 0,
            "risk_controls": {
                "risk_per_trade_pct": args.risk_per_trade_pct,
                "daily_loss_limit_pct": args.daily_loss_limit_pct,
                "daily_boundary": "UTC",
                "open_positions_per_variant": 1,
            },
            "warning": "Not a live MT5 bot or evidence of profitability. Use a frozen plan and verified broker costs.",
        }, indent=2, default=str))
        return 0
    except (OSError, ValueError, KeyError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
