//+------------------------------------------------------------------+
//|                                                      EA-lnW.mq5  |
//|  EMA 55 / 253 / 720 / 1440 pullback EA  (XAUUSDm, M5 + M15)       |
//|                                                                  |
//|  BUY : price above EMA720 & EMA1440 (EMA720 > EMA1440)           |
//|        pullback touches EMA720  -> BUY #1                        |
//|        pullback touches EMA1440 -> BUY #2                        |
//|        TP = most recent swing high of that TF                    |
//|  SELL: price below EMA720 & EMA1440 (EMA720 < EMA1440)           |
//|        bounce touches EMA720    -> SELL #1                       |
//|        bounce touches EMA1440   -> SELL #2                       |
//|        TP = most recent swing low of that TF                     |
//|  Entries are evaluated on M5 and M15 (switchable).               |
//|  EMAs are drawn on the chart on whatever TF it is switched to.   |
//|  Account type: HEDGING required (2 positions per setup).         |
//+------------------------------------------------------------------+
#property copyright "EA-lnW"
#property version   "1.00"
#property strict

#include <Trade/Trade.mqh>

//--- EMAs
input int    InpEma1            = 55;
input int    InpEma2            = 253;
input int    InpEma3            = 720;     // entry level 1
input int    InpEma4            = 1440;    // entry level 2
input bool   InpDrawEMA         = true;    // show the 4 EMAs on the chart (every TF)

//--- trading
input bool   InpTradeM5         = true;
input bool   InpTradeM15        = true;
input double InpLot1            = 0.01;    // lot of order #1 (EMA720)
input double InpLot2            = 0.01;    // lot of order #2 (EMA1440)
input long   InpMagic           = 720144;
input bool   InpRequireTrend    = true;    // BUY needs EMA720>EMA1440, SELL needs EMA720<EMA1440
input double InpTouchTolPts     = 0;       // extra points of tolerance before the EMA is "touched"

//--- stop loss (not specified in the strategy -> option)
input double InpSLPoints        = 15000;   // SL distance in points (15000 = $15 on XAUUSDm). 0 = no SL
input double InpSLBeyondEma     = 0;       // >0: SL = beyond EMA1440 by this many points (overrides InpSLPoints)

//--- take profit = swing
input int    InpSwingN          = 5;       // bars on each side to confirm a swing high/low
input int    InpSwingLookback   = 300;     // how many bars back to search
input double InpMinTPPts        = 3000;    // swing must be at least this far from entry, else look further back
input double InpFallbackTPPts   = 10000;   // TP if no valid swing is found (0 = no TP)

//--- guards
input int    InpMaxSpreadPts    = 350;     // skip when spread is wider (0 = off)
input int    InpMaxPositions    = 8;       // total open positions of this EA
input int    InpDeviation       = 50;
input bool   InpShowPanel       = true;

CTrade trade;

struct TfCtx
{
   ENUM_TIMEFRAMES tf;
   bool            enabled;
   int             h[4];          // EMA handles
   bool            buyArmed;      // price was above both EMAs, waiting for pullback
   bool            sellArmed;
};
TfCtx g_tf[2];

int    g_chartH[4];
string g_chartNames[4];
int    g_period[4];
datetime g_lastFail = 0;

