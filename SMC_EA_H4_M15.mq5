//+------------------------------------------------------------------+
//|                                              SMC_EA_H4_M15.mq5   |
//|  Standalone SMC EA (v1.96): H4 CHoCH + Reversal Confirm Exit     |
//+------------------------------------------------------------------+
#property copyright "SMC Intraday EA (H4/M15) - H4 CHoCH Exit Engine"
#property version   "1.96"
#property strict

#include <Trade\Trade.mqh>

#define BULLISH_LEG 1
#define BEARISH_LEG 0
#define BULLISH      1
#define BEARISH     -1

enum ENUM_BIAS_SOURCE
{
   BIAS_EXTERNAL = 0, // Cấu trúc chính (External)
   BIAS_INTERNAL = 1  // Cấu trúc nội bộ (Internal)
};

enum ENUM_EXIT_MODE
{
   EXIT_BY_SWING_BREAK       = 0, // Thoát khi phá Swing đảo chiều trên khung vào lệnh
   EXIT_BY_H4_CHOCH_CONFIRM  = 1  // Thoát khi có H4 CHoCH + nến H4 xác nhận đảo chiều
};

input group "=== 1. Timeframes & History ==="
input ENUM_TIMEFRAMES InpHighTimeframe     = PERIOD_H4;   // Khung xu hướng lớn (HTF)
input ENUM_TIMEFRAMES InpEntryTimeframe    = PERIOD_M15;  // Khung vào lệnh (LTF)
input int             InpMaxM15Bars        = 0;           // Giới hạn nến M15 (0 = toàn bộ lịch sử)
input int             InpH4LookbackBars    = 600;         // Số nến H4 dựng cấu trúc

input group "=== 2. Structure & Trend Definition ==="
input int              InpM15SwingLength    = 20;            // Độ dài Swing M15 (External)
input int              InpM15InternalLength = 5;             // Độ dài nhịp nhỏ M15 (Internal)
input int              InpH4ExtLength       = 12;            // Độ dài Swing H4 (External)
input int              InpH4IntLength       = 4;             // Độ dài nhịp nhỏ H4 (Internal)
input ENUM_BIAS_SOURCE InpH4BiasSource      = BIAS_EXTERNAL; // Nguồn xác định xu hướng H4
input ENUM_BIAS_SOURCE InpM15BiasSource     = BIAS_EXTERNAL; // Nguồn xác định xu hướng M15
input bool             InpRequireH4Align    = true;          // Bắt buộc M15 cùng chiều H4
input bool             InpAllowNeutralH4   = false;         // false = thuần trend (không vào khi H4 = 0)

input group "=== 3. POI & Entry Rules (XAUUSDm 3-Digit) ==="
input int    InpPoiLookback     = 24;    // Số nến M15 quét tìm vùng FVG gần nhất
input int    InpMinPoiPts       = 100;   // Độ rộng vùng tối thiểu (points)
input double InpMaxPoiPenPct    = 80.0;  // Mức đâm xuyên tối đa cho phép (%)
input int    InpMinBodyPts      = 30;    // Thân nến xác nhận tối thiểu (points)
input bool   InpConfirmMidZone  = false; // true = đóng cửa vượt 50% vùng; false = vượt biên vùng
input int    InpSlBufferPts     = 300;   // Đệm SL ngoài biên vùng (points)
input int    InpMinSlPts        = 200;   // Khoảng SL tối thiểu (points)
input int    InpMaxSlPts        = 15000; // Khoảng SL tối đa (points)

input group "=== 4. Structure Exit & Execution ==="
input ENUM_EXIT_MODE InpExitMode        = EXIT_BY_H4_CHOCH_CONFIRM; // Cơ chế thoát lệnh theo cấu trúc
input ENUM_BIAS_SOURCE InpExitSwingSource = BIAS_EXTERNAL;               // Nguồn Swing dùng khi thoát theo Swing M15
input ENUM_BIAS_SOURCE InpH4ExitSource    = BIAS_EXTERNAL;               // Nguồn cấu trúc H4 dùng kiểm tra CHoCH thoát
input double           InpLots            = 0.01;                       // Khối lượng cố định mỗi lệnh
input ulong            InpMagicNumber     = 20261203;                   // Magic Number riêng của EA
input int              InpMaxPositions    = 1;                          // Số vị thế mở tối đa cùng lúc
input ulong            InpSlippagePts     = 30;                         // Độ trượt giá tối đa (points)

