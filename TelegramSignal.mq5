//+------------------------------------------------------------------+
//|                                             TelegramSignal_EA.mq5 |
//|              Telegram signal listener / copier for MetaTrader 5   |
//|                                                                  |
//|  What it does                                                    |
//|  -----------                                                     |
//|  The EA polls a single Telegram channel (via a Telegram Bot API   |
//|  token + getUpdates) for text messages that contain BUY / SELL    |
//|  trade signals and executes them on the symbol named in the       |
//|  message (any of InpSymbols) with configurable risk management.   |
//|                                                                  |
//|  Accepted signal formats (case-insensitive, flexible)            |
//|  ---------------------------------------------------------        |
//|     BUY XAUUSD                                                    |
//|     SELL XAUUSD                                                   |
//|     BUY EURUSD @ 1.0850 SL 1.0800 TP 1.0950                       |
//|     LONG  (alias for BUY)   /   SHORT (alias for SELL)            |
//|                                                                  |
//|  Pending orders (explicit wording, entry price required, GTC)    |
//|  ----------------------------------------------------------      |
//|     BUY LIMIT  XAUUSD @ 2340 SL 2335 TP 2360                      |
//|     SELL LIMIT XAUUSD @ 2360 SL 2365 TP 2340                      |
//|     BUY STOP   XAUUSD @ 2360 SL 2352 TP 2380                      |
//|     SELL STOP  XAUUSD @ 2340 SL 2348 TP 2320                      |
//|  The entry price may be tagged with @, "entry" or "price".        |
//|  Pending orders never expire (Good-Till-Cancelled).              |
//|                                                                  |
//|  Control commands (posted in the channel, EA replies via bot)    |
//|  ----------------------------------------------------------      |
//|     trade status    - reply with account equity + open trades    |
//|     trade pnl       - realized profit/loss summary for today      |
//|     trade close     - close all live positions opened by this EA  |
//|     trade partials  - close 50% of each open EA position          |
//|     trade cancel    - delete all pending orders opened by this EA |
//|     trade breakeven - move each open trade's SL to its entry      |
//|     trade help      - list the available commands                 |
//|                                                                  |
//|  - Optional "SL <price>" and "TP <price>" override the risk-based |
//|    stop / target. With several TPs ("TP 2360 TP 2370", "TP1 2360")|
//|    one position per TP is opened, splitting the risk equally.     |
//|  - The message must name one of InpSymbols or an alias, other-   |
//|    wise it is ignored.                                            |
//|                                                                  |
//|  IMPORTANT - one-time MT5 setup                                  |
//|  ------------------------------                                  |
//|  1. Create a bot with @BotFather and copy its token.             |
//|  2. Add the bot to your channel as an ADMIN so it can read posts. |
//|     (For groups, disable the bot's "privacy mode" via BotFather.) |
//|  3. In MT5: Tools > Options > Expert Advisors >                   |
//|       "Allow WebRequest for listed URL" and add:                 |
//|            https://api.telegram.org                              |
//|  4. Attach the EA, paste the token, set the channel id, enable    |
//|     AutoTrading.                                                  |
//|                                                                  |
//|  Finding the channel id                                          |
//|  ----------------------                                          |
//|  Set InpChannelId = 0 and InpLogAllUpdates = true, post a message |
//|  in the channel, then read the "chat.id" printed in the Experts   |
//|  log (channels are large negative numbers e.g. -1001234567890).   |
//|                                                                  |
//|  Backtesting                                                     |
//|  -----------                                                     |
//|  In the Strategy Tester the EA replays InpBacktestFile from       |
//|  Terminal/Common/Files (built by tools/telegram_export_to_tsv.py) |
//|  instead of polling Telegram. Replies are printed to the journal.|
//+------------------------------------------------------------------+
#property copyright "TelegramSignal EA"
#property link      ""
#property version   "1.00"
#property strict

#include <Trade/Trade.mqh>

//--- Stop / target sizing modes ---------------------------------------
enum ENUM_SL_MODE
{
   SL_POINTS = 0,   // Fixed distance in points
   SL_ATR    = 1    // ATR multiple
};

enum ENUM_TP_MODE
{
   TP_RISK_REWARD = 0,   // Risk : reward multiple of the stop
   TP_POINTS      = 1    // Fixed distance in points
};

enum ENUM_RISK_MODE
{
   RISK_FIXED_LOT     = 0,   // Fixed lot
   RISK_PERCENT       = 1,   // Fixed % of balance
   RISK_LOSS_ADAPTIVE = 2    // % of balance scaled by losses in recent trades
};

//====================== INPUTS ========================================
input group "=== Telegram ==="
input string InpBotToken       = "";        // Telegram bot token (from @BotFather)
input long   InpChannelId      = 0;         // Channel chat id (e.g. -1001234567890)
input int    InpPollSeconds    = 3;         // Poll interval (seconds)
input bool   InpTradeStartup   = false;     // Act on messages already queued at startup
input bool   InpLogAllUpdates  = false;     // Log every update (use to find channel id)

input group "=== Signal parsing ==="
input string InpBuyKeywords    = "buy,long"; // Words that mean BUY (comma separated)
input string InpSellKeywords   = "sell,short";// Words that mean SELL (comma separated)
input string InpSymbols        = "xauusd,eurusd,usdjpy";        // Symbols to trade, comma separated (empty = chart symbol)
input string InpSymbolAliases  = "gold=xauusd";        // NAME=SYMBOL pairs, e.g. GOLD=XAUUSD,XAU=XAUUSD,EURUSD=EURUSD.m
input bool   InpUseSignalSLTP  = true;      // Use SL/TP prices found in the message when present
input int    InpDupWindowMin   = 60;        // Ignore an identical signal repeated within N minutes (0 = off)

input group "=== Stop loss ==="
input ENUM_SL_MODE InpSLMode      = SL_POINTS; // Stop-loss sizing mode
input int          InpSLPoints    = 300;       // Stop distance (points)  [SL_POINTS]
input int          InpAtrPeriod   = 14;        // ATR period              [SL_ATR]
input double       InpSLAtrMult   = 1.5;       // Stop = x ATR            [SL_ATR]

input group "=== Take profit ==="
input ENUM_TP_MODE InpTPMode      = TP_RISK_REWARD; // Take-profit mode
input double       InpRiskReward  = 2.0;            // Risk:Reward         [TP_RISK_REWARD]
input int          InpTPPoints    = 600;            // TP distance (points)[TP_POINTS]

input group "=== Break-even ==="
input bool   InpUseBreakEven   = false;  // Move SL to entry automatically
input double InpBreakEvenAtR   = 1.0;    // ... once profit reaches this multiple of the risk

input group "=== Money management ==="
input ENUM_RISK_MODE InpRiskMode = RISK_PERCENT; // Position sizing mode
input double InpRiskPercent    = 1.0;    // Risk per trade (% of balance)   [RISK_PERCENT]
input int    InpLossLookback   = 10;     // Closed trades to look back       [RISK_LOSS_ADAPTIVE]
input double InpLossRiskMin    = 0.1;    // Risk % with 0 losses             [RISK_LOSS_ADAPTIVE]
input double InpLossRiskMax    = 0.5;    // Risk % at InpLossRiskMaxAt losses [RISK_LOSS_ADAPTIVE]
input int    InpLossRiskMaxAt  = 5;      // Losses that reach max risk (capped above) [RISK_LOSS_ADAPTIVE]
input double InpFixedLot       = 0.10;   // Fixed lot size
input double InpMaxLot         = 0.0;    // Hard cap on lot (0 = broker max)

input group "=== Trade control ==="
input long   InpMagic          = 550077; // Magic number
input int    InpSlippagePoints = 30;     // Max slippage (points)
input int    InpMaxSpreadPoints= 0;      // Max spread in points (0 = ignore)
input int    InpMaxOpenPerSymbol = 1;    // Max open positions per symbol (0 = unlimited)
input bool   InpCloseOpposite  = true;   // Close opposite position before entering
input bool   InpPreventHedging = true;   // Never allow simultaneous buys & sells on a symbol
input string InpTradeComment   = "my_trade_manager";

input group "=== Backtest (Strategy Tester only) ==="
input string InpBacktestFile   = "telegram_signals.tsv"; // Replay file in <Terminal>/Common/Files
input int    InpBacktestDelaySec = 2;    // Simulated latency after the message time (seconds)
input int    InpBacktestMaxAgeSec = 600; // Skip messages older than this at the first tick (market closed)

