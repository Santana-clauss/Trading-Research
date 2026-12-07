#property strict
#property version   "1.01"
#property description "H01 XAUUSD research EA. Live trading is disabled by default."

#include <Trade/Trade.mqh>

enum H01Variant
  {
   H01_A_TOUCH=0,
   H01_B_CONFIRMATION=1,
   H01_C_H1_ALIGNMENT=2
  };

input H01Variant InpVariant=H01_A_TOUCH;
input double InpRiskPercent=0.25;
input double InpDailyLossLimitPercent=1.0;
input double InpTargetR=1.5;
input bool InpAllowDemoTrading=false;
input bool InpAllowLiveTrading=false;
input string InpLiveConfirmation="";
input ulong InpMagicNumber=26061101;

const int ATR_PERIOD=14;
const int PIVOT_LEFT=3;
const int PIVOT_RIGHT=3;
const int ZONE_LOOKBACK=10;
const int MAX_ZONE_AGE=96;
const int CONFIRMATION_BARS=3;
const int MAX_HOLD_BARS=32;
const int HISTORY_REQUEST_BARS=2000;
const int MIN_HISTORY_BARS=500;
const int HISTORY_RETRY_SECONDS=5;
const int HISTORY_DIAGNOSTIC_SECONDS=15;
const double STOP_BUFFER_ATR=0.1;
const string LIVE_CONFIRMATION_TEXT="IC MARKETS XAUUSD LIVE";

struct H01Zone
  {
   double top;
   double bottom;
   double atr;
   int direction;
   datetime born;
   int age;
   int touch_age;
   bool active;
   bool touched;
   bool confirmation_seen;
   bool signaled;
   ulong order_ticket;
  };

CTrade g_trade;
H01Zone g_zones[];
datetime g_last_bar=0;
datetime g_atr_time=0;
double g_last_atr=EMPTY_VALUE;
double g_pivot_high=EMPTY_VALUE;
double g_pivot_low=EMPTY_VALUE;
bool g_high_used=false;
bool g_low_used=false;
int g_structure_trend=0;
bool g_pending_market=false;
int g_pending_direction=0;
double g_pending_stop=0.0;
bool g_initialized=false;
datetime g_last_history_diagnostic=0;

bool IsTester()
  {
   return (bool)MQLInfoInteger(MQL_TESTER);
  }

bool IsDemoAccount()
  {
   return (AccountInfoInteger(ACCOUNT_TRADE_MODE)==ACCOUNT_TRADE_MODE_DEMO);
  }

bool TradeAccepted()
  {
   uint code=g_trade.ResultRetcode();
   return (code==TRADE_RETCODE_DONE ||
           code==TRADE_RETCODE_DONE_PARTIAL ||
           code==TRADE_RETCODE_PLACED);
  }

bool HasManagedExposure()
  {
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong ticket=PositionGetTicket(i);
      if(ticket==0)
         continue;
      if(PositionGetString(POSITION_SYMBOL)==_Symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC)==InpMagicNumber)
         return true;
     }
   for(int i=OrdersTotal()-1;i>=0;i--)
     {
      ulong ticket=OrderGetTicket(i);
      if(ticket==0)
         continue;
      if(OrderGetString(ORDER_SYMBOL)==_Symbol &&
         (ulong)OrderGetInteger(ORDER_MAGIC)==InpMagicNumber)
         return true;
     }
   return false;
  }

double NormalizePrice(const double price)
  {
   double tick_size=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   if(tick_size<=0.0)
      return NormalizeDouble(price,(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS));
   return NormalizeDouble(MathRound(price/tick_size)*tick_size,
                          (int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS));
  }

