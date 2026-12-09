//+------------------------------------------------------------------+
//|  PnL Dashboard                                                   |
//|  Closed and open PnL of all trades on the account, grouped by    |
//|  trade comment + symbol, drawn as a table on the chart.          |
//+------------------------------------------------------------------+
#property copyright "PnL Dashboard"
#property version   "1.00"
#property strict

#include <Generic\HashMap.mqh>

//-------------------------------------------------------------------
// INPUTS
//-------------------------------------------------------------------
input group "=== Data ==="
input datetime StartDate      = D'1970.01.01 00:00'; // Count trades closed from (server time)
input int      RefreshSeconds = 5;                   // Refresh interval (seconds)

input group "=== Layout ==="
input int    XOffset     = 10;           // X offset from the upper-left corner (px)
input int    YOffset     = 20;           // Y offset from the upper-left corner (px)
input string FontName    = "Consolas";   // Font
input int    FontSize    = 9;            // Font size
input color  BgColor     = C'25,25,25';  // Background
input color  BorderColor = clrDimGray;   // Border / separators
input color  HeaderColor = clrSilver;    // Header / total text
input color  TextColor   = clrWhite;     // Row text
input color  ProfitColor = clrLimeGreen; // Positive PnL
input color  LossColor   = clrTomato;    // Negative PnL

//-------------------------------------------------------------------
// GLOBALS
//-------------------------------------------------------------------
#define PREFIX "PnLDash_"
#define NCOLS  5

struct Row
{
   string comment;
   string symbol;
   int    trades;
   double pnl;
   double openPnl;
};

Row Rows[];

//--- Index of the row for comment + symbol, created if missing
int RowFor(CHashMap<string, int> &rowIdx, string comment, string symbol)
{
   string c   = (comment == "") ? "(no comment)" : comment;
   string key = c + "|" + symbol;
   int r;
   if(!rowIdx.TryGetValue(key, r))
   {
      r = ArraySize(Rows);
      ArrayResize(Rows, r + 1);
      Rows[r].comment = c;
      Rows[r].symbol  = symbol;
      Rows[r].trades  = 0;
      Rows[r].pnl     = 0.0;
      Rows[r].openPnl = 0.0;
      rowIdx.Add(key, r);
   }
   return r;
}

//-------------------------------------------------------------------
// DATA
//-------------------------------------------------------------------
//--- Rebuild Rows[] from the deal history: one trade = one fully closed position
void Collect()
{
   ArrayResize(Rows, 0);
   if(!HistorySelect(0, TimeCurrent() + 86400)) return;

   CHashMap<ulong, int> posIdx;
   ulong    pId[];
   string   pComment[], pSymbol[];
   double   pPnl[];
   datetime pLastExit[]; // 0 = no exit deal yet
   int n = 0;

   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      long type = HistoryDealGetInteger(d, DEAL_TYPE);
      if(type != DEAL_TYPE_BUY && type != DEAL_TYPE_SELL) continue;

      ulong pid = (ulong)HistoryDealGetInteger(d, DEAL_POSITION_ID);
      int k;
      if(!posIdx.TryGetValue(pid, k))
      {
         k = n++;
         ArrayResize(pId, n, 1000);
         ArrayResize(pComment, n, 1000);
         ArrayResize(pSymbol, n, 1000);
         ArrayResize(pPnl, n, 1000);
         ArrayResize(pLastExit, n, 1000);
         pId[k]       = pid;
         pComment[k]  = "";
         pSymbol[k]   = HistoryDealGetString(d, DEAL_SYMBOL);
         pPnl[k]      = 0.0;
         pLastExit[k] = 0;
         posIdx.Add(pid, k);
      }

      // Exit deals carry broker comments like "[tp ...]", so the EA's comment comes from the entry deal
      long entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(entry == DEAL_ENTRY_IN && pComment[k] == "")
         pComment[k] = HistoryDealGetString(d, DEAL_COMMENT);
      else if(entry != DEAL_ENTRY_IN)
         pLastExit[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME);

      pPnl[k] += HistoryDealGetDouble(d, DEAL_PROFIT)
               + HistoryDealGetDouble(d, DEAL_SWAP)
               + HistoryDealGetDouble(d, DEAL_COMMISSION)
               + HistoryDealGetDouble(d, DEAL_FEE);
   }

   CHashMap<string, int> rowIdx;
   for(int k = 0; k < n; k++)
   {
      if(pLastExit[k] == 0 || pLastExit[k] < StartDate) continue;
      if(PositionSelectByTicket(pId[k])) continue; // partially closed, still open

      int r = RowFor(rowIdx, pComment[k], pSymbol[k]);
      Rows[r].trades++;
      Rows[r].pnl += pPnl[k];
   }

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(PositionGetTicket(i) == 0) continue;
      int r = RowFor(rowIdx, PositionGetString(POSITION_COMMENT), PositionGetString(POSITION_SYMBOL));
      Rows[r].openPnl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }

   // Sort by comment, then symbol
   for(int i = 1; i < ArraySize(Rows); i++)
   {
      Row tmp = Rows[i];
      int j = i - 1;
      while(j >= 0 && (StringCompare(Rows[j].comment, tmp.comment) > 0 ||
                       (Rows[j].comment == tmp.comment && StringCompare(Rows[j].symbol, tmp.symbol) > 0)))
      {
         Rows[j + 1] = Rows[j];
         j--;
      }
      Rows[j + 1] = tmp;
   }
}