//====================== GLOBALS =======================================
CTrade   gTrade;
string   gSymbols[];
int      gAtrHandles[];         // parallel to gSymbols
long     gLastUpdateId = 0;     // Telegram getUpdates offset cursor
datetime gNextPoll     = 0;
string   gBuyWords[];
string   gSellWords[];
string   gAliasNames[];         // upper-cased names found in messages
string   gAliasSyms[];          // symbol each alias maps to
string   gSeenSig[];            // recent signal fingerprints (InpDupWindowMin)
datetime gSeenTime[];           // parallel to gSeenSig

bool     gTester = false;
datetime gBtTime[];
string   gBtId[];
string   gBtText[];
int      gBtNext = 0;

//+------------------------------------------------------------------+
//| Split a comma separated list into an upper-cased string array    |
//+------------------------------------------------------------------+
void SplitKeywords(const string csv, string &out[])
{
   ArrayResize(out, 0);
   string parts[];
   int n = StringSplit(csv, ',', parts);
   for(int i = 0; i < n; i++)
   {
      string w = parts[i];
      StringTrimLeft(w);
      StringTrimRight(w);
      if(StringLen(w) == 0)
         continue;
      StringToUpper(w);
      int sz = ArraySize(out);
      ArrayResize(out, sz + 1);
      out[sz] = w;
   }
}

//+------------------------------------------------------------------+
//| Index of a traded symbol in gSymbols (case-insensitive), or -1   |
//+------------------------------------------------------------------+
int SymbolIndex(const string sym)
{
   for(int i = 0; i < ArraySize(gSymbols); i++)
      if(StringCompare(gSymbols[i], sym, false) == 0)
         return i;
   return -1;
}

//+------------------------------------------------------------------+
//| Broker's exact symbol name for `name` (case-insensitive), or ""  |
//+------------------------------------------------------------------+
string ResolveSymbol(const string name)
{
   if(StringCompare(name, _Symbol, false) == 0)
      return _Symbol;
   for(int i = SymbolsTotal(false) - 1; i >= 0; i--)
   {
      string s = SymbolName(i, false);
      if(StringCompare(s, name, false) == 0)
         return s;
   }
   return "";
}

//+------------------------------------------------------------------+
//| Read InpSymbols / InpSymbolAliases and select the symbols        |
//+------------------------------------------------------------------+
bool LoadSymbols()
{
   ArrayResize(gSymbols, 0);
   string parts[];
   int n = StringSplit(InpSymbols, ',', parts);
   for(int i = 0; i < n; i++)
   {
      string s = parts[i];
      StringTrimLeft(s);
      StringTrimRight(s);
      if(StringLen(s) == 0 || SymbolIndex(s) >= 0)
         continue;
      string exact = ResolveSymbol(s);
      if(StringLen(exact) == 0 || !SymbolSelect(exact, true))
      {
         Print("ERROR: symbol ", s, " is not available at this broker (error ", GetLastError(), ").");
         return false;
      }
      int k = ArraySize(gSymbols);
      ArrayResize(gSymbols, k + 1);
      gSymbols[k] = exact;
   }
   if(ArraySize(gSymbols) == 0)
   {
      ArrayResize(gSymbols, 1);
      gSymbols[0] = _Symbol;
   }

   string pairs[];
   SplitKeywords(InpSymbolAliases, pairs);
   int na = ArraySize(pairs);
   ArrayResize(gAliasNames, na);
   ArrayResize(gAliasSyms, na);
   for(int i = 0; i < na; i++)
   {
      int    eq   = StringFind(pairs[i], "=");
      string name = (eq > 0) ? StringSubstr(pairs[i], 0, eq) : "";
      string sym  = (eq > 0) ? StringSubstr(pairs[i], eq + 1) : "";
      StringTrimRight(name);
      StringTrimLeft(sym);
      int idx = SymbolIndex(sym);
      if(StringLen(name) == 0 || idx < 0)
      {
         Print("ERROR: alias \"", pairs[i], "\" must be NAME=SYMBOL with SYMBOL listed in InpSymbols.");
         return false;
      }
      gAliasNames[i] = name;
      gAliasSyms[i]  = gSymbols[idx];
   }
   return true;
}

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   gTrade.SetExpertMagicNumber(InpMagic);
   gTrade.SetDeviationInPoints(InpSlippagePoints);

   gTester = (bool)MQLInfoInteger(MQL_TESTER);

   SplitKeywords(InpBuyKeywords, gBuyWords);
   SplitKeywords(InpSellKeywords, gSellWords);

   if(ArraySize(gBuyWords) == 0 || ArraySize(gSellWords) == 0)
   {
      Print("ERROR: BUY and SELL keyword lists must not be empty.");
      return INIT_FAILED;
   }

   if(!LoadSymbols())
      return INIT_FAILED;
   string symList = "";
   for(int i = 0; i < ArraySize(gSymbols); i++)
      symList += (i > 0 ? "," : "") + gSymbols[i];

   if(InpRiskMode == RISK_LOSS_ADAPTIVE && (InpLossLookback < 1 || InpLossRiskMaxAt < 1))
   {
      Print("ERROR: InpLossLookback and InpLossRiskMaxAt must be >= 1.");
      return INIT_FAILED;
   }

   if(!gTester && StringLen(InpBotToken) < 10)
   {
      Print("ERROR: InpBotToken is not set. Paste your @BotFather token.");
      return INIT_FAILED;
   }

   if(InpSLMode == SL_ATR)
   {
      int ns = ArraySize(gSymbols);
      ArrayResize(gAtrHandles, ns);
      ArrayInitialize(gAtrHandles, INVALID_HANDLE);
      for(int i = 0; i < ns; i++)
      {
         gAtrHandles[i] = iATR(gSymbols[i], PERIOD_CURRENT, InpAtrPeriod);
         if(gAtrHandles[i] == INVALID_HANDLE)
         {
            Print("ERROR: failed to create ATR handle for ", gSymbols[i], ".");
            return INIT_FAILED;
         }
      }
   }

   if(gTester)
   {
      if(!LoadBacktestFile())
         return INIT_FAILED;
      Print("TelegramSignal EA in tester replay mode. Symbols=", symList,
            "  messages=", ArraySize(gBtTime), "  file=", InpBacktestFile);
      return INIT_SUCCEEDED;
   }

   // Skip the messages already sitting in the queue unless told otherwise.
   if(!InpTradeStartup)
      DrainBacklog();

   gNextPoll = 0; // poll immediately on first tick / timer
   EventSetTimer(MathMax(1, InpPollSeconds));

   Print("TelegramSignal EA started. Symbols=", symList,
         "  Channel=", InpChannelId,
         "  (make sure https://api.telegram.org is allowed in WebRequest settings)");
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   for(int i = 0; i < ArraySize(gAtrHandles); i++)
      if(gAtrHandles[i] != INVALID_HANDLE)
         IndicatorRelease(gAtrHandles[i]);
}

//+------------------------------------------------------------------+
//| Timer: poll Telegram                                             |
//+------------------------------------------------------------------+
void OnTimer()
{
   PollTelegram();
   // OnTick only fires for the chart symbol; the timer covers the others.
   if(InpUseBreakEven)
      ManageBreakEven();
}

//+------------------------------------------------------------------+
//| Tick: break-even management; replay messages in the tester       |
//+------------------------------------------------------------------+
void OnTick()
{
   if(gTester)
      ReplayDueMessages();
   if(InpUseBreakEven)
      ManageBreakEven();
}

//+------------------------------------------------------------------+
//| Move SL to entry once price has moved InpBreakEvenAtR x risk     |
//+------------------------------------------------------------------+
void ManageBreakEven()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      string psym = PositionGetString(POSITION_SYMBOL);
      if(SymbolIndex(psym) < 0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;

      bool   isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl    = PositionGetDouble(POSITION_SL);
      double risk  = isBuy ? open - sl : sl - open;
      if(sl <= 0.0 || risk <= 0.0)
         continue;   // no stop, or already at / beyond entry

      double price = isBuy ? SymbolInfoDouble(psym, SYMBOL_BID) : SymbolInfoDouble(psym, SYMBOL_ASK);
      double gain  = isBuy ? price - open : open - price;
      if(gain < risk * InpBreakEvenAtR)
         continue;

      int    dig = (int)SymbolInfoInteger(psym, SYMBOL_DIGITS);
      double be  = NormalizeDouble(open, dig);
      if(gTrade.PositionModify(ticket, be, PositionGetDouble(POSITION_TP)))
      {
         string m = "Breakeven set at " + DoubleToString(InpBreakEvenAtR, 1) + "R\n" +
                    "#" + IntegerToString((long)ticket) + " " + (isBuy ? "BUY " : "SELL ") + psym +
                    "  SL -> " + DoubleToString(be, dig);
         Print(m);
         if(!gTester)
            TelegramSend(InpChannelId, m);
      }
   }
}

