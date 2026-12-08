//+------------------------------------------------------------------+
//|                                        ValueAreaReversion.mq5    |
//|              Value Area Reversion EA - MT5                       |
//|                                                                  |
//|  Ported from the "Value Area Reversion Signals" Pine Script      |
//|  indicator (value_area_reversion.pine).                          |
//|                                                                  |
//|  Logic (evaluated on closed bars of the chart timeframe):        |
//|    1. A volume profile is anchored once per day at               |
//|       InpAnchorHour (server time; 18:00 New York in the          |
//|       indicator).                                                |
//|    2. Value area = InpValueAreaPct of the profile volume,        |
//|       expanded outward from the POC.                             |
//|    3. Bullish: closes below VAL with slowing down-volume, then   |
//|       within InpMaxReversionBars a bullish engulfing candle      |
//|       closes back inside the value area with up-volume above     |
//|       the last breakout bar's volume -> BUY.                     |
//|       Bearish: mirror image above VAH -> SELL.                   |
//|    4. Signals use the previous session's value area, the         |
//|       developing current one, or both.                           |
//|    5. SL beyond the breakout extreme or ATR distance; TP at the  |
//|       POC, the opposite value area edge or an R multiple.        |
//+------------------------------------------------------------------+
#property copyright   "Value Area Reversion EA"
#property version     "1.00"
#property strict

#include <Trade\Trade.mqh>

enum ENUM_VA_SOURCE
{
   VA_PREVIOUS = 0, // Previous session value area
   VA_CURRENT  = 1, // Developing current session value area
   VA_BOTH     = 2  // Both
};

enum ENUM_SL_MODE
{
   SL_BREAKOUT = 0, // Beyond the breakout extreme
   SL_ATR      = 1  // ATR distance
};

enum ENUM_TP_MODE
{
   TP_POC         = 0, // Point of control
   TP_OPPOSITE_VA = 1, // Opposite value area edge
   TP_RR          = 2  // Multiple of SL distance (RR)
};

//--- Input Parameters
input group "=== Profile ==="
input int                 InpAnchorHour   = 1;           // Session anchor hour, server time (18:00 New York = 1 on GMT+2/+3 servers)
input int                 InpRows         = 60;          // Profile rows
input double              InpValueAreaPct = 70.0;        // Value area (% of profile volume)
input ENUM_APPLIED_VOLUME InpVolumeType   = VOLUME_TICK; // Volume source

input group "=== Signals ==="
input ENUM_VA_SOURCE InpSignalSource     = VA_PREVIOUS; // Value area used for signals
input int            InpMaxReversionBars = 10;          // Max bars after the breakout to allow the reclaim
input bool           InpTradeLongs       = true;        // Trade bullish reclaims
input bool           InpTradeShorts      = true;        // Trade bearish reclaims

input group "=== Stop Loss ==="
input ENUM_SL_MODE InpSLMode         = SL_BREAKOUT; // SL mode
input double       InpSLBufferPoints = 0;           // Buffer beyond the breakout extreme in points (SL_BREAKOUT)
input int          InpATRPeriod      = 14;          // ATR period (SL_ATR)
input double       InpATRMultiplier  = 1.5;         // ATR multiplier (SL_ATR)

input group "=== Take Profit ==="
input ENUM_TP_MODE InpTPMode     = TP_POC; // TP mode
input double       InpRRMultiple = 2.0;    // Reward:risk multiple (TP_RR)
input double       InpMinRR      = 0.0;    // Skip trades below this reward:risk (0 = off)

input group "=== Trade Management ==="
input double InpRiskPercent           = 0.5;   // Risk per trade (% of balance)
input bool   InpAllowConcurrentSetups = false; // Take new setups while a position is open
input bool   InpUseBreakEven          = false; // Move SL to entry after reaching trigger R
input double InpBreakEvenAtR          = 1.0;   // R multiple that triggers break-even
input bool   InpCloseAtNewSession     = false; // Close open positions when the next session starts

