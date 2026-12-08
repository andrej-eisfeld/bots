//+------------------------------------------------------------------+
//|                                Daily_EMA_Zone_Engulfing_EA.mq5   |
//|   1) Trend filter: EMA, Schaff Trend Cycle, ADX or TSI           |
//|   2) Price inside a daily order block or FVG                     |
//|   3) Engulfing candle on the signal (lower) timeframe            |
//|   SL beyond the engulfed candle (optionally ATR based),          |
//|   TP at a configurable R:R multiple.                             |
//+------------------------------------------------------------------+
#property copyright "Daily EMA + OB/FVG + Engulfing EA"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>

enum ENUM_LOT_MODE
{
   LOT_FIXED        = 0, // Fixed lots
   LOT_RISK_PERCENT = 1  // Risk % of balance per trade
};

enum ENUM_SL_MODE
{
   SL_CANDLE          = 0, // Beyond engulfed candle
   SL_ATR             = 1, // ATR distance from entry
   SL_CANDLE_PLUS_ATR = 2  // Beyond engulfed candle + ATR buffer
};

enum ENUM_ZONE_MODE
{
   ZONE_OB_AND_FVG = 0, // Order blocks and FVGs
   ZONE_OB_ONLY    = 1, // Order blocks only
   ZONE_FVG_ONLY   = 2  // FVGs only
};

enum ENUM_TREND_MODE
{
   TREND_EMA = 0, // Close above/below EMA
   TREND_STC = 1, // Schaff Trend Cycle
   TREND_ADX = 2, // ADX + DI direction
   TREND_TSI = 3  // True Strength Index
};

input group "Trend filter"
input ENUM_TREND_MODE InpTrendMode = TREND_EMA; // Trend filter
input ENUM_TIMEFRAMES InpTrendTF   = PERIOD_D1; // Trend timeframe
input int             InpEMAPeriod = 50;        // EMA period                       [EMA]
input int             InpSTCFast      = 23;     // STC fast EMA                     [STC]
input int             InpSTCSlow      = 50;     // STC slow EMA                     [STC]
input int             InpSTCCycle     = 10;     // STC cycle length                 [STC]
input double          InpSTCFactor    = 0.5;    // STC smoothing factor (0-1)       [STC]
input double          InpSTCBuyLevel  = 75.0;   // Longs only when STC above        [STC]
input double          InpSTCSellLevel = 25.0;   // Shorts only when STC below       [STC]
input int             InpADXPeriod    = 14;     // ADX period                       [ADX]
input double          InpADXMin       = 25.0;   // Minimum ADX (trend strength)     [ADX]
input int             InpTSILong      = 25;     // TSI long (first) smoothing       [TSI]
input int             InpTSIShort     = 13;     // TSI short (second) smoothing     [TSI]
input int             InpTSISignal    = 7;      // TSI signal line period           [TSI]
input bool            InpTSIUseSignal = false;  // Also require TSI above/below signal [TSI]

input group "Daily zones"
input ENUM_TIMEFRAMES InpZoneTF         = PERIOD_D1;       // Zone timeframe
input ENUM_ZONE_MODE InpZoneMode        = ZONE_OB_AND_FVG; // Zone types
input int            InpZoneLookback    = 30;              // Zone-timeframe bars to scan for zones
input bool           InpRemoveMitigated = true;            // Ignore zones broken by an HTF close

input group "Entry"
input ENUM_TIMEFRAMES InpSignalTF   = PERIOD_CURRENT; // Engulfing (signal) timeframe
input bool            InpEnableBuy  = true;           // Enable longs
input bool            InpEnableSell = true;           // Enable shorts
input bool            InpOnePosition = true;          // Only one open position at a time

input group "Volume filter"
input bool InpUseVolumeFilter = true; // Require above-average volume on engulfing candle
input int  InpVolumePeriod    = 20;   // Bars for average volume

input group "Stop loss / Take profit"
input ENUM_SL_MODE InpSLMode       = SL_CANDLE; // Stop loss mode
input bool         InpSLUsePattern = false;     // Use extreme of both candles (not only engulfed)
input double       InpSLBufferPips = 1.0;       // Extra buffer beyond candle (pips)
input int          InpATRPeriod    = 14;        // ATR period (signal timeframe)
input double       InpATRMult      = 1.0;       // ATR multiplier
input double       InpRiskReward   = 2.0;       // Risk:Reward ratio