//+------------------------------------------------------------------+
//| Undo the escaping of the replay file (\\ -> \, \n -> newline)     |
//+------------------------------------------------------------------+
string UnescapeField(const string s)
{
   string out = "";
   int len = StringLen(s);
   for(int i = 0; i < len; i++)
   {
      ushort c = StringGetCharacter(s, i);
      if(c == '\\' && i + 1 < len)
      {
         ushort n = StringGetCharacter(s, ++i);
         out += (n == 'n') ? "\n" : ShortToString(n);
         continue;
      }
      out += ShortToString(c);
   }
   return out;
}

//+------------------------------------------------------------------+
//| Load the replay file: <server time> TAB <message id> TAB <text>  |
//| Lines must be sorted by time (tools/telegram_export_to_tsv.py).  |
//+------------------------------------------------------------------+
bool LoadBacktestFile()
{
   int h = FileOpen(InpBacktestFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON, 0, CP_UTF8);
   if(h == INVALID_HANDLE)
   {
      Print("ERROR: cannot open ", InpBacktestFile, " in Terminal/Common/Files (error ",
            GetLastError(), ").");
      return false;
   }

   int n = 0;
   while(!FileIsEnding(h))
   {
      string line = FileReadString(h);
      string cols[];
      if(StringSplit(line, '\t', cols) < 3)
         continue;
      datetime t = StringToTime(cols[0]);
      if(t <= 0)
         continue;   // header or malformed line
      ArrayResize(gBtTime, n + 1, 1024);
      ArrayResize(gBtId,   n + 1, 1024);
      ArrayResize(gBtText, n + 1, 1024);
      gBtTime[n] = t;
      gBtId[n]   = cols[1];
      gBtText[n] = UnescapeField(cols[2]);
      n++;
   }
   FileClose(h);

   if(n == 0)
   {
      Print("ERROR: no messages found in ", InpBacktestFile);
      return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Feed every message whose (time + latency) has been reached       |
//+------------------------------------------------------------------+
void ReplayDueMessages()
{
   datetime now = TimeCurrent();
   int total = ArraySize(gBtTime);
   while(gBtNext < total && gBtTime[gBtNext] + InpBacktestDelaySec <= now)
   {
      int i = gBtNext++;
      if(InpBacktestMaxAgeSec > 0 && now - gBtTime[i] > InpBacktestMaxAgeSec)
      {
         if(InpLogAllUpdates)
            Print("Replay: msg ", gBtId[i], " from ", TimeToString(gBtTime[i], TIME_DATE | TIME_SECONDS),
                  " too old at ", TimeToString(now, TIME_DATE | TIME_SECONDS), " -> skipped.");
         continue;
      }
      if(InpLogAllUpdates)
         Print("Replay: msg ", gBtId[i], " @ ", TimeToString(gBtTime[i], TIME_DATE | TIME_SECONDS));
      HandleSignalText(gBtText[i], InpChannelId);
   }
}

//+------------------------------------------------------------------+
//| Low level: call the Telegram Bot API and return the JSON body    |
//+------------------------------------------------------------------+
bool TelegramGet(const string method, const string query, string &response)
{
   string url = "https://api.telegram.org/bot" + InpBotToken + "/" + method;
   if(StringLen(query) > 0)
      url += "?" + query;

   char   post[];      // empty body -> GET-style request
   char   result[];
   string resultHeaders;
   string headers = "";
   ResetLastError();

   int code = WebRequest("GET", url, headers, 5000, post, result, resultHeaders);
   if(code == -1)
   {
      int err = GetLastError();
      if(err == 4060)
         Print("WebRequest blocked. Add https://api.telegram.org in ",
               "Tools>Options>Expert Advisors>Allow WebRequest.");
      else
         Print("WebRequest failed, error ", err);
      return false;
   }

   response = CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8);
   if(code != 200)
   {
      Print("Telegram HTTP ", code, ": ", response);
      return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Percent-encode a string (UTF-8) for use in an HTTP form body     |
//+------------------------------------------------------------------+
string UrlEncode(const string s)
{
   uchar bytes[];
   int n = StringToCharArray(s, bytes, 0, WHOLE_ARRAY, CP_UTF8);
   string out = "";
   for(int i = 0; i < n; i++)
   {
      uchar c = bytes[i];
      if(c == 0)
         continue;                       // skip the trailing null terminator
      if((c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') ||
         (c >= 'a' && c <= 'z') || c == '-' || c == '_' || c == '.' || c == '~')
         out += CharToString(c);
      else
         out += "%" + StringFormat("%02X", c);
   }
   return out;
}

//+------------------------------------------------------------------+
//| Send a text message back to a Telegram chat (bot must be admin)  |
//+------------------------------------------------------------------+
bool TelegramSend(long chatId, const string text)
{
   if(gTester)
   {
      Print("[reply] ", text);
      return true;
   }
   if(chatId == 0)
      chatId = InpChannelId;
   if(chatId == 0)
   {
      Print("Cannot reply: no chat id known.");
      return false;
   }

   string url  = "https://api.telegram.org/bot" + InpBotToken + "/sendMessage";
   string body = "chat_id=" + IntegerToString(chatId) + "&text=" + UrlEncode(text);

   char   post[];
   StringToCharArray(body, post, 0, StringLen(body), CP_UTF8); // no null terminator in body
   char   result[];
   string resultHeaders;
   string headers = "Content-Type: application/x-www-form-urlencoded\r\n";
   ResetLastError();

   int code = WebRequest("POST", url, headers, 5000, post, result, resultHeaders);
   if(code == -1)
   {
      Print("sendMessage WebRequest failed, error ", GetLastError());
      return false;
   }
   if(code != 200)
   {
      Print("sendMessage HTTP ", code, ": ",
            CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8));
      return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Advance the update cursor past any queued messages (startup)     |
//+------------------------------------------------------------------+
void DrainBacklog()
{
   string body;
   if(!TelegramGet("getUpdates", "offset=-1", body))
      return;
   long maxId = 0;
   ExtractMaxUpdateId(body, maxId);
   if(maxId > 0)
      gLastUpdateId = maxId; // next poll starts after the last known update
}

//+------------------------------------------------------------------+
//| Poll getUpdates and process any new channel messages             |
//+------------------------------------------------------------------+
void PollTelegram()
{
   string query = "timeout=0&allowed_updates=%5B%22channel_post%22%2C%22message%22%5D";
   if(gLastUpdateId > 0)
      query += "&offset=" + IntegerToString(gLastUpdateId + 1);

   string body;
   if(!TelegramGet("getUpdates", query, body))
      return;

   if(InpLogAllUpdates)
      Print("getUpdates: ", StringSubstr(body, 0, 900));

   ProcessUpdates(body);
}

//+------------------------------------------------------------------+
//| Find the largest update_id in a getUpdates JSON body             |
//+------------------------------------------------------------------+
void ExtractMaxUpdateId(const string body, long &maxId)
{
   maxId = 0;
   int pos = 0;
   while(true)
   {
      int k = StringFind(body, "\"update_id\":", pos);
      if(k < 0)
         break;
      int start = k + 12;
      long id = (long)StringToInteger(ReadNumber(body, start));
      if(id > maxId)
         maxId = id;
      pos = start;
   }
}

//+------------------------------------------------------------------+
//| Read a run of numeric characters (with sign / decimal) from JSON |
//+------------------------------------------------------------------+
string ReadNumber(const string s, int from)
{
   int len = StringLen(s);
   // skip leading spaces
   while(from < len && StringGetCharacter(s, from) == ' ')
      from++;
   string num = "";
   while(from < len)
   {
      ushort c = StringGetCharacter(s, from);
      if((c >= '0' && c <= '9') || c == '-' || c == '+' || c == '.')
         num += ShortToString(c);
      else
         break;
      from++;
   }
   return num;
}

//+------------------------------------------------------------------+
//| Extract the string value of a JSON key starting at/after 'from'  |
//| Handles the common escapes we care about (\n \" \\ \/).          |
//+------------------------------------------------------------------+
bool ExtractJsonString(const string body, const string key, int from,
                       string &value, int &valueEnd)
{
   int k = StringFind(body, "\"" + key + "\":\"", from);
   if(k < 0)
      return false;
   int i = k + StringLen(key) + 4; // move past  "key":"
   int len = StringLen(body);
   string out = "";
   while(i < len)
   {
      ushort c = StringGetCharacter(body, i);
      if(c == '\\' && i + 1 < len)
      {
         ushort n = StringGetCharacter(body, i + 1);
         if(n == 'n')      out += "\n";
         else if(n == 't') out += " ";
         else if(n == 'r') out += "";
         else              out += ShortToString(n); // \" \\ \/ etc.
         i += 2;
         continue;
      }
      if(c == '"')
         break;
      out += ShortToString(c);
      i++;
   }
   value = out;
   valueEnd = i;
   return true;
}

//+------------------------------------------------------------------+
//| Extract the chat.id that follows a given position                |
//+------------------------------------------------------------------+
bool ExtractChatId(const string body, int from, long &chatId)
{
   int k = StringFind(body, "\"chat\":{", from);
   if(k < 0)
      return false;
   int idk = StringFind(body, "\"id\":", k);
   if(idk < 0)
      return false;
   int start = idk + 5;
   chatId = (long)StringToInteger(ReadNumber(body, start));
   return true;
}

//+------------------------------------------------------------------+
//| Atomically mark a message as handled; false if already handled.  |
//| Stored in a terminal global variable, so it survives restarts    |
//| and is shared by every chart running the EA with the same magic. |
//+------------------------------------------------------------------+
bool ClaimMessage(const long chatId, const long msgId)
{
   if(msgId <= 0)
      return true;
   string gv = "TGSig_" + IntegerToString(InpMagic) + "_" + IntegerToString(chatId);
   if(!GlobalVariableCheck(gv))
      GlobalVariableSet(gv, 0);
   double last = GlobalVariableGet(gv);
   if(msgId <= (long)last)
      return false;
   if(!GlobalVariableSetOnCondition(gv, (double)msgId, last))
      return false;   // another chart claimed it first
   GlobalVariablesFlush();
   return true;
}

//+------------------------------------------------------------------+
//| Walk each update, pull the text + chat id, and act on signals    |
//+------------------------------------------------------------------+
void ProcessUpdates(const string body)
{
   int pos = 0;
   while(true)
   {
      int u = StringFind(body, "\"update_id\":", pos);
      if(u < 0)
         break;

      int start = u + 12;
      long updId = (long)StringToInteger(ReadNumber(body, start));

      // bound this update to the next update block (or end of body)
      int nextU = StringFind(body, "\"update_id\":", start);
      int blockEnd = (nextU < 0) ? StringLen(body) : nextU;
      string block = StringSubstr(body, u, blockEnd - u);

      if(updId > gLastUpdateId)
         gLastUpdateId = updId;

      long chatId = 0;
      ExtractChatId(block, 0, chatId);

      long msgId = 0;
      int mk = StringFind(block, "\"message_id\":");
      if(mk >= 0)
         msgId = (long)StringToInteger(ReadNumber(block, mk + 13));

      string text = "";
      int te = 0;
      ExtractJsonString(block, "text", 0, text, te);

      if(StringLen(text) > 0)
      {
         bool fromTarget = (InpChannelId == 0) || (chatId == InpChannelId);
         if(fromTarget)
         {
            if(ClaimMessage(chatId, msgId))
               HandleSignalText(text, chatId);
            else
               Print("Message ", msgId, " in chat ", chatId, " already handled -> skipped.");
         }
         else if(InpLogAllUpdates)
            Print("Ignored msg from chat ", chatId, " (target ", InpChannelId, ")");
      }

      pos = blockEnd;
   }
}

//+------------------------------------------------------------------+
//| Does the (upper-cased) text contain any of the given words?      |
//+------------------------------------------------------------------+
bool ContainsWord(const string upperText, const string &words[])
{
   for(int i = 0; i < ArraySize(words); i++)
      if(StringFind(upperText, words[i]) >= 0)
         return true;
   return false;
}

//+------------------------------------------------------------------+
//| Read the price that follows a keyword such as "SL" or "TP"       |
//+------------------------------------------------------------------+
bool ParseTaggedPrice(const string upperText, const string tag, double &price)
{
   int p = StringFind(upperText, tag);
   if(p < 0)
      return false;
   int i = p + StringLen(tag);
   int len = StringLen(upperText);
   // skip separators (: = space @)
   while(i < len)
   {
      ushort c = StringGetCharacter(upperText, i);
      if(c == ' ' || c == ':' || c == '=' || c == '@')
         i++;
      else
         break;
   }
   string num = ReadNumber(upperText, i);
   if(StringLen(num) == 0)
      return false;
   price = StringToDouble(num);
   return price > 0.0;
}

//+------------------------------------------------------------------+
//| Read every take-profit price: "TP 2360 TP 2370", "TP1: 2360" ... |
//+------------------------------------------------------------------+
int ParseTakeProfits(const string upperText, double &tps[])
{
   ArrayResize(tps, 0);
   int len = StringLen(upperText);
   int p   = 0;
   while((p = StringFind(upperText, "TP", p)) >= 0)
   {
      int i = p + 2;
      bool wordStart = (p == 0);
      if(!wordStart)
      {
         ushort prev = StringGetCharacter(upperText, p - 1);
         wordStart = !(prev >= 'A' && prev <= 'Z');
      }
      p = i;
      if(!wordStart)
         continue;

      // skip a single-digit TP index ("TP1 2360", "TP2: 2370")
      if(i + 1 < len)
      {
         ushort d = StringGetCharacter(upperText, i);
         ushort n = StringGetCharacter(upperText, i + 1);
         if(d >= '1' && d <= '9' && (n == ' ' || n == ':' || n == '=' || n == '@' || n == '-'))
            i++;
      }
      while(i < len)
      {
         ushort c = StringGetCharacter(upperText, i);
         if(c == ' ' || c == ':' || c == '=' || c == '@' || c == '-')
            i++;
         else
            break;
      }
      string num = ReadNumber(upperText, i);
      double price = StringToDouble(num);
      if(StringLen(num) > 0 && price > 0.0)
      {
         int k = ArraySize(tps);
         ArrayResize(tps, k + 1);
         tps[k] = price;
      }
   }
   return ArraySize(tps);
}

//+------------------------------------------------------------------+
//| Position of `word` in `text` as a whole word, or -1              |
//+------------------------------------------------------------------+
int FindWord(const string text, const string word)
{
   int tlen = StringLen(text);
   int wlen = StringLen(word);
   int p = 0;
   while((p = StringFind(text, word, p)) >= 0)
   {
      bool okL = (p == 0) || !IsAlnum(StringGetCharacter(text, p - 1));
      bool okR = (p + wlen >= tlen) || !IsAlnum(StringGetCharacter(text, p + wlen));
      if(okL && okR)
         return p;
      p++;
   }
   return -1;
}

bool IsAlnum(ushort c)
{
   return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9');
}

//+------------------------------------------------------------------+
//| Keep `sym` if `nameU` appears earlier (or longer at the same     |
//| position) than the best match so far                             |
//+------------------------------------------------------------------+
void MatchSymbolName(const string upperText, const string nameU, const string sym,
                     string &best, int &bestPos, int &bestLen)
{
   int p   = FindWord(upperText, nameU);
   int len = StringLen(nameU);
   if(p < 0 || (bestPos >= 0 && (p > bestPos || (p == bestPos && len <= bestLen))))
      return;
   best    = sym;
   bestPos = p;
   bestLen = len;
}

//+------------------------------------------------------------------+
//| Traded symbol named in the message (symbol or alias), or ""      |
//+------------------------------------------------------------------+
string ParseSymbol(const string upperText)
{
   string best = "";
   int    bestPos = -1, bestLen = 0;
   for(int i = 0; i < ArraySize(gSymbols); i++)
   {
      string u = gSymbols[i];
      StringToUpper(u);
      MatchSymbolName(upperText, u, gSymbols[i], best, bestPos, bestLen);
   }
   for(int i = 0; i < ArraySize(gAliasNames); i++)
      MatchSymbolName(upperText, gAliasNames[i], gAliasSyms[i], best, bestPos, bestLen);
   return best;
}

//+------------------------------------------------------------------+
//| Command: reply with the list of available commands               |
//+------------------------------------------------------------------+
void CmdHelp(long chatId)
{
   string m = "Available commands:\n";
   m += "trade status    - account equity, open trades + pending orders\n";
   m += "trade pnl       - realized profit/loss summary for today\n";
   m += "trade close     - close all live EA positions\n";
   m += "trade partials  - close 50% of each open EA position\n";
   m += "trade cancel    - delete all EA pending orders\n";
   m += "trade breakeven - move stop loss to entry\n";
   m += "trade help      - show this list";
   TelegramSend(chatId, m);
}

//+------------------------------------------------------------------+
//| Command: report account equity and every open position / order   |
//| EA-managed items (matching InpMagic) are highlighted with a       |
//| marker so it is clear which are controlled by this EA.            |
//+------------------------------------------------------------------+
void CmdStatus(long chatId)
{
   string ccy     = AccountInfoString(ACCOUNT_CURRENCY);
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);

   string m = "Account status\n";
   m += "Balance: " + DoubleToString(balance, 2) + " " + ccy + "\n";
   m += "Equity:  " + DoubleToString(equity, 2) + " " + ccy + "\n";
   m += "(*) = managed by this EA";

   int    count = 0, eaCount = 0;
   double floating = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;

      bool   isEA  = (PositionGetInteger(POSITION_MAGIC) == InpMagic);
      string psym  = PositionGetString(POSITION_SYMBOL);
      int    dig   = (int)SymbolInfoInteger(psym, SYMBOL_DIGITS);
      long   type  = PositionGetInteger(POSITION_TYPE);
      double vol   = PositionGetDouble(POSITION_VOLUME);
      double open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double slp   = PositionGetDouble(POSITION_SL);
      double tpp   = PositionGetDouble(POSITION_TP);
      double prof  = PositionGetDouble(POSITION_PROFIT);
      floating += prof;
      count++;
      if(isEA)
         eaCount++;

      m += "\n\n" + (isEA ? "* " : "  ") +
           "#" + IntegerToString((long)ticket) + "  " +
           (type == POSITION_TYPE_BUY ? "BUY" : "SELL") + " " +
           DoubleToString(vol, 2) + " " + psym +
           (isEA ? "  [EA]" : "") + "\n";
      m += "  entry " + DoubleToString(open, dig) +
           "  SL " + DoubleToString(slp, dig) +
           "  TP " + DoubleToString(tpp, dig) + "\n";
      m += "  P/L " + DoubleToString(prof, 2) + " " + ccy;
   }

   if(count == 0)
      m += "\n\nNo open positions.";
   else
      m += "\n\nOpen positions: " + IntegerToString(count) +
           " (" + IntegerToString(eaCount) + " EA)" +
           "   Floating P/L: " + DoubleToString(floating, 2) + " " + ccy;

   // --- pending orders -------------------------------------------------
   int pend = 0, eaPend = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;

      bool   isEA = (OrderGetInteger(ORDER_MAGIC) == InpMagic);
      string osym = OrderGetString(ORDER_SYMBOL);
      int    dig  = (int)SymbolInfoInteger(osym, SYMBOL_DIGITS);
      long   type = OrderGetInteger(ORDER_TYPE);
      double vol  = OrderGetDouble(ORDER_VOLUME_CURRENT);
      double prc  = OrderGetDouble(ORDER_PRICE_OPEN);
      double slp  = OrderGetDouble(ORDER_SL);
      double tpp  = OrderGetDouble(ORDER_TP);
      pend++;
      if(isEA)
         eaPend++;

      m += "\n\n" + (isEA ? "* " : "  ") +
           "#" + IntegerToString((long)ticket) + "  " +
           OrderTypeLabel(type) + " " +
           DoubleToString(vol, 2) + " " + osym +
           (isEA ? "  [EA]" : "") + "\n";
      m += "  @ " + DoubleToString(prc, dig) +
           "  SL " + DoubleToString(slp, dig) +
           "  TP " + DoubleToString(tpp, dig);
   }

   if(pend == 0)
      m += "\n\nNo pending orders.";
   else
      m += "\n\nPending orders: " + IntegerToString(pend) +
           " (" + IntegerToString(eaPend) + " EA)";

   TelegramSend(chatId, m);
}

//+------------------------------------------------------------------+
//| Human label for a pending order type                             |
//+------------------------------------------------------------------+
string OrderTypeLabel(long type)
{
   switch(type)
   {
      case ORDER_TYPE_BUY_LIMIT:  return "BUY LIMIT";
      case ORDER_TYPE_SELL_LIMIT: return "SELL LIMIT";
      case ORDER_TYPE_BUY_STOP:   return "BUY STOP";
      case ORDER_TYPE_SELL_STOP:  return "SELL STOP";
      case ORDER_TYPE_BUY:        return "BUY";
      case ORDER_TYPE_SELL:       return "SELL";
   }
   return "ORDER";
}

//+------------------------------------------------------------------+
//| Command: close every position opened by this EA                  |
//+------------------------------------------------------------------+
void CmdCloseAll(long chatId)
{
   int closed = 0, failed = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      if(gTrade.PositionClose(ticket))
         closed++;
      else
         failed++;
   }

   string m;
   if(closed == 0 && failed == 0)
      m = "No EA trades to close.";
   else
   {
      m = "Closed " + IntegerToString(closed) + " trade(s).";
      if(failed > 0)
         m += "  " + IntegerToString(failed) + " failed.";
   }
   TelegramSend(chatId, m);
}

//+------------------------------------------------------------------+
//| Command: close 50% of each open EA position                      |
//+------------------------------------------------------------------+
void CmdPartialClose(long chatId)
{
   int done = 0, skipped = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;

      string psym    = PositionGetString(POSITION_SYMBOL);
      double vol     = PositionGetDouble(POSITION_VOLUME);
      double minLot  = SymbolInfoDouble(psym, SYMBOL_VOLUME_MIN);
      double stepLot = SymbolInfoDouble(psym, SYMBOL_VOLUME_STEP);
      if(stepLot <= 0.0)
         stepLot = 0.01;

      // Round half the volume down to a valid lot step.
      double half = MathFloor((vol * 0.5) / stepLot) * stepLot;
      half = NormalizeDouble(half, 2);

      // Need at least minLot to close and minLot left on the remainder.
      if(half < minLot || (vol - half) < minLot)
      {
         skipped++;   // too small to split without breaking broker limits
         continue;
      }

      if(gTrade.PositionClosePartial(ticket, half))
         done++;
      else
         skipped++;
   }

   string m;
   if(done == 0 && skipped == 0)
      m = "No EA trades to partially close.";
   else
   {
      m = "Closed 50% on " + IntegerToString(done) + " trade(s).";
      if(skipped > 0)
         m += "  " + IntegerToString(skipped) +
              " skipped (too small to split or close failed).";
   }
   TelegramSend(chatId, m);
}

