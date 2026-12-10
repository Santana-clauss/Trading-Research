//+------------------------------------------------------------------+
//|                                   Intermarket_Liquidity_EA.mq5   |
//|         Intermarket Liquidity Research & Strategy Tester EA      |
//|   Supports US100, US30, XAUUSD, XAGUSD (System B Blueprint)      |
//+------------------------------------------------------------------+
#property strict
#property version   "1.00"
#property description "Multi-symbol Intermarket Liquidity EA (PDH/PDL, PWH/PWL, Session H/L, Sweep/Reject, Breakout Failure, FVG Invalidation)."

#include <Trade/Trade.mqh>

//+------------------------------------------------------------------+
//| Enumerations                                                     |
//+------------------------------------------------------------------+
enum ENUM_EXECUTION_MODE
  {
   EXEC_SIGNAL_ONLY    = 0, // Signal & Dashboard Only (No Orders)
   EXEC_TESTER_DEMO    = 1, // Strategy Tester / Demo (requires AllowDemo)
   EXEC_LIVE_CONFIRMED = 2  // Live Account (requires AllowLive + Phrase)
  };

enum ENUM_LEVEL_FAMILY
  {
   LVL_PDH_PDL         = 0, // PDH / PDL (Previous Completed Day)
   LVL_SESSION_HL      = 1, // Completed Session High / Low
   LVL_PWH_PWL         = 2, // PWH / PWL (Previous Completed Week)
   LVL_PDH_AND_SESSION = 3, // PDH/PDL + Completed Session H/L
   LVL_ALL_LIQUIDITY   = 4  // All: PDH/PDL + Sessions + Confirmed M15 Swings
  };

enum ENUM_EVENT_FAMILY
  {
   EVT_FAM_SWEEP_REJECT    = 0, // Liquidity Sweep & Rejection
   EVT_FAM_FAILED_BREAKOUT = 1, // Breakout Failure (Close Back Inside)
   EVT_FAM_BOTH_LIQUIDITY  = 2, // Sweep & Rejection OR Failed Breakout
   EVT_FAM_FVG_INVALIDATE  = 3  // FVG Invalidation Cross-Market
  };

enum ENUM_MATCH_DIRECTION
  {
   DIR_SAME_SIDE    = 0, // Same-Side Contagion (High->Short, Low->Long)
   DIR_INVERSE_SIDE = 1  // Inverse Polarity (High->Long, Low->Short)
  };

enum ENUM_FOLLOWER_ENTRY_MODE
  {
   ENTRY_NEXT_OPEN   = 0, // Market at Next Bar Open After Confirmation
   ENTRY_LEVEL_LIMIT = 1  // Limit Order at Swept/Failed Level
  };

enum ENUM_STOP_MODE
  {
   STOP_SWEEP_EXTREME_ATR = 0, // Swept Extreme +/- ATR Buffer
   STOP_FIXED_ATR         = 1  // Fixed ATR Multiple from Entry
  };

enum ENUM_TARGET_MODE
  {
   TARGET_FIXED_R        = 0, // Fixed Risk-Reward Multiple (R)
   TARGET_OPPOSING_LEVEL = 1  // Nearest Opposing Level (Fallback Fixed R)
  };

enum ENUM_INSTRUMENT_FAMILY
  {
   FAM_UNKNOWN = 0,
   FAM_US100   = 1,
   FAM_US30    = 2,
   FAM_XAU     = 3,
   FAM_XAG     = 4
  };

enum ENUM_LEVEL_TYPE
  {
   LTYPE_NONE     = 0,
   LTYPE_PDH      = 1,
   LTYPE_PDL      = 2,
   LTYPE_PWH      = 3,
   LTYPE_PWL      = 4,
   LTYPE_LONDON_H = 5,
   LTYPE_LONDON_L = 6,
   LTYPE_NY_H     = 7,
   LTYPE_NY_L     = 8,
   LTYPE_ASIA_H   = 9,
   LTYPE_ASIA_L   = 10,
   LTYPE_SWING_H  = 11,
   LTYPE_SWING_L  = 12,
   LTYPE_FVG_BULL = 13,
   LTYPE_FVG_BEAR = 14
  };

enum ENUM_EVENT_CODE
  {
   EV_NONE               = 0,
   EV_HIGH_SWEEP_REJECT  = 1,
   EV_LOW_SWEEP_REJECT   = 2,
   EV_FAILED_BREAK_HIGH  = 3,
   EV_FAILED_BREAK_LOW   = 4,
   EV_FVG_INV_BEAR       = 5, // Bullish FVG invalidated downward
   EV_FVG_INV_BULL       = 6  // Bearish FVG invalidated upward
  };

//+------------------------------------------------------------------+
//| Inputs                                                           |
//+------------------------------------------------------------------+
input group "01. Instruments & Execution Safety"
input ENUM_EXECUTION_MODE InpExecutionMode = EXEC_TESTER_DEMO; // Execution Mode
input string InpLeaderSymbol        = "AUTO";                  // Leader Symbol ("AUTO" or exact broker symbol)
input ENUM_TIMEFRAMES InpSignalTF   = PERIOD_M1;               // Event Detection Timeframe (M1 per Blueprint)
input bool   InpAllowDemoTrading    = false;                   // Allow Demo Order Submission
input bool   InpAllowLiveTrading    = false;                   // Allow Live Order Submission
input string InpLiveConfirmation    = "";                      // Live Phrase ("INTERMARKET LIVE")
input ulong  InpMagicNumber         = 26120301;                // EA Magic Number

input group "02. Corresponding Level Definitions (No Look-Ahead)"
input ENUM_LEVEL_FAMILY InpLevelFamily = LVL_ALL_LIQUIDITY;    // Level Family to Study/Trade
input int    InpM15SwingStrength    = 3;                       // M15 Pivot Left/Right Bars (for Swing H/L)
input bool   InpIncludeLondon       = true;                    // Track London Session (Broker Server Time)
input int    InpLondonStartHour     = 8;                       // London Start Hour (0-23)
input int    InpLondonEndHour       = 17;                      // London End Hour (0-23)
input bool   InpIncludeNY           = true;                    // Track New York Session (Broker Server Time)
input int    InpNYStartHour         = 13;                      // NY Start Hour (0-23)
input int    InpNYEndHour           = 22;                      // NY End Hour (0-23)
input bool   InpIncludeAsia         = true;                    // Track Asian Session (Broker Server Time)
input int    InpAsiaStartHour       = 0;                       // Asia Start Hour (0-23)
input int    InpAsiaEndHour         = 9;                       // Asia End Hour (0-23)

input group "03. Mechanical Event & Zone Rules"
input ENUM_EVENT_FAMILY InpEventFamily = EVT_FAM_BOTH_LIQUIDITY; // Event Family
input int    InpAtrPeriod           = 14;                      // ATR Period on Event Timeframe
input double InpSweepToleranceATR   = 0.05;                    // Sweep Minimum Pierce (x ATR)
input int    InpMinSweepPoints      = 10;                      // Sweep Minimum Pierce (Points Floor)
input double InpBreakoutBufferATR   = 0.10;                    // Breakout Close Buffer (x ATR)
input int    InpFailureWindowBars   = 5;                       // Breakout Failure Window (Bars)
input double InpMinFvgATR           = 0.25;                    // Minimum FVG Gap Size (x ATR)
input int    InpFvgMaxAgeBars       = 120;                     // FVG Expiry (Bars)
input int    InpEventCooldownBars   = 15;                      // Anti-Double-Count Cooldown (Bars per Level)

input group "04. Intermarket Lead-Lag & Alignment"
input int    InpMinLeadLagMinutes   = 1;                       // Min Lag Minutes (1 filters simultaneous spikes)
input int    InpMaxLeadLagMinutes   = 30;                      // Max Watch Window Minutes (5/15/30/60)
input bool   InpRequireSameLevelFam = false;                   // Match Exact Level Type (True=PDH->PDH only)
input ENUM_MATCH_DIRECTION InpMatchDirection = DIR_SAME_SIDE;  // Leader-to-Follower Polarity
input bool   InpTradeHighSide       = true;                    // Allow High-Side Events (Short on Same-Side)
input bool   InpTradeLowSide        = true;                    // Allow Low-Side Events (Long on Same-Side)
input bool   InpConsumeWatchOnEntry = true;                    // Consume Leader Watch After Follower Signal

input group "05. Follower Execution, Risk & Controls"
input ENUM_FOLLOWER_ENTRY_MODE InpEntryMode = ENTRY_NEXT_OPEN; // Entry Timing Rule
input int    InpLimitExpiryBars     = 5;                       // Pending Limit Expiry (Bars)
input ENUM_STOP_MODE InpStopMode    = STOP_SWEEP_EXTREME_ATR;  // Stop Loss Placement
input double InpStopBufferATR       = 0.15;                    // Stop Buffer Beyond Extreme (x ATR)
input double InpMinStopATR          = 0.50;                    // Minimum Stop Distance Cushion (x ATR)
input double InpFixedStopATR        = 1.50;                    // Fixed Stop Distance (x ATR, if Fixed Mode)
input ENUM_TARGET_MODE InpTargetMode = TARGET_FIXED_R;         // Target Rule
input double InpTargetR             = 1.50;                    // Planned Target Multiple (R)
input double InpMinTargetR          = 1.00;                    // Minimum Allowed R (if Opposing Level)
input double InpMoveToBE_R          = 1.00;                    // Move Stop to Breakeven at +R (0=Off)
input int    InpMaxHoldBars         = 60;                      // Time Exit in Event TF Bars (0=Off)
input double InpRiskPercent         = 0.50;                    // Risk Per Trade (% Equity)
input double InpDailyLossLimitPct   = 2.00;                    // Daily Realized Loss Cutoff (% Start Balance)
input int    InpMaxTradesPerDay     = 5;                       // Max Trades Per Broker Day (0=Unlimited)
input int    InpMaxOpenPositions    = 1;                       // Max Concurrent Open Positions
input bool   InpReopenAfterClose    = true;                    // Reopen fully closed managed trades in the same direction and size
input double InpMaxSpreadATR        = 1.20;                    // Max Allowed Spread (x Follower ATR, 0=Off)
input bool   InpTradeOnlyInSessions = false;                   // Restrict Entries to Active Enabled Sessions
input int    InpRolloverBlockStartH = 23;                      // Rollover Blackout Start Hour (-1=Off)
input int    InpRolloverBlockEndH   = 1;                       // Rollover Blackout End Hour

input group "06. Visuals & Audit Export"
input bool   InpShowDashboard       = true;                    // Show On-Chart Dashboard
input bool   InpShowChartLevels     = true;                    // Draw Follower PDH/PDL/Session Lines
input bool   InpShowSignalsOnChart  = true;                    // Draw Event Markers on Chart
input bool   InpVerboseLogs         = true;                    // Log Leader/Follower Events & Skips to Journal
input bool   InpExportEventCSV      = false;                   // Export Blueprint Event Log CSV (MQL5/Files)

//+------------------------------------------------------------------+
//| Constants & Structs                                              |
//+------------------------------------------------------------------+
#define MAX_WATCHES 16
#define MAX_FVGS    24
#define MAX_LEVELS  12

const string LIVE_CONFIRM_PHRASE = "INTERMARKET LIVE";
const int    INIT_WARMUP_BARS    = 1500;