struct SPivot
{
   double   currentLevel;
   double   lastLevel;
   bool     crossed;
   datetime barTime;
   int      barIndex;
};

CTrade g_trade;

//--- M15 state
SPivot g_curExtHigh, g_curExtLow;
SPivot g_curIntHigh,   g_curIntLow;
int    g_curExtTrend = 0, g_curIntTrend = 0;
int    g_curExtLeg   = 0, g_curPrevExtLeg = 0; bool g_curExtLegInit = false;
int    g_curIntLeg   = 0, g_curPrevIntLeg = 0; bool g_curIntLegInit = false;

//--- H4 state & cache
SPivot   g_highExtHigh, g_highExtLow;
SPivot   g_highIntHigh, g_highIntLow;
int      g_highExtTrend = 0, g_highIntTrend = 0;
int      g_highExtLeg   = 0, g_highPrevExtLeg = 0; bool g_highExtLegInit = false;
int      g_highIntLeg   = 0, g_highPrevIntLeg = 0; bool g_highIntLegInit = false;
datetime g_lastH4BarTime = 0;

//--- H4 last closed bar reversal confirmation state
bool   g_h4HasLastClosed   = false;
double g_h4LastClosedOpen  = 0.0;
double g_h4LastClosedClose = 0.0;
double g_h4LastClosedHigh  = 0.0;
double g_h4LastClosedLow   = 0.0;

//--- Execution tracking
datetime g_lastProcessedBar  = 0;
bool     g_engineInitialized = false;
bool     g_summaryPrinted    = false;

//--- Bộ đếm phễu điều kiện & thoát cấu trúc
ulong g_cntBarEvaluated = 0;
ulong g_cntHasM15Bias   = 0;
ulong g_cntHasH4Bias    = 0;
ulong g_cntBiasAligned  = 0;
ulong g_cntPoiFound     = 0;
ulong g_cntPoiTouched   = 0;
ulong g_cntConfirmOk    = 0;
ulong g_cntSlValid      = 0;
ulong g_cntOrderSent    = 0;
ulong g_cntOrderOk      = 0;
ulong g_cntSwingExits   = 0;
ulong g_cntH4ChochExits = 0;

void ResetEngineState()
{
   ZeroMemory(g_curExtHigh);
   ZeroMemory(g_curExtLow);
   ZeroMemory(g_curIntHigh);
   ZeroMemory(g_curIntLow);
   ZeroMemory(g_highExtHigh);
   ZeroMemory(g_highExtLow);
   ZeroMemory(g_highIntHigh);
   ZeroMemory(g_highIntLow);

   g_curExtTrend  = 0;
   g_curIntTrend  = 0;
   g_highExtTrend = 0;
   g_highIntTrend = 0;

   g_curExtLeg  = 0; g_curPrevExtLeg  = 0; g_curExtLegInit  = false;
   g_curIntLeg  = 0; g_curPrevIntLeg  = 0; g_curIntLegInit  = false;
   g_highExtLeg = 0; g_highPrevExtLeg = 0; g_highExtLegInit = false;
   g_highIntLeg = 0; g_highPrevIntLeg = 0; g_highIntLegInit = false;

   g_h4HasLastClosed   = false;
   g_h4LastClosedOpen  = 0.0;
   g_h4LastClosedClose = 0.0;
   g_h4LastClosedHigh  = 0.0;
   g_h4LastClosedLow   = 0.0;

   g_lastH4BarTime     = 0;
   g_lastProcessedBar  = 0;
   g_engineInitialized = false;
}

