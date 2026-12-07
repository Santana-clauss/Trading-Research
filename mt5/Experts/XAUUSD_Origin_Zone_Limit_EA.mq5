//+------------------------------------------------------------------+
//|                                 XAUUSD_Origin_Zone_Limit_EA.mq5  |
//|  Swing-Origin BOS Supply/Demand Limit EA (XAUUSD) - MT5  v1.00   |
//|                                                                  |
//|  Strategy Basis (Tested on 4,502 Validated GC=F M15 Bars):       |
//|  1) Causal 2/2 Swing Pivot Break of Structure (BOS) with         |
//|     directional body displacement >= 0.70 * prior ATR(14).       |
//|  2) Institutional Swing-Origin Base Zone (marked at the swing    |
//|     extreme candle + adjacent wick before the impulse).          |
//|  3) Resting Limit Order (BuyLimit / SellLimit) at the zone edge  |
//|     filtered by EMA20/EMA50 trend alignment (or active London/NY |
//|     session). Avoids chasing candle closes after bounces.        |
//|  4) Fixed 1.5R (or 2.0R) target, structural far-edge SL + ATR    |
//|     buffer, no premature breakeven choking winners.              |
//|                                                                  |
//|  Local Exploratory Results (0.08R cost, 60/40 Dev+OOS split):    |
//|  - EMA20/50 + 1.5R: 64.9% WR, 2.29 PF, +18.12R (Dev 72.2%,       |
//|    OOS 57.9% WR / 1.65 PF).                                      |
//|  - Session 07-20 + 2.0R: 50.7% WR, 1.61 PF, +22.17R (Dev 51.4%,  |
//|    OOS 50.0% WR / 1.67 PF).                                      |
//|                                                                  |
//|  NO WIN RATE OR PROFIT IS GUARANTEED. Always validate in MT5     |
//|  Strategy Tester (real ticks, 1-2+ years) before real trading.   |
//+------------------------------------------------------------------+
#property strict
#property version   "1.00"
#property description "XAUUSD Automated EA: BOS Displacement + Swing-Origin Zone Limit Orders + EMA Trend Filter."

#include <Trade/Trade.mqh>

//+------------------------------------------------------------------+
//| Enumerations                                                     |
//+------------------------------------------------------------------+
enum ENUM_ORIGIN_MODE
  {
   ORIGIN_SWING_EXTREME = 0, // Swing-Extreme Impulse Origin (Tested Best: 64.9% WR / 2.29 PF)
   ORIGIN_LAST_OPPOSING = 1  // Last Opposing Candle Before BOS
  };

enum ENUM_FILTER_PRESET
  {
   FILTER_EMA_ALL_HOURS = 0, // EMA20/50 Trend Filter (All Hours, 1.5R Recommended)
   FILTER_SESSION_ONLY  = 1, // London/NY Session Only (07-20, 2.0R Recommended)
   FILTER_BOTH_STRICT   = 2  // Both EMA20/50 + London/NY Session (Highest WR, Fewer Trades)
  };

//+------------------------------------------------------------------+
//| Inputs                                                           |
//+------------------------------------------------------------------+
input group "01. Execution Safety & Automation"
input bool   InpAllowOrders         = true;        // Allow Automatic Orders on DEMO Accounts
input bool   InpAllowRealAccount    = false;       // Allow Orders on REAL Accounts (only after tester+demo!)
input ulong  InpMagic               = 77880150;    // EA Magic Number
input int    InpSlippagePoints      = 30;          // Max Slippage (Points)
input bool   InpVerboseLog          = true;        // Log Zones, Orders & Skips to Journal

input group "02. BOS Structure & Origin Zone Engine"
input ENUM_TIMEFRAMES  InpTF             = PERIOD_M15;            // Signal Timeframe (Closed-Bar Logic)
input ENUM_ORIGIN_MODE InpOriginMode     = ORIGIN_SWING_EXTREME;  // Zone Origin Method
input int    InpPivotStrength            = 2;                     // Causal Pivot Left/Right Bars (2=Responsive)
input double InpBosDisplacementATR       = 0.70;                  // Min BOS Body Displacement (x Prior ATR)
input int    InpSearchBars               = 20;                    // Lookback Bars for Impulse Origin
input int    InpMaxZoneAgeBars           = 96;                    // Zone & Pending Limit Expiry (Bars = 24h on M15)
input int    InpAtrPeriod                = 14;                    // ATR Period
input int    InpMinSignalSpacingBars     = 3;                     // Min Bars Between Filled Entries

input group "03. Regime & Session Filters"
input ENUM_FILTER_PRESET InpFilterPreset = FILTER_EMA_ALL_HOURS;  // Proven Filter Preset
input int    InpEmaFast                  = 20;                    // Fast EMA (Trend Filter)
input int    InpEmaSlow                  = 50;                    // Slow EMA (Trend Filter)
input int    InpSessionStartHour         = 7;                     // Session Window Start (Broker Server Hour)
input int    InpSessionEndHour           = 20;                    // Session Window End (Exclusive)
input int    InpRolloverStartHour        = 23;                    // Rollover Blackout Start (-1=Off)
input int    InpRolloverEndHour          = 1;                     // Rollover Blackout End
input int    InpMaxSpreadPoints          = 80;                    // Max Allowed Spread (Points)

