//+------------------------------------------------------------------+
//|                                                  TSICCIHull.mq5  |
//|  Port of the "TSI CCI Hull" Pine Script strategy                 |
//|  (tsi_cci_hull.pine).                                            |
//|                                                                  |
//|  Long : TSI signal line rising over 2 bars, smoothed Hull below  |
//|         price, Hull-CCI > 0 and rising, Hull MA rising.          |
//|  Short: mirror image.                                            |
//|  Adds ATR stop, risk sizing, optional TP / break-even / trailing |
//|  and filters on top of the original stop-and-reverse logic.      |
//+------------------------------------------------------------------+
#property copyright   "CCI Hull EA"
#property version     "1.00"
#property strict

#include <Trade\Trade.mqh>

enum ENUM_TREND_MODE
{
   TREND_EMA = 0, // Close above/below EMA
   TREND_STC = 1, // Schaff Trend Cycle
   TREND_ADX = 2, // ADX + DI direction
   TREND_TSI = 3  // True Strength Index
};

input group "=== TSI ==="
input int      InpTSILong        = 50;        // Long length
input int      InpTSIShort       = 50;        // Short length
input int      InpTSISignal      = 25;        // Signal length (EMA length is 5x, as in the script)

input group "=== Hull CCI ==="
input int                InpPeriod   = 25;          // Period
input ENUM_APPLIED_PRICE InpPrice    = PRICE_OPEN;  // Source (open = evaluated on the new bar, like the script)
input int                InpCalcBars = 1000;        // Bars used for the calculation (EMA warm-up)

input group "=== Entry ==="
input bool     InpTradeLongs        = true;   // Trade longs
input bool     InpTradeShorts       = true;   // Trade shorts
input bool     InpFreshSignalOnly   = true;   // Enter only on the first bar of a signal (no re-entry after SL)
input bool     InpCloseOnOpposite   = true;   // Close on opposite signal (stop-and-reverse like the script)
input int      InpMaxSpreadPoints   = 0;      // Max spread for entries in points (0 = ignore)

input group "=== Trend Filter ==="
input bool            InpUseTrendFilter = false;     // Only trade in the direction of the trend
input ENUM_TREND_MODE InpTrendMode      = TREND_EMA; // Trend filter
input ENUM_TIMEFRAMES InpTrendTF        = PERIOD_D1; // Trend timeframe
input int             InpEMAPeriod      = 200;       // EMA period                       [EMA]
input int             InpSTCFast        = 23;        // STC fast EMA                     [STC]
input int             InpSTCSlow        = 50;        // STC slow EMA                     [STC]
input int             InpSTCCycle       = 10;        // STC cycle length                 [STC]
input double          InpSTCFactor      = 0.5;       // STC smoothing factor (0-1)       [STC]
input double          InpSTCBuyLevel    = 75.0;      // Longs only when STC above        [STC]
input double          InpSTCSellLevel   = 25.0;      // Shorts only when STC below       [STC]
input int             InpADXPeriod      = 14;        // ADX period                       [ADX]
input double          InpADXMin         = 25.0;      // Minimum ADX (trend strength)     [ADX]
input int             InpTrendTSILong   = 25;        // TSI long (first) smoothing       [TSI]
input int             InpTrendTSIShort  = 13;        // TSI short (second) smoothing     [TSI]
input int             InpTrendTSISignal = 7;         // TSI signal line period           [TSI]
input bool            InpTSIUseSignal   = false;     // Also require TSI above/below signal [TSI]

input group "=== Stop Loss / Take Profit ==="
input int      InpATRPeriod      = 14;        // ATR period
input double   InpSLATRMult      = 2.0;       // SL distance in ATR
input double   InpTPRR           = 0.0;       // TP as R multiple (0 = no TP, exit on opposite signal / SL)
input bool     InpUseBreakEven   = true;      // Move SL to entry after trigger R
input double   InpBreakEvenAtR   = 1.0;       // Break-even trigger in R
input double   InpTrailATRMult   = 0.0;       // ATR trailing stop distance (0 = off)

input group "=== Risk ==="
input double   InpRiskPercent    = 1.0;       // Risk per trade (% of balance)