void PrintFunnelSummary(string reasonTag)
{
   if(g_summaryPrinted)
      return;
   g_summaryPrinted = true;

   Print("=== SMC_EA_H4_M15 v1.96 FUNNEL SUMMARY (", reasonTag, ") ===");
   Print("1. Nến đánh giá (Bars evaluated) : ", g_cntBarEvaluated);
   Print("2a. Có M15 bias (!=0)           : ", g_cntHasM15Bias);
   Print("2b. Có H4 bias (!=0)            : ", g_cntHasH4Bias);
   Print("2c. Đạt HTF/M15 bias (Align OK)  : ", g_cntBiasAligned);
   Print("3. Tìm thấy vùng FVG hợp lệ      : ", g_cntPoiFound);
   Print("4. Nến chạm vùng (POI touched)   : ", g_cntPoiTouched);
   Print("5. Nến xác nhận (Confirm OK)     : ", g_cntConfirmOk);
   Print("6. Hợp lệ SL (SL range OK)       : ", g_cntSlValid);
   Print("7. Gửi lệnh / Khớp thành công    : ", g_cntOrderSent, " / ", g_cntOrderOk);
   Print("8a. Thoát theo Swing M15         : ", g_cntSwingExits);
   Print("8b. Thoát H4 CHoCH + Xác nhận    : ", g_cntH4ChochExits);
   Print("=========================================================");
}

double MaxHighSeries(const double &high[], int start_idx, int count, int total)
{
   if(count <= 0 || start_idx < 0 || start_idx >= total) return -DBL_MAX;
   int end_idx = MathMin(total - 1, start_idx + count - 1);
   double m = high[start_idx];
   for(int i = start_idx + 1; i <= end_idx; i++)
      if(high[i] > m) m = high[i];
   return m;
}

double MinLowSeries(const double &low[], int start_idx, int count, int total)
{
   if(count <= 0 || start_idx < 0 || start_idx >= total) return DBL_MAX;
   int end_idx = MathMin(total - 1, start_idx + count - 1);
   double m = low[start_idx];
   for(int i = start_idx + 1; i <= end_idx; i++)
      if(low[i] < m) m = low[i];
   return m;
}

int CalcLegSeries(int size, int idx, const double &high[], const double &low[], int total, int &leg_state)
{
   if(idx + size >= total) return leg_state;

   double hi_after = MaxHighSeries(high, idx, size, total);
   double lo_after = MinLowSeries(low,   idx, size, total);

   if(high[idx + size] > hi_after)
      leg_state = BEARISH_LEG;
   else if(low[idx + size] < lo_after)
      leg_state = BULLISH_LEG;

   return leg_state;
}

void StepPivotSeries(int size, int idx, const datetime &time[], const double &high[], const double &low[],
                     int total, int &leg_state, int &prev_leg, bool &leg_init,
                     SPivot &pivHigh, SPivot &pivLow)
{
   if(idx + size >= total) return;

   int cur_leg = CalcLegSeries(size, idx, high, low, total, leg_state);
   if(!leg_init)
   {
      prev_leg = cur_leg;
      leg_init = true;
      return;
   }

   int diff = cur_leg - prev_leg;
   prev_leg = cur_leg;

   if(diff == 1)
   {
      pivLow.lastLevel    = pivLow.currentLevel;
      pivLow.currentLevel = low[idx + size];
      pivLow.crossed      = false;
      pivLow.barTime      = time[idx + size];
      pivLow.barIndex     = idx + size;
   }
   else if(diff == -1)
   {
      pivHigh.lastLevel    = pivHigh.currentLevel;
      pivHigh.currentLevel = high[idx + size];
      pivHigh.crossed      = false;
      pivHigh.barTime      = time[idx + size];
      pivHigh.barIndex     = idx + size;
   }
}