//-------------------------------------------------------------------
// DRAWING
//-------------------------------------------------------------------
color PnlColor(double pnl)
{
   if(pnl > 0) return ProfitColor;
   if(pnl < 0) return LossColor;
   return TextColor;
}

void Rect(string name, int x, int y, int w, int h, color bg, color border)
{
   ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, name, OBJPROP_COLOR, border);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
}

void Label(string name, int x, int y, string text, color clr, ENUM_ANCHOR_POINT anchor)
{
   ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, anchor);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetString (0, name, OBJPROP_TEXT, text);
   ObjectSetString (0, name, OBJPROP_FONT, FontName);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, FontSize);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
}

void Draw()
{
   ObjectsDeleteAll(0, PREFIX);

   int nr    = ArraySize(Rows);
   int lines = nr + 2; // header + rows + total
   string txt[][NCOLS];
   color  clr[][NCOLS];
   ArrayResize(txt, lines);
   ArrayResize(clr, lines);

   txt[0][0] = "Trade comment";
   txt[0][1] = "Asset";
   txt[0][2] = "#Trades";
   txt[0][3] = "Closed PnL (" + AccountInfoString(ACCOUNT_CURRENCY) + ")";
   txt[0][4] = "Open PnL (" + AccountInfoString(ACCOUNT_CURRENCY) + ")";
   for(int c = 0; c < NCOLS; c++)
      clr[0][c] = HeaderColor;

   int    sumTrades = 0;
   double sumPnl    = 0.0;
   double sumOpen   = 0.0;
   for(int r = 0; r < nr; r++)
   {
      txt[r + 1][0] = Rows[r].comment;
      txt[r + 1][1] = Rows[r].symbol;
      txt[r + 1][2] = IntegerToString(Rows[r].trades);
      txt[r + 1][3] = DoubleToString(Rows[r].pnl, 2);
      clr[r + 1][0] = TextColor;
      clr[r + 1][1] = TextColor;
      clr[r + 1][2] = TextColor;
      txt[r + 1][4] = DoubleToString(Rows[r].openPnl, 2);
      clr[r + 1][3] = PnlColor(Rows[r].pnl);
      clr[r + 1][4] = PnlColor(Rows[r].openPnl);
      sumTrades += Rows[r].trades;
      sumPnl    += Rows[r].pnl;
      sumOpen   += Rows[r].openPnl;
   }

   int t = lines - 1;
   txt[t][0] = "TOTAL";
   txt[t][1] = "";
   txt[t][2] = IntegerToString(sumTrades);
   txt[t][3] = DoubleToString(sumPnl, 2);
   txt[t][4] = DoubleToString(sumOpen, 2);
   clr[t][0] = HeaderColor;
   clr[t][1] = HeaderColor;
   clr[t][2] = HeaderColor;
   clr[t][3] = PnlColor(sumPnl);
   clr[t][4] = PnlColor(sumOpen);

   // Column widths from the rendered text size
   TextSetFont(FontName, -FontSize * 10);
   int colW[NCOLS];
   ArrayInitialize(colW, 0);
   int lineH = 0;
   for(int l = 0; l < lines; l++)
      for(int c = 0; c < NCOLS; c++)
      {
         uint w = 0, h = 0;
         TextGetSize(txt[l][c], w, h);
         colW[c] = MathMax(colW[c], (int)w);
         lineH   = MathMax(lineH, (int)h);
      }
   lineH += 6;

   const int pad = 8, gap = 18;
   int colX[NCOLS];
   int x = XOffset + pad;
   for(int c = 0; c < NCOLS; c++)
   {
      colX[c] = x;
      x += colW[c] + gap;
   }
   int width  = x - gap + pad - XOffset;
   int height = lines * lineH + 2 * pad;

   Rect(PREFIX + "bg", XOffset, YOffset, width, height, BgColor, BorderColor);
   Rect(PREFIX + "sepHead",  XOffset + pad, YOffset + pad + lineH - 3,     width - 2 * pad, 1, BorderColor, BorderColor);
   Rect(PREFIX + "sepTotal", XOffset + pad, YOffset + pad + t * lineH - 3, width - 2 * pad, 1, BorderColor, BorderColor);

   for(int l = 0; l < lines; l++)
   {
      int y = YOffset + pad + l * lineH;
      for(int c = 0; c < NCOLS; c++)
      {
         if(txt[l][c] == "") continue;
         bool rightAlign = (c >= 2);
         Label(StringFormat("%sc%d_%d", PREFIX, l, c),
               rightAlign ? colX[c] + colW[c] : colX[c], y,
               txt[l][c], clr[l][c],
               rightAlign ? ANCHOR_RIGHT_UPPER : ANCHOR_LEFT_UPPER);
      }
   }
}

void Refresh()
{
   Collect();
   Draw();
   ChartRedraw();
}

//-------------------------------------------------------------------
// EVENTS
//-------------------------------------------------------------------
int OnInit()
{
   if(RefreshSeconds <= 0 || FontSize <= 0)
   {
      Print("PnL Dashboard: RefreshSeconds and FontSize must be > 0.");
      return INIT_PARAMETERS_INCORRECT;
   }
   EventSetTimer(RefreshSeconds);
   Refresh();
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   ObjectsDeleteAll(0, PREFIX);
   ChartRedraw();
}

void OnTimer()
{
   Refresh();
}

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD)
      Refresh();
}

//+------------------------------------------------------------------+