input group "Breakeven"
input bool   InpUseBreakeven = false; // Move SL to breakeven
input double InpBETriggerRR  = 1.0;   // Trigger at this R multiple
input double InpBEOffsetPips = 0.0;   // Lock-in offset beyond entry (pips)

input group "Money management"
input ENUM_LOT_MODE InpLotMode     = LOT_RISK_PERCENT; // Lot sizing mode
input double        InpLots        = 0.01;             // Fixed lots
input double        InpRiskPercent = 1.0;              // Risk % per trade
input long          InpMagic       = 990050;           // Magic number
input string        InpTradeComment = "EMA Zone Engulf"; // Trade comment (direction and timeframe are appended)

struct Zone
{
   double top;
   double bottom;
};

CTrade   trade;
int      g_trendHandle = INVALID_HANDLE;   // EMA or ADX, depending on InpTrendMode
int      g_atrHandle   = INVALID_HANDLE;
double   g_pip         = 0.0;
datetime g_lastBarTime = 0;

//+------------------------------------------------------------------+
int OnInit()
{
   if(InpRiskReward <= 0.0 || InpEMAPeriod <= 0 || InpZoneLookback <= 0 || InpVolumePeriod <= 0 ||
      InpSTCFast <= 0 || InpSTCSlow <= 0 || InpSTCCycle <= 0 || InpSTCFactor <= 0.0 || InpSTCFactor > 1.0 ||
      InpADXPeriod <= 0 || InpTSILong <= 0 || InpTSIShort <= 0 || InpTSISignal <= 0)
   {
      Print("Invalid inputs");
      return INIT_PARAMETERS_INCORRECT;
   }

   if(InpTrendMode == TREND_EMA)
      g_trendHandle = iMA(_Symbol, InpTrendTF, InpEMAPeriod, 0, MODE_EMA, PRICE_CLOSE);
   else if(InpTrendMode == TREND_ADX)
      g_trendHandle = iADX(_Symbol, InpTrendTF, InpADXPeriod);
   bool needHandle = (InpTrendMode == TREND_EMA || InpTrendMode == TREND_ADX);

   g_atrHandle = iATR(_Symbol, InpSignalTF, InpATRPeriod);
   if((needHandle && g_trendHandle == INVALID_HANDLE) || g_atrHandle == INVALID_HANDLE)
   {
      Print("Failed to create indicator handles");
      return INIT_FAILED;
   }

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   g_pip = (digits == 3 || digits == 5) ? _Point * 10.0 : _Point;

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(20);
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(g_trendHandle != INVALID_HANDLE) IndicatorRelease(g_trendHandle);
   if(g_atrHandle != INVALID_HANDLE) IndicatorRelease(g_atrHandle);
}

//+------------------------------------------------------------------+
double NormalizePrice(double price)
{
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0.0)
      tick = _Point;
   return NormalizeDouble(MathRound(price / tick) * tick, _Digits);
}

//+------------------------------------------------------------------+
//| EMA over an oldest-first array, seeded with the first value      |
//+------------------------------------------------------------------+
void EmaSeries(const double &src[], int period, double &dst[])
{
   int n = ArraySize(src);
   ArrayResize(dst, n);
   if(n == 0)
      return;
   double k = 2.0 / (period + 1.0);
   dst[0] = src[0];
   for(int i = 1; i < n; i++)
      dst[i] = dst[i - 1] + k * (src[i] - dst[i - 1]);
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
   EmaSeries(c, InpSTCFast, ef);
   EmaSeries(c, InpSTCSlow, es);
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
   int bars = MathMax(300, (InpTSILong + InpTSIShort + InpTSISignal) * 6);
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
   EmaSeries(mom, InpTSILong, m1);
   EmaSeries(m1, InpTSIShort, m2);
   EmaSeries(absMom, InpTSILong, a1);
   EmaSeries(a1, InpTSIShort, a2);
   ArrayResize(t, bars);
   for(int i = 0; i < bars; i++)
      t[i] = (a2[i] > 0.0) ? 100.0 * m2[i] / a2[i] : 0.0;
   EmaSeries(t, InpTSISignal, sig);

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
   switch(InpTrendMode)
   {
      case TREND_EMA:
      {
         double ema[1];
         if(CopyBuffer(g_trendHandle, 0, 0, 1, ema) != 1)
            return false;
         return isBuy ? close > ema[0] : close < ema[0];
      }
      case TREND_ADX:
      {
         double adx[1], pdi[1], mdi[1];
         if(CopyBuffer(g_trendHandle, MAIN_LINE, 1, 1, adx) != 1 ||
            CopyBuffer(g_trendHandle, PLUSDI_LINE, 1, 1, pdi) != 1 ||
            CopyBuffer(g_trendHandle, MINUSDI_LINE, 1, 1, mdi) != 1)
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
bool HasOpenPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         PositionGetInteger(POSITION_MAGIC) == InpMagic)
         return true;
   }
   return false;
}