void StepTrendSeries(int idx, const double &close[], int total,
                     SPivot &pivHigh, SPivot &pivLow, int &trend_bias,
                     bool checkUniqueVsCurExt, double pointVal)
{
   if(idx < 0 || idx + 1 >= total) return;

   bool uniqBull = checkUniqueVsCurExt ? (MathAbs(pivHigh.currentLevel - g_curExtHigh.currentLevel) > pointVal) : true;
   if(pivHigh.currentLevel > 0.0 && !pivHigh.crossed && uniqBull)
   {
      if(close[idx + 1] <= pivHigh.currentLevel && close[idx] > pivHigh.currentLevel)
      {
         pivHigh.crossed = true;
         trend_bias      = BULLISH;
      }
   }

   bool uniqBear = checkUniqueVsCurExt ? (MathAbs(pivLow.currentLevel - g_curExtLow.currentLevel) > pointVal) : true;
   if(pivLow.currentLevel > 0.0 && !pivLow.crossed && uniqBear)
   {
      if(close[idx + 1] >= pivLow.currentLevel && close[idx] < pivLow.currentLevel)
      {
         pivLow.crossed = true;
         trend_bias     = BEARISH;
      }
   }
}

void RefreshHigherTimeframeCache(datetime refBarTime, double pointVal)
{
   if(InpHighTimeframe == InpEntryTimeframe)
   {
      g_highExtTrend = g_curExtTrend;
      g_highIntTrend = g_curIntTrend;
      return;
   }

   int maxLookback = MathMax(InpH4ExtLength, InpH4IntLength) + 3;
   int reqBars = MathMax(InpH4LookbackBars, maxLookback + 10);

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(_Symbol, InpHighTimeframe, refBarTime, reqBars, rates);
   if(copied <= maxLookback) return;

   int startPos = 0;
   while(startPos < copied && rates[startPos].time >= refBarTime)
      startPos++;
   int validCount = copied - startPos;
   if(validCount <= maxLookback) return;

   if(rates[startPos].time == g_lastH4BarTime) return;
   g_lastH4BarTime = rates[startPos].time;

   g_h4HasLastClosed   = true;
   g_h4LastClosedOpen  = rates[startPos].open;
   g_h4LastClosedClose = rates[startPos].close;
   g_h4LastClosedHigh  = rates[startPos].high;
   g_h4LastClosedLow   = rates[startPos].low;

   datetime h_time[];
   double   h_high[], h_low[], h_close[];
   ArrayResize(h_time,  validCount);
   ArrayResize(h_high,  validCount);
   ArrayResize(h_low,   validCount);
   ArrayResize(h_close, validCount);

   for(int i = 0; i < validCount; i++)
   {
      int src = startPos + i;
      h_time[i]  = rates[src].time;
      h_high[i]  = rates[src].high;
      h_low[i]   = rates[src].low;
      h_close[i] = rates[src].close;
   }

   ZeroMemory(g_highExtHigh);
   ZeroMemory(g_highExtLow);
   ZeroMemory(g_highIntHigh);
   ZeroMemory(g_highIntLow);
   g_highExtTrend = 0;
   g_highIntTrend = 0;
   g_highExtLeg = 0; g_highPrevExtLeg = 0; g_highExtLegInit = false;
   g_highIntLeg = 0; g_highPrevIntLeg = 0; g_highIntLegInit = false;

   for(int i = validCount - 2; i >= 0; i--)
   {
      StepPivotSeries(InpH4ExtLength, i, h_time, h_high, h_low, validCount,
                      g_highExtLeg, g_highPrevExtLeg, g_highExtLegInit, g_highExtHigh, g_highExtLow);
      StepPivotSeries(InpH4IntLength, i, h_time, h_high, h_low, validCount,
                      g_highIntLeg, g_highPrevIntLeg, g_highIntLegInit, g_highIntHigh, g_highIntLow);

      StepTrendSeries(i, h_close, validCount, g_highExtHigh, g_highExtLow, g_highExtTrend, false, pointVal);
      StepTrendSeries(i, h_close, validCount, g_highIntHigh, g_highIntLow, g_highIntTrend, false, pointVal);
   }
}

void StepEngineToBar(int shiftIdx, const datetime &time[], const double &high[],
                     const double &low[], const double &close[], int total, double pointVal)
{
   RefreshHigherTimeframeCache(time[shiftIdx], pointVal);

   StepPivotSeries(InpM15SwingLength, shiftIdx, time, high, low, total,
                   g_curExtLeg, g_curPrevExtLeg, g_curExtLegInit, g_curExtHigh, g_curExtLow);
   StepPivotSeries(InpM15InternalLength, shiftIdx, time, high, low, total,
                   g_curIntLeg, g_curPrevIntLeg, g_curIntLegInit, g_curIntHigh, g_curIntLow);

   StepTrendSeries(shiftIdx, close, total, g_curExtHigh, g_curExtLow, g_curExtTrend, false, pointVal);
   StepTrendSeries(shiftIdx, close, total, g_curIntHigh, g_curIntLow, g_curIntTrend, true,  pointVal);
}

