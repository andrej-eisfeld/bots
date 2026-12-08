//+------------------------------------------------------------------+
//|                                       AsiaRangeBreakout_EA.mq5   |
//|  Buy stop at Asia high, sell stop at Asia low.                   |
//|  SL on the opposite side of the range, TP = RR multiple.         |
//+------------------------------------------------------------------+
#property version   "1.00"

#include <Trade/Trade.mqh>

enum ENUM_TREND_MODE
{
   TREND_EMA = 0, // Close above/below EMA
   TREND_STC = 1, // Schaff Trend Cycle
   TREND_ADX = 2, // ADX + DI direction
   TREND_TSI = 3  // True Strength Index
};

input group "=== Asia Session (server time) ==="
input int    AsiaStartHour   = 0;    // Session start hour
input int    AsiaStartMinute = 0;    // Session start minute
input int    AsiaEndHour     = 7;    // Session end hour
input int    AsiaEndMinute   = 0;    // Session end minute
input int    CancelHour      = 20;   // Delete unfilled stop orders at this hour
input int    CancelMinute    = 0;    // Delete unfilled stop orders at this minute

input group "=== Risk ==="
input double RiskPercent     = 0.5;  // Risk per trade (% of balance)
input double TP_RR           = 2.0;  // Take profit as multiple of risk

input group "=== Trend Filter ==="
input bool            UseTrendFilter = false;     // Only trade in the direction of the trend
input ENUM_TREND_MODE TrendMode      = TREND_EMA; // Trend filter
input ENUM_TIMEFRAMES TrendTF        = PERIOD_D1; // Trend timeframe
input int             EMAPeriod      = 50;        // EMA period                       [EMA]
input int             STCFast        = 23;        // STC fast EMA                     [STC]
input int             STCSlow        = 50;        // STC slow EMA                     [STC]
input int             STCCycle       = 10;        // STC cycle length                 [STC]
input double          STCFactor      = 0.5;       // STC smoothing factor (0-1)       [STC]
input double          STCBuyLevel    = 75.0;      // Longs only when STC above        [STC]
input double          STCSellLevel   = 25.0;      // Shorts only when STC below       [STC]
input int             ADXPeriod      = 14;        // ADX period                       [ADX]
input double          ADXMin         = 25.0;      // Minimum ADX (trend strength)     [ADX]
input int             TSILong        = 25;        // TSI long (first) smoothing       [TSI]
input int             TSIShort       = 13;        // TSI short (second) smoothing     [TSI]
input int             TSISignal      = 7;         // TSI signal line period           [TSI]
input bool            TSIUseSignal   = false;     // Also require TSI above/below signal [TSI]

input group "=== Filters ==="
input bool   OneCancelsOther = true;  // Delete the opposite stop order once one is filled

input group "=== Break-Even ==="
input bool   UseBreakEven    = false; // Move SL to entry after reaching trigger R
input double BreakEvenAtR    = 1.0;   // R multiple that triggers break-even

input group "=== Market Close ==="
input bool   CloseTradesBeforeClose = false; // Close all open trades before market close
input int    MinutesBeforeClose     = 15;    // Minutes before market close to close trades

input group "=== Trade Settings ==="
input int    MagicNumber     = 202611;
input string TradeComment    = "AsiaBreakout";

CTrade   Trade;
int      TrendHandle  = INVALID_HANDLE; // EMA or ADX, depending on TrendMode
datetime LastSetupDay = 0;

//-------------------------------------------------------------------
datetime DayStart(datetime t) { return t - (t % 86400); }

double NormalizePrice(double price)
{
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0) return NormalizeDouble(price, _Digits);
   return NormalizeDouble(MathRound(price / tickSize) * tickSize, _Digits);
}