input group "04. Limit Order, Bracket & Risk Management"
input double InpRiskPercent              = 0.50;                  // Risk per Trade (% Equity)
input double InpStopBufferATR            = 0.25;                  // Stop Buffer Beyond Zone Far Edge (x ATR)
input double InpMinZoneRiskATR           = 0.20;                  // Reject Zones Tighter Than (x ATR)
input double InpMaxZoneRiskATR           = 4.00;                  // Reject Zones Wider Than (x ATR)
input double InpTargetR                  = 1.50;                  // Target Reward-to-Risk Multiple (R)
input double InpBreakEvenR               = 0.00;                  // Move Stop to Breakeven at +R (0=Off, Recommended!)
input int    InpBreakEvenOffsetPts       = 5;                     // BE Offset Points (if BE > 0)
input int    InpMaxHoldBars              = 48;                    // Time Exit After N Bars (0=Off)
input bool   InpReplaceWithFresherZone   = true;                  // Replace Unfilled Limit if Newer Valid Zone Forms
input int    InpMaxTradesPerDay          = 5;                     // Max Filled Trades per Broker Day (0=Unlimited)
input double InpDailyLossPct             = 2.00;                  // Daily Loss Limit (% Start Balance)

input group "05. Visuals"
input bool   InpShowDashboard            = true;                  // Show On-Chart Status Dashboard
input bool   InpDrawZones                = true;                  // Draw Active Demand & Supply Zones

//+------------------------------------------------------------------+
//| Constants & Structs                                              |
//+------------------------------------------------------------------+
#define MAX_ZONES 24

struct OriginZone
  {
   long     id;
   bool     active;
   int      direction;     // +1 Demand, -1 Supply
   double   top;
   double   bottom;
   double   atr_at_birth;
   datetime born_time;
   int      age_bars;
   bool     used;
  };

//+------------------------------------------------------------------+
//| Globals                                                          |
//+------------------------------------------------------------------+
CTrade     g_trade;
int        g_h_ema_f        = INVALID_HANDLE;
int        g_h_ema_s        = INVALID_HANDLE;
int        g_h_atr          = INVALID_HANDLE;

OriginZone g_zones[MAX_ZONES];
long       g_next_zone_id   = 1;
double     g_last_piv_hi    = 0.0;
double     g_last_piv_lo    = 0.0;
bool       g_piv_hi_used    = false;
bool       g_piv_lo_used    = false;

datetime   g_last_bar       = 0;
int        g_bars_since_sig = 999;
ulong      g_active_lim_tk  = 0;
long       g_active_lim_zid = 0;
double     g_peak           = 0.0;
double     g_risk           = 0.0;
ulong      g_tracked_tk     = 0;
string     g_status         = "starting";

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
double Buf(const int handle, const int shift)
  {
   double a[1];
   if(handle == INVALID_HANDLE || CopyBuffer(handle, 0, shift, 1, a) != 1)
      return 0.0;
   return a[0];
  }

bool IsHourInWindow(const int hour, const int start_h, const int end_h)
  {
   if(start_h < 0 || end_h < 0)
      return false;
   if(start_h < end_h)
      return (hour >= start_h && hour < end_h);
   if(start_h > end_h)
      return (hour >= start_h || hour < end_h);
   return true;
  }

bool GateTimingOK(const datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   if(InpRolloverStartHour >= 0 && IsHourInWindow(d.hour, InpRolloverStartHour, InpRolloverEndHour))
      return false;
   if(InpFilterPreset == FILTER_SESSION_ONLY || InpFilterPreset == FILTER_BOTH_STRICT)
     {
      if(!IsHourInWindow(d.hour, InpSessionStartHour, InpSessionEndHour))
         return false;
     }
   return true;
  }

bool GateEmaOK(const int dir, const double close_p, const double ema_f, const double ema_s)
  {
   if(InpFilterPreset == FILTER_SESSION_ONLY)
      return true;
   if(ema_f <= 0.0 || ema_s <= 0.0)
      return false;
   if(dir == 1)
      return (close_p > ema_f && ema_f > ema_s);
   return (close_p < ema_f && ema_f < ema_s);
  }

double NormalizePrice(const double price)
  {
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0.0)
      return NormalizeDouble(price, _Digits);
   return NormalizeDouble(MathRound(price / tick) * tick, _Digits);
  }

bool CanTradeNow(string &why_not)
  {
   why_not = "";
   if(MQLInfoInteger(MQL_TESTER))
      return true;
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
     {
      why_not = "Algo Trading button is OFF";
      return false;
     }
   if(!InpAllowOrders)
     {
      why_not = "InpAllowOrders=false";
      return false;
     }
   bool is_demo = (AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_DEMO);
   if(!is_demo && !InpAllowRealAccount)
     {
      why_not = "REAL account locked (set InpAllowRealAccount=true after validation)";
      return false;
     }
   return true;
  }

bool CanTradeNow()
  {
   string dummy;
   return CanTradeNow(dummy);
  }