bool BuildAtr(const MqlRates &rates[],double &atr[])
  {
   int count=ArraySize(rates);
   if(count<ATR_PERIOD+2)
      return false;
   ArrayResize(atr,count);
   ArrayInitialize(atr,EMPTY_VALUE);
   double tr[];
   ArrayResize(tr,count);
   for(int i=0;i<count;i++)
     {
      double range=rates[i].high-rates[i].low;
      if(i>0)
         range=MathMax(range,MathMax(MathAbs(rates[i].high-rates[i-1].close),
                                     MathAbs(rates[i].low-rates[i-1].close)));
      tr[i]=range;
     }
   double seed=0.0;
   for(int i=0;i<ATR_PERIOD;i++)
      seed+=tr[i];
   atr[ATR_PERIOD-1]=seed/ATR_PERIOD;
   for(int i=ATR_PERIOD;i<count;i++)
      atr[i]=(atr[i-1]*(ATR_PERIOD-1)+tr[i])/ATR_PERIOD;
   return true;
  }

bool BuildStructure(const MqlRates &rates[],int &events[],
                    double &last_pivot_high,double &last_pivot_low,
                    bool &last_high_used,bool &last_low_used,int &last_trend)
  {
   int count=ArraySize(rates);
   if(count<PIVOT_LEFT+PIVOT_RIGHT+2)
      return false;
   ArrayResize(events,count);
   ArrayInitialize(events,0);
   double pivot_high=EMPTY_VALUE;
   double pivot_low=EMPTY_VALUE;
   bool high_used=false;
   bool low_used=false;
   int trend=0;
   for(int i=0;i<count;i++)
     {
      bool up=(pivot_high!=EMPTY_VALUE && !high_used && rates[i].close>pivot_high);
      bool down=(pivot_low!=EMPTY_VALUE && !low_used && rates[i].close<pivot_low);
      if(up && !down)
        {
         events[i]=(trend==-1 ? 2 : 1);
         trend=1;
         high_used=true;
        }
      else if(down && !up)
        {
         events[i]=(trend==1 ? -2 : -1);
         trend=-1;
         low_used=true;
        }
      int pivot_index=i-PIVOT_RIGHT;
      if(pivot_index>=PIVOT_LEFT)
        {
         int start=pivot_index-PIVOT_LEFT;
         double high_value=rates[pivot_index].high;
         double low_value=rates[pivot_index].low;
         int high_count=0;
         int low_count=0;
         for(int j=start;j<=i;j++)
           {
            if(rates[j].high>high_value)
               high_value=rates[j].high;
            if(rates[j].low<low_value)
               low_value=rates[j].low;
           }
         for(int j=start;j<=i;j++)
           {
            if(rates[j].high==high_value)
               high_count++;
            if(rates[j].low==low_value)
               low_count++;
           }
         if(rates[pivot_index].high==high_value && high_count==1)
           {
            pivot_high=high_value;
            high_used=false;
           }
         if(rates[pivot_index].low==low_value && low_count==1)
           {
            pivot_low=low_value;
            low_used=false;
           }
        }
     }
   last_pivot_high=pivot_high;
   last_pivot_low=pivot_low;
   last_high_used=high_used;
   last_low_used=low_used;
   last_trend=trend;
   return true;
  }

bool UpdateStructure(const MqlRates &rates[],const int index,int &event)
  {
   bool up=(g_pivot_high!=EMPTY_VALUE && !g_high_used &&
            rates[index].close>g_pivot_high);
   bool down=(g_pivot_low!=EMPTY_VALUE && !g_low_used &&
              rates[index].close<g_pivot_low);
   event=0;
   if(up && !down)
     {
      event=(g_structure_trend==-1 ? 2 : 1);
      g_structure_trend=1;
      g_high_used=true;
     }
   else if(down && !up)
     {
      event=(g_structure_trend==1 ? -2 : -1);
      g_structure_trend=-1;
      g_low_used=true;
     }
   int pivot_index=index-PIVOT_RIGHT;
   int start=pivot_index-PIVOT_LEFT;
   if(start>=0)
     {
      double high_value=rates[pivot_index].high;
      double low_value=rates[pivot_index].low;
      int high_count=0;
      int low_count=0;
      for(int j=start;j<=index;j++)
        {
         if(rates[j].high>high_value)
            high_value=rates[j].high;
         if(rates[j].low<low_value)
            low_value=rates[j].low;
        }
      for(int j=start;j<=index;j++)
        {
         if(rates[j].high==high_value)
            high_count++;
         if(rates[j].low==low_value)
            low_count++;
        }
      if(rates[pivot_index].high==high_value && high_count==1)
        {
         g_pivot_high=high_value;
         g_high_used=false;
        }
      if(rates[pivot_index].low==low_value && low_count==1)
        {
         g_pivot_low=low_value;
         g_low_used=false;
        }
     }
   return true;
  }