input group "=== EA Identity ==="
input int      InpMagicNumber    = 202612;    // Magic number
input int      InpSlippagePoints = 30;        // Max slippage (points)
input string   InpTradeComment   = "CCIHull"; // Trade comment

CTrade   trade;
int      atrHandle      = INVALID_HANDLE;
int      trendHandle    = INVALID_HANDLE; // EMA or ADX, depending on InpTrendMode
datetime lastBarTime    = 0;
bool     warnedHistory  = false;

//+------------------------------------------------------------------+
int OnInit()
{
   if(InpTSILong < 1 || InpTSIShort < 1 || InpTSISignal < 1)
   {
      Print("TSI lengths must be >= 1");
      return(INIT_PARAMETERS_INCORRECT);
   }
   if(InpPeriod < 4)
   {
      Print("InpPeriod must be >= 4");
      return(INIT_PARAMETERS_INCORRECT);
   }
   if(InpCalcBars < 300 || InpCalcBars < 4 * InpPeriod)
   {
      Print("InpCalcBars must be >= 300 and >= 4 x InpPeriod");
      return(INIT_PARAMETERS_INCORRECT);
   }
   if(InpATRPeriod < 1 || InpSLATRMult <= 0.0 || InpRiskPercent <= 0.0)
   {
      Print("InpATRPeriod, InpSLATRMult and InpRiskPercent must be > 0");
      return(INIT_PARAMETERS_INCORRECT);
   }
   if(InpTPRR < 0.0 || InpTrailATRMult < 0.0 || (InpUseBreakEven && InpBreakEvenAtR <= 0.0))
   {
      Print("InpTPRR / InpTrailATRMult must be >= 0 and InpBreakEvenAtR > 0");
      return(INIT_PARAMETERS_INCORRECT);
   }

   atrHandle = iATR(_Symbol, _Period, InpATRPeriod);
   if(atrHandle == INVALID_HANDLE)
   {
      Print("Failed to create ATR handle");
      return(INIT_FAILED);
   }
   if(InpUseTrendFilter)
   {
      if(InpEMAPeriod <= 0 || InpSTCFast <= 0 || InpSTCSlow <= 0 || InpSTCCycle <= 0 || InpSTCFactor <= 0.0 || InpSTCFactor > 1.0 ||
         InpADXPeriod <= 0 || InpTrendTSILong <= 0 || InpTrendTSIShort <= 0 || InpTrendTSISignal <= 0)
      {
         Print("Invalid trend filter inputs");
         return(INIT_PARAMETERS_INCORRECT);
      }
      if(InpTrendMode == TREND_EMA)
         trendHandle = iMA(_Symbol, InpTrendTF, InpEMAPeriod, 0, MODE_EMA, PRICE_CLOSE);
      else if(InpTrendMode == TREND_ADX)
         trendHandle = iADX(_Symbol, InpTrendTF, InpADXPeriod);
      if((InpTrendMode == TREND_EMA || InpTrendMode == TREND_ADX) && trendHandle == INVALID_HANDLE)
      {
         Print("Failed to create trend filter handle");
         return(INIT_FAILED);
      }
   }

   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpSlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(atrHandle != INVALID_HANDLE)
      IndicatorRelease(atrHandle);
   if(trendHandle != INVALID_HANDLE)
      IndicatorRelease(trendHandle);
}

//+------------------------------------------------------------------+
void OnTick()
{
   bool newBar = IsNewBar();
   ManagePositions(newBar);
   if(!newBar)
      return;

   bool longNow, shortNow, longPrev, shortPrev;
   if(!ComputeSignals(longNow, shortNow, longPrev, shortPrev))
      return;

   if(InpCloseOnOpposite)
   {
      if(longNow)
         ClosePositions(POSITION_TYPE_SELL);
      if(shortNow)
         ClosePositions(POSITION_TYPE_BUY);
   }

   bool goLong  = InpTradeLongs  && longNow  && (!InpFreshSignalOnly || !longPrev);
   bool goShort = InpTradeShorts && shortNow && (!InpFreshSignalOnly || !shortPrev);
   if(!goLong && !goShort)
      return;
   if(CountPositions() > 0)
      return;
   if(InpMaxSpreadPoints > 0 && SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPoints)
      return;

   double close = iClose(_Symbol, _Period, 1);
   if(goLong && TrendAllows(true, close))
      OpenTrade(true);
   else if(goShort && TrendAllows(false, close))
      OpenTrade(false);
}