input group "=== EA Identity ==="
input int    InpMagicNumber = 707070; // Magic Number
input int    InpMaxSlippage = 30;     // Max slippage (points)
input string InpTradeComment = "VAR"; // Trade comment (direction and timeframe are appended)

//+------------------------------------------------------------------+
//| Breakout / reclaim state machine for one value area              |
//+------------------------------------------------------------------+
class CReclaimTracker
{
private:
   bool   m_bearActive, m_bullActive;
   bool   m_bearSlowing, m_bullSlowing;
   double m_lastBearVol, m_lastBullVol; // < 0 = none yet
   int    m_bearBars, m_bullBars;
   double m_bearLow, m_bullHigh;        // breakout extremes for the SL

   void ResetBear() { m_bearActive = false; m_bearSlowing = false; m_lastBearVol = -1.0; m_bearBars = 0; m_bearLow  = 0.0; }
   void ResetBull() { m_bullActive = false; m_bullSlowing = false; m_lastBullVol = -1.0; m_bullBars = 0; m_bullHigh = 0.0; }

public:
   CReclaimTracker() { Reset(); }
   void Reset() { ResetBear(); ResetBull(); }

   // +1 bullish reclaim, -1 bearish reclaim, 0 none. extreme = breakout extreme incl. this bar.
   int Update(const MqlRates &bar, double upVol, double downVol, bool bullEngulf, bool bearEngulf,
              double vah, double val, int maxBars, double &extreme)
   {
      if(bar.close < val)
      {
         ResetBull();
         if(!m_bearActive)
         {
            m_bearSlowing = false;
            m_lastBearVol = -1.0;
            m_bearBars    = 1;
            m_bearLow     = bar.low;
         }
         else
         {
            m_bearBars++;
            m_bearLow = MathMin(m_bearLow, bar.low);
         }
         m_bearActive = true;
         if(downVol > 0)
         {
            if(m_lastBearVol >= 0 && downVol < m_lastBearVol)
               m_bearSlowing = true;
            m_lastBearVol = downVol;
         }
         return 0;
      }

      if(bar.close > vah)
      {
         ResetBear();
         if(!m_bullActive)
         {
            m_bullSlowing = false;
            m_lastBullVol = -1.0;
            m_bullBars    = 1;
            m_bullHigh    = bar.high;
         }
         else
         {
            m_bullBars++;
            m_bullHigh = MathMax(m_bullHigh, bar.high);
         }
         m_bullActive = true;
         if(upVol > 0)
         {
            if(m_lastBullVol >= 0 && upVol < m_lastBullVol)
               m_bullSlowing = true;
            m_lastBullVol = upVol;
         }
         return 0;
      }

      // Close back inside the value area
      int signal = 0;
      if(bullEngulf && m_bearActive && m_bearBars <= maxBars && m_bearSlowing &&
         upVol > downVol && upVol > MathMax(m_lastBearVol, 0.0))
      {
         signal  = 1;
         extreme = MathMin(m_bearLow, bar.low);
      }
      else if(bearEngulf && m_bullActive && m_bullBars <= maxBars && m_bullSlowing &&
              downVol > upVol && downVol > MathMax(m_lastBullVol, 0.0))
      {
         signal  = -1;
         extreme = MathMax(m_bullHigh, bar.high);
      }
      Reset();
      return signal;
   }
};

//--- Global Objects
CTrade          trade;
CReclaimTracker g_prevTracker;
CReclaimTracker g_curTracker;
int             g_atrHandle = INVALID_HANDLE;
double          g_tickSize  = 0.0;

//--- Current session bars (profile input)
datetime g_activeAnchor = 0;
double   g_sesHigh[];
double   g_sesLow[];
double   g_sesVol[];
int      g_sesCount = 0;

//--- Completed previous session value area
bool   g_hasPrevVA = false;
double g_prevVAH = 0.0, g_prevVAL = 0.0, g_prevPOC = 0.0;