struct LevelSlot
  {
   ENUM_LEVEL_TYPE type;
   int             side;             // +1 resistance/high, -1 support/low
   double          price;
   bool            valid;
   datetime        available_time;
   datetime        period_key;       // D1/W1 open or session completion time
   bool            breakout_active;
   datetime        breakout_time;
   int             bars_since_brk;
   double          breakout_extreme;
   datetime        cooldown_until;
  };

struct SessionTracker
  {
   string          name;
   bool            enabled;
   int             start_hour;
   int             end_hour;
   bool            in_session;
   double          cur_high;
   double          cur_low;
   bool            cur_valid;
   double          comp_high;
   double          comp_low;
   datetime        comp_time;
   bool            comp_valid;
  };

struct FvgZone
  {
   bool            active;
   int             direction;        // +1 bullish FVG, -1 bearish FVG
   double          top;
   double          bottom;
   datetime        born_time;
   int             age_bars;
   bool            touched;
  };

struct SymbolState
  {
   string          symbol;
   bool            ready;
   double          atr;
   datetime        last_closed_bar;
   datetime        last_m15_check;
   LevelSlot       levels[MAX_LEVELS];
   SessionTracker  sessions[3];      // 0=London, 1=NY, 2=Asia
   FvgZone         fvgs[MAX_FVGS];
   ENUM_EVENT_CODE last_event;
   ENUM_LEVEL_TYPE last_event_lvl;
   datetime        last_event_time;
   int             total_events;
  };

struct LeaderWatch
  {
   bool            active;
   long            event_id;
   ENUM_EVENT_CODE event_code;
   ENUM_LEVEL_TYPE level_type;
   int             side;             // +1 high-side, -1 low-side
   double          leader_price;
   datetime        event_time;
   datetime        expires_at;
  };

struct DetectedEvent
  {
   bool            triggered;
   ENUM_EVENT_CODE code;
   ENUM_LEVEL_TYPE level_type;
   int             side;             // +1 high-side, -1 low-side
   double          level_price;
   double          extreme_price;
   datetime        event_time;
  };

struct ReentryRequest
  {
   long   position_id;
   int    direction;
   double volume;
   double stop_distance;
   double target_distance;
  };

//+------------------------------------------------------------------+
//| Global State                                                     |
//+------------------------------------------------------------------+
CTrade      g_trade;
SymbolState g_leader;
SymbolState g_follower;
LeaderWatch g_watches[MAX_WATCHES];

string   g_leader_symbol        = "";
long     g_next_event_id        = 1;
int      g_total_leader_events  = 0;
int      g_total_matched_events = 0;
int      g_total_trades_opened  = 0;
ulong    g_pending_limit_ticket = 0;
int      g_limit_age_bars       = 0;
int      g_csv_handle           = INVALID_HANDLE;
string   g_csv_filename         = "";
ulong    g_pending_close_deals[];

//+------------------------------------------------------------------+
//| Helper Functions: Instrument Family & Symbol Resolution          |
//+------------------------------------------------------------------+
ENUM_INSTRUMENT_FAMILY DetectInstrumentFamily(const string sym)
  {
   string upper = sym;
   StringToUpper(upper);
   if(StringFind(upper, "US100") >= 0 || StringFind(upper, "NAS100") >= 0 ||
      StringFind(upper, "USTEC") >= 0 || StringFind(upper, "NDX") >= 0 ||
      StringFind(upper, "NQ") >= 0)
      return FAM_US100;
   if(StringFind(upper, "US30") >= 0 || StringFind(upper, "DJ30") >= 0 ||
      StringFind(upper, "WS30") >= 0 || StringFind(upper, "DOW") >= 0 ||
      StringFind(upper, "YM") >= 0)
      return FAM_US30;
   // Only match USD-quoted Gold/Silver (or GOLD/SILVER) so XAGEUR/XAUEUR are never picked over XAGUSD/XAUUSD
   if(StringFind(upper, "XAUUSD") >= 0 || StringFind(upper, "XAU/USD") >= 0 ||
      upper == "GOLD" || StringFind(upper, "GOLD.") == 0)
      return FAM_XAU;
   if(StringFind(upper, "XAGUSD") >= 0 || StringFind(upper, "XAG/USD") >= 0 ||
      upper == "SILVER" || StringFind(upper, "SILVER.") == 0)
      return FAM_XAG;
   return FAM_UNKNOWN;
  }

ENUM_INSTRUMENT_FAMILY DefaultPeerFamily(const ENUM_INSTRUMENT_FAMILY fam)
  {
   if(fam == FAM_US30)  return FAM_US100;
   if(fam == FAM_US100) return FAM_US30;
   if(fam == FAM_XAU)   return FAM_XAG;
   if(fam == FAM_XAG)   return FAM_XAU;
   return FAM_UNKNOWN;
  }

string ExtractSymbolSuffix(const string sym)
  {
   int dot = StringFind(sym, ".");
   if(dot >= 0)
      return StringSubstr(sym, dot);
   int len = StringLen(sym);
   if(len > 6 && (StringFind(sym, "XAUUSD") == 0 || StringFind(sym, "XAGUSD") == 0))
      return StringSubstr(sym, 6);
   return "";
  }

string FindSymbolByFamily(const ENUM_INSTRUMENT_FAMILY target_fam, const string exclude_sym)
  {
   if(target_fam == FAM_UNKNOWN)
      return "";
   string target_suffix = ExtractSymbolSuffix(exclude_sym);
   string fallback = "";
   // Prefer exact broker suffix match, then Market Watch selected, then all broker symbols
   for(int pass = 0; pass < 2; pass++)
     {
      bool selected_only = (pass == 0);
      int total = SymbolsTotal(selected_only);
      for(int i = 0; i < total; i++)
        {
         string candidate = SymbolName(i, selected_only);
         if(candidate == "" || candidate == exclude_sym)
            continue;
         if(DetectInstrumentFamily(candidate) == target_fam)
           {
            if(target_suffix != "" && StringFind(candidate, target_suffix) >= 0)
               return candidate;
            if(fallback == "")
               fallback = candidate;
           }
        }
      if(fallback != "" && pass == 0 && target_suffix == "")
         return fallback;
     }
   return fallback;
  }

string ResolveLeaderSymbol()
  {
   string req = InpLeaderSymbol;
   StringTrimLeft(req);
   StringTrimRight(req);
   string req_upper = req;
   StringToUpper(req_upper);

   if(req != "" && req_upper != "AUTO")
     {
      if(SymbolSelect(req, true))
         return req;
      // Fallback: try matching family if user typed generic "US100" when broker uses "USTEC.cash"
      ENUM_INSTRUMENT_FAMILY req_fam = DetectInstrumentFamily(req);
      string matched = FindSymbolByFamily(req_fam, _Symbol);
      if(matched != "" && SymbolSelect(matched, true))
        {
         PrintFormat("Leader symbol '%s' not found verbatim; auto-resolved to broker symbol '%s'.",
                     req, matched);
         return matched;
        }
      return "";
     }

   ENUM_INSTRUMENT_FAMILY my_fam = DetectInstrumentFamily(_Symbol);
   ENUM_INSTRUMENT_FAMILY peer_fam = DefaultPeerFamily(my_fam);
   string peer = FindSymbolByFamily(peer_fam, _Symbol);
   if(peer != "" && SymbolSelect(peer, true))
      return peer;
   return "";
  }

//+------------------------------------------------------------------+
//| Helper Functions: Labels & Formatting                            |
//+------------------------------------------------------------------+
string LevelTypeName(const ENUM_LEVEL_TYPE lt)
  {
   switch(lt)
     {
      case LTYPE_PDH:      return "PDH";
      case LTYPE_PDL:      return "PDL";
      case LTYPE_PWH:      return "PWH";
      case LTYPE_PWL:      return "PWL";
      case LTYPE_LONDON_H: return "LON_H";
      case LTYPE_LONDON_L: return "LON_L";
      case LTYPE_NY_H:     return "NY_H";
      case LTYPE_NY_L:     return "NY_L";
      case LTYPE_ASIA_H:   return "ASIA_H";
      case LTYPE_ASIA_L:   return "ASIA_L";
      case LTYPE_SWING_H:  return "SWING_H";
      case LTYPE_SWING_L:  return "SWING_L";
      case LTYPE_FVG_BULL: return "FVG_BULL";
      case LTYPE_FVG_BEAR: return "FVG_BEAR";
      default:             return "NONE";
     }
  }

string EventCodeName(const ENUM_EVENT_CODE ev)
  {
   switch(ev)
     {
      case EV_HIGH_SWEEP_REJECT: return "HIGH_SWEEP_REJECT";
      case EV_LOW_SWEEP_REJECT:  return "LOW_SWEEP_REJECT";
      case EV_FAILED_BREAK_HIGH: return "FAILED_BREAKOUT_HIGH";
      case EV_FAILED_BREAK_LOW:  return "FAILED_BREAKOUT_LOW";
      case EV_FVG_INV_BEAR:      return "FVG_INVALIDATED_BEAR";
      case EV_FVG_INV_BULL:      return "FVG_INVALIDATED_BULL";
      default:                   return "NONE";
     }
  }

int LevelBaseGroup(const ENUM_LEVEL_TYPE lt)
  {
   if(lt == LTYPE_PDH || lt == LTYPE_PDL) return 1;
   if(lt == LTYPE_PWH || lt == LTYPE_PWL) return 2;
   if(lt == LTYPE_LONDON_H || lt == LTYPE_LONDON_L ||
      lt == LTYPE_NY_H || lt == LTYPE_NY_L ||
      lt == LTYPE_ASIA_H || lt == LTYPE_ASIA_L) return 3;
   if(lt == LTYPE_SWING_H || lt == LTYPE_SWING_L) return 4;
   if(lt == LTYPE_FVG_BULL || lt == LTYPE_FVG_BEAR) return 5;
   return 0;
  }

bool IsTesterMode()
  {
   return (bool)MQLInfoInteger(MQL_TESTER) || (bool)MQLInfoInteger(MQL_OPTIMIZATION);
  }

bool IsDemoEnv()
  {
   return (AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_DEMO);
  }

bool CanSubmitOrders()
  {
   if(InpExecutionMode == EXEC_SIGNAL_ONLY)
      return false;
   if(IsTesterMode())
      return true;
   if(InpExecutionMode == EXEC_TESTER_DEMO)
      return (IsDemoEnv() && InpAllowDemoTrading);
   if(InpExecutionMode == EXEC_LIVE_CONFIRMED)
      return (InpAllowLiveTrading && InpLiveConfirmation == LIVE_CONFIRM_PHRASE);
   return false;
  }

bool IsHourInWindow(const int hour, const int start_h, const int end_h)
  {
   if(start_h < 0 || end_h < 0)
      return false;
   if(start_h < end_h)
      return (hour >= start_h && hour < end_h);
   if(start_h > end_h)
      return (hour >= start_h || hour < end_h);
   return true; // start == end => 24h
  }

bool IsRolloverBlocked(const datetime t)
  {
   if(InpRolloverBlockStartH < 0 || InpRolloverBlockEndH < 0)
      return false;
   MqlDateTime dt;
   TimeToStruct(t, dt);
   return IsHourInWindow(dt.hour, InpRolloverBlockStartH, InpRolloverBlockEndH);
  }