//+------------------------------------------------------------------+
void AddZone(Zone &zones[], double top, double bottom, int createdShift,
             const MqlRates &r[], bool bullish)
{
   if(top <= bottom)
      return;

   if(InpRemoveMitigated)
   {
      for(int k = createdShift - 1; k >= 1; k--)
      {
         if((bullish && r[k].close < bottom) || (!bullish && r[k].close > top))
            return;
      }
   }

   int sz = ArraySize(zones);
   ArrayResize(zones, sz + 1);
   zones[sz].top    = top;
   zones[sz].bottom = bottom;
}

//+------------------------------------------------------------------+
//| Collect HTF order blocks / FVGs from completed bars only.        |
//+------------------------------------------------------------------+
int CollectZones(bool bullish, Zone &zones[])
{
   ArrayResize(zones, 0);

   MqlRates r[];
   ArraySetAsSeries(r, true);
   int n = CopyRates(_Symbol, InpZoneTF, 0, InpZoneLookback + 3, r);
   if(n < 4)
      return 0;

   bool useOB  = (InpZoneMode != ZONE_FVG_ONLY);
   bool useFVG = (InpZoneMode != ZONE_OB_ONLY);

   // i = newest candle of the pattern
   for(int i = 1; i + 2 < n; i++)
   {
      if(useOB)
      {
         // Bullish OB: bearish candle followed by a candle closing above its high
         if(bullish && r[i + 1].close < r[i + 1].open && r[i].close > r[i + 1].high)
            AddZone(zones, r[i + 1].high, r[i + 1].low, i, r, true);
         // Bearish OB: bullish candle followed by a candle closing below its low
         if(!bullish && r[i + 1].close > r[i + 1].open && r[i].close < r[i + 1].low)
            AddZone(zones, r[i + 1].high, r[i + 1].low, i, r, false);
      }

      if(useFVG)
      {
         if(bullish && r[i].low > r[i + 2].high)
            AddZone(zones, r[i].low, r[i + 2].high, i, r, true);
         if(!bullish && r[i].high < r[i + 2].low)
            AddZone(zones, r[i + 2].low, r[i].high, i, r, false);
      }
   }
   return ArraySize(zones);
}

//+------------------------------------------------------------------+
bool PatternInZone(bool bullish, double low, double high)
{
   Zone zones[];
   int cnt = CollectZones(bullish, zones);
   for(int j = 0; j < cnt; j++)
   {
      if(low <= zones[j].top && high >= zones[j].bottom)
         return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Engulfing candle (shift 1) tick volume vs. average of prior bars |
//+------------------------------------------------------------------+
bool VolumeAboveAverage(long volume)
{
   if(!InpUseVolumeFilter)
      return true;

   long vols[];
   if(CopyTickVolume(_Symbol, InpSignalTF, 2, InpVolumePeriod, vols) != InpVolumePeriod)
      return false;

   double sum = 0.0;
   for(int i = 0; i < InpVolumePeriod; i++)
      sum += (double)vols[i];

   return (double)volume > sum / InpVolumePeriod;
}

//+------------------------------------------------------------------+
//| s[0] = engulfing candle, s[1] = engulfed candle                  |
//+------------------------------------------------------------------+
double CalcSL(bool isBuy, double entry, const MqlRates &s[])
{
   double atr = 0.0;
   if(InpSLMode != SL_CANDLE)
   {
      double a[1];
      if(CopyBuffer(g_atrHandle, 0, 1, 1, a) != 1)
         return 0.0;
      atr = a[0] * InpATRMult;
   }

   if(InpSLMode == SL_ATR)
      return isBuy ? entry - atr : entry + atr;

   double ext = isBuy ? s[1].low : s[1].high;
   if(InpSLUsePattern)
      ext = isBuy ? MathMin(s[0].low, s[1].low) : MathMax(s[0].high, s[1].high);

   double extra = InpSLBufferPips * g_pip + (InpSLMode == SL_CANDLE_PLUS_ATR ? atr : 0.0);
   return isBuy ? ext - extra : ext + extra;
}

//+------------------------------------------------------------------+
double CalcLots(bool isBuy, double price, double sl)
{
   double lots = InpLots;

   if(InpLotMode == LOT_RISK_PERCENT)
   {
      double riskMoney  = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
      double lossPerLot = 0.0;
      if(!OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, price, sl, lossPerLot)
         || lossPerLot >= 0.0)
      {
         Print("Lot calculation failed for price ", price, " sl ", sl);
         return 0.0;
      }
      lots = riskMoney / -lossPerLot;
   }

   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double minV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);

   lots = MathFloor(lots / step + 1e-9) * step;
   if(lots < minV)
   {
      Print("Calculated lots ", lots, " below minimum ", minV, " - trade skipped");
      return 0.0;
   }
   lots = MathMin(lots, maxV);

   int volDigits = (int)MathMax(0, MathCeil(-MathLog10(step)));
   return NormalizeDouble(lots, volDigits);
}