//+------------------------------------------------------------------+
//| Command: delete every pending order placed by this EA            |
//+------------------------------------------------------------------+
void CmdCancelPending(long chatId)
{
   int cancelled = 0, failed = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if(OrderGetInteger(ORDER_MAGIC) != InpMagic)
         continue;
      if(gTrade.OrderDelete(ticket))
         cancelled++;
      else
         failed++;
   }

   string m;
   if(cancelled == 0 && failed == 0)
      m = "No pending EA orders to cancel.";
   else
   {
      m = "Cancelled " + IntegerToString(cancelled) + " order(s).";
      if(failed > 0)
         m += "  " + IntegerToString(failed) + " failed.";
   }
   TelegramSend(chatId, m);
}

//+------------------------------------------------------------------+
//| Command: move each open EA position's stop loss to its entry     |
//+------------------------------------------------------------------+
void CmdBreakeven(long chatId)
{
   int moved = 0, skipped = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;

      string psym = PositionGetString(POSITION_SYMBOL);
      int    dig  = (int)SymbolInfoInteger(psym, SYMBOL_DIGITS);
      long   type = PositionGetInteger(POSITION_TYPE);
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double tpp  = PositionGetDouble(POSITION_TP);
      double be   = NormalizeDouble(open, dig);

      // Broker rejects a stop that sits too close to the current price.
      double point    = SymbolInfoDouble(psym, SYMBOL_POINT);
      long   stopLvl  = SymbolInfoInteger(psym, SYMBOL_TRADE_STOPS_LEVEL);
      double minDist  = stopLvl * point;
      double bid      = SymbolInfoDouble(psym, SYMBOL_BID);
      double ask      = SymbolInfoDouble(psym, SYMBOL_ASK);

      bool okDist;
      if(type == POSITION_TYPE_BUY)
         okDist = (bid - be >= minDist);   // SL must be below price
      else
         okDist = (be - ask >= minDist);   // SL must be above price

      if(okDist && gTrade.PositionModify(ticket, be, tpp))
         moved++;
      else
         skipped++;
   }

   string m;
   if(moved == 0 && skipped == 0)
      m = "No EA trades to modify.";
   else
   {
      m = "Breakeven applied to " + IntegerToString(moved) + " trade(s).";
      if(skipped > 0)
         m += "  " + IntegerToString(skipped) +
              " skipped (price too close to entry or modify failed).";
   }
   TelegramSend(chatId, m);
}