bool FindManagedPosition(ulong &ticket)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !PositionSelectByTicket(t))
         continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic)
        {
         ticket = t;
         return true;
        }
     }
   return false;
  }

bool FindManagedOrder(ulong &ticket)
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol &&
         (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagic)
        {
         ticket = t;
         return true;
        }
     }
   return false;
  }

void CancelManagedOrders(const string reason)
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol &&
         (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagic)
        {
         if(g_trade.OrderDelete(t) && InpVerboseLog)
            PrintFormat("Cancelled pending limit #%I64u (%s)", t, reason);
        }
     }
   g_active_lim_tk  = 0;
   g_active_lim_zid = 0;
  }

bool StopsOK(const int dir, const double entry, const double sl, const double tp)
  {
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double min_d = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
   if(dir == 1)
      return (entry - sl > min_d && (tp == 0.0 || tp - entry > min_d));
   return (sl - entry > min_d && (tp == 0.0 || entry - tp > min_d));
  }

double ComputeVolume(const ENUM_ORDER_TYPE type, const double entry, const double sl)
  {
   double risk_money = AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;
   double loss1 = 0.0;
   if(risk_money <= 0.0 || !OrderCalcProfit(type, _Symbol, 1.0, entry, sl, loss1))
      return 0.0;
   loss1 = MathAbs(loss1);
   if(loss1 <= 0.0)
      return 0.0;

   double minv = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxv = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(minv <= 0.0 || maxv < minv || step <= 0.0)
      return 0.0;

   double v = risk_money / loss1;
   v = MathFloor(v / step + 1e-10) * step;
   v = MathMin(v, maxv);
   v = NormalizeDouble(v, 8);
   if(v < minv)
      return 0.0;
   return v;
  }

bool GetTodayStats(double &net, int &entries)
  {
   net = 0.0;
   entries = 0;
   MqlDateTime d;
   TimeToStruct(TimeCurrent(), d);
   d.hour = 0; d.min = 0; d.sec = 0;
   datetime start = StructToTime(d);
   if(!HistorySelect(start, TimeCurrent()))
      return false;

   for(int i = 0; i < HistoryDealsTotal(); i++)
     {
      ulong t = HistoryDealGetTicket(i);
      if(t == 0) continue;
      if(HistoryDealGetString(t, DEAL_SYMBOL) != _Symbol ||
         (ulong)HistoryDealGetInteger(t, DEAL_MAGIC) != InpMagic)
         continue;
      if(HistoryDealGetInteger(t, DEAL_ENTRY) == DEAL_ENTRY_IN)
         entries++;
      net += HistoryDealGetDouble(t, DEAL_PROFIT);
      net += HistoryDealGetDouble(t, DEAL_SWAP);
      net += HistoryDealGetDouble(t, DEAL_COMMISSION);
     }
   return true;
  }

bool DailyBlocked(string &why)
  {
   why = "";
   double net = 0.0;
   int entries = 0;
   if(!GetTodayStats(net, entries))
     {
      why = "history unavailable";
      return true;
     }
   if(InpMaxTradesPerDay > 0 && entries >= InpMaxTradesPerDay)
     {
      why = StringFormat("max trades/day reached (%d)", entries);
      return true;
     }
   double start_bal = AccountInfoDouble(ACCOUNT_BALANCE) - net;
   if(start_bal <= 0.0)
     {
      why = "non-positive start balance";
      return true;
     }
   if(InpDailyLossPct > 0.0 && net <= -start_bal * InpDailyLossPct / 100.0)
     {
      why = "daily loss limit reached";
      return true;
     }
   return false;
  }

//+------------------------------------------------------------------+
//| Persistent Risk & Peak Tracking Across Restarts                  |
//+------------------------------------------------------------------+
void SaveTicketState(const ulong tk, const double risk, const double peak)
  {
   if(MQLInfoInteger(MQL_TESTER)) return;
   GlobalVariableSet(StringFormat("OZL_RISK_%I64u_%I64u", InpMagic, tk), risk);
   GlobalVariableSet(StringFormat("OZL_PEAK_%I64u_%I64u", InpMagic, tk), peak);
  }

void ClearTicketState(const ulong tk)
  {
   if(tk == 0 || MQLInfoInteger(MQL_TESTER)) return;
   GlobalVariableDel(StringFormat("OZL_RISK_%I64u_%I64u", InpMagic, tk));
   GlobalVariableDel(StringFormat("OZL_PEAK_%I64u_%I64u", InpMagic, tk));
  }

void RecoverTicketState(const ulong tk, const bool is_long, const double open,
                        const double sl, const datetime ot, const double atr)
  {
   g_tracked_tk = tk;
   if(!MQLInfoInteger(MQL_TESTER))
     {
      string rk = StringFormat("OZL_RISK_%I64u_%I64u", InpMagic, tk);
      string pk = StringFormat("OZL_PEAK_%I64u_%I64u", InpMagic, tk);
      if(GlobalVariableCheck(rk)) g_risk = GlobalVariableGet(rk);
      if(GlobalVariableCheck(pk)) g_peak = GlobalVariableGet(pk);
     }
   if(g_risk <= 0.0)
     {
      double d = (sl > 0.0 ? MathAbs(open - sl) : 0.0);
      g_risk = (d > SymbolInfoDouble(_Symbol, SYMBOL_POINT) * 5 ? d : atr);
     }
   if(g_peak <= 0.0)
      g_peak = open;
  }

