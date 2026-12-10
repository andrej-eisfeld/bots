#property strict
#property version   "1.22"
#property description "XAUUSD swing breakout EA with four independent entry modules."

enum SizeMode { FIXED_LOT, PERCENT_RISK, LOT_PER_BALANCE };
enum TradeSide { BOTH_SIDES, LONG_ONLY, SHORT_ONLY };
enum LotReduction { FULL_SIZE, REDUCE_25_PERCENT, REDUCE_50_PERCENT };
enum ModuleAProfile { A_CUSTOM = 0, A_FIXED_ENTRY = 1, A_TUNED_ENTRY = 2 };

input group "Betrieb und Positionsgroesse"
input bool          AllowRealAccount = false;
input int           MagicBase = 6120800;           // MagicBase + 1 bis + 4
input double        FixedLot = 0.01;               // Basis fuer Fixed Lot und Lot pro Kontostand
input double        RiskPercent = 0.25;            // % Eigenkapital pro Order im Prozent-Modus
input double        BalancePerBaseLot = 1000.0;    // Kontowaehrung pro Basislot
input LotReduction  LotScale = FULL_SIZE;
input int           CloseDeviationPoints = 30;

input group "Handelsschutz"
input double        DailyLossPercent = 4.0;        // 0 deaktiviert das Tageslimit
input bool          CloseOnDailyLoss = true;
input double        MaxSpreadCD = 0.80;            // C und D: USD pro Unze, 0 deaktiviert
input int           FridayBufferMinutes = 30;      // Vor Handelsschluss des Brokers
input bool          VirtualTrailing = true;
input bool          ShowStatus = true;

input group "A - Kurzfristige H1-Swings"
input bool          EnableA = true;
input TradeSide     A_Direction = BOTH_SIDES;
input SizeMode      A_Size = LOT_PER_BALANCE;
input ModuleAProfile A_Profile = A_TUNED_ENTRY;

input group "A - Fixed Entry, Trailing-Kalibrierung"
input double        A_LongTrailStart = 0.90;       // USD je Unze, Startwert fuer den Abgleich
input double        A_LongTrailDistance = 1.10;
input double        A_LongTrailStep = 0.25;
input double        A_ShortTrailStart = 1.60;
input double        A_ShortTrailDistance = 1.50;
input double        A_ShortTrailStep = 0.25;

input group "A - Optimierter Fixed Entry"
input bool          A_OneEntryPerSwing = false;
input bool          A_OnePendingPerSide = false;
input double        A_FixedEntryOffset = -1.0;    // USD je Unze, -1 fuer profilabhaengige Werte
input int           A_PendingLifetimeHours = 0;    // 0: bis Ausfuehrung oder Freitag
input bool          A_ServerFridayExpiry = true;  // Ablaufzeit beim Broker hinterlegen
input double        A_ShortStopDistance = 5.25;    // USD je Unze
input double        A_TrailStartScale = 1.0;       // Multiplikator fuer beide Richtungen
input double        A_TrailDistanceScale = 1.60;

input group "A - Benutzerdefinierte Swing-Werte"
input int           A_Lookback = 72;
input int           A_PivotWidth = 2;              // Geschlossene H1-Kerzen je Seite
input double        A_EntryOffset = 0.20;          // Abstand zur Swing-Marke in USD
input double        A_Stop = 9.00;
input double        A_Target = 15.00;
input double        A_TrailStart = 1.50;
input double        A_TrailDistance = 1.00;
input double        A_TrailStep = 0.25;
input int           A_OrderHours = 18;

input group "B - Session mit doppelter M15-Bestaetigung"
input bool          EnableB = false;
input TradeSide     B_Direction = BOTH_SIDES;
input SizeMode      B_Size = LOT_PER_BALANCE;
input string        B_SessionStart = "01:15";       // Brokerzeit
input string        B_SessionEnd = "22:15";         // Brokerzeit
input int           B_CooldownMinutes = 15;
input int           B_Lookback = 96;
input int           B_PivotWidth = 3;
input double        B_EntryOffset = 0.22;
input double        B_Stop = 9.00;
input double        B_Target = 15.00;
input double        B_TrailStart = 1.70;
input double        B_TrailDistance = 1.15;
input double        B_TrailStep = 0.25;
input int           B_OrderHours = 12;

input group "C - Mittlere H1-Swings, Scan auf M15"
input bool          EnableC = false;
input TradeSide     C_Direction = BOTH_SIDES;
input SizeMode      C_Size = LOT_PER_BALANCE;
input int           C_Lookback = 200;
input int           C_PivotWidth = 4;
input double        C_EntryOffset = 0.28;
input double        C_Stop = 12.00;
input double        C_Target = 18.00;
input double        C_TrailStart = 2.00;
input double        C_TrailDistance = 1.40;
input double        C_TrailStep = 0.30;
input int           C_OrderHours = 24;

input group "D - Grosse H1-Swings"
input bool          EnableD = false;
input TradeSide     D_Direction = BOTH_SIDES;
input SizeMode      D_Size = LOT_PER_BALANCE;
input int           D_Lookback = 360;
input int           D_PivotWidth = 8;
input double        D_EntryOffset = 0.35;
input double        D_Stop = 15.00;
input double        D_Target = 25.00;
input double        D_TrailStart = 2.50;
input double        D_TrailDistance = 1.80;
input double        D_TrailStep = 0.35;
input int           D_OrderHours = 48;

const int ENGINE_COUNT = 4;
const int SESSION_ENGINE = 1;
const int FIXED_A_FRIDAY = 22 * 3600;
const string ORDER_PREFIX = "GSB:";