bool IsTradingSessionAllowed(const datetime t)
  {
   if(!InpTradeOnlyInSessions)
      return true;
   MqlDateTime dt;
   TimeToStruct(t, dt);
   if(InpIncludeLondon && IsHourInWindow(dt.hour, InpLondonStartHour, InpLondonEndHour))
      return true;
   if(InpIncludeNY && IsHourInWindow(dt.hour, InpNYStartHour, InpNYEndHour))
      return true;
   if(InpIncludeAsia && IsHourInWindow(dt.hour, InpAsiaStartHour, InpAsiaEndHour))
      return true;
   return false;
  }

double NormalizeSymbolPrice(const string sym, const double price)
  {
   double tick = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   int digits = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   if(tick <= 0.0)
      return NormalizeDouble(price, digits);
   return NormalizeDouble(MathRound(price / tick) * tick, digits);
  }

//+------------------------------------------------------------------+
//| CSV Audit Logging                                                |
//+------------------------------------------------------------------+
void InitAuditCsv()
  {
   if(!InpExportEventCSV)
      return;
   string clean_sym = _Symbol;
   StringReplace(clean_sym, "/", "_");
   StringReplace(clean_sym, ".", "_");
   g_csv_filename = StringFormat("intermarket_events_%s.csv", clean_sym);
   g_csv_handle = FileOpen(g_csv_filename, FILE_WRITE | FILE_CSV | FILE_ANSI, ',');
   if(g_csv_handle != INVALID_HANDLE)
     {
      FileWrite(g_csv_handle,
                "record_type", "time_server", "leader_symbol", "follower_symbol",
                "event_id", "event_code", "level_type", "side",
                "level_price", "extreme_price", "lead_lag_min",
                "follower_atr", "spread_points", "order_dir",
                "entry_price", "stop_price", "target_price", "notes");
     }
   else
     {
      PrintFormat("Warning: unable to open audit CSV %s (err=%d).", g_csv_filename, GetLastError());
     }
  }

void LogCsvRow(const string record_type, const datetime t, const long event_id,
               const string ev_code, const string lvl_type, const int side,
               const double lvl_price, const double ext_price, const double lag_min,
               const double atr_val, const double spread_pts, const string ord_dir,
               const double entry_p, const double stop_p, const double target_p,
               const string notes)
  {
   if(!InpExportEventCSV || g_csv_handle == INVALID_HANDLE)
      return;
   FileWrite(g_csv_handle,
             record_type,
             TimeToString(t, TIME_DATE | TIME_MINUTES),
             g_leader_symbol,
             _Symbol,
             (string)event_id,
             ev_code,
             lvl_type,
             (string)side,
             DoubleToString(lvl_price, 5),
             DoubleToString(ext_price, 5),
             DoubleToString(lag_min, 1),
             DoubleToString(atr_val, 5),
             DoubleToString(spread_pts, 1),
             ord_dir,
             DoubleToString(entry_p, 5),
             DoubleToString(stop_p, 5),
             DoubleToString(target_p, 5),
             notes);
  }

//+------------------------------------------------------------------+
//| State Initialization                                             |
//+------------------------------------------------------------------+
void ResetLevelSlot(LevelSlot &slot, const ENUM_LEVEL_TYPE lt, const int side)
  {
   slot.type             = lt;
   slot.side             = side;
   slot.price            = 0.0;
   slot.valid            = false;
   slot.available_time   = 0;
   slot.period_key       = 0;
   slot.breakout_active  = false;
   slot.breakout_time    = 0;
   slot.bars_since_brk   = 0;
   slot.breakout_extreme = 0.0;
   slot.cooldown_until   = 0;
  }

void InitSymbolState(SymbolState &st, const string sym)
  {
   st.symbol          = sym;
   st.ready           = false;
   st.atr             = 0.0;
   st.last_closed_bar = 0;
   st.last_m15_check  = 0;
   st.last_event      = EV_NONE;
   st.last_event_lvl  = LTYPE_NONE;
   st.last_event_time = 0;
   st.total_events    = 0;

   ResetLevelSlot(st.levels[0],  LTYPE_PDH,       1);
   ResetLevelSlot(st.levels[1],  LTYPE_PDL,      -1);
   ResetLevelSlot(st.levels[2],  LTYPE_PWH,       1);
   ResetLevelSlot(st.levels[3],  LTYPE_PWL,      -1);
   ResetLevelSlot(st.levels[4],  LTYPE_LONDON_H,  1);
   ResetLevelSlot(st.levels[5],  LTYPE_LONDON_L, -1);
   ResetLevelSlot(st.levels[6],  LTYPE_NY_H,      1);
   ResetLevelSlot(st.levels[7],  LTYPE_NY_L,     -1);
   ResetLevelSlot(st.levels[8],  LTYPE_ASIA_H,    1);
   ResetLevelSlot(st.levels[9],  LTYPE_ASIA_L,   -1);
   ResetLevelSlot(st.levels[10], LTYPE_SWING_H,   1);
   ResetLevelSlot(st.levels[11], LTYPE_SWING_L,  -1);

   st.sessions[0].name       = "London";
   st.sessions[0].enabled    = InpIncludeLondon;
   st.sessions[0].start_hour = InpLondonStartHour;
   st.sessions[0].end_hour   = InpLondonEndHour;

   st.sessions[1].name       = "NewYork";
   st.sessions[1].enabled    = InpIncludeNY;
   st.sessions[1].start_hour = InpNYStartHour;
   st.sessions[1].end_hour   = InpNYEndHour;

   st.sessions[2].name       = "Asia";
   st.sessions[2].enabled    = InpIncludeAsia;
   st.sessions[2].start_hour = InpAsiaStartHour;
   st.sessions[2].end_hour   = InpAsiaEndHour;

   for(int s = 0; s < 3; s++)
     {
      st.sessions[s].in_session = false;
      st.sessions[s].cur_high   = 0.0;
      st.sessions[s].cur_low    = 0.0;
      st.sessions[s].cur_valid  = false;
      st.sessions[s].comp_high  = 0.0;
      st.sessions[s].comp_low   = 0.0;
      st.sessions[s].comp_time  = 0;
      st.sessions[s].comp_valid = false;
     }

   for(int f = 0; f < MAX_FVGS; f++)
     {
      st.fvgs[f].active    = false;
      st.fvgs[f].direction = 0;
      st.fvgs[f].top       = 0.0;
      st.fvgs[f].bottom    = 0.0;
      st.fvgs[f].born_time = 0;
      st.fvgs[f].age_bars  = 0;
      st.fvgs[f].touched   = false;
     }
  }

//+------------------------------------------------------------------+
//| Level & Zone Updates (Zero Look-Ahead)                           |
//+------------------------------------------------------------------+
void UpdateCompletedD1AndW1Levels(SymbolState &st, const datetime closed_bar_time)
  {
   bool need_d1 = (InpLevelFamily == LVL_PDH_PDL ||
                   InpLevelFamily == LVL_PDH_AND_SESSION ||
                   InpLevelFamily == LVL_ALL_LIQUIDITY ||
                   InpTargetMode == TARGET_OPPOSING_LEVEL);
   bool need_w1 = (InpLevelFamily == LVL_PWH_PWL);

   if(need_d1)
     {
      MqlRates d1[];
      ArraySetAsSeries(d1, false);
      int copied = CopyRates(st.symbol, PERIOD_D1, 0, 3, d1);
      if(copied >= 2)
        {
         // d1[copied-2] is the completed previous trading day relative to now
         // Guard: ensure that daily candle belongs strictly prior to the current day
         datetime prev_d_time = d1[copied - 2].time;
         datetime cur_d_time  = d1[copied - 1].time;
         // If closed_bar_time fell before cur_d_time (rare lag edge), check copied>=3
         int idx = (closed_bar_time >= cur_d_time) ? (copied - 2) : (copied >= 3 ? copied - 3 : -1);
         if(idx >= 0)
           {
            datetime key = d1[idx].time;
            if(st.levels[0].period_key != key)
              {
               ResetLevelSlot(st.levels[0], LTYPE_PDH,  1);
               ResetLevelSlot(st.levels[1], LTYPE_PDL, -1);
               st.levels[0].price          = d1[idx].high;
               st.levels[0].valid          = (d1[idx].high > 0.0);
               st.levels[0].period_key     = key;
               st.levels[0].available_time = cur_d_time;

               st.levels[1].price          = d1[idx].low;
               st.levels[1].valid          = (d1[idx].low > 0.0);
               st.levels[1].period_key     = key;
               st.levels[1].available_time = cur_d_time;
              }
           }
        }
     }

   if(need_w1)
     {
      MqlRates w1[];
      ArraySetAsSeries(w1, false);
      int copied = CopyRates(st.symbol, PERIOD_W1, 0, 3, w1);
      if(copied >= 2)
        {
         datetime cur_w_time = w1[copied - 1].time;
         int idx = (closed_bar_time >= cur_w_time) ? (copied - 2) : (copied >= 3 ? copied - 3 : -1);
         if(idx >= 0)
           {
            datetime key = w1[idx].time;
            if(st.levels[2].period_key != key)
              {
               ResetLevelSlot(st.levels[2], LTYPE_PWH,  1);
               ResetLevelSlot(st.levels[3], LTYPE_PWL, -1);
               st.levels[2].price          = w1[idx].high;
               st.levels[2].valid          = (w1[idx].high > 0.0);
               st.levels[2].period_key     = key;
               st.levels[2].available_time = cur_w_time;

               st.levels[3].price          = w1[idx].low;
               st.levels[3].valid          = (w1[idx].low > 0.0);
               st.levels[3].period_key     = key;
               st.levels[3].available_time = cur_w_time;
              }
           }
        }
     }
  }

void UpdateConfirmedM15Swings(SymbolState &st, const datetime closed_bar_time)
  {
   if(InpLevelFamily != LVL_ALL_LIQUIDITY)
      return;

   datetime m15_bucket = closed_bar_time - (closed_bar_time % 900);
   if(st.last_m15_check == m15_bucket)
      return;
   st.last_m15_check = m15_bucket;

   int strength = MathMax(2, InpM15SwingStrength);
   MqlRates m15[];
   ArraySetAsSeries(m15, false);
   int copied = CopyRates(st.symbol, PERIOD_M15, 1, 48, m15);
   if(copied < strength * 2 + 3)
      return;

   // Find most recent confirmed M15 pivot high/low strictly completed on or before closed_bar_time
   for(int p = copied - 1 - strength; p >= strength; p--)
     {
      datetime confirm_time = m15[p + strength].time + 900;
      if(confirm_time > closed_bar_time)
         continue;

      double p_hi = m15[p].high;
      bool is_hi = true;
      for(int j = p - strength; j <= p + strength; j++)
        {
         if(j != p && m15[j].high >= p_hi)
           {
            is_hi = false;
            break;
           }
        }
      if(is_hi)
        {
         if(st.levels[10].period_key != m15[p].time)
           {
            ResetLevelSlot(st.levels[10], LTYPE_SWING_H, 1);
            st.levels[10].price          = p_hi;
            st.levels[10].valid          = (p_hi > 0.0);
            st.levels[10].period_key     = m15[p].time;
            st.levels[10].available_time = confirm_time;
           }
         break;
        }
     }

   for(int p = copied - 1 - strength; p >= strength; p--)
     {
      datetime confirm_time = m15[p + strength].time + 900;
      if(confirm_time > closed_bar_time)
         continue;

      double p_lo = m15[p].low;
      bool is_lo = true;
      for(int j = p - strength; j <= p + strength; j++)
        {
         if(j != p && m15[j].low <= p_lo)
           {
            is_lo = false;
            break;
           }
        }
      if(is_lo)
        {
         if(st.levels[11].period_key != m15[p].time)
           {
            ResetLevelSlot(st.levels[11], LTYPE_SWING_L, -1);
            st.levels[11].price          = p_lo;
            st.levels[11].valid          = (p_lo > 0.0);
            st.levels[11].period_key     = m15[p].time;
            st.levels[11].available_time = confirm_time;
           }
         break;
        }
     }
  }