//--- Bar bookkeeping
MqlRates g_lastBar;
bool     g_hasLastBar      = false;
datetime g_lastProcessed   = 0;
datetime g_lastBarTime     = 0;
datetime g_lastCloseAnchor = 0;

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   if(PeriodSeconds() >= 86400)
   {
      Print("Use an intraday timeframe; the profile is anchored once per day.");
      return(INIT_PARAMETERS_INCORRECT);
   }
   if(InpAnchorHour < 0 || InpAnchorHour > 23 || InpRows < 1 ||
      InpValueAreaPct <= 0.0 || InpValueAreaPct > 100.0 || InpMaxReversionBars < 1)
   {
      Print("Invalid profile / signal inputs.");
      return(INIT_PARAMETERS_INCORRECT);
   }
   if(InpRiskPercent <= 0.0)
   {
      Print("InpRiskPercent must be > 0");
      return(INIT_PARAMETERS_INCORRECT);
   }
   if(InpTPMode == TP_RR && InpRRMultiple <= 0.0)
   {
      Print("InpRRMultiple must be > 0");
      return(INIT_PARAMETERS_INCORRECT);
   }

   if(InpSLMode == SL_ATR)
   {
      if(InpATRPeriod <= 0 || InpATRMultiplier <= 0.0)
      {
         Print("InpATRPeriod and InpATRMultiplier must be > 0");
         return(INIT_PARAMETERS_INCORRECT);
      }
      g_atrHandle = iATR(_Symbol, _Period, InpATRPeriod);
      if(g_atrHandle == INVALID_HANDLE)
      {
         Print("Failed to create ATR handle.");
         return(INIT_FAILED);
      }
   }

   g_tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(g_tickSize <= 0.0)
      g_tickSize = _Point;

   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpMaxSlippage);
   trade.SetTypeFillingBySymbol(_Symbol);

   Print("Value Area Reversion EA initialized. Risk=", InpRiskPercent,
         "% | Source=", EnumToString(InpSignalSource),
         " | SL=", EnumToString(InpSLMode), " | TP=", EnumToString(InpTPMode),
         " | Magic=", InpMagicNumber);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(g_atrHandle != INVALID_HANDLE)
      IndicatorRelease(g_atrHandle);
   Print("Value Area Reversion EA removed. Reason: ", reason);
}

//+------------------------------------------------------------------+
//| Most recent session anchor at or before t (server time)          |
//+------------------------------------------------------------------+
datetime AnchorFor(datetime t)
{
   datetime anchor = (datetime)((long)t / 86400 * 86400 + InpAnchorHour * 3600);
   if(t < anchor)
      anchor -= 86400;
   return anchor;
}