//+------------------------------------------------------------------+
//| Command: realized profit/loss summary for the current day        |
//| Sums closed deals from today's server-time midnight, restricted   |
//| to this EA's magic number.                                        |
//+------------------------------------------------------------------+
void CmdDailyPnL(long chatId)
{
   string ccy = AccountInfoString(ACCOUNT_CURRENCY);

   // Start of the current server day.
   MqlDateTime st;
   TimeToStruct(TimeCurrent(), st);
   st.hour = 0;
   st.min  = 0;
   st.sec  = 0;
   datetime dayStart = StructToTime(st);

   if(!HistorySelect(dayStart, TimeCurrent()))
   {
      TelegramSend(chatId, "Could not load trade history.");
      return;
   }

   int    wins = 0, losses = 0, trades = 0;
   double net = 0.0, grossProfit = 0.0, grossLoss = 0.0;
   double commission = 0.0, swap = 0.0;

   int deals = HistoryDealsTotal();
   for(int i = 0; i < deals; i++)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0)
         continue;
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != InpMagic)
         continue;
      // Only deals that closed exposure carry realized P/L.
      if(HistoryDealGetInteger(ticket, DEAL_ENTRY) != DEAL_ENTRY_OUT)
         continue;

      double profit = HistoryDealGetDouble(ticket, DEAL_PROFIT);
      double comm   = HistoryDealGetDouble(ticket, DEAL_COMMISSION);
      double sw     = HistoryDealGetDouble(ticket, DEAL_SWAP);

      commission += comm;
      swap       += sw;
      net        += profit + comm + sw;
      trades++;

      if(profit >= 0.0)
      {
         wins++;
         grossProfit += profit;
      }
      else
      {
         losses++;
         grossLoss += profit;
      }
   }

   string m = "Daily P/L (" + TimeToString(dayStart, TIME_DATE) + ")\n";
   if(trades == 0)
   {
      m += "No trades closed today.";
      TelegramSend(chatId, m);
      return;
   }

   double winRate = 100.0 * wins / trades;

   m += "Closed trades: " + IntegerToString(trades) + "\n";
   m += "Wins/Losses:   " + IntegerToString(wins) + " / " + IntegerToString(losses) +
        "  (" + DoubleToString(winRate, 1) + "% win)\n";
   m += "Gross profit:  " + DoubleToString(grossProfit, 2) + " " + ccy + "\n";
   m += "Gross loss:    " + DoubleToString(grossLoss, 2) + " " + ccy + "\n";
   m += "Commission:    " + DoubleToString(commission, 2) + " " + ccy + "\n";
   m += "Swap:          " + DoubleToString(swap, 2) + " " + ccy + "\n";
   m += "Net P/L:       " + DoubleToString(net, 2) + " " + ccy;

   TelegramSend(chatId, m);
}