int GetExplicitBias(ENUM_BIAS_SOURCE src, int extTrend, int intTrend)
{
   return (src == BIAS_INTERNAL) ? intTrend : extTrend;
}

double GetExitSwingHigh()
{
   return (InpExitSwingSource == BIAS_INTERNAL) ? g_curIntHigh.currentLevel : g_curExtHigh.currentLevel;
}

double GetExitSwingLow()
{
   return (InpExitSwingSource == BIAS_INTERNAL) ? g_curIntLow.currentLevel : g_curExtLow.currentLevel;
}

bool HasH4BearishChochConfirm()
{
   if(!g_h4HasLastClosed)
      return false;

   int h4Trend = GetExplicitBias(InpH4ExitSource, g_highExtTrend, g_highIntTrend);
   double pivLow = (InpH4ExitSource == BIAS_INTERNAL) ? g_highIntLow.currentLevel : g_highExtLow.currentLevel;

   bool chochBear = (h4Trend == BEARISH);
   bool candleBearConfirm = (g_h4LastClosedClose < g_h4LastClosedOpen) &&
                            (pivLow <= 0.0 || g_h4LastClosedClose < pivLow);

   return (chochBear && candleBearConfirm);
}

bool HasH4BullishChochConfirm()
{
   if(!g_h4HasLastClosed)
      return false;

   int h4Trend = GetExplicitBias(InpH4ExitSource, g_highExtTrend, g_highIntTrend);
   double pivHigh = (InpH4ExitSource == BIAS_INTERNAL) ? g_highIntHigh.currentLevel : g_highExtHigh.currentLevel;

   bool chochBull = (h4Trend == BULLISH);
   bool candleBullConfirm = (g_h4LastClosedClose > g_h4LastClosedOpen) &&
                            (pivHigh <= 0.0 || g_h4LastClosedClose > pivHigh);

   return (chochBull && candleBullConfirm);
}

void ManageStructureExits(double lastClosedClose)
{
   if(InpExitMode == EXIT_BY_SWING_BREAK)
   {
      double swingHigh = GetExitSwingHigh();
      double swingLow  = GetExitSwingLow();

      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
         if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagicNumber) continue;

         long posType = PositionGetInteger(POSITION_TYPE);
         if(posType == POSITION_TYPE_BUY && swingLow > 0.0 && lastClosedClose < swingLow)
         {
            if(g_trade.PositionClose(ticket))
               g_cntSwingExits++;
         }
         else if(posType == POSITION_TYPE_SELL && swingHigh > 0.0 && lastClosedClose > swingHigh)
         {
            if(g_trade.PositionClose(ticket))
               g_cntSwingExits++;
         }
      }
      return;
   }

   if(InpExitMode == EXIT_BY_H4_CHOCH_CONFIRM)
   {
      bool exitBuy  = HasH4BearishChochConfirm();
      bool exitSell = HasH4BullishChochConfirm();
      if(!exitBuy && !exitSell)
         return;

      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
         if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagicNumber) continue;

         long posType = PositionGetInteger(POSITION_TYPE);
         if(posType == POSITION_TYPE_BUY && exitBuy)
         {
            if(g_trade.PositionClose(ticket))
               g_cntH4ChochExits++;
         }
         else if(posType == POSITION_TYPE_SELL && exitSell)
         {
            if(g_trade.PositionClose(ticket))
               g_cntH4ChochExits++;
         }
      }
   }
}

int CountMyPositions()
{
   int total = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
         PositionGetInteger(POSITION_MAGIC) == (long)InpMagicNumber)
         total++;
   }
   return total;
}

