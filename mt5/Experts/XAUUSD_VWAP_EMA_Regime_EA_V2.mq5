//+------------------------------------------------------------------+
//|                         XAUUSD_VWAP_EMA_Regime_EA_V2.mq5         |
//|  Separate v2: bounded multi-position entries + profit-lock exit. |
//|  No win rate or profit is guaranteed. Test in MT5 before use.     |
//+------------------------------------------------------------------+
#property strict
#property version   "2.00"
#property description "XAUUSD EA v2.00: bounded multi-position risk and profit-lock trailing."

#include <Trade/Trade.mqh>

//+------------------------------------------------------------------+
//| Enumerations                                                     |
//+------------------------------------------------------------------+
enum ENUM_STRATEGY_MODE
  {
   STRAT_SWING_ORIGIN_LIMIT = 0, // Swing-Origin BOS Limit (Best Causal: 58.6% WR / 1.86 PF)
   STRAT_SESSION_ORIGIN_LIM = 1, // Session 07-20 Swing-Origin Limit (2.0R TP: 43.9% WR / 1.39 PF)
   STRAT_SSRN_VWAP_EMA      = 2, // Legacy SSRN 6650958 Market Pullback (Compare in Tester)
   STRAT_ASIAN_VWAP_MR      = 3  // Asian-Session VWAP + RSI Mean Reversion (00:00-09:00)
  };

enum ENUM_EXIT_MODE
  {
   EXIT_EVEN_FIXED_TP    = 0, // Even Fixed-R Take Profit (Recommended: Consistent TP)
   EXIT_ATR_CHANDELIER   = 1, // ATR Chandelier Trail (Variable TP)
   EXIT_EMA50_CLOSE_ONLY = 2, // SSRN 6650958 Close-Only Slow EMA Trail
   EXIT_PROFIT_LOCK_TRAIL = 3 // Lock gains in R, then trail from peak
  };

//+------------------------------------------------------------------+
//| Inputs                                                           |
//+------------------------------------------------------------------+
input group "01. Execution Safety & Automation"
input bool   InpAllowOrders         = true;        // Allow Automatic Orders on DEMO Accounts
input bool   InpAllowRealAccount    = false;       // Allow Orders on REAL Accounts (only after validation!)
input ulong  InpMagic               = 66500958;    // EA Magic Number
input int    InpSlippagePoints      = 30;          // Max Slippage (Points)
input bool   InpVerboseLog          = true;        // Journal Heartbeat, Zone & Order Logs

input group "02. Optimized Strategy & Trend/Volatility Regime"
input ENUM_STRATEGY_MODE InpStrategyMode = STRAT_SWING_ORIGIN_LIMIT; // Strategy Engine
input ENUM_TIMEFRAMES    InpTF           = PERIOD_M15;               // Signal Timeframe (Closed-Bar Logic)
input int    InpEmaFast             = 20;          // Fast EMA (Trend Alignment)
input int    InpEmaSlow             = 50;          // Slow EMA (Trend Alignment)
input int    InpEmaMacro            = 200;         // Macro Regime EMA (SSRN 6650958)
input bool   InpUseEma200Regime     = false;       // Require Close >/< EMA200 at Placement (Optional)
input int    InpAtrPeriod           = 14;          // ATR Period
input int    InpAtrBaseline         = 100;         // Baseline ATR Period (Regime Reference)
input double InpMinATRRatio         = 0.70;        // Min ATR / Baseline ATR (Skip Dead Chop)
input double InpMaxATRRatio         = 1.85;        // Max ATR / Baseline ATR (Skip Chaos Spikes)

input group "03. Swing-Origin BOS Zone Engine"
input int    InpPivotStrength       = 2;           // Causal Pivot Left/Right Bars (2=Responsive)
input double InpBosDisplacementATR  = 0.70;        // Min BOS Body Displacement (x Prior ATR)
input int    InpZoneSearchBars      = 20;          // Lookback Bars for Impulse Swing Origin
input int    InpZoneMaxAgeBars      = 192;         // Zone & Limit Expiry (Bars = 48h on M15)
input double InpZoneStopBufferATR   = 0.25;        // Stop Buffer Beyond Zone Far Edge (x ATR)
input double InpMinZoneRiskATR      = 0.20;        // Reject Zones Tighter Than (x ATR)
input double InpMaxZoneRiskATR      = 4.00;        // Reject Zones Wider Than (x ATR)
input int    InpMinSignalSpacing    = 3;           // Min Closed Bars Between Filled Entries
input bool   InpReplaceFresherZone  = false;       // Replace Unfilled Limit if Newer Valid Zone Forms

input group "04. Session, Rollover & Spread Controls"
input int    InpSessionStartHour    = 7;           // Session Start Hour (For Session/VWAP Modes)
input int    InpSessionEndHour      = 20;          // Session End Hour (Exclusive)
input int    InpRolloverStartHour   = 23;          // Rollover Blackout Start Hour (-1=Off)
input int    InpRolloverEndHour     = 1;           // Rollover Blackout End Hour
input int    InpMaxSpreadPoints     = 80;          // Max Allowed Spread (Points)

input group "05. Legacy VWAP / Asian Mean-Reversion Options"
input double InpPullbackATR         = 0.50;        // VWAP/EMA50 Pullback Band (x ATR, Legacy Mode)
input int    InpAsiaStartHour       = 0;           // Asian MR Window Start Hour
input int    InpAsiaEndHour         = 9;           // Asian MR Window End Hour
input int    InpRsiPeriod           = 14;          // RSI Period (Asian MR Mode)
input double InpMrStretchATR        = 1.50;        // Asian MR Stretch from VWAP (x ATR)
input double InpMrRsiOversold       = 35.0;        // Asian MR Oversold Threshold
input double InpMrRsiOverbought     = 65.0;        // Asian MR Overbought Threshold

input group "06. Intermarket Silver Confirmation (Blueprint)"
input bool   InpUsePeerFilter       = false;       // Require XAGUSD EMA Trend Agreement
input string InpPeerSymbol          = "AUTO";      // Peer Symbol ("AUTO" resolves XAGUSD, never XAGEUR)