//+------------------------------------------------------------------+
string TfName(ENUM_TIMEFRAMES tf)
{
   if(tf==PERIOD_M5)  return "M5";
   if(tf==PERIOD_M15) return "M15";
   return EnumToString(tf);
}
//+------------------------------------------------------------------+
int OnInit()
{
   g_period[0]=InpEma1; g_period[1]=InpEma2; g_period[2]=InpEma3; g_period[3]=InpEma4;

   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE)!=ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
      Print("WARNING: account is not HEDGING - the 2nd order of a setup will not open as a separate position.");

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpDeviation);
   trade.SetTypeFillingBySymbol(_Symbol);

   g_tf[0].tf=PERIOD_M5;  g_tf[0].enabled=InpTradeM5;
   g_tf[1].tf=PERIOD_M15; g_tf[1].enabled=InpTradeM15;
   for(int i=0;i<2;i++)
   {
      g_tf[i].buyArmed=false; g_tf[i].sellArmed=false;
      for(int k=0;k<4;k++)
      {
         g_tf[i].h[k]=iMA(_Symbol,g_tf[i].tf,g_period[k],0,MODE_EMA,PRICE_CLOSE);
         if(g_tf[i].h[k]==INVALID_HANDLE){ Print("iMA failed ",TfName(g_tf[i].tf)," ",g_period[k]); return INIT_FAILED; }
      }
   }

   // draw the EMAs on the chart for the CURRENT chart timeframe (re-added on every TF switch)
   for(int k=0;k<4;k++){ g_chartH[k]=INVALID_HANDLE; g_chartNames[k]=""; }
   if(InpDrawEMA)
   {
      for(int k=0;k<4;k++)
      {
         g_chartH[k]=iMA(_Symbol,_Period,g_period[k],0,MODE_EMA,PRICE_CLOSE);
         if(g_chartH[k]!=INVALID_HANDLE && ChartIndicatorAdd(0,0,g_chartH[k]))
         {
            int n=ChartIndicatorsTotal(0,0);
            g_chartNames[k]=ChartIndicatorName(0,0,n-1);
         }
      }
   }
   EventSetTimer(1);
   Print("EA-lnW started on ",_Symbol," chart TF=",EnumToString(_Period));
   return INIT_SUCCEEDED;
}
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   for(int k=0;k<4;k++)
      if(g_chartNames[k]!="") ChartIndicatorDelete(0,0,g_chartNames[k]);
   for(int k=0;k<4;k++) if(g_chartH[k]!=INVALID_HANDLE) IndicatorRelease(g_chartH[k]);
   for(int i=0;i<2;i++)
      for(int k=0;k<4;k++) if(g_tf[i].h[k]!=INVALID_HANDLE) IndicatorRelease(g_tf[i].h[k]);
   Comment("");
}
//+------------------------------------------------------------------+
bool GetEma(int i,double &e55,double &e253,double &e720,double &e1440)
{
   double b[1];
   double v[4];
   for(int k=0;k<4;k++)
   {
      if(CopyBuffer(g_tf[i].h[k],0,0,1,b)!=1) return false;
      v[k]=b[0];
   }
   e55=v[0]; e253=v[1]; e720=v[2]; e1440=v[3];
   return (e720>0 && e1440>0);
}
//+------------------------------------------------------------------+
// count own positions of a TF/direction, per leg ("B1","B2","S1","S2")
bool HasLeg(const string tfName,const string leg)
{
   string want="LNW-"+tfName+"-"+leg;
   for(int p=PositionsTotal()-1;p>=0;p--)
   {
      ulong t=PositionGetTicket(p);
      if(t==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      if(PositionGetString(POSITION_COMMENT)==want) return true;
   }
   return false;
}
int CountOwn()
{
   int c=0;
   for(int p=PositionsTotal()-1;p>=0;p--)
   {
      ulong t=PositionGetTicket(p);
      if(t==0) continue;
      if(PositionGetString(POSITION_SYMBOL)==_Symbol && PositionGetInteger(POSITION_MAGIC)==InpMagic) c++;
   }
   return c;
}
// was a leg of this TF/side opened since the setup was armed? (kept in globals so a closed
// TP/SL position does not re-open inside the same pullback)
string GVName(const string tfName,const string leg){ return "LNW_"+_Symbol+"_"+tfName+"_"+leg; }
bool   LegDone(const string tfName,const string leg){ return GlobalVariableCheck(GVName(tfName,leg)) && GlobalVariableGet(GVName(tfName,leg))>0; }
void   SetLegDone(const string tfName,const string leg,bool v){ GlobalVariableSet(GVName(tfName,leg),v?1.0:0.0); }

//+------------------------------------------------------------------+
// most recent confirmed swing high (isHigh) / low beyond 'ref' by at least minDist
double FindSwing(ENUM_TIMEFRAMES tf,bool isHigh,double ref,double minDist)
{
   int n=InpSwingN;
   int cnt=InpSwingLookback+2*n+2;
   double a[];
   ArraySetAsSeries(a,true);
   int got = isHigh ? CopyHigh(_Symbol,tf,0,cnt,a) : CopyLow(_Symbol,tf,0,cnt,a);
   if(got<2*n+3) return 0;
   for(int i=n+1;i<got-n;i++)
   {
      bool ok=true;
      for(int j=1;j<=n && ok;j++)
      {
         if(isHigh){ if(a[i]<=a[i-j] || a[i]<a[i+j]) ok=false; }
         else      { if(a[i]>=a[i-j] || a[i]>a[i+j]) ok=false; }
      }
      if(!ok) continue;
      if(isHigh && a[i]>=ref+minDist) return a[i];
      if(!isHigh && a[i]<=ref-minDist) return a[i];
   }
   return 0;
}
//+------------------------------------------------------------------+
bool SpreadOK()
{
   if(InpMaxSpreadPts<=0) return true;
   return (int)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD)<=InpMaxSpreadPts;
}
double NormLot(double lot)
{
   double mn=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double mx=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   double st=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   if(st<=0) st=0.01;
   lot=MathFloor(lot/st+1e-9)*st;
   return MathMax(mn,MathMin(mx,lot));
}
//+------------------------------------------------------------------+
void OpenLeg(int i,bool isBuy,int leg,double lot,double ema1440)
{
   string tfn=TfName(g_tf[i].tf);
   string legName=(isBuy?"B":"S")+IntegerToString(leg);
   if(HasLeg(tfn,legName) || LegDone(tfn,legName)) return;
   if(CountOwn()>=InpMaxPositions) return;
   if(!SpreadOK()) return;
   if(TimeCurrent()-g_lastFail<30) return;      // back-off after a failed order

   double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double pt =_Point;
   double entry=isBuy?ask:bid;
   int    digits=_Digits;
   long   stopsLvl=SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL);
   double minDist=(stopsLvl+SymbolInfoInteger(_Symbol,SYMBOL_SPREAD))*pt;

   // --- TP = swing of that TF
   double tp=FindSwing(g_tf[i].tf,isBuy,entry,InpMinTPPts*pt);
   if(tp<=0 && InpFallbackTPPts>0) tp=isBuy?entry+InpFallbackTPPts*pt:entry-InpFallbackTPPts*pt;
   if(tp>0 && MathAbs(tp-entry)<minDist) tp=isBuy?entry+minDist:entry-minDist;

   // --- SL
   double sl=0;
   if(InpSLBeyondEma>0)      sl=isBuy?ema1440-InpSLBeyondEma*pt:ema1440+InpSLBeyondEma*pt;
   else if(InpSLPoints>0)    sl=isBuy?entry-InpSLPoints*pt:entry+InpSLPoints*pt;
   if(sl>0 && MathAbs(entry-sl)<minDist) sl=isBuy?entry-minDist:entry+minDist;
   if(sl>0) sl=NormalizeDouble(sl,digits);
   if(tp>0) tp=NormalizeDouble(tp,digits);

   string cmt="LNW-"+tfn+"-"+legName;
   lot=NormLot(lot);
   bool ok = isBuy ? trade.Buy(lot,_Symbol,0,sl,tp,cmt) : trade.Sell(lot,_Symbol,0,sl,tp,cmt);
   if(ok && (trade.ResultRetcode()==TRADE_RETCODE_DONE || trade.ResultRetcode()==TRADE_RETCODE_PLACED))
   {
      SetLegDone(tfn,legName,true);
      PrintFormat("EA-lnW %s %s lot=%.2f entry=%.3f SL=%.3f TP=%.3f",cmt,isBuy?"BUY":"SELL",lot,entry,sl,tp);
   }
   else
   {
      g_lastFail=TimeCurrent();
      PrintFormat("EA-lnW order FAILED %s ret=%d %s",cmt,trade.ResultRetcode(),trade.ResultRetcodeDescription());
   }
}
//+------------------------------------------------------------------+
void ProcessTf(int i)
{
   if(!g_tf[i].enabled) return;
   double e55,e253,e720,e1440;
   if(!GetEma(i,e55,e253,e720,e1440)) return;

   string tfn=TfName(g_tf[i].tf);
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double tol=InpTouchTolPts*_Point;

   double hiEma=MathMax(e720,e1440), loEma=MathMin(e720,e1440);
   double c1=iClose(_Symbol,g_tf[i].tf,1);          // last closed bar

   bool upTrend  = !InpRequireTrend || e720>e1440;
   bool dnTrend  = !InpRequireTrend || e720<e1440;

   // ---------- BUY setup ----------
   // arm: a closed bar is above both EMAs and no leg is currently open -> new setup (reset legs)
   if(upTrend && c1>hiEma && !HasLeg(tfn,"B1") && !HasLeg(tfn,"B2"))
   {
      if(!g_tf[i].buyArmed){ g_tf[i].buyArmed=true; SetLegDone(tfn,"B1",false); SetLegDone(tfn,"B2",false); }
   }
   if(!upTrend) g_tf[i].buyArmed=false;
   if(g_tf[i].buyArmed)
   {
      if(ask<=e720+tol)  OpenLeg(i,true,1,InpLot1,e1440);
      if(ask<=e1440+tol) OpenLeg(i,true,2,InpLot2,e1440);
   }

   // ---------- SELL setup ----------
   if(dnTrend && c1<loEma && !HasLeg(tfn,"S1") && !HasLeg(tfn,"S2"))
   {
      if(!g_tf[i].sellArmed){ g_tf[i].sellArmed=true; SetLegDone(tfn,"S1",false); SetLegDone(tfn,"S2",false); }
   }
   if(!dnTrend) g_tf[i].sellArmed=false;
   if(g_tf[i].sellArmed)
   {
      if(bid>=e720-tol)  OpenLeg(i,false,1,InpLot1,e1440);
      if(bid>=e1440-tol) OpenLeg(i,false,2,InpLot2,e1440);
   }
}
//+------------------------------------------------------------------+
void OnTick()
{
   for(int i=0;i<2;i++) ProcessTf(i);
}
//+------------------------------------------------------------------+
void OnTimer()
{
   if(!InpShowPanel) return;
   string s="EA-lnW | "+_Symbol+" | spread "+IntegerToString((int)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD))
            +" | open "+IntegerToString(CountOwn())+"/"+IntegerToString(InpMaxPositions)+"\n";
   for(int i=0;i<2;i++)
   {
      double e55,e253,e720,e1440;
      string tfn=TfName(g_tf[i].tf);
      if(!g_tf[i].enabled){ s+=tfn+": OFF\n"; continue; }
      if(!GetEma(i,e55,e253,e720,e1440)){ s+=tfn+": loading EMA...\n"; continue; }
      s+=StringFormat("%s  EMA720=%.2f  EMA1440=%.2f  trend=%s  BUYarm=%s [B1:%s B2:%s]  SELLarm=%s [S1:%s S2:%s]\n",
            tfn,e720,e1440,(e720>e1440?"UP":"DOWN"),
            g_tf[i].buyArmed?"Y":"-",  (HasLeg(tfn,"B1")?"open":(LegDone(tfn,"B1")?"done":"-")),(HasLeg(tfn,"B2")?"open":(LegDone(tfn,"B2")?"done":"-")),
            g_tf[i].sellArmed?"Y":"-", (HasLeg(tfn,"S1")?"open":(LegDone(tfn,"S1")?"done":"-")),(HasLeg(tfn,"S2")?"open":(LegDone(tfn,"S2")?"done":"-")));
   }
   Comment(s);
}
//+------------------------------------------------------------------+