double StopsDistance()
{
   return (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
}

bool IsOwn(string symbol, long magic) { return symbol == _Symbol && magic == MagicNumber; }

//--- EMA over an oldest-first array, seeded with the first value
void EmaSeries(const double &src[], int period, double &dst[])
{
   int n = ArraySize(src);
   ArrayResize(dst, n);
   if(n == 0) return;
   double k = 2.0 / (period + 1.0);
   dst[0] = src[0];
   for(int i = 1; i < n; i++)
      dst[i] = dst[i - 1] + k * (src[i] - dst[i - 1]);
}

//--- Stochastic of src over len bars, smoothed by factor (STC step)
void StochSmooth(const double &src[], int len, double factor, double &dst[])
{
   int n = ArraySize(src);
   ArrayResize(dst, n);
   for(int i = 0; i < n; i++)
   {
      double lo = src[i], hi = src[i];
      for(int j = MathMax(0, i - len + 1); j < i; j++)
      {
         lo = MathMin(lo, src[j]);
         hi = MathMax(hi, src[j]);
      }
      double prev = (i > 0) ? dst[i - 1] : 50.0;
      double raw  = (hi > lo) ? (src[i] - lo) / (hi - lo) * 100.0 : prev;
      dst[i] = prev + factor * (raw - prev);
   }
}

//--- Schaff Trend Cycle of the last closed trend-timeframe bar
bool CalcSTC(double &stc)
{
   int bars = MathMax(300, (STCSlow + STCCycle) * 6);
   double c[];
   if(CopyClose(_Symbol, TrendTF, 1, bars, c) != bars) return false;

   double ef[], es[], macd[], pf[], st[];
   EmaSeries(c, STCFast, ef);
   EmaSeries(c, STCSlow, es);
   ArrayResize(macd, bars);
   for(int i = 0; i < bars; i++)
      macd[i] = ef[i] - es[i];

   StochSmooth(macd, STCCycle, STCFactor, pf);
   StochSmooth(pf, STCCycle, STCFactor, st);
   stc = st[bars - 1];
   return true;
}

//--- True Strength Index + signal line of the last closed trend bar
bool CalcTSI(double &tsi, double &signal)
{
   int bars = MathMax(300, (TSILong + TSIShort + TSISignal) * 6);
   double c[];
   if(CopyClose(_Symbol, TrendTF, 1, bars + 1, c) != bars + 1) return false;

   double mom[], absMom[];
   ArrayResize(mom, bars);
   ArrayResize(absMom, bars);
   for(int i = 0; i < bars; i++)
   {
      mom[i]    = c[i + 1] - c[i];
      absMom[i] = MathAbs(mom[i]);
   }

   double m1[], m2[], a1[], a2[], t[], sig[];
   EmaSeries(mom, TSILong, m1);
   EmaSeries(m1, TSIShort, m2);
   EmaSeries(absMom, TSILong, a1);
   EmaSeries(a1, TSIShort, a2);
   ArrayResize(t, bars);
   for(int i = 0; i < bars; i++)
      t[i] = (a2[i] > 0.0) ? 100.0 * m2[i] / a2[i] : 0.0;
   EmaSeries(t, TSISignal, sig);

   tsi    = t[bars - 1];
   signal = sig[bars - 1];
   return true;
}

//--- Trend filter. EMA uses the forming trend bar (vs. close), the oscillators the last closed trend bar
bool TrendAllows(bool isBuy, double close)
{
   if(!UseTrendFilter) return true;
   switch(TrendMode)
   {
      case TREND_EMA:
      {
         double ema[1];
         if(CopyBuffer(TrendHandle, 0, 0, 1, ema) != 1) return false;
         return isBuy ? close > ema[0] : close < ema[0];
      }
      case TREND_ADX:
      {
         double adx[1], pdi[1], mdi[1];
         if(CopyBuffer(TrendHandle, MAIN_LINE, 1, 1, adx) != 1 ||
            CopyBuffer(TrendHandle, PLUSDI_LINE, 1, 1, pdi) != 1 ||
            CopyBuffer(TrendHandle, MINUSDI_LINE, 1, 1, mdi) != 1)
            return false;
         if(adx[0] < ADXMin) return false;
         return isBuy ? pdi[0] > mdi[0] : mdi[0] > pdi[0];
      }
      case TREND_STC:
      {
         double stc = 0.0;
         if(!CalcSTC(stc)) return false;
         return isBuy ? stc > STCBuyLevel : stc < STCSellLevel;
      }
      case TREND_TSI:
      {
         double tsi = 0.0, sig = 0.0;
         if(!CalcTSI(tsi, sig)) return false;
         if(isBuy)
            return tsi > 0.0 && (!TSIUseSignal || tsi > sig);
         return tsi < 0.0 && (!TSIUseSignal || tsi < sig);
      }
   }
   return false;
}

//--- Lot size so that hitting the SL loses RiskPercent of balance; clamped to [min lot, max lot]
double CalcLots(double slDistance)
{
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double lotStep   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double minLot    = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot    = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(slDistance <= 0 || tickValue <= 0 || tickSize <= 0 || lotStep <= 0) return 0;

   double riskMoney  = AccountInfoDouble(ACCOUNT_BALANCE) * RiskPercent / 100.0;
   double lossPerLot = (slDistance / tickSize) * tickValue;
   double lots       = MathFloor(riskMoney / lossPerLot / lotStep + 1e-8) * lotStep;

   if(lots < minLot)
   {
      PrintFormat("Lot size %.4f below minimum %.2f for risk %.2f%% – using minimum lot.", lots, minLot, RiskPercent);
      lots = minLot;
   }
   return MathMin(lots, maxLot);
}

//--- True if this EA already set up orders today (also survives EA restarts)
bool SetupExistsToday(datetime today)
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0 || !IsOwn(OrderGetString(ORDER_SYMBOL), OrderGetInteger(ORDER_MAGIC))) continue;
      if((datetime)OrderGetInteger(ORDER_TIME_SETUP) >= today) return true;
   }
   if(!HistorySelect(today, TimeCurrent() + 60)) return false;
   for(int i = HistoryOrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = HistoryOrderGetTicket(i);
      if(t == 0) continue;
      if(IsOwn(HistoryOrderGetString(t, ORDER_SYMBOL), HistoryOrderGetInteger(t, ORDER_MAGIC))) return true;
   }
   return false;
}