input group "07. Risk & Even TP Management"
input ENUM_EXIT_MODE InpExitMode    = EXIT_PROFIT_LOCK_TRAIL; // Exit Mode
input double InpRiskPercent         = 0.50;        // Risk per Trade (% Equity)
input double InpMaxPortfolioRiskPct = 1.00;        // Max Combined Open/Working Stop Risk (% Equity)
input int    InpMaxOpenPositions    = 3;           // Max Concurrent Positions (Hedging Accounts)
input double InpStopATR             = 1.50;        // Stop Distance (x ATR, for Non-Zone Modes)
input double InpTakeProfitR         = 1.50;        // Even Target Multiple in R (1.5 for EMA, 2.0 for Session)
input double InpBreakEvenR          = 0.00;        // Breakeven Trigger in R (0=Off Recommended; avoids choking TP)
input int    InpBreakEvenOffsetPts  = 5;           // BE Lock Offset (Points, if BE > 0)
input double InpTrailATR            = 2.00;        // Chandelier Trail (x ATR, if Chandelier Mode)
input double InpProfitLockStartR    = 1.00;        // Start protecting gains after this favorable R
input double InpProfitLockR         = 0.25;        // Minimum locked profit in R
input double InpProfitTrailStartR   = 1.50;        // Start ATR trail after this favorable R
input double InpProfitTrailATR      = 1.50;        // Profit trail distance (x ATR)
input int    InpMaxHoldBars         = 48;          // Time Exit After N Bars (0=Off)
input int    InpMaxTradesPerDay     = 5;           // Max Filled Entries per Broker Day (0=Unlimited)
input double InpDailyLossPct        = 2.00;        // Daily Loss Limit (% Start Balance)

input group "08. Visuals"
input bool   InpShowDashboard       = true;        // Show On-Chart Status Dashboard
input bool   InpDrawZonesAndVwap    = true;        // Draw Active Zones & Session VWAP

//+------------------------------------------------------------------+
//| Constants & Structs                                              |
//+------------------------------------------------------------------+
#define MAX_SD_ZONES 24
#define MAX_OPEN_POSITION_LIMIT 10

struct SDZone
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
CTrade   g_trade;
int      g_h_ema_f        = INVALID_HANDLE;
int      g_h_ema_s        = INVALID_HANDLE;
int      g_h_ema_200      = INVALID_HANDLE;
int      g_h_atr          = INVALID_HANDLE;
int      g_h_atr_base     = INVALID_HANDLE;
int      g_h_rsi          = INVALID_HANDLE;
int      g_h_peer_f       = INVALID_HANDLE;
int      g_h_peer_s       = INVALID_HANDLE;
string   g_peer_sym       = "";

datetime g_last_bar       = 0;
int      g_bars_since_sig = 999;
ulong    g_active_lim_tk  = 0;
long     g_active_lim_zid = 0;
int      g_effective_max_positions = 1;
string   g_state_prefix   = "";
string   g_reason         = "starting";

SDZone   g_zones[MAX_SD_ZONES];
long     g_next_zone_id   = 1;
double   g_last_piv_hi    = 0.0;
double   g_last_piv_lo    = 0.0;
bool     g_piv_hi_used    = false;
bool     g_piv_lo_used    = false;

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

bool RolloverOK(const datetime t)
  {
   if(InpRolloverStartHour < 0)
      return true;
   MqlDateTime d;
   TimeToStruct(t, d);
   return !IsHourInWindow(d.hour, InpRolloverStartHour, InpRolloverEndHour);
  }

bool SessionWindowOK(const datetime t, const int start_h, const int end_h)
  {
   if(!RolloverOK(t))
      return false;
   MqlDateTime d;
   TimeToStruct(t, d);
   return IsHourInWindow(d.hour, start_h, end_h);
  }

bool IsUsdSilverSymbol(const string sym)
  {
   string up = sym;
   StringToUpper(up);
   return (StringFind(up, "XAGUSD") >= 0 || StringFind(up, "XAG/USD") >= 0 ||
           up == "SILVER" || StringFind(up, "SILVER.") == 0);
  }

string ResolvePeerSymbol()
  {
   string req = InpPeerSymbol;
   StringTrimLeft(req);
   StringTrimRight(req);
   string up = req;
   StringToUpper(up);
   if(req != "" && up != "AUTO" && SymbolSelect(req, true))
      return req;

   for(int pass = 0; pass < 2; pass++)
     {
      bool selected_only = (pass == 0);
      int total = SymbolsTotal(selected_only);
      for(int i = 0; i < total; i++)
        {
         string cand = SymbolName(i, selected_only);
         if(cand != "" && cand != _Symbol && IsUsdSilverSymbol(cand) && SymbolSelect(cand, true))
            return cand;
        }
     }
   return "";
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

bool FindPosition(ulong &ticket)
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

int CountManagedPositions()
  {
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic)
         count++;
     }
   return count;
  }

int CountManagedOrders()
  {
   int count = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol &&
         (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagic)
         count++;
     }
   return count;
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

bool CancelManagedOrders(const string why)
  {
   bool request_ok = true;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol &&
         (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagic)
        {
         bool sent = g_trade.OrderDelete(t);
         uint code = g_trade.ResultRetcode();
         if(sent && code == TRADE_RETCODE_DONE)
           {
            if(InpVerboseLog)
               PrintFormat("Cancelled pending limit #%I64u (%s)", t, why);
           }
         else
           {
            request_ok = false;
            PrintFormat("Failed to cancel pending order #%I64u (%s): %u %s", t, why,
                        code, g_trade.ResultRetcodeDescription());
           }
        }
     }
   g_active_lim_tk  = 0;
   g_active_lim_zid = 0;
   ulong remaining = 0;
   return (request_ok && !FindManagedOrder(remaining));
  }

double NormalizePrice(const double price)
  {
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0.0)
      return NormalizeDouble(price, _Digits);
   return NormalizeDouble(MathRound(price / tick) * tick, _Digits);
  }

bool StopValid(const bool is_long, const double new_sl, const double bid, const double ask, const double min_d)
  {
   if(is_long)
      return (new_sl < bid - min_d);
   return (new_sl > ask + min_d);
  }

bool StopsOK(const int dir, const double entry, const double sl, const double tp)
  {
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double min_d = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
   if(dir == 1)
      return (entry - sl > min_d && (tp == 0.0 || tp - entry > min_d));
   return (sl - entry > min_d && (tp == 0.0 || entry - tp > min_d));
  }

double EffectiveTakeProfitR()
  {
   // Protect against stale cached Tester inputs (TP=0.0) when Even Fixed TP is active
   if(InpExitMode == EXIT_EVEN_FIXED_TP && InpTakeProfitR <= 0.0)
      return 1.50;
   return InpTakeProfitR;
  }

bool TradeResultAccepted()
  {
   uint code = g_trade.ResultRetcode();
   return (code == TRADE_RETCODE_DONE || code == TRADE_RETCODE_DONE_PARTIAL ||
           code == TRADE_RETCODE_NO_CHANGES);
  }

int FindZoneIndexById(const long zid)
  {
   if(zid == 0)
      return -1;
   for(int i = 0; i < MAX_SD_ZONES; i++)
     {
      if(g_zones[i].id == zid && g_zones[i].active && !g_zones[i].used)
         return i;
     }
   return -1;
  }

long ParseZoneIdFromComment(const string cmt)
  {
   if(StringFind(cmt, "XAU_OZ_") != 0)
      return 0;
   return StringToInteger(StringSubstr(cmt, 7));
  }