struct SideRules
{
   double offset, stop, target, trailStart, trailDistance, trailStep;
};

struct Engine
{
   bool enabled, fixedEntryA, oneEntryPerSwing;
   TradeSide direction;
   SizeMode sizing;
   ENUM_TIMEFRAMES scan;
   int lookback, priorBars, laterBars, orderHours, limit;
   SideRules sides[2];
   datetime lastScan;
   datetime previousBuyPivot, previousSellPivot, previousConfirmationScan;
};

struct Book
{
   int positions, longPositions, shortPositions, buys, sells;
   double closestBuy, closestSell;
};

struct Swing
{
   datetime time;
   double entry;
};

struct TrailingState
{
   ulong identifier;
   double virtualStop;
   datetime retryAfter;
};

Engine engines[4];
TrailingState trailing[];
long consumed[];
int historyBars, sessionStart, sessionEnd, fridayCutoff;
double priceTick, pricePoint, volumeMin, volumeMax, volumeStep;
int priceDigits;
bool testing, historyReady, dayLocked, showPanel, instanceAcquired;
datetime lastBExit, dayStart, nextDayRead, nextBookRead, nextLog;
double openingBalance;
string storageKey, instanceKey;

void ConfigureSide(SideRules &rules, const double offset, const double stop, const double target,
                   const double trailStart, const double trailDistance, const double trailStep)
{
   rules.offset = offset;
   rules.stop = stop;
   rules.target = target;
   rules.trailStart = trailStart;
   rules.trailDistance = trailDistance;
   rules.trailStep = trailStep;
}

void Configure(const int i, const bool enabled, const TradeSide direction,
               const SizeMode sizing, const ENUM_TIMEFRAMES scan, const int lookback,
               const int width, const int orderHours, const int limit, const double offset,
               const double stop, const double target, const double trailStart,
               const double trailDistance, const double trailStep)
{
   engines[i].enabled = enabled;
   engines[i].direction = direction;
   engines[i].sizing = sizing;
   engines[i].scan = scan;
   engines[i].lookback = lookback;
   engines[i].priorBars = width;
   engines[i].laterBars = width;
   engines[i].orderHours = orderHours;
   engines[i].limit = limit;
   engines[i].fixedEntryA = false;
   engines[i].oneEntryPerSwing = true;
   ConfigureSide(engines[i].sides[0], offset, stop, target, trailStart, trailDistance, trailStep);
   engines[i].sides[1] = engines[i].sides[0];
}

void ConfigureFixedA()
{
   // Entry and protective distances are from the published v3.80 order analysis.
   bool tuned = A_Profile == A_TUNED_ENTRY;
   engines[0].fixedEntryA = true;
   engines[0].oneEntryPerSwing = tuned && A_OneEntryPerSwing;
   engines[0].lookback = 50;
   engines[0].priorBars = 10;
   engines[0].laterBars = 7;
   engines[0].orderHours = tuned ? A_PendingLifetimeHours : 0;
   double startScale = tuned ? A_TrailStartScale : 1.0;
   double distanceScale = tuned ? A_TrailDistanceScale : 1.0;
   double shortStop = tuned ? A_ShortStopDistance : 8.25;
   double longOffset = 2.70;
   double shortOffset = 2.40;
   if(tuned && A_FixedEntryOffset >= 0)
      longOffset = shortOffset = A_FixedEntryOffset;
   ConfigureSide(engines[0].sides[0], longOffset, 3.00, 11.00,
                 A_LongTrailStart * startScale, A_LongTrailDistance * distanceScale, A_LongTrailStep);
   ConfigureSide(engines[0].sides[1], shortOffset, shortStop, 20.00,
                 A_ShortTrailStart * startScale, A_ShortTrailDistance * distanceScale, A_ShortTrailStep);
}

bool ValidSide(const SideRules &rules)
{
   return rules.offset >= 0 && rules.stop >= priceTick && rules.target >= priceTick &&
          rules.trailStart >= 0 && rules.trailDistance >= priceTick && rules.trailStep >= priceTick;
}

int ReadClock(const string value)
{
   if(StringLen(value) != 5 || StringGetCharacter(value, 2) != ':')
      return -1;
   for(int i = 0; i < 5; i++)
   {
      ushort c = StringGetCharacter(value, i);
      if(i != 2 && (c < '0' || c > '9'))
         return -1;
   }
   int hours = (int)StringToInteger(StringSubstr(value, 0, 2));
   int minutes = (int)StringToInteger(StringSubstr(value, 3, 2));
   if(hours > 23 || minutes > 59)
      return -1;
   return hours * 3600 + minutes * 60;
}

int FridayCutoff()
{
   int closeTime = 0;
   datetime from, until;
   for(uint i = 0; i < 24 && SymbolInfoSessionTrade(_Symbol, FRIDAY, i, from, until); i++)
   {
      int end = (int)until;
      if(end <= (int)from)
         end += 86400;
      closeTime = (int)MathMax(closeTime, MathMin(end, 86400));
   }
   // 22:00 server time when no Friday schedule is published.
   if(closeTime == 0)
      return 22 * 3600;
   return (int)MathMax(0, closeTime - 60 * FridayBufferMinutes);
}