//+------------------------------------------------------------------+
//| Volume profile of the current session bars                       |
//+------------------------------------------------------------------+
bool ComputeValueArea(double &vah, double &val, double &poc)
{
   if(g_sesCount <= 0)
      return false;

   double rangeLow  = g_sesLow[0];
   double rangeHigh = g_sesHigh[0];
   for(int i = 1; i < g_sesCount; i++)
   {
      rangeLow  = MathMin(rangeLow,  g_sesLow[i]);
      rangeHigh = MathMax(rangeHigh, g_sesHigh[i]);
   }
   double step = MathMax((rangeHigh - rangeLow) / InpRows, g_tickSize);

   double bins[];
   ArrayResize(bins, InpRows);
   ArrayInitialize(bins, 0.0);
   for(int i = 0; i < g_sesCount; i++)
   {
      if(g_sesVol[i] <= 0)
         continue;
      int first = (int)MathFloor((g_sesLow[i]  - rangeLow) / step);
      int last  = (int)MathFloor((g_sesHigh[i] - rangeLow) / step);
      first = MathMax(0, MathMin(InpRows - 1, first));
      last  = MathMax(0, MathMin(InpRows - 1, last));
      double perBin = g_sesVol[i] / (last - first + 1);
      for(int b = first; b <= last; b++)
         bins[b] += perBin;
   }

   double total = 0.0, maxVol = 0.0;
   int    pocIdx = 0;
   for(int b = 0; b < InpRows; b++)
   {
      total += bins[b];
      if(bins[b] > maxVol)
      {
         maxVol = bins[b];
         pocIdx = b;
      }
   }
   if(total <= 0.0)
      return false;

   // Same expansion as the indicator: step n compares the rows n below and n above the POC
   double target = total * InpValueAreaPct / 100.0;
   double acc    = maxVol;
   int    lowIdx = pocIdx, highIdx = pocIdx;
   for(int n = 1; n <= InpRows && acc < target; n++)
   {
      int    lo    = pocIdx - n;
      int    hi    = pocIdx + n;
      bool   canLo = lo >= 0;
      bool   canHi = hi < InpRows;
      double loVol = canLo ? bins[lo] : 0.0;
      double hiVol = canHi ? bins[hi] : 0.0;
      if(canLo && (!canHi || loVol >= hiVol))
      {
         acc   += loVol;
         lowIdx = lo;
      }
      else if(canHi)
      {
         acc    += hiVol;
         highIdx = hi;
      }
   }

   val = rangeLow + lowIdx * step;
   vah = rangeLow + (highIdx + 1) * step;
   poc = rangeLow + (pocIdx + 0.5) * step;
   return true;
}

//+------------------------------------------------------------------+
//| Calculate lot size for the risk % and SL distance                |
//+------------------------------------------------------------------+
double CalcLotSize(double entryPrice, double slPrice)
{
   double slDistance = MathAbs(entryPrice - slPrice);
   double tickValue  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(slDistance <= 0.0 || tickValue <= 0.0)
      return 0.0;

   double riskMoney  = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
   double lossPerLot = (slDistance / g_tickSize) * tickValue;
   double lots       = riskMoney / lossPerLot;

   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   int    lotDigits = 2;
   if(lotStep > 0.0)
   {
      lots      = MathFloor(lots / lotStep) * lotStep;
      lotDigits = (int)MathMax(0, MathCeil(-MathLog10(lotStep)));
   }

   if(lots < minLot)
   {
      Print("Trade skipped: risk ", InpRiskPercent, "% is below the minimum lot size.");
      return 0.0;
   }
   return NormalizeDouble(MathMin(lots, maxLot), lotDigits);
}

//+------------------------------------------------------------------+
//| Position helpers                                                 |
//+------------------------------------------------------------------+
bool IsOwnPosition(ulong ticket)
{
   return ticket != 0 &&
          PositionGetString(POSITION_SYMBOL) == _Symbol &&
          PositionGetInteger(POSITION_MAGIC) == InpMagicNumber;
}

bool HasOpenPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
      if(IsOwnPosition(PositionGetTicket(i)))
         return true;
   return false;
}

void CloseAllPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(IsOwnPosition(ticket) && trade.PositionClose(ticket))
         Print("Session end: closed #", ticket);
   }
}

//+------------------------------------------------------------------+
//| Move SL to entry once price has moved InpBreakEvenAtR * risk     |
//+------------------------------------------------------------------+
void ManageBreakEven()
{
   double bid        = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask        = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double stopsLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!IsOwnPosition(ticket))
         continue;

      double entry = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl    = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      if(sl == 0)
         continue;

      double beSL  = NormalizeDouble(entry, _Digits);
      bool   isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);

      if(isBuy)
      {
         if(sl >= beSL) continue;
         double risk = entry - sl;
         if(bid - entry >= risk * InpBreakEvenAtR && bid - beSL > stopsLevel)
            if(trade.PositionModify(ticket, beSL, tp))
               Print("Break-even: BUY #", ticket, " SL moved to ", beSL);
      }
      else
      {
         if(sl <= beSL) continue;
         double risk = sl - entry;
         if(entry - ask >= risk * InpBreakEvenAtR && beSL - ask > stopsLevel)
            if(trade.PositionModify(ticket, beSL, tp))
               Print("Break-even: SELL #", ticket, " SL moved to ", beSL);
      }
   }
}