void UpdateSessionTrackers(SymbolState &st, const MqlRates &bar)
  {
   MqlDateTime dt;
   TimeToStruct(bar.time, dt);
   for(int s = 0; s < 3; s++)
     {
      if(!st.sessions[s].enabled)
         continue;
      bool active_now = IsHourInWindow(dt.hour, st.sessions[s].start_hour, st.sessions[s].end_hour);
      if(active_now)
        {
         if(!st.sessions[s].in_session)
           {
            // New session started; start tracking high/low
            st.sessions[s].in_session = true;
            st.sessions[s].cur_high   = bar.high;
            st.sessions[s].cur_low    = bar.low;
            st.sessions[s].cur_valid  = true;
           }
         else
           {
            st.sessions[s].cur_high = MathMax(st.sessions[s].cur_high, bar.high);
            st.sessions[s].cur_low  = MathMin(st.sessions[s].cur_low,  bar.low);
           }
        }
      else
        {
         if(st.sessions[s].in_session && st.sessions[s].cur_valid)
           {
            // Session just completed! Freeze completed high/low without look-ahead
            st.sessions[s].in_session = false;
            st.sessions[s].comp_high  = st.sessions[s].cur_high;
            st.sessions[s].comp_low   = st.sessions[s].cur_low;
            st.sessions[s].comp_time  = bar.time;
            st.sessions[s].comp_valid = true;
            st.sessions[s].cur_valid  = false;

            int hi_slot = 4 + s * 2;
            int lo_slot = 5 + s * 2;
            ENUM_LEVEL_TYPE hi_type = (s == 0 ? LTYPE_LONDON_H : (s == 1 ? LTYPE_NY_H : LTYPE_ASIA_H));
            ENUM_LEVEL_TYPE lo_type = (s == 0 ? LTYPE_LONDON_L : (s == 1 ? LTYPE_NY_L : LTYPE_ASIA_L));

            ResetLevelSlot(st.levels[hi_slot], hi_type,  1);
            st.levels[hi_slot].price          = st.sessions[s].comp_high;
            st.levels[hi_slot].valid          = true;
            st.levels[hi_slot].period_key     = bar.time;
            st.levels[hi_slot].available_time = bar.time;

            ResetLevelSlot(st.levels[lo_slot], lo_type, -1);
            st.levels[lo_slot].price          = st.sessions[s].comp_low;
            st.levels[lo_slot].valid          = true;
            st.levels[lo_slot].period_key     = bar.time;
            st.levels[lo_slot].available_time = bar.time;
           }
         st.sessions[s].in_session = false;
        }
     }
  }

void AddFvgZone(SymbolState &st, const int dir, const double top, const double bottom, const datetime born)
  {
   int slot = -1;
   int oldest_idx = 0;
   datetime oldest_time = D'2099.12.31';
   for(int i = 0; i < MAX_FVGS; i++)
     {
      if(!st.fvgs[i].active)
        {
         slot = i;
         break;
        }
      if(st.fvgs[i].born_time < oldest_time)
        {
         oldest_time = st.fvgs[i].born_time;
         oldest_idx  = i;
        }
     }
   if(slot < 0)
      slot = oldest_idx;
   st.fvgs[slot].active    = true;
   st.fvgs[slot].direction = dir;
   st.fvgs[slot].top       = top;
   st.fvgs[slot].bottom    = bottom;
   st.fvgs[slot].born_time = born;
   st.fvgs[slot].age_bars  = 0;
   st.fvgs[slot].touched   = false;
  }

void StepFvgEngine(SymbolState &st, const MqlRates &c1, const MqlRates &c2, const MqlRates &c3,
                   const double prior_atr, const bool allow_emit, DetectedEvent &out_ev)
  {
   // Step lifecycle on existing FVGs with newly closed candle c3
   for(int i = 0; i < MAX_FVGS; i++)
     {
      if(!st.fvgs[i].active)
         continue;
      st.fvgs[i].age_bars++;
      if(st.fvgs[i].age_bars > InpFvgMaxAgeBars)
        {
         st.fvgs[i].active = false;
         continue;
        }
      if(st.fvgs[i].direction == 1)
        {
         if(c3.low <= st.fvgs[i].top && c3.high >= st.fvgs[i].bottom)
            st.fvgs[i].touched = true;
         if(c3.close < st.fvgs[i].bottom)
           {
            // Bullish FVG invalidated downward
            if(allow_emit && InpEventFamily == EVT_FAM_FVG_INVALIDATE && !out_ev.triggered && InpTradeHighSide)
              {
               out_ev.triggered     = true;
               out_ev.code          = EV_FVG_INV_BEAR;
               out_ev.level_type    = LTYPE_FVG_BULL;
               out_ev.side          = 1; // maps to bearish / short trigger on same-side
               out_ev.level_price   = st.fvgs[i].bottom;
               out_ev.extreme_price = c3.high;
               out_ev.event_time    = c3.time;
              }
            st.fvgs[i].active = false;
           }
        }
      else if(st.fvgs[i].direction == -1)
        {
         if(c3.high >= st.fvgs[i].bottom && c3.low <= st.fvgs[i].top)
            st.fvgs[i].touched = true;
         if(c3.close > st.fvgs[i].top)
           {
            // Bearish FVG invalidated upward
            if(allow_emit && InpEventFamily == EVT_FAM_FVG_INVALIDATE && !out_ev.triggered && InpTradeLowSide)
              {
               out_ev.triggered     = true;
               out_ev.code          = EV_FVG_INV_BULL;
               out_ev.level_type    = LTYPE_FVG_BEAR;
               out_ev.side          = -1; // maps to bullish / long trigger on same-side
               out_ev.level_price   = st.fvgs[i].top;
               out_ev.extreme_price = c3.low;
               out_ev.event_time    = c3.time;
              }
            st.fvgs[i].active = false;
           }
        }
     }

   // Detect new 3-candle FVG formed at c3
   if(prior_atr > 0.0)
     {
      double min_gap = InpMinFvgATR * prior_atr;
      if(c3.low > c1.high && (c3.low - c1.high) >= min_gap)
         AddFvgZone(st, 1, c3.low, c1.high, c3.time);
      else if(c3.high < c1.low && (c1.low - c3.high) >= min_gap)
         AddFvgZone(st, -1, c1.low, c3.high, c3.time);
     }
  }

bool IsLevelEnabledForFamily(const ENUM_LEVEL_TYPE lt)
  {
   switch(InpLevelFamily)
     {
      case LVL_PDH_PDL:
         return (lt == LTYPE_PDH || lt == LTYPE_PDL);
      case LVL_PWH_PWL:
         return (lt == LTYPE_PWH || lt == LTYPE_PWL);
      case LVL_SESSION_HL:
         return (lt >= LTYPE_LONDON_H && lt <= LTYPE_ASIA_L);
      case LVL_PDH_AND_SESSION:
         return (lt == LTYPE_PDH || lt == LTYPE_PDL ||
                 (lt >= LTYPE_LONDON_H && lt <= LTYPE_ASIA_L));
      case LVL_ALL_LIQUIDITY:
         return (lt == LTYPE_PDH || lt == LTYPE_PDL ||
                 (lt >= LTYPE_LONDON_H && lt <= LTYPE_ASIA_L) ||
                 lt == LTYPE_SWING_H || lt == LTYPE_SWING_L);
     }
   return false;
  }

void EvaluateLevelEvents(SymbolState &st, const MqlRates &bar, const double prior_atr,
                         const bool allow_emit, DetectedEvent &out_ev)
  {
   if(InpEventFamily == EVT_FAM_FVG_INVALIDATE)
      return;

   double point = SymbolInfoDouble(st.symbol, SYMBOL_POINT);
   double tol   = MathMax(InpSweepToleranceATR * prior_atr, InpMinSweepPoints * point);
   double buf   = InpBreakoutBufferATR * prior_atr;
   int    tf_sec = PeriodSeconds(InpSignalTF);
   datetime cooldown_span = (datetime)(InpEventCooldownBars * tf_sec);

   for(int i = 0; i < MAX_LEVELS; i++)
     {
      if(!st.levels[i].valid || st.levels[i].price <= 0.0)
         continue;
      if(!IsLevelEnabledForFamily(st.levels[i].type))
         continue;
      if(bar.time <= st.levels[i].available_time)
         continue;

      double lvl = st.levels[i].price;
      int    side = st.levels[i].side;

      if(side == 1 && !InpTradeHighSide)
         continue;
      if(side == -1 && !InpTradeLowSide)
         continue;

      // Advance active breakout failure tracker even during cooldown
      if(st.levels[i].breakout_active)
        {
         st.levels[i].bars_since_brk++;
         if(side == 1)
            st.levels[i].breakout_extreme = MathMax(st.levels[i].breakout_extreme, bar.high);
         else
            st.levels[i].breakout_extreme = MathMin(st.levels[i].breakout_extreme, bar.low);

         bool failed = (side == 1 ? (bar.close <= lvl) : (bar.close >= lvl));
         if(failed && st.levels[i].bars_since_brk <= InpFailureWindowBars)
           {
            st.levels[i].breakout_active = false;
            st.levels[i].cooldown_until  = bar.time + cooldown_span;
            if(allow_emit &&
               (InpEventFamily == EVT_FAM_FAILED_BREAKOUT || InpEventFamily == EVT_FAM_BOTH_LIQUIDITY) &&
               !out_ev.triggered)
              {
               out_ev.triggered     = true;
               out_ev.code          = (side == 1 ? EV_FAILED_BREAK_HIGH : EV_FAILED_BREAK_LOW);
               out_ev.level_type    = st.levels[i].type;
               out_ev.side          = side;
               out_ev.level_price   = lvl;
               out_ev.extreme_price = st.levels[i].breakout_extreme;
               out_ev.event_time    = bar.time;
              }
            continue;
           }
         else if(st.levels[i].bars_since_brk > InpFailureWindowBars)
           {
            st.levels[i].breakout_active = false;
            st.levels[i].cooldown_until  = bar.time + cooldown_span;
           }
         continue;
        }

      if(bar.time <= st.levels[i].cooldown_until)
         continue;

      // 1) Sweep and rejection in a single completed bar
      bool sweep_reject = false;
      if(side == 1)
         sweep_reject = (bar.high >= lvl + tol && bar.close <= lvl);
      else
         sweep_reject = (bar.low <= lvl - tol && bar.close >= lvl);

      if(sweep_reject)
        {
         st.levels[i].cooldown_until = bar.time + cooldown_span;
         if(allow_emit &&
            (InpEventFamily == EVT_FAM_SWEEP_REJECT || InpEventFamily == EVT_FAM_BOTH_LIQUIDITY) &&
            !out_ev.triggered)
           {
            out_ev.triggered     = true;
            out_ev.code          = (side == 1 ? EV_HIGH_SWEEP_REJECT : EV_LOW_SWEEP_REJECT);
            out_ev.level_type    = st.levels[i].type;
            out_ev.side          = side;
            out_ev.level_price   = lvl;
            out_ev.extreme_price = (side == 1 ? bar.high : bar.low);
            out_ev.event_time    = bar.time;
           }
         continue;
        }

      // 2) Breakout close beyond level (starts failure watch)
      bool brk_close = false;
      if(side == 1)
         brk_close = (bar.close >= lvl + buf);
      else
         brk_close = (bar.close <= lvl - buf);

      if(brk_close)
        {
         st.levels[i].breakout_active  = true;
         st.levels[i].breakout_time    = bar.time;
         st.levels[i].bars_since_brk   = 0;
         st.levels[i].breakout_extreme = (side == 1 ? bar.high : bar.low);
        }
     }
  }