bool FindQualityPoiZone(int bias, const MqlRates &rates[], int count, double pointVal,
                        double &zoneTop, double &zoneBottom)
{
   double minGap = MathMax(1.0, (double)InpMinPoiPts) * pointVal;
   double maxPen = MathMax(0.0, MathMin(99.0, InpMaxPoiPenPct));
   int limit = MathMin(count - 3, InpPoiLookback + 2);

   for(int i = 2; i <= limit; i++)
   {
      if(bias > 0)
      {
         if(rates[i - 1].low > rates[i + 1].high)
         {
            double top = rates[i - 1].low;
            double bot = rates[i + 1].high;
            double gap = top - bot;
            if(gap < minGap) continue;

            double deepestLow = top;
            bool pierced = false;
            for(int k = i - 1; k >= 2; k--)
            {
               if(rates[k].close < bot) { pierced = true; break; }
               if(rates[k].low < deepestLow) deepestLow = rates[k].low;
            }
            if(pierced) continue;

            double penPct = (deepestLow < top) ? (((top - deepestLow) / gap) * 100.0) : 0.0;
            if(penPct > maxPen) continue;

            zoneTop    = top;
            zoneBottom = bot;
            return true;
         }
      }
      else if(bias < 0)
      {
         if(rates[i - 1].high < rates[i + 1].low)
         {
            double top = rates[i + 1].low;
            double bot = rates[i - 1].high;
            double gap = top - bot;
            if(gap < minGap) continue;

            double highestHigh = bot;
            bool pierced = false;
            for(int k = i - 1; k >= 2; k--)
            {
               if(rates[k].close > top) { pierced = true; break; }
               if(rates[k].high > highestHigh) highestHigh = rates[k].high;
            }
            if(pierced) continue;

            double penPct = (highestHigh > bot) ? (((highestHigh - bot) / gap) * 100.0) : 0.0;
            if(penPct > maxPen) continue;

            zoneTop    = top;
            zoneBottom = bot;
            return true;
         }
      }
   }
   return false;
}

int OnInit()
{
   g_summaryPrinted = false;

   g_cntBarEvaluated = 0;
   g_cntHasM15Bias   = 0;
   g_cntHasH4Bias    = 0;
   g_cntBiasAligned  = 0;
   g_cntPoiFound     = 0;
   g_cntPoiTouched   = 0;
   g_cntConfirmOk    = 0;
   g_cntSlValid      = 0;
   g_cntOrderSent    = 0;
   g_cntOrderOk      = 0;
   g_cntSwingExits   = 0;
   g_cntH4ChochExits = 0;

   g_trade.SetExpertMagicNumber(InpMagicNumber);
   g_trade.SetDeviationInPoints(InpSlippagePts);

   ResetEngineState();
   return INIT_SUCCEEDED;
}

double OnTester()
{
   PrintFunnelSummary("OnTester");
   return 0.0;
}

void OnDeinit(const int reason)
{
   PrintFunnelSummary("OnDeinit:" + IntegerToString(reason));
}