bool FindZone(const MqlRates &rates[],const int index,const int direction,
              double &top,double &bottom)
  {
   int start=MathMax(0,index-ZONE_LOOKBACK);
   for(int j=index-1;j>=start;j--)
     {
      bool opposing=(direction==1 ? rates[j].close<rates[j].open
                                  : rates[j].close>rates[j].open);
      if(!opposing)
         continue;
      top=rates[j].high;
      bottom=rates[j].low;
      bool departed=(direction==1 ? rates[index].close>top
                                  : rates[index].close<bottom);
      return (top>bottom && departed);
     }
   return false;
  }

bool GetH1Context(int &direction,double &last_close,double &ema50)
  {
   direction=0;
   last_close=0.0;
   ema50=0.0;
   MqlRates h1[];
   ArraySetAsSeries(h1,false);
   int count=CopyRates(_Symbol,PERIOD_H1,1,20000,h1);
   if(count<60)
      return false;
   int events[];
   double pivot_high,pivot_low;
   bool high_used,low_used;
   int structure_trend;
   if(!BuildStructure(h1,events,pivot_high,pivot_low,high_used,low_used,
                      structure_trend))
      return false;
   double alpha=2.0/51.0;
   double ema=h1[0].close;
   int trend=0;
   for(int i=0;i<count;i++)
     {
      if(i>0)
         ema=alpha*h1[i].close+(1.0-alpha)*ema;
      if(events[i]>0)
         trend=1;
      else if(events[i]<0)
         trend=-1;
     }
   last_close=h1[count-1].close;
   ema50=ema;
   direction=trend;
   return true;
  }

bool TodayNetResult(double &total)
  {
   total=0.0;
   MqlDateTime day;
   TimeToStruct(TimeTradeServer(),day);
   day.hour=0;
   day.min=0;
   day.sec=0;
   datetime start=StructToTime(day);
   if(!HistorySelect(start,TimeTradeServer()))
      return false;
   for(int i=0;i<HistoryDealsTotal();i++)
     {
      ulong ticket=HistoryDealGetTicket(i);
      if(ticket==0)
         continue;
      if(HistoryDealGetString(ticket,DEAL_SYMBOL)!=_Symbol ||
         (ulong)HistoryDealGetInteger(ticket,DEAL_MAGIC)!=InpMagicNumber)
         continue;
      total+=HistoryDealGetDouble(ticket,DEAL_PROFIT);
      total+=HistoryDealGetDouble(ticket,DEAL_SWAP);
      total+=HistoryDealGetDouble(ticket,DEAL_COMMISSION);
     }
   return true;
  }

bool DailyLossLimitReached()
  {
   double net;
   if(!TodayNetResult(net))
     {
      Print("Daily-loss gate failed closed: unable to select today's deal history.");
      return true;
     }
   double start_balance=AccountInfoDouble(ACCOUNT_BALANCE)-net;
   if(start_balance<=0.0)
      return true;
   return (net<=-start_balance*InpDailyLossLimitPercent/100.0);
  }

double VolumeForRisk(const ENUM_ORDER_TYPE type,const double entry,const double stop)
  {
   double risk_money=AccountInfoDouble(ACCOUNT_EQUITY)*InpRiskPercent/100.0;
   double loss_one_lot=0.0;
   if(risk_money<=0.0 ||
      !OrderCalcProfit(type,_Symbol,1.0,entry,stop,loss_one_lot) ||
      loss_one_lot>=0.0)
      return 0.0;
   double min_volume=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double max_volume=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   if(step<=0.0 || min_volume<=0.0 || max_volume<min_volume)
      return 0.0;
   double volume=MathMin(max_volume,risk_money/MathAbs(loss_one_lot));
   volume=MathFloor(volume/step+1e-10)*step;
   volume=NormalizeDouble(volume,8);
   if(volume<min_volume)
      return 0.0;
   return volume;
  }