void DeletePendings()
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0 || !IsOwn(OrderGetString(ORDER_SYMBOL), OrderGetInteger(ORDER_MAGIC))) continue;
      if(Trade.OrderDelete(t))
         Print("Pending order #", t, " deleted.");
   }
}

//--- Delete remaining stop orders once a position from today's setup is open
void ApplyOCO(datetime today)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsOwn(PositionGetString(POSITION_SYMBOL), PositionGetInteger(POSITION_MAGIC))) continue;
      if((datetime)PositionGetInteger(POSITION_TIME) >= today)
      {
         DeletePendings();
         return;
      }
   }
}

//--- True if within MinutesBeforeClose of the symbol's trade session end
bool IsNearMarketClose()
{
   MqlDateTime dt;
   TimeToStruct(TimeTradeServer(), dt);
   long secOfDay = dt.hour * 3600 + dt.min * 60 + dt.sec;
   datetime from, to;

   for(uint i = 0; SymbolInfoSessionTrade(_Symbol, (ENUM_DAY_OF_WEEK)dt.day_of_week, i, from, to); i++)
   {
      if(secOfDay < (long)from || secOfDay >= (long)to) continue;

      long closeAt = (long)to;
      // A session ending at 24:00 that resumes at 00:00 the next day is not a real close
      for(int d = 1; d < 7 && closeAt % 86400 == 0; d++)
      {
         datetime nf, nt;
         if(!SymbolInfoSessionTrade(_Symbol, (ENUM_DAY_OF_WEEK)((dt.day_of_week + d) % 7), 0, nf, nt) || nf != 0)
            break;
         closeAt = d * 86400L + (long)nt;
      }
      return closeAt - secOfDay <= MinutesBeforeClose * 60L;
   }
   return false;
}

void CloseAllPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsOwn(PositionGetString(POSITION_SYMBOL), PositionGetInteger(POSITION_MAGIC))) continue;
      if(Trade.PositionClose(t))
         Print("Market close: position #", t, " closed.");
      else
         Print("Market close: failed to close #", t, ": ", Trade.ResultRetcodeDescription());
   }
}

void ManageBreakEven()
{
   double bid     = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask     = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double minDist = StopsDistance();

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsOwn(PositionGetString(POSITION_SYMBOL), PositionGetInteger(POSITION_MAGIC))) continue;

      double entry = NormalizePrice(PositionGetDouble(POSITION_PRICE_OPEN));
      double sl    = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      if(sl <= 0) continue;

      // SL still behind entry means break-even has not been applied yet
      if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY)
      {
         double risk = entry - sl;
         if(risk > 0 && bid - entry >= risk * BreakEvenAtR && bid - entry > minDist)
            if(Trade.PositionModify(t, entry, tp))
               Print("Break-even: BUY #", t, " SL moved to ", entry);
      }
      else
      {
         double risk = sl - entry;
         if(risk > 0 && entry - ask >= risk * BreakEvenAtR && entry - ask > minDist)
            if(Trade.PositionModify(t, entry, tp))
               Print("Break-even: SELL #", t, " SL moved to ", entry);
      }
   }
}

//--- Timeframe suffix for trade comments, e.g. "_H4"
string TFSuffix(ENUM_TIMEFRAMES tf = PERIOD_CURRENT)
{
   if(tf == PERIOD_CURRENT)
      tf = (ENUM_TIMEFRAMES)_Period;
   return "_" + StringSubstr(EnumToString(tf), 7);
}