//+------------------------------------------------------------------+
void OpenTrade(bool isBuy, const MqlRates &s[])
{
   double entry = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
                        : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double sl = CalcSL(isBuy, entry, s);
   if(sl <= 0.0)
      return;
   sl = NormalizePrice(sl);

   double risk    = isBuy ? entry - sl : sl - entry;
   double minDist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   if(risk <= minDist)
   {
      Print((isBuy ? "Buy" : "Sell"), " skipped: SL ", sl, " invalid for entry ", entry);
      return;
   }

   double tp   = NormalizePrice(isBuy ? entry + InpRiskReward * risk
                                      : entry - InpRiskReward * risk);
   double lots = CalcLots(isBuy, entry, sl);
   if(lots <= 0.0)
      return;

   string comment = InpTradeComment + (isBuy ? " Buy" : " Sell") + TFSuffix(InpSignalTF);
   bool ok = isBuy ? trade.Buy(lots, _Symbol, 0.0, sl, tp, comment)
                   : trade.Sell(lots, _Symbol, 0.0, sl, tp, comment);
   if(!ok)
      Print("Order failed: ", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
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
void ManageBreakeven()
{
   double minDist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double offset  = InpBEOffsetPips * g_pip;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;

      bool   isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl    = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      if(sl <= 0.0)
         continue;

      // SL already at or beyond entry means BE was applied
      double risk = isBuy ? open - sl : sl - open;
      if(risk <= 0.0)
         continue;

      double price = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_BID)
                           : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double profit = isBuy ? price - open : open - price;
      if(profit < InpBETriggerRR * risk)
         continue;

      double newSL = NormalizePrice(isBuy ? open + offset : open - offset);
      if((isBuy && price - newSL <= minDist) || (!isBuy && newSL - price <= minDist))
         continue;

      if(!trade.PositionModify(ticket, newSL, tp))
         Print("Breakeven modify failed: ", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
void OnTick()
{
   if(InpUseBreakeven)
      ManageBreakeven();

   datetime barTime = iTime(_Symbol, InpSignalTF, 0);
   if(barTime == 0 || barTime == g_lastBarTime)
      return;
   g_lastBarTime = barTime;

   if(InpOnePosition && HasOpenPosition())
      return;

   MqlRates s[];
   ArraySetAsSeries(s, true);
   if(CopyRates(_Symbol, InpSignalTF, 1, 2, s) != 2)
      return;

   double patLow  = MathMin(s[0].low, s[1].low);
   double patHigh = MathMax(s[0].high, s[1].high);

   bool bullEngulf = s[1].close < s[1].open && s[0].close > s[0].open &&
                     s[0].close > s[1].open && s[0].open <= s[1].close;
   bool bearEngulf = s[1].close > s[1].open && s[0].close < s[0].open &&
                     s[0].close < s[1].open && s[0].open >= s[1].close;

   if(!(bullEngulf || bearEngulf) || !VolumeAboveAverage(s[0].tick_volume))
      return;

   if(InpEnableBuy && bullEngulf && TrendAllows(true, s[0].close) && PatternInZone(true, patLow, patHigh))
      OpenTrade(true, s);
   else if(InpEnableSell && bearEngulf && TrendAllows(false, s[0].close) && PatternInZone(false, patLow, patHigh))
      OpenTrade(false, s);
}
//+------------------------------------------------------------------+