//+------------------------------------------------------------------+
//| Persistent Risk & Peak State Across Restarts                     |
//+------------------------------------------------------------------+
void SaveTicketState(const ulong tk, const double risk, const double peak)
  {
   string rk = g_state_prefix + StringFormat("%I64u_R", tk);
   string pk = g_state_prefix + StringFormat("%I64u_P", tk);
   bool risk_saved = GlobalVariableSet(rk, risk);
   bool peak_saved = GlobalVariableSet(pk, peak);
   if(!risk_saved || !peak_saved)
      PrintFormat("Failed to persist state for position #%I64u (error %d)", tk, GetLastError());
  }

void ClearStaleTicketState(const ulong tk)
  {
   if(tk == 0) return;
   GlobalVariableDel(g_state_prefix + StringFormat("%I64u_R", tk));
   GlobalVariableDel(g_state_prefix + StringFormat("%I64u_P", tk));
  }

void RecoverTicketState(const ulong tk, const double open, const double sl,
                        const double atr, double &risk, double &peak)
  {
   string rk = g_state_prefix + StringFormat("%I64u_R", tk);
   string pk = g_state_prefix + StringFormat("%I64u_P", tk);
   risk = (GlobalVariableCheck(rk) ? GlobalVariableGet(rk) : 0.0);
   peak = (GlobalVariableCheck(pk) ? GlobalVariableGet(pk) : 0.0);
   bool initialized = false;
   if(risk <= 0.0)
     {
      double sl_dist = (sl > 0.0 ? MathAbs(open - sl) : 0.0);
      risk = (sl_dist > SymbolInfoDouble(_Symbol, SYMBOL_POINT) * 5 ? sl_dist : atr * InpStopATR);
      initialized = true;
     }
   if(peak <= 0.0)
     {
      peak = open;
      initialized = true;
     }
   if(initialized && risk > 0.0)
      SaveTicketState(tk, risk, peak);
  }

void PruneStaleTicketState()
  {
   int prefix_len = StringLen(g_state_prefix);
   for(int i = GlobalVariablesTotal() - 1; i >= 0; i--)
     {
      string name = GlobalVariableName(i);
      if(StringFind(name, g_state_prefix) != 0)
         continue;
      string tail = StringSubstr(name, prefix_len);
      int split = StringFind(tail, "_");
      if(split <= 0)
         continue;
      ulong ticket = (ulong)StringToInteger(StringSubstr(tail, 0, split));
      if(ticket == 0 || !PositionSelectByTicket(ticket) ||
         PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic)
         GlobalVariableDel(name);
     }
  }

//+------------------------------------------------------------------+
//| Session VWAP (Closed Bars Only, Full-Day Lookback)               |
//+------------------------------------------------------------------+
bool ComputeVWAP(double &vwap)
  {
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int n = CopyRates(_Symbol, InpTF, 1, 500, r);
   if(n < 2)
      return false;

   long day = (long)(r[0].time / 86400);
   double pv = 0.0, v = 0.0;
   for(int i = 0; i < n; i++)
     {
      if((long)(r[i].time / 86400) != day)
         break;
      double tp  = (r[i].high + r[i].low + r[i].close) / 3.0;
      double vol = (double)r[i].tick_volume;
      if(vol <= 0.0) vol = 1.0;
      pv += tp * vol;
      v  += vol;
     }
   if(v <= 0.0)
      return false;
   vwap = pv / v;
   return true;
  }

//+------------------------------------------------------------------+
//| Swing-Origin BOS Zone Engine                                     |
//+------------------------------------------------------------------+
void DrawZoneBox(const SDZone &z)
  {
   if(!InpDrawZonesAndVwap || MQLInfoInteger(MQL_TESTER))
      return;
   string name = StringFormat("XAU_OZ_%I64d", z.id);
   datetime end_t = z.born_time + PeriodSeconds(InpTF) * InpZoneMaxAgeBars;
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_RECTANGLE, 0, z.born_time, z.top, end_t, z.bottom);
   ObjectSetInteger(0, name, OBJPROP_COLOR, z.direction == 1 ? clrTeal : clrCrimson);
   ObjectSetInteger(0, name, OBJPROP_FILL, true);
   ObjectSetInteger(0, name, OBJPROP_BACK, true);
  }

void DeleteZoneBox(const long zid)
  {
   if(zid == 0 || MQLInfoInteger(MQL_TESTER)) return;
   ObjectDelete(0, StringFormat("XAU_OZ_%I64d", zid));
  }

void MarkZoneUsedById(const long zid)
  {
   if(zid == 0) return;
   for(int i = 0; i < MAX_SD_ZONES; i++)
     {
      if(g_zones[i].id == zid)
        {
         g_zones[i].used   = true;
         g_zones[i].active = false;
         DeleteZoneBox(zid);
        }
     }
  }

void AddZone(const int dir, const double top, const double bottom, const double atr_val, const datetime born)
  {
   int slot = -1;
   datetime oldest_t = D'2099.12.31';
   int oldest_i = 0;
   for(int i = 0; i < MAX_SD_ZONES; i++)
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
  }

void InitZones()
  {
   for(int i = 0; i < MAX_SD_ZONES; i++)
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
      for(int k = 0; k < MAX_SD_ZONES; k++)
        {
         if(!g_zones[k].active) continue;
         g_zones[k].age_bars++;
         if(g_zones[k].age_bars > InpZoneMaxAgeBars ||
            (g_zones[k].direction == 1 ? r[i].close < g_zones[k].bottom : r[i].close > g_zones[k].top))
           {
            DeleteZoneBox(g_zones[k].id);
            g_zones[k].active = false;
           }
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
         int start_j = MathMax(0, i - InpZoneSearchBars);
         double zt = 0.0, zb = 0.0;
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
         if(zt > zb && ((bos_dir == 1 && r[i].close > zt) || (bos_dir == -1 && r[i].close < zb)))
            AddZone(bos_dir, zt, zb, prior_atr, r[i].time);
        }
     }
  }