int OnInit()
{
   testing = MQLInfoInteger(MQL_TESTER) != 0;
   showPanel = ShowStatus && (!testing || MQLInfoInteger(MQL_VISUAL_MODE));
   if(!testing && !AllowRealAccount && AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO)
   {
      Print("GoldSwingBreakout: Standardbetrieb ist Strategietester oder Demokonto.");
      return INIT_FAILED;
   }
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
   {
      Print("GoldSwingBreakout: Ein Hedging-Konto ist fuer unabhaengige Positionen erforderlich.");
      return INIT_FAILED;
   }
   if(SymbolInfoString(_Symbol, SYMBOL_CURRENCY_BASE) != "XAU" ||
      SymbolInfoString(_Symbol, SYMBOL_CURRENCY_PROFIT) != "USD")
   {
      Print("GoldSwingBreakout: Bitte Gold gegen USD (z. B. XAUUSD) auswaehlen.");
      return INIT_FAILED;
   }

   Configure(0, EnableA, A_Direction, A_Size, PERIOD_H1, A_Lookback, A_PivotWidth, A_OrderHours,
             5, A_EntryOffset, A_Stop, A_Target, A_TrailStart, A_TrailDistance, A_TrailStep);
   if(A_Profile != A_CUSTOM)
      ConfigureFixedA();
   Configure(1, EnableB, B_Direction, B_Size, PERIOD_M15, B_Lookback, B_PivotWidth, B_OrderHours,
             3, B_EntryOffset, B_Stop, B_Target, B_TrailStart, B_TrailDistance, B_TrailStep);
   Configure(2, EnableC, C_Direction, C_Size, PERIOD_M15, C_Lookback, C_PivotWidth, C_OrderHours,
             3, C_EntryOffset, C_Stop, C_Target, C_TrailStart, C_TrailDistance, C_TrailStep);
   Configure(3, EnableD, D_Direction, D_Size, PERIOD_H1, D_Lookback, D_PivotWidth, D_OrderHours,
             3, D_EntryOffset, D_Stop, D_Target, D_TrailStart, D_TrailDistance, D_TrailStep);

   priceTick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   pricePoint = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   priceDigits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   volumeMin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   volumeMax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   volumeStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(priceTick <= 0 || pricePoint <= 0 || volumeMin <= 0 || volumeMax < volumeMin || volumeStep <= 0)
      return INIT_FAILED;

   sessionStart = ReadClock(B_SessionStart);
   sessionEnd = ReadClock(B_SessionEnd);
   if(MagicBase <= 0 || MagicBase > 2000000000 || FixedLot <= 0 || RiskPercent <= 0 ||
      RiskPercent > 100 || BalancePerBaseLot <= 0 || CloseDeviationPoints < 0 ||
      DailyLossPercent < 0 || DailyLossPercent > 100 || MaxSpreadCD < 0 ||
      FridayBufferMinutes < 0 || FridayBufferMinutes > 720 ||
      B_CooldownMinutes < 0 || B_CooldownMinutes > 1440 ||
      sessionStart < 0 || sessionEnd <= sessionStart ||
      (A_Profile == A_TUNED_ENTRY && (!MathIsValidNumber(A_FixedEntryOffset) ||
                                     (A_FixedEntryOffset < 0 && A_FixedEntryOffset != -1.0))))
   {
      Print("GoldSwingBreakout: Betriebs-, Schutz- oder Session-Parameter ungueltig.");
      return INIT_PARAMETERS_INCORRECT;
   }

   for(int i = 0; i < ENGINE_COUNT; i++)
   {
      Engine e = engines[i];
      if(e.priorBars < 1 || e.priorBars > 40 || e.laterBars < 1 || e.laterBars > 40 ||
         e.lookback <= e.laterBars || e.lookback > 600 ||
         e.orderHours < (e.fixedEntryA ? 0 : 1) || e.orderHours > 120 ||
         !ValidSide(e.sides[0]) || !ValidSide(e.sides[1]))
      {
         PrintFormat("GoldSwingBreakout: Parameter von Modul %s ungueltig.", EngineName(i));
         return INIT_PARAMETERS_INCORRECT;
      }
      if(e.enabled)
         historyBars = (int)MathMax(historyBars, e.lookback + e.priorBars + 1);
   }
   fridayCutoff = FridayCutoff();
   uint symbolHash = 2166136261;
   for(int i = 0; i < StringLen(_Symbol); i++)
      symbolHash = (symbolHash ^ StringGetCharacter(_Symbol, i)) * 16777619;
   storageKey = StringFormat("GSB.%I64d.%08X.%d.", AccountInfoInteger(ACCOUNT_LOGIN), symbolHash, MagicBase);
   instanceKey = storageKey + "instance";
   if(!testing)
   {
      if(!GlobalVariableCheck(instanceKey))
         GlobalVariableTemp(instanceKey);
      instanceAcquired = GlobalVariableSetOnCondition(instanceKey, 1, 0);
      if(!instanceAcquired)
      {
         Print("GoldSwingBreakout: Symbol und MagicBase werden bereits von einer Instanz verwendet.");
         return INIT_FAILED;
      }
   }
   // Do not share tester state with another run or a connected account.
   if(showPanel)
      Comment("Gold Swing Breakout  |  Initialisierung");
   PrintFormat("GoldSwingBreakout 1.22: %s %s, A=%d (%s), B=%d C=%d D=%d",
               testing ? "Tester" : (AllowRealAccount ? "Terminal" : "Demo"),
               _Symbol, EnableA, EnumToString(A_Profile),
               EnableB, EnableC, EnableD);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(instanceAcquired)
      GlobalVariableSetOnCondition(instanceKey, 0, 1);
   if(showPanel)
      Comment("");
}

string EngineName(const int index)
{
   return StringSubstr("ABCD", index, 1);
}