//+------------------------------------------------------------------+
bool IsNewBar()
{
   datetime t = iTime(_Symbol, _Period, 0);
   if(t == 0 || t == lastBarTime)
      return false;
   lastBarTime = t;
   return true;
}

//+------------------------------------------------------------------+
double AppliedPrice(const MqlRates &r)
{
   switch(InpPrice)
   {
      case PRICE_OPEN:     return r.open;
      case PRICE_HIGH:     return r.high;
      case PRICE_LOW:      return r.low;
      case PRICE_MEDIAN:   return (r.high + r.low) / 2.0;
      case PRICE_TYPICAL:  return (r.high + r.low + r.close) / 3.0;
      case PRICE_WEIGHTED: return (r.high + r.low + 2.0 * r.close) / 4.0;
      default:             return r.close;
   }
}

//+------------------------------------------------------------------+
//| EMA seeded with the first value; returns the first valid index   |
//+------------------------------------------------------------------+
int Ema(const double &src[], int start, int len, double &dst[])
{
   int n = ArraySize(src);
   ArrayResize(dst, n);
   ArrayInitialize(dst, 0.0);
   double a = 2.0 / (len + 1.0);
   dst[start] = src[start];
   for(int i = start + 1; i < n; i++)
      dst[i] = a * src[i] + (1.0 - a) * dst[i - 1];
   return start;
}

//+------------------------------------------------------------------+
int Wma(const double &src[], int start, int len, double &dst[])
{
   int n = ArraySize(src);
   ArrayResize(dst, n);
   ArrayInitialize(dst, 0.0);
   double norm  = len * (len + 1) / 2.0;
   int    first = start + len - 1;
   for(int i = first; i < n; i++)
   {
      double sum = 0.0;
      for(int k = 0; k < len; k++)
         sum += (len - k) * src[i - k];
      dst[i] = sum / norm;
   }
   return first;
}

//+------------------------------------------------------------------+
//| Hull MA: wma(2*wma(src, half) - wma(src, len), sqrtLen)          |
//+------------------------------------------------------------------+
int Hull(const double &src[], int start, int half, int len, int sqrtLen, double &dst[])
{
   double wHalf[], wFull[], diff[];
   int s1 = Wma(src, start, half, wHalf);
   int s2 = Wma(src, start, len, wFull);
   int s  = MathMax(s1, s2);
   int n  = ArraySize(src);
   ArrayResize(diff, n);
   ArrayInitialize(diff, 0.0);
   for(int i = s; i < n; i++)
      diff[i] = 2.0 * wHalf[i] - wFull[i];
   return Wma(diff, s, sqrtLen, dst);
}