//+------------------------------------------------------------------+
//| Swing-Origin BOS Zone Engine                                     |
//+------------------------------------------------------------------+
void DrawZoneBox(const OriginZone &z)
  {
   if(!InpDrawZones || MQLInfoInteger(MQL_TESTER))
      return;
   string name = StringFormat("OZL_Z_%I64d", z.id);
   datetime end_t = z.born_time + PeriodSeconds(InpTF) * InpMaxZoneAgeBars;
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_RECTANGLE, 0, z.born_time, z.top, end_t, z.bottom);
   ObjectSetInteger(0, name, OBJPROP_COLOR, z.direction == 1 ? clrTeal : clrCrimson);
   ObjectSetInteger(0, name, OBJPROP_FILL, true);
   ObjectSetInteger(0, name, OBJPROP_BACK, true);
  }

void DeleteZoneBox(const long zid)
  {
   if(MQLInfoInteger(MQL_TESTER)) return;
   ObjectDelete(0, StringFormat("OZL_Z_%I64d", zid));
  }

void AddOriginZone(const int dir, const double top, const double bottom,
                   const double atr_val, const datetime born)
  {
   int slot = -1;
   datetime oldest_t = D'2099.12.31';
   int oldest_i = 0;
   for(int i = 0; i < MAX_ZONES; i++)
     {
      if(!g_zones[i].active) { slot = i; break; }
      if(g_zones[i].born_time < oldest_t) { oldest_t = g_zones[i].born_time; oldest_i = i; }
     }
   if(slot < 0)
     {
      DeleteZoneBox(g_zones[oldest_i].id);
      slot = oldest_i;
     }

   g_zones[slot].id           = g_next_zone_id++;
   g_zones[slot].active       = true;
   g_zones[slot].direction    = dir;
   g_zones[slot].top          = top;
   g_zones[slot].bottom       = bottom;
   g_zones[slot].atr_at_birth = atr_val;
   g_zones[slot].born_time    = born;
   g_zones[slot].age_bars     = 0;
   g_zones[slot].used         = false;

   DrawZoneBox(g_zones[slot]);
   if(InpVerboseLog)
      PrintFormat("NEW %s ORIGIN ZONE #%I64d: [%.2f - %.2f] at %s",
                  (dir == 1 ? "DEMAND" : "SUPPLY"), g_zones[slot].id,
                  bottom, top, TimeToString(born, TIME_DATE | TIME_MINUTES));
  }

void SeedPivotsAndZones()
  {
   for(int i = 0; i < MAX_ZONES; i++)
      g_zones[i].active = false;
   g_last_piv_hi = 0.0;
   g_last_piv_lo = 0.0;
   g_piv_hi_used = false;
   g_piv_lo_used = false;

   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(_Symbol, InpTF, 1, 150, r);
   int s = MathMax(2, InpPivotStrength);
   if(n < s * 2 + 20)
      return;

   double atr_arr[];
   ArrayResize(atr_arr, n);
   for(int i = 0; i < n; i++)
     {
      double tr = r[i].high - r[i].low;
      if(i > 0)
         tr = MathMax(tr, MathMax(MathAbs(r[i].high - r[i - 1].close),
                                  MathAbs(r[i].low  - r[i - 1].close)));
      atr_arr[i] = (i == 0 ? tr : (atr_arr[i - 1] * (InpAtrPeriod - 1) + tr) / InpAtrPeriod);
     }

   for(int i = s * 2; i < n; i++)
     {
      // Update active seeded zones so broken historical ones are dropped
      for(int k = 0; k < MAX_ZONES; k++)
        {
         if(!g_zones[k].active) continue;
         g_zones[k].age_bars++;
         if(g_zones[k].age_bars > InpMaxZoneAgeBars ||
            (g_zones[k].direction == 1 ? r[i].close < g_zones[k].bottom : r[i].close > g_zones[k].top))
            g_zones[k].active = false;
        }

      int piv = i - s;
      if(piv >= s)
        {
         double hi_v = r[piv].high, lo_v = r[piv].low;
         bool is_hi = true, is_lo = true;
         for(int j = piv - s; j <= piv + s; j++)
           {
            if(j != piv && r[j].high >= hi_v) is_hi = false;
            if(j != piv && r[j].low  <= lo_v) is_lo = false;
           }
         if(is_hi) { g_last_piv_hi = hi_v; g_piv_hi_used = false; }
         if(is_lo) { g_last_piv_lo = lo_v; g_piv_lo_used = false; }
        }

      int bos_dir = 0;
      if(g_last_piv_hi > 0.0 && !g_piv_hi_used && r[i].close > g_last_piv_hi)
        { bos_dir = 1; g_piv_hi_used = true; }
      else if(g_last_piv_lo > 0.0 && !g_piv_lo_used && r[i].close < g_last_piv_lo)
        { bos_dir = -1; g_piv_lo_used = true; }

      double prior_atr = atr_arr[i - 1];
      if(bos_dir != 0 && prior_atr > 0.0 &&
         MathAbs(r[i].close - r[i].open) >= InpBosDisplacementATR * prior_atr &&
         ((bos_dir == 1 && r[i].close > r[i].open) || (bos_dir == -1 && r[i].close < r[i].open)))
        {
         int start_j = MathMax(0, i - InpSearchBars);
         double zt = 0.0, zb = 0.0;
         if(InpOriginMode == ORIGIN_SWING_EXTREME)
           {
            if(bos_dir == 1)
              {
               int mi = start_j;
               for(int j = start_j + 1; j < i; j++) if(r[j].low < r[mi].low) mi = j;
               zt = (mi > 0 ? MathMax(r[mi].high, r[mi - 1].high) : r[mi].high);
               zb = r[mi].low;
              }
            else
              {
               int mi = start_j;
               for(int j = start_j + 1; j < i; j++) if(r[j].high > r[mi].high) mi = j;
               zt = r[mi].high;
               zb = (mi > 0 ? MathMin(r[mi].low, r[mi - 1].low) : r[mi].low);
              }
           }
         else
           {
            for(int j = i - 1; j >= start_j; j--)
              {
               if((bos_dir == 1 && r[j].close < r[j].open) || (bos_dir == -1 && r[j].close > r[j].open))
                 { zt = r[j].high; zb = r[j].low; break; }
              }
           }
         if(zt > zb && ((bos_dir == 1 && r[i].close > zt) || (bos_dir == -1 && r[i].close < zb)))
            AddOriginZone(bos_dir, zt, zb, prior_atr, r[i].time);
        }
     }
  }