//+------------------------------------------------------------------+
//| Bar & ATR Processing for Each Symbol                             |
//+------------------------------------------------------------------+
bool SeedSymbolHistory(SymbolState &st)
  {
   MqlRates rates[];
   ArraySetAsSeries(rates, false);
   ResetLastError();
   int copied = CopyRates(st.symbol, InpSignalTF, 1, INIT_WARMUP_BARS, rates);
   if(copied < InpAtrPeriod + 5)
      return false;

   double tr[];
   ArrayResize(tr, copied);
   for(int i = 0; i < copied; i++)
     {
      double r = rates[i].high - rates[i].low;
      if(i > 0)
        {
         r = MathMax(r, MathMax(MathAbs(rates[i].high - rates[i - 1].close),
                                MathAbs(rates[i].low  - rates[i - 1].close)));
        }
      tr[i] = r;
     }

   double seed = 0.0;
   for(int i = 0; i < InpAtrPeriod; i++)
      seed += tr[i];
   double atr = seed / InpAtrPeriod;

   for(int i = InpAtrPeriod; i < copied; i++)
     {
      double prior_atr = atr;
      atr = (atr * (InpAtrPeriod - 1) + tr[i]) / InpAtrPeriod;
      UpdateSessionTrackers(st, rates[i]);
      if(i >= 2)
        {
         DetectedEvent dummy;
         dummy.triggered = false;
         StepFvgEngine(st, rates[i - 2], rates[i - 1], rates[i], prior_atr, false, dummy);
        }
     }

   UpdateCompletedD1AndW1Levels(st, rates[copied - 1].time);
   UpdateConfirmedM15Swings(st, rates[copied - 1].time);
   st.atr             = atr;
   st.last_closed_bar = rates[copied - 1].time;
   st.ready           = (st.atr > 0.0);
   return st.ready;
  }

bool StepSymbolNewBars(SymbolState &st, DetectedEvent &out_ev)
  {
   out_ev.triggered = false;
   if(!st.ready)
     {
      if(!SeedSymbolHistory(st))
         return false;
      return false;
     }

   datetime latest_closed = iTime(st.symbol, InpSignalTF, 1);
   if(latest_closed <= 0 || latest_closed <= st.last_closed_bar)
      return false;

   MqlRates rates[];
   ArraySetAsSeries(rates, false);
   int copied = CopyRates(st.symbol, InpSignalTF, 1, 20, rates);
   if(copied < 4)
      return false;

   for(int i = 2; i < copied; i++)
     {
      if(rates[i].time <= st.last_closed_bar)
         continue;

      double prior_atr = st.atr;
      double tr = rates[i].high - rates[i].low;
      tr = MathMax(tr, MathMax(MathAbs(rates[i].high - rates[i - 1].close),
                               MathAbs(rates[i].low  - rates[i - 1].close)));
      st.atr = (prior_atr * (InpAtrPeriod - 1) + tr) / InpAtrPeriod;

      UpdateCompletedD1AndW1Levels(st, rates[i].time);
      UpdateSessionTrackers(st, rates[i]);
      UpdateConfirmedM15Swings(st, rates[i].time);

      DetectedEvent bar_ev;
      bar_ev.triggered = false;
      if(InpEventFamily == EVT_FAM_FVG_INVALIDATE)
         StepFvgEngine(st, rates[i - 2], rates[i - 1], rates[i], prior_atr, true, bar_ev);
      else
         EvaluateLevelEvents(st, rates[i], prior_atr, true, bar_ev);

      if(bar_ev.triggered)
        {
         out_ev             = bar_ev;
         st.last_event      = bar_ev.code;
         st.last_event_lvl  = bar_ev.level_type;
         st.last_event_time = bar_ev.event_time;
         st.total_events++;
        }
      st.last_closed_bar = rates[i].time;
     }

   return out_ev.triggered;
  }

//+------------------------------------------------------------------+
//| Cross-Market Watch & Matching                                    |
//+------------------------------------------------------------------+
void AddLeaderWatch(const DetectedEvent &ev)
  {
   int slot = -1;
   datetime oldest = D'2099.12.31';
   int oldest_idx = 0;
   for(int i = 0; i < MAX_WATCHES; i++)
     {
      if(!g_watches[i].active)
        {
         slot = i;
         break;
        }
      if(g_watches[i].event_time < oldest)
        {
         oldest     = g_watches[i].event_time;
         oldest_idx = i;
        }
     }
   if(slot < 0)
      slot = oldest_idx;

   g_watches[slot].active       = true;
   g_watches[slot].event_id     = g_next_event_id++;
   g_watches[slot].event_code   = ev.code;
   g_watches[slot].level_type   = ev.level_type;
   g_watches[slot].side         = ev.side;
   g_watches[slot].leader_price = ev.level_price;
   g_watches[slot].event_time   = ev.event_time;
   g_watches[slot].expires_at   = ev.event_time + (datetime)(InpMaxLeadLagMinutes * 60);
   g_total_leader_events++;

   LogCsvRow("LEADER_EVENT", ev.event_time, g_watches[slot].event_id,
             EventCodeName(ev.code), LevelTypeName(ev.level_type), ev.side,
             ev.level_price, ev.extreme_price, 0.0,
             g_leader.atr, 0.0, "", 0.0, 0.0, 0.0, "Leader watch opened");
  }

void PruneExpiredWatches(const datetime now_t)
  {
   for(int i = 0; i < MAX_WATCHES; i++)
     {
      if(g_watches[i].active && now_t > g_watches[i].expires_at)
         g_watches[i].active = false;
     }
  }

int FindMatchingLeaderWatch(const DetectedEvent &f_ev, double &out_lag_min)
  {
   int expected_leader_side = (InpMatchDirection == DIR_SAME_SIDE ? f_ev.side : -f_ev.side);
   int best_idx = -1;
   datetime newest_time = 0;

   for(int i = 0; i < MAX_WATCHES; i++)
     {
      if(!g_watches[i].active)
         continue;
      if(g_watches[i].side != expected_leader_side)
         continue;
      if(InpRequireSameLevelFam &&
         LevelBaseGroup(g_watches[i].level_type) != LevelBaseGroup(f_ev.level_type))
         continue;

      long diff_sec = (long)(f_ev.event_time - g_watches[i].event_time);
      long min_sec  = (long)InpMinLeadLagMinutes * 60;
      long max_sec  = (long)InpMaxLeadLagMinutes * 60;
      if(diff_sec < min_sec || diff_sec > max_sec)
         continue;

      if(g_watches[i].event_time > newest_time)
        {
         newest_time = g_watches[i].event_time;
         best_idx    = i;
         out_lag_min = diff_sec / 60.0;
        }
     }
   return best_idx;
  }

int CountActiveWatches(datetime &out_latest_expiry, string &out_desc)
  {
   int cnt = 0;
   out_latest_expiry = 0;
   out_desc = "None";
   datetime latest_ev = 0;
   for(int i = 0; i < MAX_WATCHES; i++)
     {
      if(!g_watches[i].active)
         continue;
      cnt++;
      if(g_watches[i].event_time >= latest_ev)
        {
         latest_ev         = g_watches[i].event_time;
         out_latest_expiry = g_watches[i].expires_at;
         out_desc          = StringFormat("%s %s", LevelTypeName(g_watches[i].level_type),
                                          EventCodeName(g_watches[i].event_code));
        }
     }
   return cnt;
  }

//+------------------------------------------------------------------+
//| Risk, Sizing & Execution Helpers                                 |
//+------------------------------------------------------------------+
bool TradeAccepted()
  {
   uint code = g_trade.ResultRetcode();
   return (code == TRADE_RETCODE_DONE ||
           code == TRADE_RETCODE_DONE_PARTIAL ||
           code == TRADE_RETCODE_PLACED);
  }

int CountManagedPositions()
  {
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
         count++;
     }
   return count;
  }

bool HasPendingLimitOrder()
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol &&
         (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagicNumber)
         return true;
     }
   return false;
  }

void CancelManagedPendingOrders()
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol &&
         (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagicNumber)
        {
         if(!g_trade.OrderDelete(ticket) || !TradeAccepted())
            PrintFormat("OrderDelete failed: %u %s", g_trade.ResultRetcode(),
                        g_trade.ResultRetcodeDescription());
        }
     }
   g_pending_limit_ticket = 0;
   g_limit_age_bars       = 0;
  }

bool GetTodayStats(double &net_pnl, int &entries_today)
  {
   net_pnl = 0.0;
   entries_today = 0;
   MqlDateTime day;
   TimeToStruct(TimeCurrent(), day);
   day.hour = 0;
   day.min  = 0;
   day.sec  = 0;
   datetime start = StructToTime(day);
   if(!HistorySelect(start, TimeCurrent()))
      return false;

   for(int i = 0; i < HistoryDealsTotal(); i++)
     {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0)
         continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != _Symbol ||
         (ulong)HistoryDealGetInteger(ticket, DEAL_MAGIC) != InpMagicNumber)
         continue;
      long entry_flag = HistoryDealGetInteger(ticket, DEAL_ENTRY);
      if(entry_flag == DEAL_ENTRY_IN)
         entries_today++;
      net_pnl += HistoryDealGetDouble(ticket, DEAL_PROFIT);
      net_pnl += HistoryDealGetDouble(ticket, DEAL_SWAP);
      net_pnl += HistoryDealGetDouble(ticket, DEAL_COMMISSION);
     }
   return true;
  }

bool DailyRiskBlocked()
  {
   double net = 0.0;
   int entries_today = 0;
   if(!GetTodayStats(net, entries_today))
     {
      Print("Daily risk gate failed closed: HistorySelect unavailable.");
      return true;
     }
   if(InpMaxTradesPerDay > 0 && entries_today >= InpMaxTradesPerDay)
      return true;
   double start_balance = AccountInfoDouble(ACCOUNT_BALANCE) - net;
   if(start_balance <= 0.0)
      return true;
   if(net <= -start_balance * InpDailyLossLimitPct / 100.0)
      return true;
   return false;
  }