//+------------------------------------------------------------------+
//| SL / TP on the correct side and outside the stops level          |
//+------------------------------------------------------------------+
bool StopsAreValid(bool isBuy, double entry, double sl, double tp)
{
   double minDist = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   if(isBuy)
      return sl < entry && tp > entry && entry - sl >= minDist && tp - entry >= minDist;
   return sl > entry && tp < entry && sl - entry >= minDist && entry - tp >= minDist;
}

//+------------------------------------------------------------------+
//| Open a market trade for a reclaim signal                         |
//+------------------------------------------------------------------+
void ExecuteSignal(bool isBuy, double extreme, double vah, double val, double poc)
{
   if(isBuy ? !InpTradeLongs : !InpTradeShorts)
      return;
   if(!InpAllowConcurrentSetups && HasOpenPosition())
      return;

   double entry = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
                        : SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double sl;
   if(InpSLMode == SL_ATR)
   {
      double atr[1];
      if(CopyBuffer(g_atrHandle, 0, 1, 1, atr) < 1)
      {
         Print("Trade skipped: ATR not available.");
         return;
      }
      sl = isBuy ? entry - atr[0] * InpATRMultiplier : entry + atr[0] * InpATRMultiplier;
   }
   else
      sl = isBuy ? extreme - InpSLBufferPoints * _Point : extreme + InpSLBufferPoints * _Point;

   double tp;
   switch(InpTPMode)
   {
      case TP_POC:         tp = poc;                break;
      case TP_OPPOSITE_VA: tp = isBuy ? vah : val;  break;
      default:             tp = isBuy ? entry + MathAbs(entry - sl) * InpRRMultiple
                                      : entry - MathAbs(entry - sl) * InpRRMultiple;
   }
   sl = NormalizeDouble(sl, _Digits);
   tp = NormalizeDouble(tp, _Digits);

   if(!StopsAreValid(isBuy, entry, sl, tp))
   {
      Print((isBuy ? "Long" : "Short"), " skipped: invalid stops. entry=", entry, " sl=", sl, " tp=", tp);
      return;
   }

   double rr = MathAbs(tp - entry) / MathAbs(entry - sl);
   if(InpMinRR > 0.0 && rr < InpMinRR)
   {
      Print((isBuy ? "Long" : "Short"), " skipped: R:R ", DoubleToString(rr, 2), " < ", InpMinRR);
      return;
   }

   double lots = CalcLotSize(entry, sl);
   if(lots <= 0.0)
      return;

   string comment = InpTradeComment + (isBuy ? " Long" : " Short") + "_" + StringSubstr(EnumToString((ENUM_TIMEFRAMES)_Period), 7);
   bool ok = isBuy ? trade.Buy (lots, _Symbol, entry, sl, tp, comment)
                   : trade.Sell(lots, _Symbol, entry, sl, tp, comment);
   if(ok)
      Print((isBuy ? "BUY " : "SELL "), lots, " lots | entry=", entry, " SL=", sl, " TP=", tp,
            " | R:R=", DoubleToString(rr, 2), " | VAH=", vah, " VAL=", val, " POC=", poc);
   else
      Print("Order failed: ", trade.ResultRetcode(), " - ", trade.ResultRetcodeDescription());
}