void StepZonesOnClosedBar(const double prior_atr)
  {
   int s = MathMax(2, InpPivotStrength);
   int look = MathMax(s * 2 + 5, InpZoneSearchBars + 5);
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(_Symbol, InpTF, 1, look, r);
   if(n < s * 2 + 3)
      return;

   int last = n - 1;
   double c1 = r[last].close;
   double o1 = r[last].open;

   for(int i = 0; i < MAX_SD_ZONES; i++)
     {
      if(!g_zones[i].active) continue;
      g_zones[i].age_bars++;
      bool broken = (g_zones[i].direction == 1 ? (c1 < g_zones[i].bottom) : (c1 > g_zones[i].top));
      if(broken || g_zones[i].age_bars > InpZoneMaxAgeBars)
        {
         if(g_active_lim_zid == g_zones[i].id)
            CancelManagedOrders(broken ? "zone invalidated" : "zone expired");
         DeleteZoneBox(g_zones[i].id);
         g_zones[i].active = false;
        }
     }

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

   int bos_dir = 0;
   if(g_last_piv_hi > 0.0 && !g_piv_hi_used && c1 > g_last_piv_hi)
     { bos_dir = 1; g_piv_hi_used = true; }
   else if(g_last_piv_lo > 0.0 && !g_piv_lo_used && c1 < g_last_piv_lo)
     { bos_dir = -1; g_piv_lo_used = true; }

   if(bos_dir != 0 && prior_atr > 0.0 &&
      MathAbs(c1 - o1) >= InpBosDisplacementATR * prior_atr &&
      ((bos_dir == 1 && c1 > o1) || (bos_dir == -1 && c1 < o1)))
     {
      int start_j = MathMax(0, last - InpZoneSearchBars);
      double zt = 0.0, zb = 0.0;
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
      if(zt > zb && ((bos_dir == 1 && c1 > zt) || (bos_dir == -1 && c1 < zb)))
        {
         AddZone(bos_dir, zt, zb, prior_atr, r[last].time);
         if(InpVerboseLog)
            PrintFormat("NEW %s ORIGIN ZONE #%I64d: [%.2f - %.2f]",
                        (bos_dir == 1 ? "DEMAND" : "SUPPLY"), g_next_zone_id - 1, zb, zt);
        }
     }
  }

//+------------------------------------------------------------------+
//| Money Management & Daily Risk                                    |
//+------------------------------------------------------------------+
bool GetManagedStopRisk(double &risk_money)
  {
   risk_money = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      double sl = PositionGetDouble(POSITION_SL);
      if(sl <= 0.0)
         return false;
      ENUM_ORDER_TYPE type = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY
                              ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
      double pnl_at_sl = 0.0;
      if(!OrderCalcProfit(type, _Symbol, PositionGetDouble(POSITION_VOLUME),
                          PositionGetDouble(POSITION_PRICE_OPEN), sl, pnl_at_sl))
         return false;
      risk_money += MathMax(0.0, -pnl_at_sl);
     }

   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0 || OrderGetString(ORDER_SYMBOL) != _Symbol ||
         (ulong)OrderGetInteger(ORDER_MAGIC) != InpMagic)
         continue;
      double sl = OrderGetDouble(ORDER_SL);
      if(sl <= 0.0)
         return false;
      ENUM_ORDER_TYPE order_type = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      ENUM_ORDER_TYPE type = (order_type == ORDER_TYPE_BUY_LIMIT ||
                              order_type == ORDER_TYPE_BUY_STOP ||
                              order_type == ORDER_TYPE_BUY_STOP_LIMIT)
                             ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      double pnl_at_sl = 0.0;
      if(!OrderCalcProfit(type, _Symbol, OrderGetDouble(ORDER_VOLUME_CURRENT),
                          OrderGetDouble(ORDER_PRICE_OPEN), sl, pnl_at_sl))
         return false;
      risk_money += MathMax(0.0, -pnl_at_sl);
     }
   return true;
  }