//+------------------------------------------------------------------+
//| Detect and run a control command. Returns true if handled.       |
//| 'up' must be trimmed + upper-cased.                              |
//+------------------------------------------------------------------+
bool TryHandleCommand(const string up, long chatId)
{
   if(StringFind(up, "TRADE HELP") == 0)
   {
      CmdHelp(chatId);
      return true;
   }
   if(StringFind(up, "TRADE STATUS") == 0)
   {
      CmdStatus(chatId);
      return true;
   }
   if(StringFind(up, "TRADE PNL") == 0 || StringFind(up, "TRADE P/L") == 0)
   {
      CmdDailyPnL(chatId);
      return true;
   }
   if(StringFind(up, "TRADE CANCEL") == 0)
   {
      CmdCancelPending(chatId);
      return true;
   }
   if(StringFind(up, "TRADE PARTIALS") == 0 || StringFind(up, "TRADE PARTIAL") == 0)
   {
      CmdPartialClose(chatId);
      return true;
   }
   if(StringFind(up, "TRADE CLOSE") == 0)
   {
      CmdCloseAll(chatId);
      return true;
   }
   if(StringFind(up, "TRADE BREAKEVEN") == 0 || StringFind(up, "TRADE BE") == 0)
   {
      CmdBreakeven(chatId);
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| True if the same fingerprint was seen within InpDupWindowMin;    |
//| otherwise remember it. Expired entries are pruned.               |
//+------------------------------------------------------------------+
bool IsRepeatedSignal(const string fp)
{
   if(InpDupWindowMin <= 0)
      return false;
   datetime now = TimeCurrent();
   int  n = ArraySize(gSeenSig), keep = 0;
   bool found = false;
   for(int i = 0; i < n; i++)
   {
      if(now - gSeenTime[i] > InpDupWindowMin * 60)
         continue;
      if(gSeenSig[i] == fp)
         found = true;
      gSeenSig[keep]  = gSeenSig[i];
      gSeenTime[keep] = gSeenTime[i];
      keep++;
   }
   ArrayResize(gSeenSig, keep + (found ? 0 : 1));
   ArrayResize(gSeenTime, keep + (found ? 0 : 1));
   if(!found)
   {
      gSeenSig[keep]  = fp;
      gSeenTime[keep] = now;
   }
   return found;
}

//+------------------------------------------------------------------+
//| Parse one message and, if it is a valid signal, place the trade  |
//+------------------------------------------------------------------+
void HandleSignalText(const string rawText, long chatId)
{
   string up = rawText;
   StringTrimLeft(up);
   StringTrimRight(up);
   StringToUpper(up);

   // Control commands take priority over signal parsing.
   if(TryHandleCommand(up, chatId))
      return;

   bool isBuy  = ContainsWord(up, gBuyWords);
   bool isSell = ContainsWord(up, gSellWords);

   if(isBuy == isSell)   // neither, or ambiguous (both) -> ignore
   {
      if(InpLogAllUpdates && (isBuy || isSell))
         Print("Ambiguous signal ignored: ", rawText);
      return;
   }

   // Symbol --------------------------------------------------------------
   string sym = ParseSymbol(up);
   if(StringLen(sym) == 0)
   {
      Print("Signal names none of the traded symbols -> ignored: \"", rawText, "\"");
      return;
   }
   int dig = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);

   int pendingType = DetectPendingType(up);
   double sigEntry = 0.0;
   if(pendingType != -1)
      ParseEntryPrice(up, sigEntry);

   // Without an SL in the message, ExecuteSignal falls back to InpSLPoints (or ATR in SL_ATR mode).
   double sigSL = 0.0;
   double sigTPs[];
   ParseTaggedPrice(up, "SL", sigSL);
   if(InpUseSignalSLTP)
      ParseTakeProfits(up, sigTPs);

   if(sigSL <= 0.0)
      Print("No stop loss in signal -> using default stop (",
            InpSLMode == SL_ATR ? DoubleToString(InpSLAtrMult, 2) + " x ATR" : IntegerToString(InpSLPoints) + " points",
            "): \"", rawText, "\"");

   string tpLog = "";
   for(int k = 0; k < ArraySize(sigTPs); k++)
      tpLog += "  TP=" + DoubleToString(sigTPs[k], dig);

   string kind = PendingTypeLabel(pendingType, isBuy);
   string fp   = kind + " " + sym + " @" + DoubleToString(sigEntry, dig) +
                 " SL=" + DoubleToString(sigSL, dig) + tpLog;
   if(IsRepeatedSignal(fp))
   {
      Print("Duplicate of a signal from the last ", InpDupWindowMin, " min -> ignored: \"", rawText, "\"");
      TelegramSend(chatId, "Signal ignored: duplicate of a recent signal.");
      return;
   }

   Print("SIGNAL -> ", kind, " ", sym,
         (sigEntry > 0 ? "  @" + DoubleToString(sigEntry, dig) : ""),
         (sigSL > 0 ? "  SL=" + DoubleToString(sigSL, dig) : ""),
         tpLog,
         "  | \"", rawText, "\"");

   ExecuteSignal(sym, isBuy, pendingType, sigEntry, sigSL, sigTPs, chatId);
}

//+------------------------------------------------------------------+
//| Current ATR value (last closed bar)                              |
//+------------------------------------------------------------------+
double CurrentAtr(const string sym)
{
   int i = SymbolIndex(sym);
   if(i < 0 || i >= ArraySize(gAtrHandles) || gAtrHandles[i] == INVALID_HANDLE)
      return 0.0;
   double buf[];
   if(CopyBuffer(gAtrHandles[i], 0, 1, 1, buf) != 1)
      return 0.0;
   return buf[0];
}

//+------------------------------------------------------------------+
//| Normalize a lot size to symbol constraints and the user cap      |
//+------------------------------------------------------------------+
double NormalizeLot(const string sym, double lot)
{
   double minLot  = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double stepLot = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);

   if(stepLot <= 0.0)
      stepLot = 0.01;
   if(InpMaxLot > 0.0)
      maxLot = MathMin(maxLot, InpMaxLot);

   lot = MathFloor(lot / stepLot) * stepLot;
   lot = MathMax(minLot, MathMin(maxLot, lot));
   return NormalizeDouble(lot, 2);
}