ulong Magic(const int engine)
{
   return (ulong)(MagicBase + 1 + engine);
}

int OwnedEngine(const string symbol, const long magic)
{
   if(symbol != _Symbol || magic <= MagicBase || magic > MagicBase + ENGINE_COUNT)
      return -1;
   return (int)(magic - MagicBase - 1);
}

long PivotKey(const int engine, const bool buy, const datetime pivot)
{
   return (long)pivot * 8 + engine * 2 + (buy ? 0 : 1);
}

bool WasTraded(const long key)
{
   for(int i = ArraySize(consumed) - 1; i >= 0; i--)
      if(consumed[i] == key)
         return true;
   return false;
}

void RememberEntry(const int engine, const ENUM_ORDER_TYPE type, const string comment)
{
   if(!engines[engine].oneEntryPerSwing ||
      (type != ORDER_TYPE_BUY_STOP && type != ORDER_TYPE_SELL_STOP) ||
      StringFind(comment, ORDER_PREFIX) != 0)
      return;
   datetime pivot = (datetime)StringToInteger(StringSubstr(comment, StringLen(ORDER_PREFIX)));
   if(pivot <= 0)
      return;
   long key = PivotKey(engine, type == ORDER_TYPE_BUY_STOP, pivot);
   if(!WasTraded(key))
   {
      int index = ArraySize(consumed);
      if(ArrayResize(consumed, index + 1, 64) >= 0)
         consumed[index] = key;
   }
}

bool RestoreHistory(const datetime now)
{
   if(!HistorySelect(now - 45 * 86400, now))
      return false;
   for(int i = 0; i < HistoryOrdersTotal(); i++)
   {
      ulong order = HistoryOrderGetTicket(i);
      int engine = OwnedEngine(HistoryOrderGetString(order, ORDER_SYMBOL),
                              HistoryOrderGetInteger(order, ORDER_MAGIC));
      ENUM_ORDER_STATE state = (ENUM_ORDER_STATE)HistoryOrderGetInteger(order, ORDER_STATE);
      if(engine >= 0 && (state == ORDER_STATE_FILLED || state == ORDER_STATE_PARTIAL ||
         HistoryOrderGetDouble(order, ORDER_VOLUME_CURRENT) < HistoryOrderGetDouble(order, ORDER_VOLUME_INITIAL)))
         RememberEntry(engine, (ENUM_ORDER_TYPE)HistoryOrderGetInteger(order, ORDER_TYPE),
                       HistoryOrderGetString(order, ORDER_COMMENT));
   }
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
   {
      ulong deal = HistoryDealGetTicket(i);
      if(OwnedEngine(HistoryDealGetString(deal, DEAL_SYMBOL), HistoryDealGetInteger(deal, DEAL_MAGIC)) == SESSION_ENGINE &&
         HistoryDealGetInteger(deal, DEAL_ENTRY) == DEAL_ENTRY_OUT)
      {
         lastBExit = (datetime)HistoryDealGetInteger(deal, DEAL_TIME);
         break;
      }
   }
   return true;
}

void OnTradeTransaction(const MqlTradeTransaction &event, const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   if(event.type != TRADE_TRANSACTION_DEAL_ADD || !HistoryDealSelect(event.deal))
      return;
   int engine = OwnedEngine(HistoryDealGetString(event.deal, DEAL_SYMBOL),
                           HistoryDealGetInteger(event.deal, DEAL_MAGIC));
   if(engine < 0)
      return;
   long entry = HistoryDealGetInteger(event.deal, DEAL_ENTRY);
   if(engine == SESSION_ENGINE && entry == DEAL_ENTRY_OUT)
      lastBExit = (datetime)HistoryDealGetInteger(event.deal, DEAL_TIME);
   if(entry != DEAL_ENTRY_IN)
      return;

   ulong order = (ulong)HistoryDealGetInteger(event.deal, DEAL_ORDER);
   if(OrderSelect(order))
      RememberEntry(engine, (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE), OrderGetString(ORDER_COMMENT));
   else if(HistoryOrderSelect(order))
      RememberEntry(engine, (ENUM_ORDER_TYPE)HistoryOrderGetInteger(order, ORDER_TYPE),
                    HistoryOrderGetString(order, ORDER_COMMENT));
}

void RefreshDay(const datetime now)
{
   datetime currentDay = now - now % 86400;
   if(dayStart != currentDay)
   {
      dayStart = currentDay;
      openingBalance = 0;
      nextDayRead = 0;
      dayLocked = !testing && GlobalVariableCheck(storageKey + "day") &&
                  (datetime)GlobalVariableGet(storageKey + "day") == dayStart;
      int count = 0;
      for(int i = 0; i < ArraySize(consumed); i++)
      {
         if(consumed[i] / 8 >= (long)dayStart - 45 * 86400)
            consumed[count++] = consumed[i];
      }
      ArrayResize(consumed, count, 64);
   }
   if(DailyLossPercent == 0)
   {
      dayLocked = false;
      return;
   }
   if(dayLocked)
      return;
   if(openingBalance <= 0 && now >= nextDayRead)
   {
      nextDayRead = now + 30;
      if(HistorySelect(dayStart, now))
      {
         openingBalance = AccountInfoDouble(ACCOUNT_BALANCE);
         for(int i = 0; i < HistoryDealsTotal(); i++)
         {
            ulong t = HistoryDealGetTicket(i);
            if(HistoryDealGetInteger(t, DEAL_TYPE) == DEAL_TYPE_CREDIT)
               continue;
            openingBalance -= HistoryDealGetDouble(t, DEAL_PROFIT) + HistoryDealGetDouble(t, DEAL_SWAP)
                            + HistoryDealGetDouble(t, DEAL_COMMISSION) + HistoryDealGetDouble(t, DEAL_FEE);
         }
      }
   }
   if(openingBalance > 0 && AccountInfoDouble(ACCOUNT_EQUITY) <=
      openingBalance * (1.0 - DailyLossPercent / 100.0))
   {
      dayLocked = true;
      if(!testing)
         GlobalVariableSet(storageKey + "day", (double)dayStart);
      PrintFormat("GoldSwingBreakout: Tagesverlustlimit erreicht (Startsaldo %.2f).", openingBalance);
   }
}