double ComputeVolume(const ENUM_ORDER_TYPE type, const double entry, const double sl)
  {
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double managed_risk = 0.0;
   if(equity <= 0.0 || !GetManagedStopRisk(managed_risk))
      return 0.0;
   double risk_money = MathMin(equity * InpRiskPercent / 100.0,
                               equity * InpMaxPortfolioRiskPct / 100.0 - managed_risk);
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

bool DailyBlocked(string &reason)
  {
   reason = "";
   double net = 0.0;
   int entries = 0;
   if(!GetTodayStats(net, entries))
     {
      reason = "history unavailable";
      return true;
     }
   if(InpMaxTradesPerDay > 0 && entries >= InpMaxTradesPerDay)
     {
      reason = StringFormat("max trades/day reached (%d)", entries);
      return true;
     }
   double start_bal = AccountInfoDouble(ACCOUNT_BALANCE) - net;
   if(start_bal <= 0.0)
     {
      reason = "non-positive start balance";
      return true;
     }
   if(InpDailyLossPct > 0.0 && net <= -start_bal * InpDailyLossPct / 100.0)
     {
      reason = "daily loss limit reached";
      return true;
     }
   return false;
  }

bool PeerAgrees(const bool want_long)
  {
   if(!InpUsePeerFilter)
      return true;
   double pf = Buf(g_h_peer_f, 1);
   double ps = Buf(g_h_peer_s, 1);
   if(pf <= 0.0 || ps <= 0.0)
      return false;
   return want_long ? (pf > ps) : (pf < ps);
  }

//+------------------------------------------------------------------+
//| Swing-Origin Limit Synchronization                               |
//+------------------------------------------------------------------+
void SyncOriginLimitEntry(const datetime sig_bar_t, const double atr, const double atr_b,
                          const double ema_f, const double ema_s, const double ema_200, const double c1)
  {
   ulong existing_ord = 0;
   bool has_ord = FindManagedOrder(existing_ord);
   if(!has_ord)
     {
      g_active_lim_tk  = 0;
      g_active_lim_zid = 0;
     }
   else if(g_active_lim_zid == 0 && OrderSelect(existing_ord))
     {
      g_active_lim_tk  = existing_ord;
      g_active_lim_zid = ParseZoneIdFromComment(OrderGetString(ORDER_COMMENT));
     }

   if(CountManagedPositions() >= g_effective_max_positions)
     {
      if(has_ord)
         CancelManagedOrders("maximum open positions reached");
      g_reason = StringFormat("position cap reached (%d)", g_effective_max_positions);
      return;
     }

   // Keep an already-placed valid limit resting until Fill, Zone Break, or Expiry.
   // Never cancel resting limits just because price dips below EMA20 on its pullback!
   if(has_ord)
     {
      int cur_idx = FindZoneIndexById(g_active_lim_zid);
      if(cur_idx < 0)
        {
         CancelManagedOrders("zone no longer active");
         has_ord = false;
        }
      else if(!InpReplaceFresherZone)
        {
         g_reason = StringFormat("RESTING %s LIMIT #%I64d @ %.2f",
                                 (g_zones[cur_idx].direction == 1 ? "BUY" : "SELL"),
                                 g_zones[cur_idx].id,
                                 (g_zones[cur_idx].direction == 1 ? g_zones[cur_idx].top : g_zones[cur_idx].bottom));
         return;
        }
     }

   if(!RolloverOK(sig_bar_t))
     {
      g_reason = "rollover blackout (new placements paused)";
      return;
     }

   if(InpStrategyMode == STRAT_SESSION_ORIGIN_LIM &&
      !SessionWindowOK(sig_bar_t, InpSessionStartHour, InpSessionEndHour))
     {
      g_reason = "outside London/NY session";
      return;
     }

   double ratio = (atr_b > 0.0 ? atr / atr_b : 1.0);
   if(ratio < InpMinATRRatio || ratio > InpMaxATRRatio)
     {
      g_reason = StringFormat("ATR ratio %.2f outside %.2f-%.2f", ratio, InpMinATRRatio, InpMaxATRRatio);
      return;
     }

   if(g_bars_since_sig < InpMinSignalSpacing)
     {
      g_reason = StringFormat("cooldown (%d/%d bars)", g_bars_since_sig, InpMinSignalSpacing);
      return;
     }

   string daily_block;
   if(DailyBlocked(daily_block))
     {
      if(has_ord) CancelManagedOrders(daily_block);
      g_reason = daily_block;
      return;
     }

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double min_d = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
   double spread_pts = (ask - bid) / point;
   if(spread_pts > InpMaxSpreadPoints)
     {
      g_reason = StringFormat("spread %.0f pts > max %d", spread_pts, InpMaxSpreadPoints);
      return;
     }

   // Select freshest valid zone aligned with EMA20/50 at placement (allow pullback dips)
   int best = -1;
   datetime newest = 0;
   for(int i = 0; i < MAX_SD_ZONES; i++)
     {
      if(!g_zones[i].active || g_zones[i].used)
         continue;
      int d = g_zones[i].direction;
      if(InpStrategyMode == STRAT_SWING_ORIGIN_LIMIT)
        {
         bool ema_ok = (d == 1 ? (ema_f > ema_s) : (ema_f < ema_s));
         if(!ema_ok) continue;
        }
      if(InpUseEma200Regime)
        {
         if(d == 1 && c1 <= ema_200) continue;
         if(d == -1 && c1 >= ema_200) continue;
        }
      if(!PeerAgrees(d == 1))
         continue;
      double z_entry = NormalizePrice(d == 1 ? g_zones[i].top : g_zones[i].bottom);
      if((d == 1 && (c1 <= z_entry || ask - z_entry <= min_d)) ||
         (d == -1 && (c1 >= z_entry || z_entry - bid <= min_d)))
         continue;
      if(g_zones[i].born_time >= newest)
        {
         newest = g_zones[i].born_time;
         best   = i;
        }
     }

   if(best < 0)
     {
      if(has_ord)
        {
         int cur_idx = FindZoneIndexById(g_active_lim_zid);
         if(cur_idx >= 0)
           {
            g_reason = StringFormat("RESTING %s LIMIT #%I64d @ %.2f",
                                    (g_zones[cur_idx].direction == 1 ? "BUY" : "SELL"),
                                    g_zones[cur_idx].id,
                                    (g_zones[cur_idx].direction == 1 ? g_zones[cur_idx].top : g_zones[cur_idx].bottom));
            return;
           }
        }
      g_reason = "scanning for BOS origin zone matching EMA/regime";
      return;
     }

   if(has_ord)
     {
      if(g_active_lim_zid == g_zones[best].id || !InpReplaceFresherZone)
        {
         g_reason = StringFormat("RESTING %s LIMIT #%I64d @ %.2f",
                                 (g_zones[best].direction == 1 ? "BUY" : "SELL"),
                                 g_zones[best].id,
                                 (g_zones[best].direction == 1 ? g_zones[best].top : g_zones[best].bottom));
         return;
        }
      if(!CancelManagedOrders("replacing with fresher BOS zone"))
        {
         g_reason = "could not replace pending limit; old order may still be active";
         return;
        }
      has_ord = false;
     }

   string block;
   if(!CanTradeNow(block))
     {
      g_reason = StringFormat("ZONE #%I64d READY (%s) blocked: %s", g_zones[best].id,
                              (g_zones[best].direction == 1 ? "BUY" : "SELL"), block);
      return;
     }

   int    dir   = g_zones[best].direction;
   double entry = NormalizePrice(dir == 1 ? g_zones[best].top : g_zones[best].bottom);
   double buf   = InpZoneStopBufferATR * g_zones[best].atr_at_birth;
   double sl    = NormalizePrice(dir == 1 ? (g_zones[best].bottom - buf) : (g_zones[best].top + buf));
   double risk  = dir * (entry - sl);

   if(risk < InpMinZoneRiskATR * atr || risk > InpMaxZoneRiskATR * atr)
     {
      g_zones[best].used = true;
      g_reason = StringFormat("zone #%I64d risk %.2f outside %.1f-%.1f ATR",
                              g_zones[best].id, risk, InpMinZoneRiskATR, InpMaxZoneRiskATR);
      return;
     }

   double tp_r = (InpExitMode == EXIT_PROFIT_LOCK_TRAIL ? 0.0 : EffectiveTakeProfitR());
   double tp   = (tp_r > 0.0 ? NormalizePrice(entry + dir * tp_r * risk) : 0.0);
   if(!StopsOK(dir, entry, sl, tp))
     {
      g_reason = "zone stop/target inside broker stops level";
      return;
     }

   ENUM_ORDER_TYPE ot = (dir == 1 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
   double vol = ComputeVolume(ot, entry, sl);
   if(vol <= 0.0)
     {
      g_reason = "risk budget exhausted or volume below broker minimum";
      return;
     }

   string cmt = StringFormat("XAU_OZ_%I64d", g_zones[best].id);
   bool sent = (dir == 1 ? g_trade.BuyLimit(vol, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt)
                         : g_trade.SellLimit(vol, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt));
   if(sent && (g_trade.ResultRetcode() == TRADE_RETCODE_PLACED ||
               g_trade.ResultRetcode() == TRADE_RETCODE_DONE))
     {
      g_active_lim_tk  = g_trade.ResultOrder();
      g_active_lim_zid = g_zones[best].id;
      string target = (tp_r > 0.0 ? StringFormat("TP=%.2f (%.2fR)", tp, tp_r)
                                  : "TP=off; profit-lock trail");
      g_reason = StringFormat("PLACED %s LIMIT #%I64u @ %.2f SL=%.2f %s",
                              (dir == 1 ? "BUY" : "SELL"), g_active_lim_tk, entry, sl, target);
      if(InpVerboseLog) Print(g_reason);
     }
   else
     {
      g_reason = StringFormat("limit rejected: %u %s", g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
      if(InpVerboseLog) Print(g_reason);
     }
  }

//+------------------------------------------------------------------+
//| Legacy VWAP / Asian MR Market Entry (Optional Comparison Modes)  |
//+------------------------------------------------------------------+
void TryLegacyMarketEntry(const datetime sig_bar_t, const double atr, const double atr_b,
                          const double ema_f, const double ema_s, const double ema_200,
                          const double rsi, const double c1)
  {
   if(CountManagedPositions() + CountManagedOrders() >= g_effective_max_positions)
     {
      g_reason = StringFormat("position/order cap reached (%d)", g_effective_max_positions);
      return;
     }

   double vwap = 0.0;
   if(!ComputeVWAP(vwap))
     {
      g_reason = "session VWAP unavailable";
      return;
     }
   double ratio = (atr_b > 0.0 ? atr / atr_b : 1.0);
   double o1 = iOpen(_Symbol, InpTF, 1);
   double h1 = iHigh(_Symbol, InpTF, 1);
   double l1 = iLow(_Symbol, InpTF, 1);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   bool long_sig = false, short_sig = false;
   string tag = "";
   double custom_sl = 0.0;

   if(InpStrategyMode == STRAT_SSRN_VWAP_EMA)
     {
      if(!SessionWindowOK(sig_bar_t, InpSessionStartHour, InpSessionEndHour) ||
         ratio < InpMinATRRatio || ratio > InpMaxATRRatio)
        { g_reason = "outside SSRN session/ATR regime"; return; }
      double band = InpPullbackATR * atr;
      bool bull = (ema_f > ema_s && c1 > ema_s && (!InpUseEma200Regime || c1 > ema_200));
      bool bear = (ema_f < ema_s && c1 < ema_s && (!InpUseEma200Regime || c1 < ema_200));
      if(bull && ((l1 <= vwap + band && c1 > vwap) || (l1 <= ema_s + band && c1 > ema_s)) && c1 > o1)
        { long_sig = true; tag = "SSRN_VWAP_BUY"; }
      else if(bear && ((h1 >= vwap - band && c1 < vwap) || (h1 >= ema_s - band && c1 < ema_s)) && c1 < o1)
        { short_sig = true; tag = "SSRN_VWAP_SELL"; }
     }
   else if(InpStrategyMode == STRAT_ASIAN_VWAP_MR)
     {
      if(!SessionWindowOK(sig_bar_t, InpAsiaStartHour, InpAsiaEndHour) || ratio > InpMaxATRRatio)
        { g_reason = "outside Asian MR window"; return; }
      double stretch = (c1 - vwap) / atr;
      if(stretch <= -InpMrStretchATR && rsi <= InpMrRsiOversold && c1 > o1)
        { long_sig = true; tag = "ASIA_MR_BUY"; custom_sl = MathMin(l1, ask - InpStopATR * atr) - 0.1 * atr; }
      else if(stretch >= InpMrStretchATR && rsi >= InpMrRsiOverbought && c1 < o1)
        { short_sig = true; tag = "ASIA_MR_SELL"; custom_sl = MathMax(h1, bid + InpStopATR * atr) + 0.1 * atr; }
     }

   if(!long_sig && !short_sig)
     { g_reason = "waiting for signal"; return; }

   string block, dblock;
   if(!CanTradeNow(block)) { g_reason = block; return; }
   if(DailyBlocked(dblock)) { g_reason = dblock; return; }
   if((ask - bid) / point > InpMaxSpreadPoints) { g_reason = "spread too wide"; return; }
   if(!PeerAgrees(long_sig)) { g_reason = "peer disagrees"; return; }

   ENUM_ORDER_TYPE ot = (long_sig ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
   double entry = (long_sig ? ask : bid);
   double sl = NormalizePrice(custom_sl > 0.0 ? custom_sl : (long_sig ? entry - InpStopATR * atr : entry + InpStopATR * atr));
   double risk = MathAbs(entry - sl);
   double tp_r = (InpExitMode == EXIT_PROFIT_LOCK_TRAIL ? 0.0 : EffectiveTakeProfitR());
   double tp = (tp_r > 0.0 ? NormalizePrice(entry + (long_sig ? 1 : -1) * tp_r * risk) : 0.0);
   double vol = ComputeVolume(ot, entry, sl);
   if(vol > 0.0 && StopsOK(long_sig ? 1 : -1, entry, sl, tp))
     {
      bool ok = long_sig ? g_trade.Buy(vol, _Symbol, 0.0, sl, tp, tag)
                         : g_trade.Sell(vol, _Symbol, 0.0, sl, tp, tag);
      if(ok && TradeResultAccepted())
        {
         g_bars_since_sig = 0;
         g_reason = "OPENED " + tag;
        }
      else
         g_reason = StringFormat("market entry failed: %u %s", g_trade.ResultRetcode(),
                                 g_trade.ResultRetcodeDescription());
     }
  }

//+------------------------------------------------------------------+
//| Open-Position Management                                         |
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

   double atr = Buf(g_h_atr, 1);
   double risk = 0.0, peak = 0.0;
   RecoverTicketState(tk, open, sl, atr, risk, peak);

   if(g_active_lim_zid != 0 &&
      ParseZoneIdFromComment(PositionGetString(POSITION_COMMENT)) == g_active_lim_zid)
     {
      MarkZoneUsedById(g_active_lim_zid);
      g_active_lim_zid = 0;
      g_active_lim_tk  = 0;
      g_bars_since_sig = 0;
     }

   double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double cur_q = (is_long ? bid : ask);
   bool new_peak = (is_long ? cur_q > peak : cur_q < peak);
   if(new_peak)
     {
      peak = cur_q;
      SaveTicketState(tk, risk, peak);
     }

   // Optional Breakeven (Off by default per stress tests!)
   if(InpBreakEvenR > 0.0 && risk > 0.0)
     {
      double min_d = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
      double trig  = is_long ? (open + InpBreakEvenR * risk) : (open - InpBreakEvenR * risk);
      bool   hit   = is_long ? (peak >= trig) : (peak <= trig);
      double be_sl = NormalizePrice(is_long ? open + InpBreakEvenOffsetPts * point
                                            : open - InpBreakEvenOffsetPts * point);
      bool already = is_long ? (sl >= be_sl - point) : (sl > 0.0 && sl <= be_sl + point);
      if(hit && !already && StopValid(is_long, be_sl, bid, ask, min_d))
        {
         bool sent = g_trade.PositionModify(tk, be_sl, tp);
         if(sent && TradeResultAccepted())
            sl = be_sl;
         else
            PrintFormat("Breakeven modify failed for #%I64u: %u %s", tk,
                        g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
        }
     }

   if(on_bar_close)
     {
      int held = iBarShift(_Symbol, InpTF, ot, false);
      if(InpMaxHoldBars > 0 && held >= InpMaxHoldBars)
        {
         bool sent = g_trade.PositionClose(tk);
         if(sent && (g_trade.ResultRetcode() == TRADE_RETCODE_DONE ||
                     g_trade.ResultRetcode() == TRADE_RETCODE_DONE_PARTIAL))
           {
            if(!PositionSelectByTicket(tk))
              {
               ClearStaleTicketState(tk);
               g_reason = "time exit";
              }
            else
               g_reason = "time exit partially filled; position remains open";
           }
         else
            PrintFormat("Time exit failed for #%I64u: %u %s", tk,
                        g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
         return;
        }

      if(InpExitMode == EXIT_EMA50_CLOSE_ONLY && held >= 2)
        {
         double ema_s = Buf(g_h_ema_s, 1);
         double cl = iClose(_Symbol, InpTF, 1);
         if(ema_s > 0.0 && (is_long ? (cl < ema_s) : (cl > ema_s)))
           {
            bool sent = g_trade.PositionClose(tk);
            if(sent && (g_trade.ResultRetcode() == TRADE_RETCODE_DONE ||
                        g_trade.ResultRetcode() == TRADE_RETCODE_DONE_PARTIAL))
              {
               if(!PositionSelectByTicket(tk))
                 {
                  ClearStaleTicketState(tk);
                  g_reason = "EMA50 close exit";
                 }
               else
                  g_reason = "EMA50 exit partially filled; position remains open";
              }
            else
               PrintFormat("EMA exit failed for #%I64u: %u %s", tk,
                           g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
            return;
           }
        }
     }

   if(InpExitMode == EXIT_PROFIT_LOCK_TRAIL && risk > 0.0 && atr > 0.0)
     {
      double favorable_r = (is_long ? peak - open : open - peak) / risk;
      if(favorable_r >= InpProfitLockStartR)
        {
         double lock_sl = open + (is_long ? 1.0 : -1.0) * InpProfitLockR * risk;
         double candidate = lock_sl;
         if(favorable_r >= InpProfitTrailStartR)
           {
            double trail_sl = (is_long ? peak - InpProfitTrailATR * atr
                                       : peak + InpProfitTrailATR * atr);
            candidate = (is_long ? MathMax(lock_sl, trail_sl) : MathMin(lock_sl, trail_sl));
           }
         candidate = NormalizePrice(candidate);
         bool tighter = is_long ? (sl <= 0.0 || candidate > sl + point)
                                : (sl <= 0.0 || candidate < sl - point);
         double min_d = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
         if(tighter && StopValid(is_long, candidate, bid, ask, min_d))
           {
            bool sent = g_trade.PositionModify(tk, candidate, tp);
            if(sent && TradeResultAccepted())
              {
               sl = candidate;
               g_reason = StringFormat("profit lock #%I64u at %.2f (%.2fR)", tk, sl, favorable_r);
              }
            else
               PrintFormat("Profit-lock modify failed for #%I64u: %u %s", tk,
                           g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
           }
        }
     }

   if(!on_bar_close)
      return;

   if(InpExitMode == EXIT_ATR_CHANDELIER && InpTrailATR > 0.0 && atr > 0.0)
     {
      double min_d = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
      double cand = NormalizePrice(is_long ? peak - InpTrailATR * atr : peak + InpTrailATR * atr);
      bool tighter = is_long ? (sl <= 0.0 || cand > sl + point) : (sl <= 0.0 || cand < sl - point);
      if(tighter && StopValid(is_long, cand, bid, ask, min_d))
        {
         bool sent = g_trade.PositionModify(tk, cand, tp);
         if(!sent || !TradeResultAccepted())
            PrintFormat("Chandelier modify failed for #%I64u: %u %s", tk,
                        g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
        }
     }
  }

void ManageAllPositions(const bool on_bar_close)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic)
         ManagePosition(ticket, on_bar_close);
     }
  }

//+------------------------------------------------------------------+
//| Visuals & Lifecycle                                              |
//+------------------------------------------------------------------+
void Dashboard()
  {
   if(!InpShowDashboard || MQLInfoInteger(MQL_TESTER))
      return;
   double net = 0.0;
   int n = 0;
   GetTodayStats(net, n);
   ulong ptk = 0, otk = 0;
   bool has_pos = FindPosition(ptk);
   bool has_ord = FindManagedOrder(otk);
   string block;
   bool can = CanTradeNow(block);
   double vwap = 0.0;
   ComputeVWAP(vwap);
   if(InpDrawZonesAndVwap && vwap > 0.0)
     {
      if(ObjectFind(0, "XAU_VWAP_LINE") < 0)
         ObjectCreate(0, "XAU_VWAP_LINE", OBJ_HLINE, 0, 0, vwap);
      ObjectSetDouble(0, "XAU_VWAP_LINE", OBJPROP_PRICE, vwap);
      ObjectSetInteger(0, "XAU_VWAP_LINE", OBJPROP_COLOR, clrGold);
      ObjectSetInteger(0, "XAU_VWAP_LINE", OBJPROP_STYLE, STYLE_DASH);
     }

   int active_z = 0;
   for(int i = 0; i < MAX_SD_ZONES; i++) if(g_zones[i].active && !g_zones[i].used) active_z++;
   string target_text = (InpExitMode == EXIT_PROFIT_LOCK_TRAIL
                         ? "TP=off; profit-lock trail"
                         : StringFormat("TP=%.2fR", EffectiveTakeProfitR()));

   string s = StringFormat(
      "XAUUSD VWAP/EMA Regime EA v2.00 (%s %s)\n"
      "Mode: %s | Exit: %s (%s, BE=%.2fR)\n"
      "Orders: %s %s | Positions: %d/%d | Today: %d trades (%.2f)\n"
      "State: %s | Active Zones: %d | EMA20/50/200: %.1f/%.1f/%.1f\n"
      "Status: %s",
      _Symbol, EnumToString(InpTF),
      EnumToString(InpStrategyMode), EnumToString(InpExitMode), target_text, InpBreakEvenR,
      (can ? "ENABLED" : "DISABLED"), (can ? "" : "(" + block + ")"),
      CountManagedPositions(), g_effective_max_positions, n, net,
      (has_pos ? "IN POSITION" : (has_ord ? "LIMIT PENDING" : "SCANNING")),
      active_z, Buf(g_h_ema_f, 1), Buf(g_h_ema_s, 1), Buf(g_h_ema_200, 1), g_reason);
   Comment(s);
  }

void LogHeartbeat()
  {
   if(!InpVerboseLog)
      return;
   datetime sb = iTime(_Symbol, InpTF, 1);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double spread = (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) / point;
   double atr = Buf(g_h_atr, 1);
   double atr_b = Buf(g_h_atr_base, 1);
   PrintFormat("HB %s | EMA20/50/200=%.2f/%.2f/%.2f | ATRratio=%.2f | spread=%.0f | %s",
               TimeToString(sb, TIME_DATE | TIME_MINUTES),
               Buf(g_h_ema_f, 1), Buf(g_h_ema_s, 1), Buf(g_h_ema_200, 1),
               (atr_b > 0.0 ? atr / atr_b : 0.0), spread, g_reason);
  }

int OnInit()
  {
   if(InpEmaFast >= InpEmaSlow || InpEmaSlow >= InpEmaMacro ||
      InpAtrPeriod < 2 || InpAtrBaseline < InpAtrPeriod ||
      InpRiskPercent <= 0.0 || InpMaxPortfolioRiskPct <= 0.0 ||
      InpMaxOpenPositions < 1 || InpMaxOpenPositions > MAX_OPEN_POSITION_LIMIT ||
      InpMinATRRatio >= InpMaxATRRatio ||
      InpProfitLockStartR <= 0.0 || InpProfitLockR < 0.0 ||
      InpProfitLockR >= InpProfitLockStartR ||
      InpProfitTrailStartR < InpProfitLockStartR || InpProfitTrailATR <= 0.0)
     {
      Print("Invalid EA parameters.");
      return INIT_PARAMETERS_INCORRECT;
     }

   g_effective_max_positions = InpMaxOpenPositions;
   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
     {
      g_effective_max_positions = 1;
      if(InpMaxOpenPositions > 1)
         Print("Netting/exchange account detected: v2 limits this EA to one managed position; independent multi-position exits require hedging mode.");
     }
   g_state_prefix = StringFormat("X2%s%I64d_%I64u_",
                                 (MQLInfoInteger(MQL_TESTER) ? "T_" : "L_"),
                                 AccountInfoInteger(ACCOUNT_LOGIN), InpMagic);
   if(StringLen(g_state_prefix) + 22 > 63)
     {
      Print("Account/magic state key is too long for MT5 terminal global-variable names.");
      return INIT_PARAMETERS_INCORRECT;
     }
   PruneStaleTicketState();

   if(StringFind(_Symbol, "XAU") < 0)
      Print("WARNING: this EA is designed for XAUUSD. Current symbol is ", _Symbol);

   g_h_ema_f    = iMA(_Symbol, InpTF, InpEmaFast, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema_s    = iMA(_Symbol, InpTF, InpEmaSlow, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema_200  = iMA(_Symbol, InpTF, InpEmaMacro, 0, MODE_EMA, PRICE_CLOSE);
   g_h_atr      = iATR(_Symbol, InpTF, InpAtrPeriod);
   g_h_atr_base = iATR(_Symbol, InpTF, InpAtrBaseline);
   g_h_rsi      = iRSI(_Symbol, InpTF, InpRsiPeriod, PRICE_CLOSE);
   if(g_h_ema_f == INVALID_HANDLE || g_h_ema_s == INVALID_HANDLE || g_h_ema_200 == INVALID_HANDLE ||
      g_h_atr == INVALID_HANDLE || g_h_atr_base == INVALID_HANDLE || g_h_rsi == INVALID_HANDLE)
     {
      Print("Failed to create indicator handles.");
      return INIT_FAILED;
     }

   if(InpUsePeerFilter)
     {
      g_peer_sym = ResolvePeerSymbol();
      if(g_peer_sym == "")
         return INIT_FAILED;
      g_h_peer_f = iMA(g_peer_sym, InpTF, InpEmaFast, 0, MODE_EMA, PRICE_CLOSE);
      g_h_peer_s = iMA(g_peer_sym, InpTF, InpEmaSlow, 0, MODE_EMA, PRICE_CLOSE);
      if(g_h_peer_f == INVALID_HANDLE || g_h_peer_s == INVALID_HANDLE)
         return INIT_FAILED;
     }

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(InpSlippagePoints);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   g_trade.SetAsyncMode(false);

   g_last_bar = 0;
   InitZones();
   g_reason = "ready, waiting for first closed bar";
   Dashboard();
   if(InpExitMode == EXIT_EVEN_FIXED_TP && InpTakeProfitR <= 0.0)
      Print("WARNING: InpTakeProfitR=0.0 detected (likely cached Tester input) with EXIT_EVEN_FIXED_TP; enforcing 1.50R fallback. Click Defaults in MT5 Tester Inputs to reset.");
   PrintFormat("XAUUSD EA v2.00 initialized on %s %s | Mode=%s | Exit=%s | Position cap=%d | Risk cap=%.2f%%",
               _Symbol, EnumToString(InpTF), EnumToString(InpStrategyMode), EnumToString(InpExitMode),
               g_effective_max_positions, InpMaxPortfolioRiskPct);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(g_h_ema_f    != INVALID_HANDLE) IndicatorRelease(g_h_ema_f);
   if(g_h_ema_s    != INVALID_HANDLE) IndicatorRelease(g_h_ema_s);
   if(g_h_ema_200  != INVALID_HANDLE) IndicatorRelease(g_h_ema_200);
   if(g_h_atr      != INVALID_HANDLE) IndicatorRelease(g_h_atr);
   if(g_h_atr_base != INVALID_HANDLE) IndicatorRelease(g_h_atr_base);
   if(g_h_rsi      != INVALID_HANDLE) IndicatorRelease(g_h_rsi);
   if(g_h_peer_f   != INVALID_HANDLE) IndicatorRelease(g_h_peer_f);
   if(g_h_peer_s   != INVALID_HANDLE) IndicatorRelease(g_h_peer_s);
   if(!MQLInfoInteger(MQL_TESTER))
     {
      for(int i = 0; i < MAX_SD_ZONES; i++) DeleteZoneBox(g_zones[i].id);
      ObjectDelete(0, "XAU_VWAP_LINE");
      Comment("");
     }
  }

void OnTick()
  {
   if(!SeriesInfoInteger(_Symbol, InpTF, SERIES_SYNCHRONIZED) || Bars(_Symbol, InpTF) < 300)
     {
      g_reason = StringFormat("waiting for history (bars=%d)", Bars(_Symbol, InpTF));
      return;
     }

   ManageAllPositions(false);
   if(g_active_lim_zid != 0)
     {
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

   double atr   = Buf(g_h_atr, 1);
   double atr_b = Buf(g_h_atr_base, 1);
   StepZonesOnClosedBar(Buf(g_h_atr, 2));
   ManageAllPositions(true);

   if(CountManagedPositions() >= g_effective_max_positions)
     {
      ulong otk = 0;
      if(FindManagedOrder(otk)) CancelManagedOrders("maximum open positions reached");
      g_reason = StringFormat("position cap reached (%d)", g_effective_max_positions);
     }
   else
     {
      datetime sig_t = iTime(_Symbol, InpTF, 1);
      double ema_f   = Buf(g_h_ema_f, 1);
      double ema_s   = Buf(g_h_ema_s, 1);
      double ema_200 = Buf(g_h_ema_200, 1);
      double c1      = iClose(_Symbol, InpTF, 1);

      if(InpStrategyMode == STRAT_SWING_ORIGIN_LIMIT || InpStrategyMode == STRAT_SESSION_ORIGIN_LIM)
         SyncOriginLimitEntry(sig_t, atr, atr_b, ema_f, ema_s, ema_200, c1);
      else
         TryLegacyMarketEntry(sig_t, atr, atr_b, ema_f, ema_s, ema_200, Buf(g_h_rsi, 1), c1);
     }

   PruneStaleTicketState();
   LogHeartbeat();
   Dashboard();
  }
//+------------------------------------------------------------------+