//+------------------------------------------------------------------+
//| Losing trades among the last `lookback` closed EA positions      |
//+------------------------------------------------------------------+
int CountRecentLosses(const string sym, const int lookback, int &trades)
{
   trades = 0;
   if(!HistorySelect(0, TimeCurrent()))
      return 0;

   long   posIds[];
   double posNet[];
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
   {
      ulong deal = HistoryDealGetTicket(i);
      if(deal == 0)
         continue;
      if(HistoryDealGetString(deal, DEAL_SYMBOL) != sym)
         continue;
      if(HistoryDealGetInteger(deal, DEAL_MAGIC) != InpMagic)
         continue;
      long entry = HistoryDealGetInteger(deal, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY && entry != DEAL_ENTRY_INOUT)
         continue;

      long posId = HistoryDealGetInteger(deal, DEAL_POSITION_ID);
      if(PositionSelectByTicket((ulong)posId))
         continue;   // partially closed, still open

      double net = HistoryDealGetDouble(deal, DEAL_PROFIT) +
                   HistoryDealGetDouble(deal, DEAL_SWAP) +
                   HistoryDealGetDouble(deal, DEAL_COMMISSION);

      int n = ArraySize(posIds), idx = -1;
      for(int k = 0; k < n; k++)
         if(posIds[k] == posId) { idx = k; break; }

      if(idx >= 0)
         posNet[idx] += net;   // older partial close of a collected trade
      else if(n < lookback)
      {
         ArrayResize(posIds, n + 1);
         ArrayResize(posNet, n + 1);
         posIds[n] = posId;
         posNet[n] = net;
      }
   }

   trades = ArraySize(posIds);
   int losses = 0;
   for(int k = 0; k < trades; k++)
      if(posNet[k] < 0.0)
         losses++;
   return losses;
}

//+------------------------------------------------------------------+
//| Risk % for the next trade according to InpRiskMode               |
//+------------------------------------------------------------------+
double CurrentRiskPercent(const string sym)
{
   if(InpRiskMode != RISK_LOSS_ADAPTIVE)
      return InpRiskPercent;

   int trades = 0;
   int losses = CountRecentLosses(sym, InpLossLookback, trades);
   double f    = (double)MathMin(losses, InpLossRiskMaxAt) / InpLossRiskMaxAt;
   double risk = InpLossRiskMin + (InpLossRiskMax - InpLossRiskMin) * f;
   Print("Loss-adaptive risk ", sym, ": ", losses, " losses in last ", trades, " trades -> ",
         DoubleToString(risk, 2), "%");
   return risk;
}

//+------------------------------------------------------------------+
//| Position size from risk % and stop distance (price units)        |
//+------------------------------------------------------------------+
double CalcLot(const string sym, double slDistancePrice)
{
   if(InpRiskMode == RISK_FIXED_LOT || slDistancePrice <= 0.0)
      return NormalizeLot(sym, InpFixedLot);

   double balance   = AccountInfoDouble(ACCOUNT_BALANCE);
   double riskMoney = balance * CurrentRiskPercent(sym) / 100.0;

   double tickValue = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(tickValue <= 0.0 || tickSize <= 0.0)
      return NormalizeLot(sym, InpFixedLot);

   double moneyPerPricePerLot = tickValue / tickSize;
   double lossPerLot = slDistancePrice * moneyPerPricePerLot;
   if(lossPerLot <= 0.0)
      return NormalizeLot(sym, InpFixedLot);

   return NormalizeLot(sym, riskMoney / lossPerLot);
}

//+------------------------------------------------------------------+
//| Count open positions on this symbol for this magic               |
//+------------------------------------------------------------------+
int CountOpenPositions(const string sym, int &buyCount, int &sellCount)
{
   buyCount = 0;
   sellCount = 0;
   int total = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != sym)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      total++;
      if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY)
         buyCount++;
      else
         sellCount++;
   }
   return total;
}

//+------------------------------------------------------------------+
//| Close positions of the opposite direction (this symbol/magic)    |
//+------------------------------------------------------------------+
void CloseOpposite(const string sym, bool wantBuy)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != sym)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      long type = PositionGetInteger(POSITION_TYPE);
      bool isBuyPos = (type == POSITION_TYPE_BUY);
      if(isBuyPos != wantBuy)
         gTrade.PositionClose(ticket);
   }
}

//+------------------------------------------------------------------+
//| Delete pending orders of the opposite direction (symbol/magic)   |
//| Used by the anti-hedge guard so a queued opposite order cannot    |
//| later fill and create a hedge against the new position.           |
//+------------------------------------------------------------------+
void CancelOppositePending(const string sym, bool wantBuy)
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != sym)
         continue;
      if(OrderGetInteger(ORDER_MAGIC) != InpMagic)
         continue;
      long type = OrderGetInteger(ORDER_TYPE);
      bool isBuyOrder = (type == ORDER_TYPE_BUY_LIMIT || type == ORDER_TYPE_BUY_STOP);
      if(isBuyOrder != wantBuy)
         gTrade.OrderDelete(ticket);
   }
}

//+------------------------------------------------------------------+
//| Ensure SL/TP respect the broker minimum stop distance            |
//+------------------------------------------------------------------+
double EnforceStops(const string sym, double price, double level, bool isStopBelow)
{
   long stopLevel = SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL);
   double minDist = stopLevel * SymbolInfoDouble(sym, SYMBOL_POINT);
   if(minDist <= 0.0 || level <= 0.0)
      return level;

   if(isStopBelow)
   {
      if(price - level < minDist)
         level = price - minDist;
   }
   else
   {
      if(level - price < minDist)
         level = price + minDist;
   }
   return NormalizeDouble(level, (int)SymbolInfoInteger(sym, SYMBOL_DIGITS));
}

//+------------------------------------------------------------------+
//| Detect an explicit pending order type in the message.            |
//| Requires the direction word to sit next to LIMIT / STOP, e.g.    |
//| "BUY LIMIT" or "SELL STOP". Returns -1 for a market order.        |
//+------------------------------------------------------------------+
int DetectPendingType(const string up)
{
   for(int i = 0; i < ArraySize(gBuyWords); i++)
   {
      if(StringFind(up, gBuyWords[i] + " LIMIT") >= 0) return ORDER_TYPE_BUY_LIMIT;
      if(StringFind(up, gBuyWords[i] + " STOP")  >= 0) return ORDER_TYPE_BUY_STOP;
   }
   for(int i = 0; i < ArraySize(gSellWords); i++)
   {
      if(StringFind(up, gSellWords[i] + " LIMIT") >= 0) return ORDER_TYPE_SELL_LIMIT;
      if(StringFind(up, gSellWords[i] + " STOP")  >= 0) return ORDER_TYPE_SELL_STOP;
   }
   return -1;
}

//+------------------------------------------------------------------+
//| Human label for a signal (used only for logging)                 |
//+------------------------------------------------------------------+
string PendingTypeLabel(int pendingType, bool isBuy)
{
   switch(pendingType)
   {
      case ORDER_TYPE_BUY_LIMIT:  return "BUY LIMIT";
      case ORDER_TYPE_SELL_LIMIT: return "SELL LIMIT";
      case ORDER_TYPE_BUY_STOP:   return "BUY STOP";
      case ORDER_TYPE_SELL_STOP:  return "SELL STOP";
   }
   return isBuy ? "BUY" : "SELL";
}

//+------------------------------------------------------------------+
//| Parse the pending-order entry price (tagged @ / ENTRY / PRICE)   |
//+------------------------------------------------------------------+
bool ParseEntryPrice(const string up, double &price)
{
   if(ParseTaggedPrice(up, "ENTRY", price)) return true;
   if(ParseTaggedPrice(up, "@",     price)) return true;
   if(ParseTaggedPrice(up, "PRICE", price)) return true;
   return false;
}

//+------------------------------------------------------------------+
//| Validate a pending entry against the current price + stop level  |
//+------------------------------------------------------------------+
bool ValidatePendingEntry(const string sym, int type, double entry, double ask, double bid)
{
   int    dig     = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   long   stopLvl = SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL);
   double minDist = stopLvl * SymbolInfoDouble(sym, SYMBOL_POINT);
   bool   okDir   = true;
   string why     = "";

   switch(type)
   {
      case ORDER_TYPE_BUY_LIMIT:  okDir = (entry <= ask - minDist); why = "buy limit must be below ask";  break;
      case ORDER_TYPE_SELL_LIMIT: okDir = (entry >= bid + minDist); why = "sell limit must be above bid"; break;
      case ORDER_TYPE_BUY_STOP:   okDir = (entry >= ask + minDist); why = "buy stop must be above ask";   break;
      case ORDER_TYPE_SELL_STOP:  okDir = (entry <= bid - minDist); why = "sell stop must be below bid";  break;
   }

   if(!okDir)
      Print(sym, " pending entry ", DoubleToString(entry, dig), " invalid: ", why,
            " (ask=", DoubleToString(ask, dig), " bid=", DoubleToString(bid, dig),
            " minDist=", DoubleToString(minDist, dig), ") -> skip.");
   return okDir;
}