double OnPriceGrid(const double price, const bool roundUp)
{
   double steps = price / priceTick;
   return NormalizeDouble((roundUp ? MathCeil(steps - 1e-8) : MathFloor(steps + 1e-8)) *
                          priceTick, priceDigits);
}

double BrokerDistance(const ENUM_SYMBOL_INFO_INTEGER property)
{
   return SymbolInfoInteger(_Symbol, property) * pricePoint;
}

double SizeForOrder(const Engine &engine, const bool buy, const double entry, const double stop)
{
   double lots = FixedLot;
   if(engine.sizing == LOT_PER_BALANCE)
      lots *= AccountInfoDouble(ACCOUNT_BALANCE) / BalancePerBaseLot;
   if(engine.sizing == PERCENT_RISK)
   {
      double loss = 0.0;
      if(!OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, volumeMin, entry, stop, loss)
         || loss >= 0)
         return 0;
      lots = AccountInfoDouble(ACCOUNT_EQUITY) * RiskPercent / 100.0 * volumeMin / -loss;
   }
   if(LotScale == REDUCE_25_PERCENT)
      lots *= 0.75;
   if(LotScale == REDUCE_50_PERCENT)
      lots *= 0.50;
   if(lots + 1e-9 < volumeMin)
      return 0;
   double steps = MathFloor((MathMin(lots, volumeMax) - volumeMin) / volumeStep + 1e-9);
   return NormalizeDouble(volumeMin + steps * volumeStep, 8);
}

bool Send(MqlTradeRequest &request, const string operation)
{
   MqlTradeResult result = {};
   ResetLastError();
   bool sent = OrderSend(request, result);
   if(sent && (result.retcode == TRADE_RETCODE_DONE || result.retcode == TRADE_RETCODE_PLACED ||
               result.retcode == TRADE_RETCODE_DONE_PARTIAL || result.retcode == TRADE_RETCODE_NO_CHANGES))
      return true;
   datetime now = TimeCurrent();
   if(now >= nextLog)
   {
      nextLog = now + 30;
      PrintFormat("GoldSwingBreakout: %s abgelehnt, retcode=%u error=%d (%s)",
                  operation, result.retcode, GetLastError(), result.comment);
   }
   return false;
}

bool Cancel(const ulong ticket)
{
   MqlTradeRequest request = {};
   request.action = TRADE_ACTION_REMOVE;
   request.order = ticket;
   request.symbol = _Symbol;
   return Send(request, "Pending loeschen");
}

bool ClosePosition(const ulong ticket, const int engine, const bool buy,
                   const double volume, const MqlTick &tick, const string reason)
{
   MqlTradeRequest request = {};
   request.action = TRADE_ACTION_DEAL;
   request.symbol = _Symbol;
   request.position = ticket;
   request.magic = Magic(engine);
   request.volume = volume;
   request.type = buy ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
   request.price = buy ? tick.bid : tick.ask;
   request.deviation = (ulong)CloseDeviationPoints;
   request.comment = reason;
   long allowed = SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   long execution = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_EXEMODE);
   if(execution == SYMBOL_TRADE_EXECUTION_REQUEST || execution == SYMBOL_TRADE_EXECUTION_INSTANT ||
      (allowed & SYMBOL_FILLING_FOK) != 0)
      request.type_filling = ORDER_FILLING_FOK;
   else if((allowed & SYMBOL_FILLING_IOC) != 0)
      request.type_filling = ORDER_FILLING_IOC;
   else
      request.type_filling = ORDER_FILLING_RETURN;
   return Send(request, reason);
}

string VirtualKey(const ulong identifier)
{
   return StringFormat("%s%016I64X", storageKey, identifier);
}

int TrailIndex(const ulong identifier)
{
   for(int i = 0; i < ArraySize(trailing); i++)
      if(trailing[i].identifier == identifier)
         return i;
   int index = ArraySize(trailing);
   ArrayResize(trailing, index + 1, 16);
   trailing[index].identifier = identifier;
   trailing[index].retryAfter = 0;
   trailing[index].virtualStop = 0;
   if(!testing && VirtualTrailing && GlobalVariableCheck(VirtualKey(identifier)))
      trailing[index].virtualStop = GlobalVariableGet(VirtualKey(identifier));
   return index;
}

void SetVirtual(const int index, const double stop)
{
   if(trailing[index].virtualStop == stop)
      return;
   trailing[index].virtualStop = stop;
   if(!testing)
   {
      string key = VirtualKey(trailing[index].identifier);
      if(stop == 0)
         GlobalVariableDel(key);
      else
         GlobalVariableSet(key, stop);
   }
}