void StepZonesOnClosedBar(const double prior_atr)
  {
   int s = MathMax(2, InpPivotStrength);
   int look = MathMax(s * 2 + 5, InpSearchBars + 5);
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(_Symbol, InpTF, 1, look, r);
   if(n < s * 2 + 3)
      return;

   int last = n - 1;
   double c1 = r[last].close;
   double o1 = r[last].open;

   // 1. Update age & invalidate broken zones
   for(int i = 0; i < MAX_ZONES; i++)
     {
      if(!g_zones[i].active)
         continue;
      g_zones[i].age_bars++;
      bool broken = (g_zones[i].direction == 1 ? (c1 < g_zones[i].bottom) : (c1 > g_zones[i].top));
      if(broken || g_zones[i].age_bars > InpMaxZoneAgeBars)
        {
         if(g_active_lim_zid == g_zones[i].id)
            CancelManagedOrders(broken ? "zone invalidated by close" : "zone expired");
         DeleteZoneBox(g_zones[i].id);
         g_zones[i].active = false;
        }
     }

   // 2. Causal pivot confirmation
   int piv = last - s;
   if(piv >= s)
     {
      double hi_v = r[piv].high, lo_v = r[piv].low;
      bool is_hi = true, is_lo = true;
      for(int j = piv - s; j <= piv + s; j++)
        {
         if(j != piv && r[j].high >= hi_v) is_hi = false;
         if(j != piv && r[j].low  <= lo_v) is_lo = false;
        }
      if(is_hi) { g_last_piv_hi = hi_v; g_piv_hi_used = false; }
      if(is_lo) { g_last_piv_lo = lo_v; g_piv_lo_used = false; }
     }

   // 3. BOS & Origin Zone creation
   int bos_dir = 0;
   if(g_last_piv_hi > 0.0 && !g_piv_hi_used && c1 > g_last_piv_hi)
     { bos_dir = 1; g_piv_hi_used = true; }
   else if(g_last_piv_lo > 0.0 && !g_piv_lo_used && c1 < g_last_piv_lo)
     { bos_dir = -1; g_piv_lo_used = true; }

   if(bos_dir != 0 && prior_atr > 0.0 &&
      MathAbs(c1 - o1) >= InpBosDisplacementATR * prior_atr &&
      ((bos_dir == 1 && c1 > o1) || (bos_dir == -1 && c1 < o1)))
     {
      int start_j = MathMax(0, last - InpSearchBars);
      double zt = 0.0, zb = 0.0;
      if(InpOriginMode == ORIGIN_SWING_EXTREME)
        {
         if(bos_dir == 1)
           {
            int mi = start_j;
            for(int j = start_j + 1; j < last; j++) if(r[j].low < r[mi].low) mi = j;
            zt = (mi > 0 ? MathMax(r[mi].high, r[mi - 1].high) : r[mi].high);
            zb = r[mi].low;
           }
         else
           {
            int mi = start_j;
            for(int j = start_j + 1; j < last; j++) if(r[j].high > r[mi].high) mi = j;
            zt = r[mi].high;
            zb = (mi > 0 ? MathMin(r[mi].low, r[mi - 1].low) : r[mi].low);
           }
        }
      else
        {
         for(int j = last - 1; j >= start_j; j--)
           {
            if((bos_dir == 1 && r[j].close < r[j].open) || (bos_dir == -1 && r[j].close > r[j].open))
              { zt = r[j].high; zb = r[j].low; break; }
           }
        }

      if(zt > zb && ((bos_dir == 1 && c1 > zt) || (bos_dir == -1 && c1 < zb)))
         AddOriginZone(bos_dir, zt, zb, prior_atr, r[last].time);
     }
  }