//+------------------------------------------------------------------+
//| Process one closed bar; trades only if live                      |
//+------------------------------------------------------------------+
void ProcessBar(const MqlRates &bar, bool live)
{
   datetime anchor = AnchorFor(bar.time);
   if(anchor > g_activeAnchor)
   {
      if(g_sesCount > 0)
         g_hasPrevVA = ComputeValueArea(g_prevVAH, g_prevVAL, g_prevPOC);

      // Bars opening long after the anchor (e.g. before Monday's anchor) belong to the next session
      if(bar.time - anchor > 12 * 3600)
         anchor += 86400;

      g_activeAnchor = anchor;
      g_sesCount     = 0;
      g_prevTracker.Reset();
      g_curTracker.Reset();
   }

   double vol = (InpVolumeType == VOLUME_REAL) ? (double)bar.real_volume : (double)bar.tick_volume;
   ArrayResize(g_sesHigh, g_sesCount + 1, 2048);
   ArrayResize(g_sesLow,  g_sesCount + 1, 2048);
   ArrayResize(g_sesVol,  g_sesCount + 1, 2048);
   g_sesHigh[g_sesCount] = bar.high;
   g_sesLow [g_sesCount] = bar.low;
   g_sesVol [g_sesCount] = vol;
   g_sesCount++;

   double upVol   = bar.close >= bar.open ? vol : 0.0;
   double downVol = bar.close <  bar.open ? vol : 0.0;
   bool bullEngulf = g_hasLastBar && bar.close > bar.open && g_lastBar.close < g_lastBar.open &&
                     bar.open <= g_lastBar.close && bar.close >= g_lastBar.open;
   bool bearEngulf = g_hasLastBar && bar.close < bar.open && g_lastBar.close > g_lastBar.open &&
                     bar.open >= g_lastBar.close && bar.close <= g_lastBar.open;
   g_lastBar    = bar;
   g_hasLastBar = true;

   double curVAH = 0.0, curVAL = 0.0, curPOC = 0.0;
   bool   hasCurVA = ComputeValueArea(curVAH, curVAL, curPOC);

   double prevExtreme = 0.0, curExtreme = 0.0;
   int prevSignal = g_hasPrevVA ? g_prevTracker.Update(bar, upVol, downVol, bullEngulf, bearEngulf,
                                                       g_prevVAH, g_prevVAL, InpMaxReversionBars, prevExtreme) : 0;
   int curSignal  = hasCurVA    ? g_curTracker.Update(bar, upVol, downVol, bullEngulf, bearEngulf,
                                                      curVAH, curVAL, InpMaxReversionBars, curExtreme) : 0;

   if(!live)
      return;

   if(InpSignalSource != VA_CURRENT && prevSignal != 0)
      ExecuteSignal(prevSignal > 0, prevExtreme, g_prevVAH, g_prevVAL, g_prevPOC);
   else if(InpSignalSource != VA_PREVIOUS && curSignal != 0)
      ExecuteSignal(curSignal > 0, curExtreme, curVAH, curVAL, curPOC);
}

//+------------------------------------------------------------------+
//| Expert tick                                                      |
//+------------------------------------------------------------------+
void OnTick()
{
   if(InpUseBreakEven)
      ManageBreakEven();

   datetime t0 = iTime(_Symbol, _Period, 0);
   if(t0 == 0 || t0 == g_lastBarTime)
      return;

   datetime newAnchor = AnchorFor(t0);
   if(InpCloseAtNewSession && g_activeAnchor > 0 && newAnchor > g_activeAnchor && newAnchor != g_lastCloseAnchor)
   {
      CloseAllPositions();
      g_lastCloseAnchor = newAnchor;
   }

   // First run replays enough history to rebuild the previous and current session
   bool live  = g_lastProcessed > 0;
   int  count = live ? 100 : 5 * 86400 / PeriodSeconds() + 1;
   MqlRates rates[];
   int n = CopyRates(_Symbol, _Period, 1, count, rates);
   if(n <= 0)
      return;
   g_lastBarTime = t0;

   for(int i = 0; i < n; i++)
   {
      if(rates[i].time <= g_lastProcessed)
         continue;
      ProcessBar(rates[i], live && i == n - 1);
      g_lastProcessed = rates[i].time;
   }
}
//+------------------------------------------------------------------+