bool MakeBracket(const int direction,const double entry,const double top,
                 const double bottom,const double atr,double &stop,double &target)
  {
   double buffer=STOP_BUFFER_ATR*atr;
   stop=NormalizePrice(direction==1 ? bottom-buffer : top+buffer);
   double risk=direction*(entry-stop);
   if(risk<=0.0)
      return false;
   target=NormalizePrice(entry+direction*risk*InpTargetR);
   return true;
  }

bool SendMarket(const int direction,const double stop,const double target)
  {
   if(DailyLossLimitReached() || HasManagedExposure())
      return false;
   double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double entry=(direction==1 ? ask : bid);
   ENUM_ORDER_TYPE type=(direction==1 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
   double volume=VolumeForRisk(type,entry,stop);
   if(volume<=0.0)
     {
      Print("Entry skipped: risk sizing produced less than minimum volume or invalid broker values.");
      return false;
     }
   bool sent=(direction==1
              ? g_trade.Buy(volume,_Symbol,0.0,stop,target,"H01 market")
              : g_trade.Sell(volume,_Symbol,0.0,stop,target,"H01 market"));
   if(!sent || !TradeAccepted())
     {
      PrintFormat("Market order rejected: %u %s",g_trade.ResultRetcode(),
                  g_trade.ResultRetcodeDescription());
      return false;
     }
   return true;
  }

void PlaceTouchOrder(H01Zone &zone)
  {
   if(DailyLossLimitReached() || HasManagedExposure())
      return;
   double entry=(zone.direction==1 ? zone.top : zone.bottom);
   double stop,target;
   if(!MakeBracket(zone.direction,entry,zone.top,zone.bottom,zone.atr,stop,target))
      return;
   double market_price=(zone.direction==1 ? SymbolInfoDouble(_Symbol,SYMBOL_ASK)
                                          : SymbolInfoDouble(_Symbol,SYMBOL_BID));
   bool already_touched=(zone.direction==1 ? market_price<=entry : market_price>=entry);
   if(already_touched)
     {
      if(MakeBracket(zone.direction,market_price,zone.top,zone.bottom,zone.atr,stop,target))
        {
         SendMarket(zone.direction,stop,target);
         zone.signaled=true;
        }
      return;
     }
   ENUM_ORDER_TYPE type=(zone.direction==1 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
   double volume=VolumeForRisk(type,entry,stop);
   if(volume<=0.0)
     {
      Print("Limit skipped: risk sizing produced less than minimum volume or invalid broker values.");
      return;
     }
   bool sent=(zone.direction==1
              ? g_trade.BuyLimit(volume,entry,_Symbol,stop,target,ORDER_TIME_GTC,0,"H01A")
              : g_trade.SellLimit(volume,entry,_Symbol,stop,target,ORDER_TIME_GTC,0,"H01A"));
   if(sent && TradeAccepted())
      zone.order_ticket=g_trade.ResultOrder();
   else
      PrintFormat("Limit order rejected: %u %s",g_trade.ResultRetcode(),
                  g_trade.ResultRetcodeDescription());
   if(sent && zone.order_ticket==0)
      Print("Limit order returned no broker order ticket.");
  }

void ManageBreakEven()
  {
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong ticket=PositionGetTicket(i);
      if(ticket==0 || PositionGetString(POSITION_SYMBOL)!=_Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC)!=InpMagicNumber)
         continue;
      long type=PositionGetInteger(POSITION_TYPE);
      double entry=PositionGetDouble(POSITION_PRICE_OPEN);
      double stop=PositionGetDouble(POSITION_SL);
      double target=PositionGetDouble(POSITION_TP);
      datetime open_time=(datetime)PositionGetInteger(POSITION_TIME);
      int open_shift=iBarShift(_Symbol,PERIOD_M15,open_time,false);
      if(open_shift>=MAX_HOLD_BARS)
        {
         if(!g_trade.PositionClose(ticket) || !TradeAccepted())
            PrintFormat("Time-exit close failed: %u %s",
                        g_trade.ResultRetcode(),g_trade.ResultRetcodeDescription());
         continue;
        }
      if(stop<=0.0 || entry<=0.0)
         continue;
      double risk=MathAbs(entry-stop);
      if(risk<=SymbolInfoDouble(_Symbol,SYMBOL_POINT))
         continue;
      double trigger=(type==POSITION_TYPE_BUY ? entry+risk : entry-risk);
      double quote=(type==POSITION_TYPE_BUY ? SymbolInfoDouble(_Symbol,SYMBOL_BID)
                                            : SymbolInfoDouble(_Symbol,SYMBOL_ASK));
      bool reached=(type==POSITION_TYPE_BUY ? quote>=trigger : quote<=trigger);
      bool already_be=(type==POSITION_TYPE_BUY ? stop>=entry : stop<=entry);
      if(reached && !already_be)
        {
         if(!g_trade.PositionModify(ticket,NormalizePrice(entry),target) ||
            !TradeAccepted())
            PrintFormat("Breakeven modification failed: %u %s",
                        g_trade.ResultRetcode(),g_trade.ResultRetcodeDescription());
        }
     }
  }