void ManagePositions(const MqlTick &tick, const bool bSession, Book &book[])
{
   double minDistance = MathMax(BrokerDistance(SYMBOL_TRADE_STOPS_LEVEL),
                               BrokerDistance(SYMBOL_TRADE_FREEZE_LEVEL));
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      int engine = OwnedEngine(PositionGetString(POSITION_SYMBOL), PositionGetInteger(POSITION_MAGIC));
      if(engine < 0)
         continue;
      book[engine].positions++;
      bool buy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      if(buy)
         book[engine].longPositions++;
      else
         book[engine].shortPositions++;
      SideRules rules = engines[engine].sides[buy ? 0 : 1];
      double side = buy ? 1.0 : -1.0;
      double exit = buy ? tick.bid : tick.ask;
      double hardStop = PositionGetDouble(POSITION_SL);
      double target = PositionGetDouble(POSITION_TP);
      double entry = PositionGetDouble(POSITION_PRICE_OPEN);
      double volume = PositionGetDouble(POSITION_VOLUME);
      int index = TrailIndex((ulong)PositionGetInteger(POSITION_IDENTIFIER));
      double vstop = trailing[index].virtualStop;
      if(vstop > 0 && hardStop > 0 && side * (hardStop - vstop) >= -priceTick / 2)
      {
         SetVirtual(index, 0);
         vstop = 0;
      }
      string exitReason = "";
      if(dayLocked && CloseOnDailyLoss)
         exitReason = "GSB Daily loss";
      else if(engine == SESSION_ENGINE && !bSession)
         exitReason = "GSB Session end";
      else if(vstop > 0 && side * (exit - vstop) <= 0)
         exitReason = "GSB Virtual trail";
      if(exitReason != "")
      {
         if(tick.time >= trailing[index].retryAfter)
         {
            trailing[index].retryAfter = tick.time + 1;
            ClosePosition(ticket, engine, buy, volume, tick, exitReason);
         }
         continue;
      }
      if(side * (exit - entry) + 1e-8 < rules.trailStart || tick.time < trailing[index].retryAfter)
         continue;

      double stop = OnPriceGrid(exit - side * rules.trailDistance, !buy);
      double effective = vstop > 0 ? vstop : hardStop;
      if(stop <= 0 || (effective > 0 && side * (stop - effective) < rules.trailStep - 1e-8))
         continue;
      if(side * (exit - stop) > minDistance)
      {
         MqlTradeRequest request = {};
         request.action = TRADE_ACTION_SLTP;
         request.symbol = _Symbol;
         request.position = ticket;
         request.magic = Magic(engine);
         request.sl = stop;
         request.tp = target;
         if(Send(request, "Trailing-SL"))
         {
            SetVirtual(index, 0);
            continue;
         }
         trailing[index].retryAfter = tick.time + 1;
      }
      if(VirtualTrailing)
         SetVirtual(index, stop);
   }
}

void ForgetClosedTrails()
{
   for(int i = ArraySize(trailing) - 1; i >= 0; i--)
   {
      bool active = false;
      for(int j = PositionsTotal() - 1; j >= 0; j--)
      {
         if(PositionGetTicket(j) != 0 &&
            (ulong)PositionGetInteger(POSITION_IDENTIFIER) == trailing[i].identifier)
         {
            active = true;
            break;
         }
      }
      if(active)
         continue;
      SetVirtual(i, 0);
      int last = ArraySize(trailing) - 1;
      if(i != last)
         trailing[i] = trailing[last];
      ArrayResize(trailing, last, 16);
   }
}

int EngineFridayCutoff(const int index)
{
   if(engines[index].fixedEntryA)
      return (int)MathMin(fridayCutoff, FIXED_A_FRIDAY);
   return fridayCutoff;
}

bool FixedAClosedOnFriday(const int weekday, const datetime now)
{
   return engines[0].fixedEntryA && weekday == FRIDAY && now >= dayStart + EngineFridayCutoff(0);
}

void ReadOrders(const MqlTick &tick, const bool weeklyPause, const bool aFridayPause,
                const bool bReady, Book &book[])
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      int engine = OwnedEngine(OrderGetString(ORDER_SYMBOL), OrderGetInteger(ORDER_MAGIC));
      if(engine < 0)
         continue;
      long type = OrderGetInteger(ORDER_TYPE);
      if(type != ORDER_TYPE_BUY_STOP && type != ORDER_TYPE_SELL_STOP)
         continue;
      bool buy = type == ORDER_TYPE_BUY_STOP;
      double price = OrderGetDouble(ORDER_PRICE_OPEN);
      datetime setup = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
      bool disallowed = buy ? engines[engine].direction == SHORT_ONLY : engines[engine].direction == LONG_ONLY;
      int life = engines[engine].orderHours;
      bool expired = life > 0 && tick.time >= setup + life * 3600;
      if((!engines[engine].enabled || disallowed || expired || dayLocked || weeklyPause ||
         (engine == 0 && aFridayPause) ||
         (engine == SESSION_ENGINE && !bReady)) && Cancel(ticket))
         continue;
      if(buy)
      {
         book[engine].buys++;
         if(book[engine].closestBuy == 0 || price < book[engine].closestBuy)
            book[engine].closestBuy = price;
      }
      else
      {
         book[engine].sells++;
         if(price > book[engine].closestSell)
            book[engine].closestSell = price;
      }
   }
}