//+------------------------------------------------------------------+
//| Evaluates the script's entry conditions on the newest bar (now)  |
//| and the bar before it (prev).                                    |
//+------------------------------------------------------------------+
bool ComputeSignals(bool &longNow, bool &shortNow, bool &longPrev, bool &shortPrev)
{
   longNow = shortNow = longPrev = shortPrev = false;

   // With open as source the current bar's value is final, otherwise use closed bars only
   int shift = (InpPrice == PRICE_OPEN) ? 0 : 1;
   MqlRates rates[];
   int n = CopyRates(_Symbol, _Period, shift, InpCalcBars, rates);
   if(n < InpCalcBars)
   {
      if(!warnedHistory)
      {
         Print("Not enough history: ", n, " of ", InpCalcBars, " bars");
         warnedHistory = true;
      }
      return false;
   }

   double p[], pc[], apc[];
   ArrayResize(p, n);
   ArrayResize(pc, n);
   ArrayResize(apc, n);
   for(int i = 0; i < n; i++)
      p[i] = AppliedPrice(rates[i]);
   pc[0] = apc[0] = 0.0;
   for(int i = 1; i < n; i++)
   {
      pc[i]  = p[i] - p[i - 1];
      apc[i] = MathAbs(pc[i]);
   }

   // TSI (x5) and its signal line
   double e1[], e2[], a1[], a2[], tsi[], sig[];
   Ema(pc, 1, InpTSILong, e1);
   Ema(e1, 1, InpTSIShort, e2);
   Ema(apc, 1, InpTSILong, a1);
   Ema(a1, 1, InpTSIShort, a2);
   ArrayResize(tsi, n);
   tsi[0] = 0.0;
   for(int i = 1; i < n; i++)
      tsi[i] = (a2[i] != 0.0) ? 500.0 * e2[i] / a2[i] : 0.0;
   Ema(tsi, 1, InpTSISignal * 5, sig);

   // n1 = Hull MA of the source, CCI around it
   int half    = (int)MathRound(InpPeriod / 2.0);
   int sqrtLen = (int)MathRound(MathSqrt((double)InpPeriod));
   double n1[];
   int sN1 = Hull(p, 0, half, InpPeriod, sqrtLen, n1);

   double cci[];
   ArrayResize(cci, n);
   ArrayInitialize(cci, 0.0);
   int sCci = MathMax(sN1, InpPeriod - 1);
   for(int i = sCci; i < n; i++)
   {
      double mean = 0.0;
      for(int k = 0; k < InpPeriod; k++)
         mean += p[i - k];
      mean /= InpPeriod;
      double dev = 0.0;
      for(int k = 0; k < InpPeriod; k++)
         dev += MathAbs(p[i - k] - mean);
      dev /= InpPeriod;
      cci[i] = (dev > 0.0) ? (p[i] - n1[i]) / (0.015 * dev) : 0.0;
   }

   // Smoothed Hull of n1 (Pine v4 integer division Period/2)
   double hull[];
   int sHull = Hull(n1, sN1, InpPeriod / 2, InpPeriod, sqrtLen, hull);

   int last = n - 1;
   // Oldest index referenced: prev bar (last-1) needs [i-1] of n1/cci and [i-2] of sig
   if(last - 2 <= MathMax(sCci, sHull))
      return false;

   longNow   = Condition(true,  last,     p, sig, hull, cci, n1);
   shortNow  = Condition(false, last,     p, sig, hull, cci, n1);
   longPrev  = Condition(true,  last - 1, p, sig, hull, cci, n1);
   shortPrev = Condition(false, last - 1, p, sig, hull, cci, n1);
   return true;
}

//+------------------------------------------------------------------+
bool Condition(bool isLong, int i, const double &p[], const double &sig[],
               const double &hull[], const double &cci[], const double &n1[])
{
   if(isLong)
      return sig[i] > sig[i - 2] && hull[i] < p[i] && cci[i] > 0.0
             && cci[i] > cci[i - 1] && n1[i] > n1[i - 1];
   return sig[i] < sig[i - 2] && hull[i] > p[i] && cci[i] < 0.0
          && cci[i] < cci[i - 1] && n1[i] < n1[i - 1];
}

//+------------------------------------------------------------------+
//| Stochastic of src over len bars, smoothed by factor (STC step)   |
//+------------------------------------------------------------------+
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

//+------------------------------------------------------------------+
//| Schaff Trend Cycle of the last closed trend-timeframe bar        |
//+------------------------------------------------------------------+
bool CalcSTC(double &stc)
{
   int bars = MathMax(300, (InpSTCSlow + InpSTCCycle) * 6);
   double c[];
   if(CopyClose(_Symbol, InpTrendTF, 1, bars, c) != bars)
      return false;

   double ef[], es[], macd[], pf[], st[];
   Ema(c, 0, InpSTCFast, ef);
   Ema(c, 0, InpSTCSlow, es);
   ArrayResize(macd, bars);
   for(int i = 0; i < bars; i++)
      macd[i] = ef[i] - es[i];

   StochSmooth(macd, InpSTCCycle, InpSTCFactor, pf);
   StochSmooth(pf, InpSTCCycle, InpSTCFactor, st);
   stc = st[bars - 1];
   return true;
}