void CancelZoneOrder(H01Zone &zone)
  {
   if(zone.order_ticket==0)
      return;
   if(OrderSelect(zone.order_ticket))
     {
      if(!g_trade.OrderDelete(zone.order_ticket) || !TradeAccepted())
         PrintFormat("Zone order cancellation failed: %u %s",
                     g_trade.ResultRetcode(),g_trade.ResultRetcodeDescription());
     }
   zone.order_ticket=0;
  }

bool InitializeFromHistory()
  {
   if(g_initialized)
      return true;

   long synchronized=0;
   bool synchronization_query_ok=
      SeriesInfoInteger(_Symbol,PERIOD_M15,SERIES_SYNCHRONIZED,synchronized);
   int available_bars=Bars(_Symbol,PERIOD_M15);

   MqlRates history[];
   ArraySetAsSeries(history,false);
   ResetLastError();
   int copied=CopyRates(_Symbol,PERIOD_M15,1,HISTORY_REQUEST_BARS,history);
   int copy_error=GetLastError();

   string failure="";
   if(!synchronization_query_ok)
      failure="series synchronization status unavailable";
   else if(synchronized==0)
      failure="M15 series is not synchronized";
   else if(copied<MIN_HISTORY_BARS)
      failure="not enough copied M15 history";

   if(failure=="")
     {
      double atr[];
      int events[];
      double pivot_high=EMPTY_VALUE;
      double pivot_low=EMPTY_VALUE;
      bool high_used=false;
      bool low_used=false;
      int structure_trend=0;

      bool atr_ready=BuildAtr(history,atr);
      bool structure_ready=BuildStructure(history,events,pivot_high,pivot_low,
                                           high_used,low_used,structure_trend);
      if(!atr_ready)
         failure="ATR calculation did not complete";
      else if(!structure_ready)
         failure="market-structure calculation did not complete";
      else if(ArraySize(atr)!=copied || atr[copied-1]==EMPTY_VALUE ||
              atr[copied-1]<=0.0 || history[copied-1].time<=0)
         failure="history calculations produced invalid final values";
      else
        {
         g_pivot_high=pivot_high;
         g_pivot_low=pivot_low;
         g_high_used=high_used;
         g_low_used=low_used;
         g_structure_trend=structure_trend;
         g_last_atr=atr[copied-1];
         g_atr_time=history[copied-1].time;
         g_last_bar=g_atr_time;
         g_initialized=true;
         PrintFormat("Initialization complete: M15 synchronized=yes, available bars=%d, "
                     "copied bars=%d, ATR=ready, market structure=ready.",
                     available_bars,copied);
         EventKillTimer();
         return true;
        }
     }

   datetime now=TimeLocal();
   if(g_last_history_diagnostic==0 ||
      now-g_last_history_diagnostic>=HISTORY_DIAGNOSTIC_SECONDS)
     {
      PrintFormat("Initialization pending: M15 synchronized=%s (status query=%s), "
                  "available bars=%d, requested bars=%d, copied bars=%d, "
                  "CopyRates error=%d, initialization complete=no; reason=%s. "
                  "Retrying in %d seconds.",
                  (synchronized!=0 ? "yes" : "no"),
                  (synchronization_query_ok ? "ok" : "failed"),
                  available_bars,HISTORY_REQUEST_BARS,copied,copy_error,
                  failure,HISTORY_RETRY_SECONDS);
      g_last_history_diagnostic=now;
     }
   return false;
  }