void FindSwings(const int index, const MqlRates &rates[], const int size, const MqlTick &tick,
                Swing &buy, Swing &sell)
{
   Engine e = engines[index];
   int last = (int)MathMin(e.lookback, size - e.priorBars - 1);
   double recentHigh = rates[0].high;
   double recentLow = rates[0].low;
   double minDistance = MathMax(BrokerDistance(SYMBOL_TRADE_STOPS_LEVEL), priceTick);
   for(int shift = 1; shift <= last; shift++)
   {
      double high = rates[shift].high;
      double low = rates[shift].low;
      // The forming candle can invalidate a level but does not confirm the swing.
      bool highPivot = shift > e.laterBars && high > recentHigh;
      bool lowPivot = shift > e.laterBars && low < recentLow;
      recentHigh = MathMax(recentHigh, high);
      recentLow = MathMin(recentLow, low);
      if(!highPivot && !lowPivot)
         continue;
      for(int older = shift + 1; older <= shift + e.priorBars && (highPivot || lowPivot); older++)
      {
         highPivot = highPivot && rates[older].high < high;
         lowPivot = lowPivot && rates[older].low > low;
      }
      if(highPivot && e.direction != SHORT_ONLY)
      {
         double entry = OnPriceGrid(high - e.sides[0].offset, false);
         if(entry > tick.ask + minDistance &&
            (buy.time == 0 || (!e.fixedEntryA && entry < buy.entry)) &&
            (!e.oneEntryPerSwing || !WasTraded(PivotKey(index, true, rates[shift].time))))
         {
            buy.time = rates[shift].time;
            buy.entry = entry;
         }
      }
      if(lowPivot && e.direction != LONG_ONLY)
      {
         double entry = OnPriceGrid(low + e.sides[1].offset, true);
         if(entry < tick.bid - minDistance &&
            (sell.time == 0 || (!e.fixedEntryA && entry > sell.entry)) &&
            (!e.oneEntryPerSwing || !WasTraded(PivotKey(index, false, rates[shift].time))))
         {
            sell.time = rates[shift].time;
            sell.entry = entry;
         }
      }
      if(e.fixedEntryA && buy.time > 0 && sell.time > 0)
         break;
   }
}

datetime OrderExpiry(const int engine, const datetime now, const int weekday)
{
   datetime weekly = dayStart + (5 - weekday) * 86400 + EngineFridayCutoff(engine);
   int life = engines[engine].orderHours;
   datetime expires = weekly;
   if(life > 0 && now + life * 3600 < expires)
      expires = now + life * 3600;
   datetime session = dayStart + sessionEnd;
   if(engine == SESSION_ENGINE && session < expires)
      expires = session;
   return expires;
}

void Place(const int engine, const bool buy, const Swing &swing, const MqlTick &tick,
           const int weekday, Book &book)
{
   if(swing.time == 0 || book.positions + book.buys + book.sells >= engines[engine].limit)
      return;
   bool fixedA = engines[engine].fixedEntryA;
   if(fixedA && (buy ? book.longPositions : book.shortPositions) > 0)
      return;
   double existing = buy ? book.closestBuy : book.closestSell;
   double side = buy ? 1.0 : -1.0;
   bool allowStacking = engine == 0 && (A_Profile != A_TUNED_ENTRY || !A_OnePendingPerSide);
   // A can add a better-priced stop when the profile allows stacking.
   if(existing > 0 && (!allowStacking || side * (existing - swing.entry) < priceTick / 2))
      return;

   MqlTradeRequest request = {};
   request.action = TRADE_ACTION_PENDING;
   request.symbol = _Symbol;
   request.magic = Magic(engine);
   request.type = buy ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   request.type_filling = ORDER_FILLING_RETURN;
   request.price = swing.entry;
   SideRules rules = engines[engine].sides[buy ? 0 : 1];
   request.sl = OnPriceGrid(swing.entry - side * rules.stop, !buy);
   request.tp = OnPriceGrid(swing.entry + side * rules.target, buy);
   double stopLevel = BrokerDistance(SYMBOL_TRADE_STOPS_LEVEL);
   if(request.sl <= 0 || request.tp <= 0 ||
      side * (request.price - request.sl) + 1e-8 < stopLevel ||
      side * (request.tp - request.price) + 1e-8 < stopLevel)
      return;
   request.volume = SizeForOrder(engines[engine], buy, request.price, request.sl);
   if(request.volume <= 0)
      return;

   long expiration = SymbolInfoInteger(_Symbol, SYMBOL_EXPIRATION_MODE);
   bool canUseGtc = (expiration & SYMBOL_EXPIRATION_GTC) != 0;
   bool canUseDay = (expiration & SYMBOL_EXPIRATION_DAY) != 0;
   bool useFridayExpiry = fixedA && A_Profile == A_TUNED_ENTRY && A_ServerFridayExpiry;
   if((expiration & SYMBOL_EXPIRATION_SPECIFIED) != 0 &&
      (!fixedA || engines[engine].orderHours > 0 || useFridayExpiry || !canUseGtc))
   {
      request.type_time = ORDER_TIME_SPECIFIED;
      request.expiration = OrderExpiry(engine, tick.time, weekday);
      if(request.expiration <= tick.time)
         return;
   }
   else if(canUseGtc && (fixedA || !canUseDay))
      request.type_time = ORDER_TIME_GTC;
   else if(canUseDay)
      request.type_time = ORDER_TIME_DAY;
   else
      return;
   request.comment = ORDER_PREFIX + IntegerToString((long)swing.time);

   MqlTradeCheckResult check = {};
   if(!OrderCheck(request, check))
   {
      if(tick.time >= nextLog)
      {
         nextLog = tick.time + 30;
         PrintFormat("GoldSwingBreakout: Modul %s, OrderCheck %u (%s)", EngineName(engine),
                     check.retcode, check.comment);
      }
      return;
   }
   if(Send(request, "Pending " + EngineName(engine)))
   {
      if(buy)
         book.buys++;
      else
         book.sells++;
   }
}