double ComputeVolumeForRisk(const ENUM_ORDER_TYPE order_type, const double entry, const double stop)
  {
   double risk_money = AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;
   double loss_one_lot = 0.0;
   if(risk_money <= 0.0 ||
      !OrderCalcProfit(order_type, _Symbol, 1.0, entry, stop, loss_one_lot) ||
      loss_one_lot >= 0.0)
      return 0.0;

   double min_vol  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double max_vol  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step_vol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step_vol <= 0.0 || min_vol <= 0.0 || max_vol < min_vol)
      return 0.0;

   double vol = MathMin(max_vol, risk_money / MathAbs(loss_one_lot));
   vol = MathFloor(vol / step_vol + 1e-10) * step_vol;
   vol = NormalizeDouble(vol, 8);
   if(vol < min_vol)
      return 0.0;
   return vol;
  }

bool PassesBrokerStopDistance(const int dir, const double price, const double stop, const double target)
  {
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   long stops_lvl = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double min_dist = (double)stops_lvl * point;
   if(dir == 1)
     {
      if(price - stop <= min_dist || target - price <= min_dist)
         return false;
     }
   else
     {
      if(stop - price <= min_dist || price - target <= min_dist)
         return false;
     }
   return true;
  }

bool BuildFollowerBracket(const int dir, const double entry_ref, const double extreme_price,
                          double &out_stop, double &out_target)
  {
   double atr = g_follower.atr;
   if(atr <= 0.0)
      return false;

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   long stops_lvl = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double min_broker_dist = (double)stops_lvl * point;
   double min_stop_dist = MathMax(InpMinStopATR * atr, min_broker_dist + 2.0 * point);

   double stop = 0.0;
   if(InpStopMode == STOP_SWEEP_EXTREME_ATR)
     {
      double buf = InpStopBufferATR * atr;
      stop = (dir == 1 ? extreme_price - buf : extreme_price + buf);
     }
   else
     {
      stop = entry_ref - dir * (InpFixedStopATR * atr);
     }
   // Ensure tight M1 wicks do not violate minimum ATR cushion or broker stops_level
   if(dir * (entry_ref - stop) < min_stop_dist)
      stop = entry_ref - dir * min_stop_dist;
   stop = NormalizeSymbolPrice(_Symbol, stop);

   double risk = dir * (entry_ref - stop);
   if(risk <= point)
      return false;

   double target = entry_ref + dir * risk * InpTargetR;
   if(InpTargetMode == TARGET_OPPOSING_LEVEL)
     {
      double best_opp = 0.0;
      double best_dist = 1e18;
      for(int i = 0; i < MAX_LEVELS; i++)
        {
         if(!g_follower.levels[i].valid)
            continue;
         double cand = g_follower.levels[i].price;
         double reward = dir * (cand - entry_ref);
         if(reward >= InpMinTargetR * risk && reward < best_dist)
           {
            best_dist = reward;
            best_opp  = cand;
           }
        }
      if(best_opp > 0.0)
         target = best_opp;
     }

   out_stop   = stop;
   out_target = NormalizeSymbolPrice(_Symbol, target);
   return PassesBrokerStopDistance(dir, entry_ref, out_stop, out_target);
  }

bool ExecuteMarketEntry(const int dir, const double stop, const double target, const string comment)
  {
   if(!CanSubmitOrders())
      return false;
   if(DailyRiskBlocked() || CountManagedPositions() >= InpMaxOpenPositions)
      return false;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double entry = (dir == 1 ? ask : bid);
   if(!PassesBrokerStopDistance(dir, entry, stop, target))
     {
      Print("Market entry skipped: stop or target violates SYMBOL_TRADE_STOPS_LEVEL.");
      return false;
     }
   ENUM_ORDER_TYPE otype = (dir == 1 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
   double vol = ComputeVolumeForRisk(otype, entry, stop);
   if(vol <= 0.0)
     {
      Print("Market entry skipped: calculated risk volume below broker minimum.");
      return false;
     }

   bool ok = (dir == 1 ? g_trade.Buy(vol, _Symbol, 0.0, stop, target, comment)
                       : g_trade.Sell(vol, _Symbol, 0.0, stop, target, comment));
   if(!ok || !TradeAccepted())
     {
      PrintFormat("Market order rejected: %u %s", g_trade.ResultRetcode(),
                  g_trade.ResultRetcodeDescription());
      return false;
     }
   g_total_trades_opened++;
   return true;
  }

bool ExecuteLimitEntry(const int dir, const double limit_price, const double stop,
                       const double target, const string comment)
  {
   if(!CanSubmitOrders())
      return false;
   if(DailyRiskBlocked() || CountManagedPositions() >= InpMaxOpenPositions || HasPendingLimitOrder())
      return false;

   double norm_limit = NormalizeSymbolPrice(_Symbol, limit_price);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   bool immediate = (dir == 1 ? (ask <= norm_limit) : (bid >= norm_limit));
   if(immediate)
      return ExecuteMarketEntry(dir, stop, target, comment);

   if(!PassesBrokerStopDistance(dir, norm_limit, stop, target))
      return false;

   ENUM_ORDER_TYPE otype = (dir == 1 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
   double vol = ComputeVolumeForRisk(otype, norm_limit, stop);
   if(vol <= 0.0)
      return false;

   bool ok = (dir == 1
              ? g_trade.BuyLimit(vol, norm_limit, _Symbol, stop, target, ORDER_TIME_GTC, 0, comment)
              : g_trade.SellLimit(vol, norm_limit, _Symbol, stop, target, ORDER_TIME_GTC, 0, comment));
   if(!ok || !TradeAccepted())
     {
      PrintFormat("Limit order rejected: %u %s", g_trade.ResultRetcode(),
                  g_trade.ResultRetcodeDescription());
      return false;
     }
   g_pending_limit_ticket = g_trade.ResultOrder();
   g_limit_age_bars       = 0;
   return true;
  }

void QueueClosedDeal(const ulong deal_ticket)
  {
   for(int i = 0; i < ArraySize(g_pending_close_deals); i++)
      if(g_pending_close_deals[i] == deal_ticket)
         return;

   int size = ArraySize(g_pending_close_deals);
   if(ArrayResize(g_pending_close_deals, size + 1) != size + 1)
     {
      PrintFormat("Could not queue closed deal %I64u for re-entry.", deal_ticket);
      return;
     }
   g_pending_close_deals[size] = deal_ticket;
  }

bool BuildReentryRequest(const ulong close_deal, ReentryRequest &request,
                         bool &fully_closed)
  {
   fully_closed = false;
   if(!HistoryDealSelect(close_deal))
     {
      PrintFormat("Re-entry skipped: close deal %I64u is unavailable in history.", close_deal);
      return false;
     }

   long position_id = HistoryDealGetInteger(close_deal, DEAL_POSITION_ID);
   if(position_id <= 0 || !HistorySelectByPosition((ulong)position_id))
     {
      PrintFormat("Re-entry skipped: position history unavailable for close deal %I64u.",
                  close_deal);
      return false;
     }

   double opened_volume = 0.0;
   double exited_volume = 0.0;
   double close_volume = 0.0;
   double first_entry_price = 0.0;
   double first_entry_sl = 0.0;
   double first_entry_tp = 0.0;
   int direction = 0;
   bool found_entry = false;
   bool found_close = false;

   for(int i = 0; i < HistoryDealsTotal(); i++)
     {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0)
         continue;

      long entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
      if(entry == DEAL_ENTRY_IN &&
         HistoryDealGetString(ticket, DEAL_SYMBOL) == _Symbol &&
         (ulong)HistoryDealGetInteger(ticket, DEAL_MAGIC) == InpMagicNumber)
        {
         double volume = HistoryDealGetDouble(ticket, DEAL_VOLUME);
         long deal_type = HistoryDealGetInteger(ticket, DEAL_TYPE);
         if(volume <= 0.0 ||
            (deal_type != DEAL_TYPE_BUY && deal_type != DEAL_TYPE_SELL))
            continue;

         if(!found_entry)
           {
            ulong entry_order = (ulong)HistoryDealGetInteger(ticket, DEAL_ORDER);
            if(entry_order == 0 || !HistoryOrderSelect(entry_order))
              {
               PrintFormat("Re-entry skipped: original order details unavailable for position %I64d.",
                           position_id);
               return false;
              }
            direction = (deal_type == DEAL_TYPE_BUY ? 1 : -1);
            first_entry_price = HistoryDealGetDouble(ticket, DEAL_PRICE);
            first_entry_sl = HistoryOrderGetDouble(entry_order, ORDER_SL);
            first_entry_tp = HistoryOrderGetDouble(entry_order, ORDER_TP);
            found_entry = true;
           }
         else if((deal_type == DEAL_TYPE_BUY ? 1 : -1) != direction)
           {
            PrintFormat("Re-entry skipped: position %I64d has mixed entry directions.",
                        position_id);
            return false;
           }
         opened_volume += volume;
        }

      if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY)
        {
         double volume = HistoryDealGetDouble(ticket, DEAL_VOLUME);
         exited_volume += volume;
         if(ticket == close_deal)
            close_volume = volume;
        }

      if(ticket == close_deal)
        {
         found_close = true;
         break;
        }
     }

   if(!found_entry || !found_close || close_volume <= 0.0)
     {
      PrintFormat("Re-entry skipped: incomplete deal history for position %I64d.",
                  position_id);
      return false;
     }

   double volume_step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double volume_tolerance = MathMax(volume_step * 0.5, 1e-8);
   double remaining_volume = opened_volume - exited_volume;
   if(remaining_volume > volume_tolerance)
      return true;
   if(remaining_volume < -volume_tolerance)
     {
      PrintFormat("Re-entry skipped: inconsistent close volume for position %I64d.",
                  position_id);
      return false;
     }

   request.position_id = position_id;
   request.direction = direction;
   request.volume = opened_volume - (exited_volume - close_volume);
   request.stop_distance = (direction == 1
                            ? first_entry_price - first_entry_sl
                            : first_entry_sl - first_entry_price);
   request.target_distance = (direction == 1
                              ? first_entry_tp - first_entry_price
                              : first_entry_price - first_entry_tp);
   if(request.volume <= 0.0 || request.stop_distance <= 0.0 ||
      request.target_distance <= 0.0)
     {
      PrintFormat("Re-entry skipped: invalid original volume or SL/TP for position %I64d.",
                  position_id);
      return false;
     }

   fully_closed = true;
   return true;
  }