void ProcessClosedBar()
  {
   if(!g_initialized)
      return;

   MqlRates rates[];
   ArraySetAsSeries(rates,false);
   int count=CopyRates(_Symbol,PERIOD_M15,1,100,rates);
   if(count<ATR_PERIOD+PIVOT_LEFT+PIVOT_RIGHT+5)
      return;
   datetime bar_time=rates[count-1].time;
   if(bar_time==g_last_bar || bar_time==g_atr_time)
      return;
   double prior_atr=g_last_atr;
   if(prior_atr==EMPTY_VALUE || prior_atr<=0.0)
      return;
   double true_range=rates[count-1].high-rates[count-1].low;
   true_range=MathMax(true_range,
                      MathMax(MathAbs(rates[count-1].high-rates[count-2].close),
                              MathAbs(rates[count-1].low-rates[count-2].close)));
   g_last_atr=(prior_atr*(ATR_PERIOD-1)+true_range)/ATR_PERIOD;
   g_atr_time=bar_time;
   g_last_bar=bar_time;

   if(g_pending_market)
     {
      if(!DailyLossLimitReached() && !HasManagedExposure())
        {
         double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
         double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
         double entry=(g_pending_direction==1 ? ask : bid);
         double risk=g_pending_direction*(entry-g_pending_stop);
         if(risk>0.0)
           {
            double target=NormalizePrice(entry+g_pending_direction*risk*InpTargetR);
            SendMarket(g_pending_direction,g_pending_stop,target);
           }
        }
      g_pending_market=false;
     }

   for(int i=0;i<ArraySize(g_zones);i++)
     {
      if(!g_zones[i].active)
         continue;
      g_zones[i].age++;
      bool expired=(g_zones[i].age>MAX_ZONE_AGE);
      bool broken=(g_zones[i].direction==1
                   ? rates[count-1].close<g_zones[i].bottom
                   : rates[count-1].close>g_zones[i].top);
      if(expired || broken)
        {
         g_zones[i].active=false;
         CancelZoneOrder(g_zones[i]);
         continue;
        }
      bool was_touched=g_zones[i].touched;
      if(bar_time>g_zones[i].born &&
         rates[count-1].high>=g_zones[i].bottom &&
         rates[count-1].low<=g_zones[i].top)
        {
         if(!g_zones[i].touched)
           {
            g_zones[i].touched=true;
            g_zones[i].touch_age=0;
           }
        }
      if(InpVariant==H01_A_TOUCH)
         continue;
      if(g_zones[i].touched && !g_zones[i].signaled &&
         !g_zones[i].confirmation_seen)
        {
         if(was_touched)
            g_zones[i].touch_age++;
         bool directional=(g_zones[i].direction==1
                           ? rates[count-1].close>rates[count-1].open
                           : rates[count-1].close<rates[count-1].open);
         if(was_touched && g_zones[i].touch_age>=1 &&
            g_zones[i].touch_age<=CONFIRMATION_BARS &&
            directional)
           {
            g_zones[i].confirmation_seen=true;
            bool aligned=true;
            if(InpVariant==H01_C_H1_ALIGNMENT)
              {
               int h1_direction;
               double h1_close,h1_ema;
               if(!GetH1Context(h1_direction,h1_close,h1_ema))
                 {
                  Print("H1 context unavailable; C entry skipped.");
                  aligned=false;
                 }
               else
                  aligned=h1_direction==g_zones[i].direction &&
                          (g_zones[i].direction==1 ? h1_close>h1_ema
                                                   : h1_close<h1_ema);
              }
            if(aligned && !HasManagedExposure() && !DailyLossLimitReached())
              {
               double stop,target;
               if(MakeBracket(g_zones[i].direction,rates[count-1].close,
                              g_zones[i].top,g_zones[i].bottom,prior_atr,stop,target))
                 {
                  g_pending_market=true;
                  g_pending_direction=g_zones[i].direction;
                  g_pending_stop=stop;
                  g_zones[i].signaled=true;
                  break;
                 }
              }
           }
         else if(was_touched && g_zones[i].touch_age>=CONFIRMATION_BARS)
            g_zones[i].confirmation_seen=true;
        }
     }

   int event;
   if(!UpdateStructure(rates,count-1,event))
      return;
   int direction=(event>0 ? 1 : (event<0 ? -1 : 0));
   if(direction==0 ||
      MathAbs(rates[count-1].close-rates[count-1].open)<prior_atr)
      return;
   double top,bottom;
   if(!FindZone(rates,count-1,direction,top,bottom))
      return;
   H01Zone zone;
   zone.top=top;
   zone.bottom=bottom;
   zone.atr=prior_atr;
   zone.direction=direction;
   zone.born=bar_time;
   zone.age=0;
   zone.touch_age=0;
   zone.active=true;
   zone.touched=false;
   zone.confirmation_seen=false;
   zone.signaled=false;
   zone.order_ticket=0;
   int size=ArraySize(g_zones);
   ArrayResize(g_zones,size+1);
   g_zones[size]=zone;
   if(InpVariant==H01_A_TOUCH)
      PlaceTouchOrder(g_zones[size]);
  }