void Scan(const MqlTick &tick, const int weekday, const bool bReady, Book &book[])
{
   if(historyBars == 0)
      return;
   if(!historyReady)
   {
      historyReady = RestoreHistory(tick.time);
      if(!historyReady)
         return;
   }
   datetime hour = iTime(_Symbol, PERIOD_H1, 0);
   datetime quarter = iTime(_Symbol, PERIOD_M15, 0);
   MqlRates rates[];
   int size = 0;
   double spread = tick.ask - tick.bid;
   for(int i = 0; i < ENGINE_COUNT; i++)
   {
      datetime bar = engines[i].scan == PERIOD_H1 ? hour : quarter;
      if(!engines[i].enabled || bar <= engines[i].lastScan ||
         (i == 0 && FixedAClosedOnFriday(weekday, tick.time)) ||
         (i == SESSION_ENGINE && !bReady) ||
         (i >= 2 && MaxSpreadCD > 0 && spread > MaxSpreadCD))
         continue;
      if(size == 0)
      {
         ArraySetAsSeries(rates, true);
         size = CopyRates(_Symbol, PERIOD_H1, 0, historyBars, rates);
         if(size < 2)
            return;
      }
      if(size <= engines[i].priorBars + engines[i].laterBars + 1)
         continue;
      engines[i].lastScan = bar;
      Swing buy = {}, sell = {};
      FindSwings(i, rates, size, tick, buy, sell);
      if(i == SESSION_ENGINE)
      {
         datetime previousBuy = engines[i].previousBuyPivot;
         datetime previousSell = engines[i].previousSellPivot;
         bool consecutive = bar - engines[i].previousConfirmationScan == PeriodSeconds(PERIOD_M15);
         engines[i].previousConfirmationScan = bar;
         engines[i].previousBuyPivot = buy.time;
         engines[i].previousSellPivot = sell.time;
         if(!consecutive || buy.time != previousBuy)
            buy.time = 0;
         if(!consecutive || sell.time != previousSell)
            sell.time = 0;
      }
      // If only one slot is available, arm the closer of the two breakouts first.
      if(buy.time > 0 && sell.time > 0 && tick.bid - sell.entry < buy.entry - tick.ask)
      {
         Place(i, false, sell, tick, weekday, book[i]);
         Place(i, true, buy, tick, weekday, book[i]);
      }
      else
      {
         Place(i, true, buy, tick, weekday, book[i]);
         Place(i, false, sell, tick, weekday, book[i]);
      }
   }
}

void DrawStatus(const MqlTick &tick, const bool pause, const bool bReady, const Book &book[])
{
   if(!showPanel)
      return;
   string mode = testing ? "Strategietest" :
                 (AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_DEMO ? "Demo" : "Echtkonto");
   string panel = StringFormat("GOLD SWING BREAKOUT  |  %s\n%s  |  Spread $%.2f\n",
                              mode, _Symbol, tick.ask - tick.bid);
   if(dayLocked)
      panel += "Tageslimit erreicht\n";
   else if(pause)
      panel += "Neue Orders pausiert\n";
   for(int i = 0; i < ENGINE_COUNT; i++)
   {
      string status = "Scan";
      if(!engines[i].enabled)
         status = "Aus";
      else if(pause || (i == SESSION_ENGINE && !bReady))
         status = "Pause";
      else if(book[i].positions > 0)
         status = "Im Trade";
      else if(book[i].buys + book[i].sells > 0)
         status = "Wartet";
      panel += StringFormat("%s   %s   %d offen   %d Buy Stop   %d Sell Stop\n",
                           EngineName(i), status, book[i].positions, book[i].buys, book[i].sells);
   }
   Comment(panel);
}

void OnTick()
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick) || tick.time <= 0 || tick.bid <= 0 || tick.ask < tick.bid)
      return;
   RefreshDay(tick.time);
   MqlDateTime calendar;
   if(!TimeToStruct(tick.time, calendar))
      return;
   int second = (int)(tick.time - dayStart);
   bool weekend = calendar.day_of_week == 0 || calendar.day_of_week == 6;
   bool weeklyPause = weekend || (calendar.day_of_week == 5 && second >= fridayCutoff);
   bool bSession = !weeklyPause && second >= sessionStart && second < sessionEnd;
   bool bReady = bSession && (lastBExit == 0 || tick.time - lastBExit >= B_CooldownMinutes * 60);
   Book book[4] = {};
   ManagePositions(tick, bSession, book);

   if(tick.time < nextBookRead)
      return;
   nextBookRead = tick.time + 1;
   ReadOrders(tick, weeklyPause, FixedAClosedOnFriday(calendar.day_of_week, tick.time), bReady, book);
   ForgetClosedTrails();
   bool pause = weeklyPause || dayLocked || (DailyLossPercent > 0 && openingBalance <= 0);
   if(!pause)
      Scan(tick, calendar.day_of_week, bReady, book);
   DrawStatus(tick, pause, bReady, book);
}

double OnTester()
{
   PrintFormat("GoldSwingBreakout: %d Trades, Ergebnis %.2f, Profitfaktor %.3f, Equity-DD %.2f%%",
               (int)TesterStatistics(STAT_TRADES), TesterStatistics(STAT_PROFIT),
               TesterStatistics(STAT_PROFIT_FACTOR), TesterStatistics(STAT_EQUITY_DDREL_PERCENT));
   return TesterStatistics(STAT_PROFIT);
}