bool ExecuteReentry(const ReentryRequest &request)
  {
   if(!CanSubmitOrders())
     {
      PrintFormat("Re-entry skipped for position %I64d: order submission is disabled.",
                  request.position_id);
      return false;
     }
   if(DailyRiskBlocked())
     {
      PrintFormat("Re-entry skipped for position %I64d: daily trade or loss limit reached.",
                  request.position_id);
      return false;
     }
   if(CountManagedPositions() >= InpMaxOpenPositions || HasPendingLimitOrder())
     {
      PrintFormat("Re-entry skipped for position %I64d: exposure limit or pending order.",
                  request.position_id);
      return false;
     }

   datetime now = TimeCurrent();
   if(!IsTradingSessionAllowed(now) || IsRolloverBlocked(now))
     {
      PrintFormat("Re-entry skipped for position %I64d: session or rollover restriction.",
                  request.position_id);
      return false;
     }

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double spread_pts = (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   if(point <= 0.0 || g_follower.atr <= 0.0 ||
      (InpMaxSpreadATR > 0.0 &&
       spread_pts * point > InpMaxSpreadATR * g_follower.atr))
     {
      PrintFormat("Re-entry skipped for position %I64d: spread/ATR data outside limits.",
                  request.position_id);
      return false;
     }

   double entry = (request.direction == 1 ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
                                           : SymbolInfoDouble(_Symbol, SYMBOL_BID));
   if(entry <= 0.0)
     {
      PrintFormat("Re-entry skipped for position %I64d: invalid market quote.", request.position_id);
      return false;
     }
   double stop = NormalizeSymbolPrice(_Symbol, entry - request.direction * request.stop_distance);
   double target = NormalizeSymbolPrice(_Symbol, entry + request.direction * request.target_distance);
   if(!PassesBrokerStopDistance(request.direction, entry, stop, target))
     {
      PrintFormat("Re-entry skipped for position %I64d: replacement SL/TP violates broker stop distance.",
                  request.position_id);
      return false;
     }

   double min_volume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double max_volume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step_volume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step_volume <= 0.0 || request.volume < min_volume ||
      request.volume > max_volume ||
      MathAbs(request.volume / step_volume -
              MathRound(request.volume / step_volume)) > 1e-6)
     {
      PrintFormat("Re-entry skipped for position %I64d: original volume is invalid for this symbol.",
                  request.position_id);
      return false;
     }

   ENUM_ORDER_TYPE order_type = (request.direction == 1 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
   double projected_loss = 0.0;
   double max_risk = AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;
   if(max_risk <= 0.0 ||
      !OrderCalcProfit(order_type, _Symbol, request.volume, entry, stop, projected_loss) ||
      projected_loss >= 0.0 ||
      MathAbs(projected_loss) > max_risk)
     {
      PrintFormat("Re-entry skipped for position %I64d: same-size order exceeds the current risk limit.",
                  request.position_id);
      return false;
     }

   string comment = StringFormat("IM_RE_%s", (request.direction == 1 ? "B" : "S"));
   bool sent = (request.direction == 1
                ? g_trade.Buy(request.volume, _Symbol, 0.0, stop, target, comment)
                : g_trade.Sell(request.volume, _Symbol, 0.0, stop, target, comment));
   if(!sent || !TradeAccepted())
     {
      PrintFormat("Re-entry order rejected for position %I64d: %u %s",
                  request.position_id, g_trade.ResultRetcode(),
                  g_trade.ResultRetcodeDescription());
      return false;
     }

   g_total_trades_opened++;
   PrintFormat("Re-entry opened for position %I64d: %s %.2f lots | SL distance=%.5f | TP distance=%.5f",
               request.position_id, (request.direction == 1 ? "BUY" : "SELL"),
               request.volume, request.stop_distance, request.target_distance);
   return true;
  }

void ProcessPendingReentries()
  {
   for(int i = ArraySize(g_pending_close_deals) - 1; i >= 0; i--)
     {
      ulong close_deal = g_pending_close_deals[i];
      ReentryRequest request;
      bool fully_closed = false;
      if(BuildReentryRequest(close_deal, request, fully_closed) && fully_closed)
         ExecuteReentry(request);

      int size = ArraySize(g_pending_close_deals);
      for(int j = i; j < size - 1; j++)
         g_pending_close_deals[j] = g_pending_close_deals[j + 1];
      ArrayResize(g_pending_close_deals, size - 1);
     }
  }

void ManageOpenPositions(const datetime current_time)
  {
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double stops_dist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;

      long   pos_type = PositionGetInteger(POSITION_TYPE);
      double open_p   = PositionGetDouble(POSITION_PRICE_OPEN);
      double cur_sl   = PositionGetDouble(POSITION_SL);
      double cur_tp   = PositionGetDouble(POSITION_TP);
      datetime open_t = (datetime)PositionGetInteger(POSITION_TIME);

      if(InpMaxHoldBars > 0)
        {
         int held_bars = iBarShift(_Symbol, InpSignalTF, open_t, false);
         if(held_bars >= InpMaxHoldBars)
           {
            if(!g_trade.PositionClose(ticket) || !TradeAccepted())
               PrintFormat("Time-exit close failed: %u %s", g_trade.ResultRetcode(),
                           g_trade.ResultRetcodeDescription());
            continue;
           }
        }

      if(InpMoveToBE_R > 0.0 && cur_sl > 0.0 && open_p > 0.0)
        {
         double risk = MathAbs(open_p - cur_sl);
         if(risk > point)
           {
            bool already_be = (pos_type == POSITION_TYPE_BUY ? (cur_sl >= open_p - point)
                                                             : (cur_sl <= open_p + point));
            if(!already_be)
              {
               double quote = (pos_type == POSITION_TYPE_BUY ? SymbolInfoDouble(_Symbol, SYMBOL_BID)
                                                             : SymbolInfoDouble(_Symbol, SYMBOL_ASK));
               double trig  = (pos_type == POSITION_TYPE_BUY ? open_p + InpMoveToBE_R * risk
                                                             : open_p - InpMoveToBE_R * risk);
               bool hit_be  = (pos_type == POSITION_TYPE_BUY ? (quote >= trig) : (quote <= trig));
               double be_sl = NormalizeSymbolPrice(_Symbol, open_p);
               bool valid_dist = (pos_type == POSITION_TYPE_BUY ? (quote - be_sl > stops_dist)
                                                                : (be_sl - quote > stops_dist));
               if(hit_be && valid_dist)
                 {
                  if(!g_trade.PositionModify(ticket, be_sl, cur_tp) || !TradeAccepted())
                     PrintFormat("BE modify failed: %u %s", g_trade.ResultRetcode(),
                                 g_trade.ResultRetcodeDescription());
                 }
              }
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| Chart Drawings & Dashboard                                       |
//+------------------------------------------------------------------+
void DrawChartMarker(const string prefix, const datetime t, const double price,
                     const color clr, const int arrow_code, const string label_text)
  {
   if(!InpShowSignalsOnChart || (bool)MQLInfoInteger(MQL_OPTIMIZATION))
      return;
   string name = StringFormat("IM_%s_%I64d", prefix, (long)t);
   if(ObjectFind(0, name) < 0)
     {
      ObjectCreate(0, name, OBJ_ARROW, 0, t, price);
      ObjectSetInteger(0, name, OBJPROP_ARROWCODE, arrow_code);
      ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
      ObjectSetString(0, name, OBJPROP_TEXT, label_text);
     }
  }

void DrawHorizontalLine(const string name, const double price, const color clr,
                        const ENUM_LINE_STYLE style, const string desc)
  {
   if(!InpShowChartLevels || (bool)MQLInfoInteger(MQL_OPTIMIZATION))
      return;
   if(price <= 0.0)
     {
      ObjectDelete(0, name);
      return;
     }
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_HLINE, 0, 0, price);
   ObjectSetDouble(0, name, OBJPROP_PRICE, price);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetString(0, name, OBJPROP_TEXT, desc);
  }

void RefreshVisuals()
  {
   if((bool)MQLInfoInteger(MQL_OPTIMIZATION))
      return;

   if(InpShowChartLevels)
     {
      DrawHorizontalLine("IM_PDH", g_follower.levels[0].valid ? g_follower.levels[0].price : 0.0,
                         clrTomato, STYLE_DASH, _Symbol + " PDH");
      DrawHorizontalLine("IM_PDL", g_follower.levels[1].valid ? g_follower.levels[1].price : 0.0,
                         clrDeepSkyBlue, STYLE_DASH, _Symbol + " PDL");
      DrawHorizontalLine("IM_LON_H", g_follower.levels[4].valid ? g_follower.levels[4].price : 0.0,
                         clrOrange, STYLE_DOT, _Symbol + " London High");
      DrawHorizontalLine("IM_LON_L", g_follower.levels[5].valid ? g_follower.levels[5].price : 0.0,
                         clrDodgerBlue, STYLE_DOT, _Symbol + " London Low");
      DrawHorizontalLine("IM_NY_H", g_follower.levels[6].valid ? g_follower.levels[6].price : 0.0,
                         clrMagenta, STYLE_DOT, _Symbol + " NY High");
      DrawHorizontalLine("IM_NY_L", g_follower.levels[7].valid ? g_follower.levels[7].price : 0.0,
                         clrAqua, STYLE_DOT, _Symbol + " NY Low");
      DrawHorizontalLine("IM_ASIA_H", g_follower.levels[8].valid ? g_follower.levels[8].price : 0.0,
                         clrGold, STYLE_DOT, _Symbol + " Asia High");
      DrawHorizontalLine("IM_ASIA_L", g_follower.levels[9].valid ? g_follower.levels[9].price : 0.0,
                         clrMediumAquamarine, STYLE_DOT, _Symbol + " Asia Low");
      DrawHorizontalLine("IM_SWING_H", g_follower.levels[10].valid ? g_follower.levels[10].price : 0.0,
                         clrCrimson, STYLE_SOLID, _Symbol + " M15 Swing High");
      DrawHorizontalLine("IM_SWING_L", g_follower.levels[11].valid ? g_follower.levels[11].price : 0.0,
                         clrLimeGreen, STYLE_SOLID, _Symbol + " M15 Swing Low");
     }

   if(!InpShowDashboard)
     {
      Comment("");
      return;
     }

   datetime watch_exp = 0;
   string watch_desc = "None";
   int active_w = CountActiveWatches(watch_exp, watch_desc);
   string watch_line = (active_w > 0
                        ? StringFormat("ACTIVE (%d) | %s | Exp %s", active_w, watch_desc,
                                       TimeToString(watch_exp, TIME_MINUTES))
                        : "IDLE (Waiting for Leader Event)");

   double net_today = 0.0;
   int entries_today = 0;
   GetTodayStats(net_today, entries_today);

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double spread_pts = (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   double spread_atr = (g_follower.atr > 0.0 ? (spread_pts * point) / g_follower.atr : 0.0);

   string mode_str = (InpExecutionMode == EXEC_SIGNAL_ONLY ? "SIGNAL ONLY (No Orders)"
                      : (CanSubmitOrders() ? "ARMED (Tester/Approved)"
                                           : "MONITOR ONLY (Set InpAllowDemoTrading=true to place orders)"));

   string dash = StringFormat(
      "=== INTERMARKET LIQUIDITY EA (Blueprint System B) ===\n"
      "Mode: %s | Levels: %s | TF: %s\n"
      "Pair: Leader [%s] -> Follower [%s]\n"
      "Leader ATR: %.5f | Follower ATR: %.5f | Spread: %.0f pts (%.2fx ATR)\n"
      "Leader PDH/PDL: %.2f / %.2f | M15 Sw: %.2f / %.2f | Last: %s\n"
      "Follow PDH/PDL: %.2f / %.2f | M15 Sw: %.2f / %.2f | Last: %s\n"
      "Watch Window (%d-%dm): %s\n"
      "Stats: LeaderEv=%d | Matches=%d | Trades=%d | TodayTrades=%d | TodayNet=%.2f\n",
      mode_str, EnumToString(InpLevelFamily), EnumToString(InpSignalTF),
      g_leader_symbol, _Symbol,
      g_leader.atr, g_follower.atr, spread_pts, spread_atr,
      g_leader.levels[0].price, g_leader.levels[1].price,
      g_leader.levels[10].price, g_leader.levels[11].price,
      (g_leader.last_event == EV_NONE ? "None" : EventCodeName(g_leader.last_event)),
      g_follower.levels[0].price, g_follower.levels[1].price,
      g_follower.levels[10].price, g_follower.levels[11].price,
      (g_follower.last_event == EV_NONE ? "None" : EventCodeName(g_follower.last_event)),
      InpMinLeadLagMinutes, InpMaxLeadLagMinutes, watch_line,
      g_total_leader_events, g_total_matched_events, g_total_trades_opened,
      entries_today, net_today);
   Comment(dash);
  }

//+------------------------------------------------------------------+
//| Expert Lifecycle                                                 |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpAtrPeriod < 5 || InpFailureWindowBars < 1 ||
      InpMaxLeadLagMinutes < InpMinLeadLagMinutes || InpMinLeadLagMinutes < 0 ||
      InpRiskPercent <= 0.0 || InpTargetR <= 0.0)
     {
      Print("Invalid EA parameter bounds.");
      return INIT_PARAMETERS_INCORRECT;
     }

   g_leader_symbol = ResolveLeaderSymbol();
   if(g_leader_symbol == "" || g_leader_symbol == _Symbol)
     {
      PrintFormat("Unable to resolve distinct leader symbol for '%s' (InpLeaderSymbol='%s'). "
                  "Attach EA to US100, US30, XAUUSD, or XAGUSD, or set InpLeaderSymbol explicitly.",
                  _Symbol, InpLeaderSymbol);
      Comment(StringFormat("Intermarket EA Error: Unsupported chart '%s'. Attach to US100, US30, XAUUSD, or XAGUSD, or set InpLeaderSymbol.", _Symbol));
      return INIT_PARAMETERS_INCORRECT;
     }

   if(!IsTesterMode() && InpExecutionMode != EXEC_SIGNAL_ONLY)
     {
      if(IsDemoEnv() && !InpAllowDemoTrading)
        {
         Print("Demo order submission is locked by default (InpAllowDemoTrading=false). Running in SAFE MONITOR ONLY mode (signals/dashboard active, no orders placed).");
        }
      else if(!IsDemoEnv() && (!InpAllowLiveTrading || InpLiveConfirmation != LIVE_CONFIRM_PHRASE))
        {
         Print("Live order submission is locked (requires InpAllowLiveTrading=true and exact confirmation phrase). Running in SAFE MONITOR ONLY mode.");
        }
     }

   g_trade.SetExpertMagicNumber(InpMagicNumber);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   g_trade.SetAsyncMode(false);

   InitSymbolState(g_leader,   g_leader_symbol);
   InitSymbolState(g_follower, _Symbol);
   for(int i = 0; i < MAX_WATCHES; i++)
      g_watches[i].active = false;

   InitAuditCsv();
   SeedSymbolHistory(g_leader);
   SeedSymbolHistory(g_follower);
   EventSetTimer(5);
   RefreshVisuals();

   PrintFormat("Intermarket EA initialized: Leader=%s -> Follower=%s | OrdersArmed=%s | Ready(L/F)=%s/%s",
               g_leader_symbol, _Symbol,
               (CanSubmitOrders() ? "YES" : "NO (Monitor Only)"),
               (g_leader.ready ? "yes" : "pending"),
               (g_follower.ready ? "yes" : "pending"));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(g_csv_handle != INVALID_HANDLE)
     {
      FileClose(g_csv_handle);
      g_csv_handle = INVALID_HANDLE;
     }
   if(reason == REASON_REMOVE && !(bool)MQLInfoInteger(MQL_OPTIMIZATION))
     {
      ObjectDelete(0, "IM_PDH");
      ObjectDelete(0, "IM_PDL");
      ObjectDelete(0, "IM_LON_H");
      ObjectDelete(0, "IM_LON_L");
      ObjectDelete(0, "IM_NY_H");
      ObjectDelete(0, "IM_NY_L");
      ObjectDelete(0, "IM_ASIA_H");
      ObjectDelete(0, "IM_ASIA_L");
      ObjectDelete(0, "IM_SWING_H");
      ObjectDelete(0, "IM_SWING_L");
     }
   if(!(bool)MQLInfoInteger(MQL_OPTIMIZATION))
      Comment("");
  }

void OnTimer()
  {
   if(!g_leader.ready)
      SeedSymbolHistory(g_leader);
   if(!g_follower.ready)
      SeedSymbolHistory(g_follower);
  }

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
  {
   if(!InpReopenAfterClose || trans.type != TRADE_TRANSACTION_DEAL_ADD ||
      trans.deal == 0 || !HistoryDealSelect(trans.deal))
      return;

   long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if((entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY) ||
      HistoryDealGetString(trans.deal, DEAL_SYMBOL) != _Symbol)
      return;

   QueueClosedDeal(trans.deal);
  }

void OnTick()
  {
   datetime now_t = TimeCurrent();
   ManageOpenPositions(now_t);

   if(!g_leader.ready)
      SeedSymbolHistory(g_leader);
   if(!g_follower.ready)
      SeedSymbolHistory(g_follower);
   if(g_follower.ready)
      ProcessPendingReentries();
   if(!g_leader.ready || !g_follower.ready)
      return;

   // 1. Check newly closed bars on Leader symbol
   DetectedEvent leader_ev;
   if(StepSymbolNewBars(g_leader, leader_ev))
     {
      AddLeaderWatch(leader_ev);
      if(InpVerboseLogs)
         PrintFormat("LEADER EVENT [%s]: %s @ %s (%.2f, ext=%.2f) | Watch open %d-%dm",
                     g_leader_symbol, EventCodeName(leader_ev.code),
                     LevelTypeName(leader_ev.level_type), leader_ev.level_price,
                     leader_ev.extreme_price, InpMinLeadLagMinutes, InpMaxLeadLagMinutes);
      if(!CanSubmitOrders() && !IsTesterMode())
         Alert(StringFormat("Intermarket Leader Event: %s %s @ %s (%.2f)",
                            g_leader_symbol, EventCodeName(leader_ev.code),
                            LevelTypeName(leader_ev.level_type), leader_ev.level_price));
     }

   PruneExpiredWatches(now_t);

   // 2. Check newly closed bar on Follower (_Symbol)
   datetime prev_follower_bar = g_follower.last_closed_bar;
   DetectedEvent follower_ev;
   bool new_follower_ev = StepSymbolNewBars(g_follower, follower_ev);
   bool follower_bar_closed = (g_follower.last_closed_bar > prev_follower_bar);

   if(follower_bar_closed)
     {
      // Age/expire any pending limit order
      if(HasPendingLimitOrder())
        {
         g_limit_age_bars++;
         if(g_limit_age_bars >= InpLimitExpiryBars)
            CancelManagedPendingOrders();
        }
     }

   if(new_follower_ev)
     {
      double lag_min = 0.0;
      int watch_idx = FindMatchingLeaderWatch(follower_ev, lag_min);
      if(watch_idx < 0)
        {
         if(InpVerboseLogs)
            PrintFormat("FOLLOWER EVENT [%s]: %s @ %s (%.2f) - No matching active leader watch.",
                        _Symbol, EventCodeName(follower_ev.code),
                        LevelTypeName(follower_ev.level_type), follower_ev.level_price);
        }
      else
        {
         g_total_matched_events++;
         long matched_id = g_watches[watch_idx].event_id;
         int trade_dir = (follower_ev.side == 1 ? -1 : 1); // high-side sweep/fail => short; low-side => long

         // Eligibility & no-trade guards
         double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
         double spread_pts = (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
         bool spread_ok = (InpMaxSpreadATR <= 0.0 ||
                           (g_follower.atr > 0.0 && spread_pts * point <= InpMaxSpreadATR * g_follower.atr));
         bool sess_ok = IsTradingSessionAllowed(follower_ev.event_time);
         bool roll_ok = !IsRolloverBlocked(follower_ev.event_time);
         bool exp_ok  = (CountManagedPositions() < InpMaxOpenPositions && !HasPendingLimitOrder());
         bool risk_ok = !DailyRiskBlocked();

         double entry_ref = (InpEntryMode == ENTRY_LEVEL_LIMIT
                             ? follower_ev.level_price
                             : (trade_dir == 1 ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
                                               : SymbolInfoDouble(_Symbol, SYMBOL_BID)));
         double stop_p = 0.0, target_p = 0.0;
         bool bracket_ok = BuildFollowerBracket(trade_dir, entry_ref, follower_ev.extreme_price,
                                                stop_p, target_p);

         string status_note = "MATCHED";
         if(!spread_ok)      status_note = "SKIP_SPREAD";
         else if(!sess_ok)   status_note = "SKIP_SESSION";
         else if(!roll_ok)   status_note = "SKIP_ROLLOVER";
         else if(!exp_ok)    status_note = "SKIP_EXPOSURE";
         else if(!risk_ok)   status_note = "SKIP_DAILY_RISK";
         else if(!bracket_ok) status_note = "SKIP_BRACKET";

         if(InpVerboseLogs)
            PrintFormat("MATCHED SIGNAL [%s -> %s]: %s %s @ %s | Lag=%.1fm | Status=%s | E=%.2f SL=%.2f TP=%.2f | Spread=%.0f pts (ATR=%.4f)",
                        g_leader_symbol, _Symbol, (trade_dir == 1 ? "BUY" : "SELL"),
                        EventCodeName(follower_ev.code), LevelTypeName(follower_ev.level_type),
                        lag_min, status_note, entry_ref, stop_p, target_p, spread_pts, g_follower.atr);

         LogCsvRow("MATCHED_SIGNAL", follower_ev.event_time, matched_id,
                   EventCodeName(follower_ev.code), LevelTypeName(follower_ev.level_type),
                   follower_ev.side, follower_ev.level_price, follower_ev.extreme_price,
                   lag_min, g_follower.atr, spread_pts,
                   (trade_dir == 1 ? "BUY" : "SELL"),
                   entry_ref, stop_p, target_p, status_note);

         DrawChartMarker("SIG", follower_ev.event_time, follower_ev.extreme_price,
                         (trade_dir == 1 ? clrLime : clrRed),
                         (trade_dir == 1 ? 233 : 234),
                         StringFormat("IM %s lag=%.0fm [%s]", (trade_dir == 1 ? "BUY" : "SELL"),
                                      lag_min, status_note));

         if(InpConsumeWatchOnEntry)
            g_watches[watch_idx].active = false;

         if(status_note == "MATCHED")
           {
            string ord_comment = StringFormat("IM_%s_%s", LevelTypeName(follower_ev.level_type),
                                              (trade_dir == 1 ? "B" : "S"));
            if(!CanSubmitOrders() && !IsTesterMode())
              {
               Alert(StringFormat("INTERMARKET %s SIGNAL (Monitor Only) on %s | Leader=%s (lag %.0fm) | Entry~%.2f SL=%.2f TP=%.2f",
                                  (trade_dir == 1 ? "BUY" : "SELL"), _Symbol, g_leader_symbol,
                                  lag_min, entry_ref, stop_p, target_p));
              }
            else if(InpEntryMode == ENTRY_NEXT_OPEN)
              {
               // Trigger occurs on first tick after closed confirmation bar => earliest tradable next-bar open
               ExecuteMarketEntry(trade_dir, stop_p, target_p, ord_comment);
              }
            else
              {
               ExecuteLimitEntry(trade_dir, follower_ev.level_price, stop_p, target_p, ord_comment);
              }
           }
        }
     }

   if(follower_bar_closed)
      RefreshVisuals();
  }
//+------------------------------------------------------------------+