//+------------------------------------------------------------------+
//| True Strength Index + signal line of the last closed trend bar   |
//+------------------------------------------------------------------+
bool CalcTSI(double &tsi, double &signal)
{
   int bars = MathMax(300, (InpTrendTSILong + InpTrendTSIShort + InpTrendTSISignal) * 6);
   double c[];
   if(CopyClose(_Symbol, InpTrendTF, 1, bars + 1, c) != bars + 1)
      return false;

   double mom[], absMom[];
   ArrayResize(mom, bars);
   ArrayResize(absMom, bars);
   for(int i = 0; i < bars; i++)
   {
      mom[i]    = c[i + 1] - c[i];
      absMom[i] = MathAbs(mom[i]);
   }

   double m1[], m2[], a1[], a2[], t[], sig[];
   Ema(mom, 0, InpTrendTSILong, m1);
   Ema(m1, 0, InpTrendTSIShort, m2);
   Ema(absMom, 0, InpTrendTSILong, a1);
   Ema(a1, 0, InpTrendTSIShort, a2);
   ArrayResize(t, bars);
   for(int i = 0; i < bars; i++)
      t[i] = (a2[i] > 0.0) ? 100.0 * m2[i] / a2[i] : 0.0;
   Ema(t, 0, InpTrendTSISignal, sig);

   tsi    = t[bars - 1];
   signal = sig[bars - 1];
   return true;
}

//+------------------------------------------------------------------+
//| Trend filter. EMA uses the forming trend bar (vs. signal close), |
//| the oscillators use the last closed trend bar.                   |
//+------------------------------------------------------------------+
bool TrendAllows(bool isBuy, double close)
{
   if(!InpUseTrendFilter)
      return true;
   switch(InpTrendMode)
   {
      case TREND_EMA:
      {
         double ema[1];
         if(CopyBuffer(trendHandle, 0, 0, 1, ema) != 1)
            return false;
         return isBuy ? close > ema[0] : close < ema[0];
      }
      case TREND_ADX:
      {
         double adx[1], pdi[1], mdi[1];
         if(CopyBuffer(trendHandle, MAIN_LINE, 1, 1, adx) != 1 ||
            CopyBuffer(trendHandle, PLUSDI_LINE, 1, 1, pdi) != 1 ||
            CopyBuffer(trendHandle, MINUSDI_LINE, 1, 1, mdi) != 1)
            return false;
         if(adx[0] < InpADXMin)
            return false;
         return isBuy ? pdi[0] > mdi[0] : mdi[0] > pdi[0];
      }
      case TREND_STC:
      {
         double stc = 0.0;
         if(!CalcSTC(stc))
            return false;
         return isBuy ? stc > InpSTCBuyLevel : stc < InpSTCSellLevel;
      }
      case TREND_TSI:
      {
         double tsi = 0.0, sig = 0.0;
         if(!CalcTSI(tsi, sig))
            return false;
         if(isBuy)
            return tsi > 0.0 && (!InpTSIUseSignal || tsi > sig);
         return tsi < 0.0 && (!InpTSIUseSignal || tsi < sig);
      }
   }
   return false;
}

//+------------------------------------------------------------------+
double LastATR()
{
   double atr[1];
   if(CopyBuffer(atrHandle, 0, 1, 1, atr) < 1)
      return 0.0;
   return atr[0];
}

//+------------------------------------------------------------------+
bool IsOwnPosition(ulong ticket)
{
   return ticket != 0
          && PositionSelectByTicket(ticket)
          && PositionGetString(POSITION_SYMBOL) == _Symbol
          && PositionGetInteger(POSITION_MAGIC) == InpMagicNumber;
}

//+------------------------------------------------------------------+
int CountPositions()
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
      if(IsOwnPosition(PositionGetTicket(i)))
         count++;
   return count;
}

//+------------------------------------------------------------------+
void ClosePositions(ENUM_POSITION_TYPE type)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!IsOwnPosition(ticket) || PositionGetInteger(POSITION_TYPE) != type)
         continue;
      if(!trade.PositionClose(ticket))
         Print("Close of #", ticket, " failed. Retcode=", trade.ResultRetcode(),
               " (", trade.ResultRetcodeDescription(), ")");
   }
}