//+------------------------------------------------------------------+
//| Build SL/TP and send the order (market or pending)               |
//+------------------------------------------------------------------+
void ExecuteSignal(const string sym, bool isBuy, int pendingType, double sigEntry, double sigSL, const double &sigTPs[], long chatId)
{
   bool   isPending = (pendingType != -1);
   int    dig   = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   double bid = SymbolInfoDouble(sym, SYMBOL_BID);
   gTrade.SetTypeFillingBySymbol(sym);

   // --- spread gate (market only) -------------------------------------
   if(!isPending && InpMaxSpreadPoints > 0)
   {
      long spread = SymbolInfoInteger(sym, SYMBOL_SPREAD);
      if(spread > InpMaxSpreadPoints)
      {
         Print(sym, " spread ", spread, " > max ", InpMaxSpreadPoints, " -> skip.");
         return;
      }
   }

   // --- anti-hedge guard (market and pending) -------------------------
   // Guarantee a single net direction per symbol: before entering, close
   // any opposite live positions and cancel any opposite pending orders.
   // This runs for pending orders too, so a queued order cannot later fill
   // against an existing position and create a hedge.
   if(InpPreventHedging)
   {
      CloseOpposite(sym, isBuy);
      CancelOppositePending(sym, isBuy);
   }

   // --- position management (market only) -----------------------------
   // Close-opposite and the per-symbol cap act on live positions, so they
   // are only meaningful for immediate market fills.
   int buyCount = 0, sellCount = 0;
   CountOpenPositions(sym, buyCount, sellCount);

   if(!isPending && InpCloseOpposite && !InpPreventHedging)
      CloseOpposite(sym, isBuy);

   if(!isPending && InpMaxOpenPerSymbol > 0)
   {
      int sameDir = isBuy ? buyCount : sellCount;
      if(sameDir >= InpMaxOpenPerSymbol)
      {
         Print(sym, " max open positions (", InpMaxOpenPerSymbol, ") reached -> skip.");
         return;
      }
   }

   // --- entry price ----------------------------------------------------
   double entry;
   if(isPending)
   {
      if(sigEntry <= 0.0)
      {
         Print("Pending order needs an entry price (e.g. \"@ 1.2345\") -> skip.");
         return;
      }
      entry = NormalizeDouble(sigEntry, dig);
      if(!ValidatePendingEntry(sym, pendingType, entry, ask, bid))
         return;
   }
   else
   {
      entry = isBuy ? ask : bid;
      if(entry <= 0.0)
      {
         Print("No price available -> skip.");
         return;
      }
   }

   // --- stop distance --------------------------------------------------
   double slDist = 0.0;
   if(InpSLMode == SL_ATR)
   {
      double atr = CurrentAtr(sym);
      if(atr <= 0.0)
      {
         Print("ATR unavailable -> skip.");
         return;
      }
      slDist = atr * InpSLAtrMult;
   }
   else
   {
      slDist = InpSLPoints * point;
   }

   double sl = 0.0;

   // Prefer explicit prices from the signal when present & sane.
   if(sigSL > 0.0)
   {
      sl = sigSL;
      slDist = MathAbs(entry - sl);
   }
   else
   {
      sl = isBuy ? (entry - slDist) : (entry + slDist);
   }

   if(slDist <= 0.0)
   {
      Print("Invalid stop distance -> skip.");
      return;
   }

   // --- take profits: one leg per valid signal TP ---------------------
   double tps[];
   int    nTP = 0;
   for(int k = 0; k < ArraySize(sigTPs); k++)
   {
      double t = NormalizeDouble(sigTPs[k], dig);
      if(isBuy ? (t <= entry) : (t >= entry))
      {
         Print("TP ", DoubleToString(t, dig), " is on the wrong side of entry ",
               DoubleToString(entry, dig), " -> dropped.");
         continue;
      }
      ArrayResize(tps, nTP + 1);
      tps[nTP] = t;
      nTP++;
   }
   if(nTP == 0)
   {
      double tpDist = (InpTPMode == TP_RISK_REWARD) ? slDist * InpRiskReward
                                                    : InpTPPoints * point;
      ArrayResize(tps, 1);
      tps[0] = NormalizeDouble(isBuy ? (entry + tpDist) : (entry - tpDist), dig);
      nTP = 1;
   }

   sl = NormalizeDouble(sl, dig);
   sl = EnforceStops(sym, entry, sl, isBuy);          // buy: SL below entry
   for(int k = 0; k < nTP; k++)
      tps[k] = EnforceStops(sym, entry, tps[k], !isBuy); // buy: TP above entry

   // Split the total risk equally; drop the last TPs if a leg would fall below the min lot.
   double totalLot = CalcLot(sym, MathAbs(entry - sl));
   double minLot   = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   if(minLot > 0.0 && nTP > 1)
   {
      int maxLegs = (int)MathMax(1.0, MathFloor(totalLot / minLot + 1e-9));
      if(nTP > maxLegs)
      {
         Print("Lot ", DoubleToString(totalLot, 2), " too small for ", nTP,
               " legs -> using the first ", maxLegs, " TP(s).");
         nTP = maxLegs;
      }
   }
   double lot = (nTP > 1) ? NormalizeLot(sym, totalLot / nTP) : totalLot;

   string label  = PendingTypeLabel(pendingType, isBuy);
   string comment = InpTradeComment + "_" + StringSubstr(EnumToString((ENUM_TIMEFRAMES)_Period), 7);
   int    opened = 0;
   double fillPrice = entry;
   string legs   = "";

   for(int k = 0; k < nTP; k++)
   {
      double tp    = tps[k];
      string tpTag = (nTP > 1) ? "TP" + IntegerToString(k + 1) : "TP";
      bool   ok    = false;

      if(!isPending)
      {
         if(isBuy)
            ok = gTrade.Buy(lot, sym, 0.0, sl, tp, comment);
         else
            ok = gTrade.Sell(lot, sym, 0.0, sl, tp, comment);
      }
      else
      {
         switch(pendingType)
         {
            case ORDER_TYPE_BUY_LIMIT:
               ok = gTrade.BuyLimit(lot, entry, sym, sl, tp, ORDER_TIME_GTC, 0, comment);
               break;
            case ORDER_TYPE_SELL_LIMIT:
               ok = gTrade.SellLimit(lot, entry, sym, sl, tp, ORDER_TIME_GTC, 0, comment);
               break;
            case ORDER_TYPE_BUY_STOP:
               ok = gTrade.BuyStop(lot, entry, sym, sl, tp, ORDER_TIME_GTC, 0, comment);
               break;
            case ORDER_TYPE_SELL_STOP:
               ok = gTrade.SellStop(lot, entry, sym, sl, tp, ORDER_TIME_GTC, 0, comment);
               break;
         }
      }

      legs += "\n" + tpTag + " " + DoubleToString(tp, dig) + "  " + DoubleToString(lot, 2) + " lot";
      if(ok)
      {
         if(opened == 0 && gTrade.ResultPrice() > 0.0)
            fillPrice = gTrade.ResultPrice();
         opened++;
         Print("Order placed: ", label, " ", lot, " ", sym,
               "  @", DoubleToString(entry, dig),
               "  SL=", DoubleToString(sl, dig),
               "  ", tpTag, "=", DoubleToString(tp, dig));
         if(gTrade.ResultOrder() > 0)
            legs += "  #" + IntegerToString((long)gTrade.ResultOrder());
      }
      else
      {
         Print("Order FAILED (", tpTag, "): retcode=", gTrade.ResultRetcode(),
               " (", gTrade.ResultRetcodeDescription(), ")");
         legs += "  FAILED retcode " + IntegerToString(gTrade.ResultRetcode()) +
                 " (" + gTrade.ResultRetcodeDescription() + ")";
      }
   }

   // Report the result back to Telegram.
   string m;
   if(opened > 0)
   {
      m = isPending ? "Pending order placed" : "Trade opened";
      if(opened < nTP)
         m += " (" + IntegerToString(opened) + "/" + IntegerToString(nTP) + ")";
   }
   else
      m = "Order FAILED";
   m += "\n" + label + " " + DoubleToString(lot * nTP, 2) + " " + sym + "\n";
   if(opened > 0)
      m += "Entry " + DoubleToString(fillPrice, dig) + "\n";
   m += "SL " + DoubleToString(sl, dig);
   m += legs;
   TelegramSend(chatId, m);
}

//+------------------------------------------------------------------+