void OnTick()
{
   datetime curBarTime = iTime(_Symbol, InpEntryTimeframe, 0);
   if(curBarTime == 0 || curBarTime == g_lastProcessedBar)
      return;

   int minNeed = MathMax(InpM15SwingLength, InpM15InternalLength) + InpPoiLookback + 8;
   int reqHistory = (InpMaxM15Bars > 0) ? MathMax(InpMaxM15Bars + 5, minNeed + 20) : MathMax(3000, minNeed + 20);

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(_Symbol, InpEntryTimeframe, 0, reqHistory, rates);
   if(copied <= MathMax(InpM15SwingLength, InpM15InternalLength) + 3)
      return;

   int maxScan = (InpMaxM15Bars > 0) ? MathMin(copied - 1, InpMaxM15Bars) : (copied - 1);
   int totalWindow = MathMin(copied, maxScan + 1);
   if(totalWindow <= MathMax(InpM15SwingLength, InpM15InternalLength) + 3)
      return;

   datetime time[];
   double   high[], low[], close[];
   ArrayResize(time,  totalWindow);
   ArrayResize(high,  totalWindow);
   ArrayResize(low,   totalWindow);
   ArrayResize(close, totalWindow);

   for(int i = 0; i < totalWindow; i++)
   {
      time[i]  = rates[i].time;
      high[i]  = rates[i].high;
      low[i]   = rates[i].low;
      close[i] = rates[i].close;
   }

   double point  = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int    digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(point <= 0.0)
      return;

   if(!g_engineInitialized)
   {
      for(int idx = totalWindow - 2; idx >= 1; idx--)
         StepEngineToBar(idx, time, high, low, close, totalWindow, point);

      g_engineInitialized = true;
      g_lastProcessedBar  = curBarTime;
      return;
   }

   StepEngineToBar(1, time, high, low, close, totalWindow, point);
   g_lastProcessedBar = curBarTime;
   g_cntBarEvaluated++;

   ManageStructureExits(rates[1].close);

   if(CountMyPositions() >= InpMaxPositions)
      return;

   int m15Bias = GetExplicitBias(InpM15BiasSource, g_curExtTrend, g_curIntTrend);
   int h4Bias  = GetExplicitBias(InpH4BiasSource,  g_highExtTrend, g_highIntTrend);

   if(m15Bias != 0) g_cntHasM15Bias++;
   if(h4Bias  != 0) g_cntHasH4Bias++;

   if(m15Bias == 0)
      return;

   if(InpRequireH4Align)
   {
      if(h4Bias == 0 && !InpAllowNeutralH4)
         return;
      if(h4Bias != 0 && h4Bias != m15Bias)
         return;
   }
   g_cntBiasAligned++;

   double zoneTop = 0.0, zoneBottom = 0.0;
   if(!FindQualityPoiZone(m15Bias, rates, totalWindow, point, zoneTop, zoneBottom))
      return;
   g_cntPoiFound++;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0)
      return;

   bool touchedZone = (rates[1].low <= zoneTop) && (rates[1].high >= zoneBottom);
   if(!touchedZone)
      return;
   g_cntPoiTouched++;

   double bodyPts = MathAbs(rates[1].close - rates[1].open) / point;
   double zoneMid = 0.5 * (zoneTop + zoneBottom);

   if(m15Bias > 0)
   {
      bool levelOk = InpConfirmMidZone ? (rates[1].close > zoneMid) : (rates[1].close > zoneBottom);
      bool bullConfirm = (rates[1].close > rates[1].open) && levelOk && (bodyPts >= (double)InpMinBodyPts);
      if(!bullConfirm) return;
      g_cntConfirmOk++;

      double rawSl  = zoneBottom - InpSlBufferPts * point;
      double slDist = ask - rawSl;
      if(slDist < InpMinSlPts * point || slDist > InpMaxSlPts * point || slDist <= 0.0)
         return;
      g_cntSlValid++;

      double sl = NormalizeDouble(rawSl, digits);
      g_cntOrderSent++;
      if(g_trade.Buy(InpLots, _Symbol, ask, sl, 0.0, "SMC_POI_LONG"))
         g_cntOrderOk++;
      else
         Print("Buy thất bại | Retcode: ", g_trade.ResultRetcode(), " | ", g_trade.ResultRetcodeDescription());
   }
   else if(m15Bias < 0)
   {
      bool levelOk = InpConfirmMidZone ? (rates[1].close < zoneMid) : (rates[1].close < zoneTop);
      bool bearConfirm = (rates[1].close < rates[1].open) && levelOk && (bodyPts >= (double)InpMinBodyPts);
      if(!bearConfirm) return;
      g_cntConfirmOk++;

      double rawSl  = zoneTop + InpSlBufferPts * point;
      double slDist = rawSl - bid;
      if(slDist < InpMinSlPts * point || slDist > InpMaxSlPts * point || slDist <= 0.0)
         return;
      g_cntSlValid++;

      double sl = NormalizeDouble(rawSl, digits);
      g_cntOrderSent++;
      if(g_trade.Sell(InpLots, _Symbol, bid, sl, 0.0, "SMC_POI_SHORT"))
         g_cntOrderOk++;
      else
         Print("Sell thất bại | Retcode: ", g_trade.ResultRetcode(), " | ", g_trade.ResultRetcodeDescription());
   }
}