//+------------------------------------------------------------------+
//| Lot size so that hitting SL loses InpRiskPercent of balance      |
//+------------------------------------------------------------------+
double CalculateLotSize(bool isBuy, double entry, double sl)
{
   double riskMoney  = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
   double lossPerLot = 0.0;
   if(!OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, sl, lossPerLot)
      || lossPerLot >= 0.0)
   {
      Print("Lot calculation failed for entry ", entry, " sl ", sl);
      return 0.0;
   }

   double lots    = riskMoney / -lossPerLot;
   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(lotStep > 0.0)
      lots = MathFloor(lots / lotStep + 1e-9) * lotStep;
   if(lots < minLot)
   {
      Print("Calculated lots ", lots, " below minimum ", minLot, " - skipping trade.");
      return 0.0;
   }
   int lotDigits = (lotStep > 0.0) ? (int)MathMax(0.0, MathCeil(-MathLog10(lotStep) - 1e-9)) : 2;
   return NormalizeDouble(MathMin(maxLot, lots), lotDigits);
}

//+------------------------------------------------------------------+
//| Timeframe suffix for trade comments, e.g. "_H4"                  |
//+------------------------------------------------------------------+
string TFSuffix(ENUM_TIMEFRAMES tf = PERIOD_CURRENT)
{
   if(tf == PERIOD_CURRENT)
      tf = (ENUM_TIMEFRAMES)_Period;
   return "_" + StringSubstr(EnumToString(tf), 7);
}

//+------------------------------------------------------------------+
void OpenTrade(bool isBuy)
{
   string side    = isBuy ? "BUY" : "SELL";
   double entry   = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double minDist = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;

   double atr = LastATR();
   if(atr <= 0.0)
      return;
   double slDist = atr * InpSLATRMult;
   if(slDist <= minDist)
   {
      Print(side, " skipped: SL distance ", slDist, " below stops level");
      return;
   }

   double sl = NormalizeDouble(isBuy ? entry - slDist : entry + slDist, _Digits);
   double tp = 0.0;
   if(InpTPRR > 0.0)
      tp = NormalizeDouble(isBuy ? entry + slDist * InpTPRR : entry - slDist * InpTPRR, _Digits);

   double lots = CalculateLotSize(isBuy, entry, sl);
   if(lots <= 0.0)
      return;

   bool ok = isBuy ? trade.Buy(lots, _Symbol, entry, sl, tp, InpTradeComment + TFSuffix())
                   : trade.Sell(lots, _Symbol, entry, sl, tp, InpTradeComment + TFSuffix());
   if(ok)
      Print(side, " opened @ ", entry, " | SL=", sl, " | TP=", tp, " | Lots=", lots);
   else
      Print(side, " order failed. Retcode=", trade.ResultRetcode(),
            " (", trade.ResultRetcodeDescription(), ")");
}

//+------------------------------------------------------------------+
//| Break-even every tick, ATR trailing once per new bar             |
//+------------------------------------------------------------------+
void ManagePositions(bool newBar)
{
   bool trail = newBar && InpTrailATRMult > 0.0;
   if(!InpUseBreakEven && !trail)
      return;

   double atr     = trail ? LastATR() : 0.0;
   double bid     = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask     = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double minDist = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!IsOwnPosition(ticket))
         continue;

      bool   isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double entry = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl    = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      double price = isBuy ? bid : ask;
      double newSL = sl;

      // Risk is only positive while SL is still on the losing side, so this won't re-trigger
      double risk = isBuy ? entry - sl : sl - entry;
      if(InpUseBreakEven && sl != 0.0 && risk > _Point / 2.0)
      {
         double profit = isBuy ? price - entry : entry - price;
         if(profit >= risk * InpBreakEvenAtR)
            newSL = entry;
      }

      if(trail && atr > 0.0)
      {
         double cand = isBuy ? price - atr * InpTrailATRMult : price + atr * InpTrailATRMult;
         if(newSL == 0.0 || (isBuy ? cand > newSL : cand < newSL))
            newSL = cand;
      }

      newSL = NormalizeDouble(newSL, _Digits);
      if(MathAbs(newSL - sl) < _Point / 2.0)
         continue;
      if(isBuy ? newSL >= bid - minDist : newSL <= ask + minDist)
         continue;

      if(!trade.PositionModify(ticket, newSL, tp))
         Print("SL modify of #", ticket, " failed. Retcode=", trade.ResultRetcode(),
               " (", trade.ResultRetcodeDescription(), ")");
   }
}
//+------------------------------------------------------------------+