int OnInit()
  {
   if(_Period!=PERIOD_M15)
     {
      Print("Attach this EA to an XAUUSD M15 chart.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(StringFind(_Symbol,"XAUUSD")!=0)
     {
      PrintFormat("Symbol %s is not XAUUSD or an XAUUSD-prefixed broker symbol.",_Symbol);
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpRiskPercent<=0.0 || InpDailyLossLimitPercent<=0.0 || InpTargetR<=0.0)
      return INIT_PARAMETERS_INCORRECT;
   g_trade.SetExpertMagicNumber(InpMagicNumber);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   g_trade.SetAsyncMode(false);
   if(!IsTester())
     {
      if(IsDemoAccount() && !InpAllowDemoTrading)
        {
         Print("Demo trading is disabled. Set InpAllowDemoTrading=true only after reviewing the EA.");
         return INIT_FAILED;
        }
      if(!IsDemoAccount() &&
         (!InpAllowLiveTrading || InpLiveConfirmation!=LIVE_CONFIRMATION_TEXT))
        {
         Print("Live trading is locked. Both live controls require explicit approval.");
         return INIT_FAILED;
        }
     }
   ResetLastError();
   if(!EventSetTimer(HISTORY_RETRY_SECONDS))
     {
      int timer_error=GetLastError();
      PrintFormat("Initialization failed: unable to start history retry timer; "
                  "error=%d. No trades will be placed.",timer_error);
      return INIT_FAILED;
     }
   InitializeFromHistory();
   return INIT_SUCCEEDED;
  }

void OnTick()
  {
   ManageBreakEven();
   if(!g_initialized)
      return;

   datetime current_bar=iTime(_Symbol,PERIOD_M15,0);
   if(current_bar==0 || current_bar==g_last_bar)
      return;
   ProcessClosedBar();
  }

void OnTimer()
  {
   if(!g_initialized)
      InitializeFromHistory();
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(!g_initialized)
      PrintFormat("EA stopped before initialization completed; reason=%d. "
                  "No new trades were allowed.",reason);
  }