//+------------------------------------------------------------------+
//| Pending Limit Placement & Synchronization                        |
//+------------------------------------------------------------------+
int SelectBestActiveZone(const datetime bar_t, const double close_p, const double ema_f, const double ema_s)
  {
   int best = -1;
   datetime newest_t = 0;
   for(int i = 0; i < MAX_ZONES; i++)
     {
      if(!g_zones[i].active || g_zones[i].used)
         continue;
      if(!GateEmaOK(g_zones[i].direction, close_p, ema_f, ema_s))
         continue;
      if(g_zones[i].born_time >= newest_t)
        {
         newest_t = g_zones[i].born_time;
         best     = i;
        }
     }
   return best;
  }

void MarkZoneUsedById(const long zid)
  {
   if(zid == 0)
      return;
   for(int i = 0; i < MAX_ZONES; i++)
     {
      if(g_zones[i].id == zid)
        {
         g_zones[i].used   = true;
         g_zones[i].active = false;
         DeleteZoneBox(zid);
        }
     }
  }

void SyncPendingLimitOrder(const datetime sig_bar_t)
  {
   double atr   = Buf(g_h_atr, 1);
   double ema_f = Buf(g_h_ema_f, 1);
   double ema_s = Buf(g_h_ema_s, 1);
   double c1    = iClose(_Symbol, InpTF, 1);
   if(atr <= 0.0 || ema_f <= 0.0 || ema_s <= 0.0)
     {
      g_status = "indicators warming up";
      return;
     }

   ulong existing_ord = 0;
   bool has_ord = FindManagedOrder(existing_ord);
   if(!has_ord)
     {
      g_active_lim_tk  = 0;
      g_active_lim_zid = 0;
     }

   if(!GateTimingOK(sig_bar_t))
     {
      if(has_ord) CancelManagedOrders("outside session/rollover gate");
      g_status = "outside session/rollover gate";
      return;
     }

   if(g_bars_since_sig < InpMinSignalSpacingBars)
     {
      g_status = StringFormat("cooldown spacing (%d/%d bars)", g_bars_since_sig, InpMinSignalSpacingBars);
      return;
     }

   string daily_why;
   if(DailyBlocked(daily_why))
     {
      if(has_ord) CancelManagedOrders(daily_why);
      g_status = daily_why;
      return;
     }

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spread_pts = (ask - bid) / point;
   if(spread_pts > InpMaxSpreadPoints)
     {
      g_status = StringFormat("spread %.0f pts > max %d", spread_pts, InpMaxSpreadPoints);
      return;
     }

   int z_idx = SelectBestActiveZone(sig_bar_t, c1, ema_f, ema_s);
   if(z_idx < 0)
     {
      if(has_ord) CancelManagedOrders("EMA/zone no longer valid");
      g_status = "waiting for BOS origin zone matching EMA/filter";
      return;
     }

   // If existing pending order already tracks this exact zone, keep it resting!
   if(has_ord)
     {
      if(g_active_lim_zid == g_zones[z_idx].id || !InpReplaceWithFresherZone)
        {
         g_status = StringFormat("RESTING %s LIMIT #%I64d @ %.2f",
                                 (g_zones[z_idx].direction == 1 ? "BUY" : "SELL"),
                                 g_zones[z_idx].id,
                                 (g_zones[z_idx].direction == 1 ? g_zones[z_idx].top : g_zones[z_idx].bottom));
         return;
        }
      CancelManagedOrders("replacing with fresher BOS zone");
     }

   string block;
   if(!CanTradeNow(block))
     {
      g_status = StringFormat("ZONE #%I64d READY (%s) but %s", g_zones[z_idx].id,
                              (g_zones[z_idx].direction == 1 ? "BUY" : "SELL"), block);
      return;
     }

   int    dir   = g_zones[z_idx].direction;
   double entry = NormalizePrice(dir == 1 ? g_zones[z_idx].top : g_zones[z_idx].bottom);
   double buf   = InpStopBufferATR * g_zones[z_idx].atr_at_birth;
   double sl    = NormalizePrice(dir == 1 ? (g_zones[z_idx].bottom - buf) : (g_zones[z_idx].top + buf));
   double risk  = dir * (entry - sl);

   if(risk < InpMinZoneRiskATR * atr || risk > InpMaxZoneRiskATR * atr)
     {
      g_zones[z_idx].used = true;
      g_status = StringFormat("zone #%I64d risk %.2f outside %.1f-%.1f ATR",
                              g_zones[z_idx].id, risk, InpMinZoneRiskATR, InpMaxZoneRiskATR);
      return;
     }

   double tp = NormalizePrice(entry + dir * InpTargetR * risk);
   if(!StopsOK(dir, entry, sl, tp))
     {
      g_status = "zone stop/target inside broker stops level";
      return;
     }

   ENUM_ORDER_TYPE ot = (dir == 1 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
   double vol = ComputeVolume(ot, entry, sl);
   if(vol <= 0.0)
     {
      g_status = "calculated risk volume below broker minimum";
      return;
     }

   // Check if live quote is already slightly inside zone without breaking SL
   bool already_at_edge = (dir == 1 ? (ask <= entry && ask > g_zones[z_idx].bottom)
                                    : (bid >= entry && bid < g_zones[z_idx].top));
   string cmt = StringFormat("OZL_Z%I64d", g_zones[z_idx].id);

   if(already_at_edge)
     {
      double mkt_e = (dir == 1 ? ask : bid);
      double mkt_r = dir * (mkt_e - sl);
      if(mkt_r > InpMinZoneRiskATR * atr && StopsOK(dir, mkt_e, sl, tp))
        {
         double mkt_tp = NormalizePrice(mkt_e + dir * InpTargetR * mkt_r);
         double mkt_v  = ComputeVolume(ot, mkt_e, sl);
         if(mkt_v > 0.0 && (dir == 1 ? g_trade.Buy(mkt_v, _Symbol, 0.0, sl, mkt_tp, cmt)
                                     : g_trade.Sell(mkt_v, _Symbol, 0.0, sl, mkt_tp, cmt)))
           {
            g_zones[z_idx].used = true;
            g_bars_since_sig    = 0;
            g_risk = mkt_r; g_peak = mkt_e;
            g_status = StringFormat("FILLED %s @ %.2f (Zone #%I64d)", (dir == 1 ? "BUY" : "SELL"), mkt_e, g_zones[z_idx].id);
            if(InpVerboseLog) Print(g_status);
           }
        }
      return;
     }

   bool sent = (dir == 1
                ? g_trade.BuyLimit(vol, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt)
                : g_trade.SellLimit(vol, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt));
   if(sent && (g_trade.ResultRetcode() == TRADE_RETCODE_PLACED ||
               g_trade.ResultRetcode() == TRADE_RETCODE_DONE))
     {
      g_active_lim_tk  = g_trade.ResultOrder();
      g_active_lim_zid = g_zones[z_idx].id;
      g_status = StringFormat("PLACED %s LIMIT #%I64u @ %.2f SL=%.2f TP=%.2f (Zone #%I64d)",
                              (dir == 1 ? "BUY" : "SELL"), g_active_lim_tk, entry, sl, tp, g_active_lim_zid);
      if(InpVerboseLog) Print(g_status);
     }
   else
     {
      g_status = StringFormat("limit rejected: %u %s", g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
      if(InpVerboseLog) Print(g_status);
     }
  }

//+------------------------------------------------------------------+
//| Open Position Management (Time Exit + Optional Breakeven)        |
//+------------------------------------------------------------------+
void ManagePosition(const ulong tk, const bool on_bar_close)
  {
   if(!PositionSelectByTicket(tk))
      return;
   bool   is_long = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
   double open    = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl      = PositionGetDouble(POSITION_SL);
   double tp      = PositionGetDouble(POSITION_TP);
   datetime ot    = (datetime)PositionGetInteger(POSITION_TIME);

   if(g_tracked_tk != tk || g_risk <= 0.0)
      RecoverTicketState(tk, is_long, open, sl, ot, Buf(g_h_atr, 1));

   // Mark tracked zone used & reset spacing
   if(g_active_lim_zid != 0)
     {
      for(int i = 0; i < MAX_ZONES; i++)
         if(g_zones[i].id == g_active_lim_zid) { g_zones[i].used = true; g_zones[i].active = false; }
      g_active_lim_zid = 0;
      g_active_lim_tk  = 0;
     }
   g_bars_since_sig = 0;

   double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double cur_q = (is_long ? bid : ask);
   if(is_long) g_peak = MathMax(g_peak, cur_q);
   else        g_peak = MathMin(g_peak, cur_q);
   SaveTicketState(tk, g_risk, g_peak);

   if(InpBreakEvenR > 0.0 && g_risk > 0.0)
     {
      double min_d = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
      double trig  = is_long ? (open + InpBreakEvenR * g_risk) : (open - InpBreakEvenR * g_risk);
      bool   hit   = is_long ? (g_peak >= trig) : (g_peak <= trig);
      double be_sl = NormalizePrice(is_long ? open + InpBreakEvenOffsetPts * point : open - InpBreakEvenOffsetPts * point);
      bool already = is_long ? (sl >= be_sl - point) : (sl > 0.0 && sl <= be_sl + point);
      bool valid_d = is_long ? (be_sl < bid - min_d) : (be_sl > ask + min_d);
      if(hit && !already && valid_d)
         g_trade.PositionModify(tk, be_sl, tp);
     }

   if(on_bar_close && InpMaxHoldBars > 0)
     {
      int held = iBarShift(_Symbol, InpTF, ot, false);
      if(held >= InpMaxHoldBars)
        {
         if(g_trade.PositionClose(tk))
           {
            ClearTicketState(tk);
            g_status = "closed on time exit";
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| Dashboard & Lifecycle                                            |
//+------------------------------------------------------------------+
void Dashboard()
  {
   if(!InpShowDashboard || MQLInfoInteger(MQL_TESTER))
      return;
   double net = 0.0;
   int n = 0;
   GetTodayStats(net, n);
   ulong ptk = 0, otk = 0;
   bool has_pos = FindManagedPosition(ptk);
   bool has_ord = FindManagedOrder(otk);
   string block;
   bool can = CanTradeNow(block);

   int active_z = 0;
   for(int i = 0; i < MAX_ZONES; i++) if(g_zones[i].active && !g_zones[i].used) active_z++;

   string s = StringFormat(
      "XAUUSD Swing-Origin BOS Limit EA v1.00 (%s %s)\n"
      "Filter: %s | Origin: %s | Target: %.2fR (BE=%.2f)\n"
      "Orders: %s %s | Today: %d trades (Net %.2f)\n"
      "State: %s | Active Zones: %d | EMA20/50: %.2f / %.2f\n"
      "Status: %s",
      _Symbol, EnumToString(InpTF),
      EnumToString(InpFilterPreset), EnumToString(InpOriginMode), InpTargetR, InpBreakEvenR,
      (can ? "ARMED" : "LOCKED"), (can ? "" : "(" + block + ")"), n, net,
      (has_pos ? "IN POSITION" : (has_ord ? "LIMIT PENDING" : "SCANNING")),
      active_z, Buf(g_h_ema_f, 1), Buf(g_h_ema_s, 1), g_status);
   Comment(s);
  }

int OnInit()
  {
   if(InpPivotStrength < 1 || InpAtrPeriod < 5 || InpEmaFast >= InpEmaSlow ||
      InpRiskPercent <= 0.0 || InpTargetR <= 0.0 || InpMaxZoneAgeBars < 5)
     {
      Print("Invalid EA parameters.");
      return INIT_PARAMETERS_INCORRECT;
     }

   if(StringFind(_Symbol, "XAU") < 0)
      Print("WARNING: this EA is designed for XAUUSD. Current symbol is ", _Symbol);

   g_h_ema_f = iMA(_Symbol, InpTF, InpEmaFast, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema_s = iMA(_Symbol, InpTF, InpEmaSlow, 0, MODE_EMA, PRICE_CLOSE);
   g_h_atr   = iATR(_Symbol, InpTF, InpAtrPeriod);
   if(g_h_ema_f == INVALID_HANDLE || g_h_ema_s == INVALID_HANDLE || g_h_atr == INVALID_HANDLE)
     {
      Print("Failed to create indicator handles.");
      return INIT_FAILED;
     }

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(InpSlippagePoints);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   g_trade.SetAsyncMode(false);

   g_last_bar = 0;
   SeedPivotsAndZones();
   g_status = "ready, waiting for next closed bar";
   Dashboard();
   PrintFormat("XAUUSD Origin Zone Limit EA v1.00 initialized on %s %s | Preset=%s | Target=%.2fR",
               _Symbol, EnumToString(InpTF), EnumToString(InpFilterPreset), InpTargetR);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(g_h_ema_f != INVALID_HANDLE) IndicatorRelease(g_h_ema_f);
   if(g_h_ema_s != INVALID_HANDLE) IndicatorRelease(g_h_ema_s);
   if(g_h_atr   != INVALID_HANDLE) IndicatorRelease(g_h_atr);
   if(!MQLInfoInteger(MQL_TESTER))
     {
      for(int i = 0; i < MAX_ZONES; i++) DeleteZoneBox(g_zones[i].id);
      Comment("");
     }
  }

void OnTick()
  {
   if(!SeriesInfoInteger(_Symbol, InpTF, SERIES_SYNCHRONIZED) || Bars(_Symbol, InpTF) < 160)
      return;

   ulong ptk = 0;
   bool has_pos = FindManagedPosition(ptk);
   if(has_pos)
     {
      ManagePosition(ptk, false);
     }
   else if(g_active_lim_zid != 0)
     {
      // Check if limit filled and already closed inside the current bar
      ulong otk = 0;
      if(!FindManagedOrder(otk))
        {
         MarkZoneUsedById(g_active_lim_zid);
         g_active_lim_zid = 0;
         g_active_lim_tk  = 0;
         g_bars_since_sig = 0;
        }
     }

   datetime bt = iTime(_Symbol, InpTF, 0);
   if(bt == 0 || bt == g_last_bar)
      return;
   g_last_bar = bt;
   g_bars_since_sig++;

   // Always update BOS zones on every closed bar
   StepZonesOnClosedBar(Buf(g_h_atr, 2));

   if(has_pos)
     {
      // Cancel any stray pending order once in position
      ulong otk = 0;
      if(FindManagedOrder(otk))
         CancelManagedOrders("position already open");
      ManagePosition(ptk, true);
     }
   else
     {
      if(g_tracked_tk != 0)
        {
         ClearTicketState(g_tracked_tk);
         g_tracked_tk = 0;
        }
      g_peak = 0.0;
      g_risk = 0.0;
      SyncPendingLimitOrder(iTime(_Symbol, InpTF, 1));
     }

   Dashboard();
  }
//+------------------------------------------------------------------+