void PlaceStop(bool isBuy, double price, double sl, double tp)
{
   price = NormalizePrice(price);
   sl    = NormalizePrice(sl);
   tp    = NormalizePrice(tp);

   double lots = CalcLots(MathAbs(price - sl));
   if(lots <= 0) return;

   string comment = TradeComment + TFSuffix();
   bool ok = isBuy ? Trade.BuyStop(lots, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, comment)
                   : Trade.SellStop(lots, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, comment);
   if(!ok)
      Print(isBuy ? "BuyStop" : "SellStop", " failed: ", Trade.ResultRetcodeDescription());
}

//--- Returns false if data is not ready yet so the setup is retried on the next tick
bool PlaceBreakoutOrders(datetime sessStart, datetime sessEnd)
{
   MqlRates r[];
   int n = CopyRates(_Symbol, PERIOD_M1, sessStart, sessEnd - 1, r);
   if(n <= 0) return false;

   double hi = -DBL_MAX, lo = DBL_MAX;
   for(int i = 0; i < n; i++)
   {
      hi = MathMax(hi, r[i].high);
      lo = MathMin(lo, r[i].low);
   }
   double range = hi - lo;
   if(range <= 0) return true;

   bool allowLong  = TrendAllows(true,  r[n - 1].close);
   bool allowShort = TrendAllows(false, r[n - 1].close);

   PrintFormat("Asia range %s: high=%s low=%s", TimeToString(sessEnd, TIME_DATE),
               DoubleToString(hi, _Digits), DoubleToString(lo, _Digits));

   double ask     = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid     = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double minDist = StopsDistance();

   if(allowLong)
   {
      if(hi - ask > minDist) PlaceStop(true, hi, lo, hi + range * TP_RR);
      else Print("Price already above/near Asia high – buy stop skipped.");
   }
   if(allowShort)
   {
      if(bid - lo > minDist) PlaceStop(false, lo, hi, lo - range * TP_RR);
      else Print("Price already below/near Asia low – sell stop skipped.");
   }
   return true;
}

//-------------------------------------------------------------------
int OnInit()
{
   int endMin    = AsiaEndHour * 60 + AsiaEndMinute;
   int cancelMin = CancelHour * 60 + CancelMinute;
   if(cancelMin <= endMin)
   {
      Print("Cancel time must be after the Asia session end.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(RiskPercent <= 0 || TP_RR <= 0 || BreakEvenAtR <= 0)
   {
      Print("RiskPercent, TP_RR and BreakEvenAtR must be positive.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if(UseTrendFilter)
   {
      if(EMAPeriod <= 0 || STCFast <= 0 || STCSlow <= 0 || STCCycle <= 0 || STCFactor <= 0.0 || STCFactor > 1.0 ||
         ADXPeriod <= 0 || TSILong <= 0 || TSIShort <= 0 || TSISignal <= 0)
      {
         Print("Invalid trend filter inputs.");
         return INIT_PARAMETERS_INCORRECT;
      }
      if(TrendMode == TREND_EMA)
         TrendHandle = iMA(_Symbol, TrendTF, EMAPeriod, 0, MODE_EMA, PRICE_CLOSE);
      else if(TrendMode == TREND_ADX)
         TrendHandle = iADX(_Symbol, TrendTF, ADXPeriod);
      if((TrendMode == TREND_EMA || TrendMode == TREND_ADX) && TrendHandle == INVALID_HANDLE)
      {
         Print("Failed to create trend filter handle.");
         return INIT_FAILED;
      }
   }

   Trade.SetExpertMagicNumber(MagicNumber);

   datetime today = DayStart(TimeCurrent());
   if(SetupExistsToday(today)) LastSetupDay = today;
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(TrendHandle != INVALID_HANDLE) IndicatorRelease(TrendHandle);
}

void OnTick()
{
   datetime now       = TimeCurrent();
   datetime today     = DayStart(now);
   datetime sessEnd   = today + AsiaEndHour * 3600 + AsiaEndMinute * 60;
   datetime sessStart = today + AsiaStartHour * 3600 + AsiaStartMinute * 60;
   if(sessStart >= sessEnd) sessStart -= 86400; // session starts on the previous day
   datetime cancelAt  = today + CancelHour * 3600 + CancelMinute * 60;

   if(CloseTradesBeforeClose && IsNearMarketClose()) CloseAllPositions();
   if(OneCancelsOther) ApplyOCO(today);
   if(UseBreakEven)    ManageBreakEven();

   if(now >= cancelAt)
   {
      DeletePendings();
      return;
   }
   if(now < sessEnd || LastSetupDay == today) return;

   if(PlaceBreakoutOrders(sessStart, sessEnd))
      LastSetupDay = today;
}
//+------------------------------------------------------------------+
