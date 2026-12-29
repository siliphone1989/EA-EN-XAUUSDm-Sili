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
input int    InpEmaBars         = 500;     // how many bars of EMA lines to draw

//--- trading
input bool   InpTradeM5         = true;
input bool   InpTradeM15        = true;
input double InpLot             = 0.01;    // lot per order (fixed 0.01)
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

//--- dashboard
input bool   InpShowDash        = true;
input int    InpPanelX          = 10;
input int    InpPanelY          = 20;
input string InpFont            = "Segoe UI";
input int    InpLogEverySec     = 10;      // iteration log interval
input bool   InpStartPaused     = false;   // start with new entries paused

#define PFX "LNWD_"
void DrawDash();
void ClearDash();
void RemoveDash();
void RemoveEmaLines();
void DrawEma(const bool full);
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
bool     g_paused = false, g_minimized = false, g_dead = false;
string   g_lastAction = "-", g_lastResult = "-";
int      g_iter = 0;
datetime g_lastLogT = 0;
double   g_v[2][4];                 // cached EMA values per TF
struct LogRow { int n; string t; double bid; int sprd; string s5; string s15; int pos; string act; };
LogRow   g_log[20];
int      g_logCnt = 0;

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
         g_chartH[k]=iMA(_Symbol,_Period,g_period[k],0,MODE_EMA,PRICE_CLOSE);   // data only, lines are drawn by the EA
   }
   g_dead=false;
   g_paused=InpStartPaused;
   EventSetTimer(1);
   DrawEma(true);
   DrawDash();
   Print("EA-lnW started on ",_Symbol," chart TF=",EnumToString(_Period));
   return INIT_SUCCEEDED;
}
//+------------------------------------------------------------------+
void RemoveDash()
{
   // delete every object whose name starts with the dashboard prefix (reverse order, then sweep)
   for(int i=ObjectsTotal(0,-1,-1)-1;i>=0;i--)
   {
      string nm=ObjectName(0,i,-1,-1);
      if(StringFind(nm,PFX)==0) ObjectDelete(0,nm);
   }
   ObjectsDeleteAll(0,PFX);
   ChartRedraw(0);
}
void OnDeinit(const int reason)
{
   g_dead=true;
   EventKillTimer();
   RemoveEmaLines();
   RemoveDash();                       // dashboard disappears as soon as the EA is removed
   for(int k=0;k<4;k++)
      if(g_chartNames[k]!="") ChartIndicatorDelete(0,0,g_chartNames[k]);
   for(int k=0;k<4;k++) if(g_chartH[k]!=INVALID_HANDLE) IndicatorRelease(g_chartH[k]);
   for(int i=0;i<2;i++)
      for(int k=0;k<4;k++) if(g_tf[i].h[k]!=INVALID_HANDLE) IndicatorRelease(g_tf[i].h[k]);
   RemoveDash();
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
   for(int k=0;k<4;k++) g_v[i][k]=v[k];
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
      g_lastAction=cmt+" "+(isBuy?"BUY":"SELL")+" @"+DoubleToString(entry,_Digits);
      g_lastResult="OK "+cmt;
      PrintFormat("EA-lnW %s %s lot=%.2f entry=%.3f SL=%.3f TP=%.3f",cmt,isBuy?"BUY":"SELL",lot,entry,sl,tp);
   }
   else
   {
      g_lastFail=TimeCurrent();
      g_lastAction="FAILED "+cmt;
      g_lastResult=trade.ResultRetcodeDescription();
      PrintFormat("EA-lnW order FAILED %s ret=%d %s",cmt,trade.ResultRetcode(),trade.ResultRetcodeDescription());
   }
}
//+------------------------------------------------------------------+
void ProcessTf(int i)
{
   if(!g_tf[i].enabled) return;
   if(g_paused) return;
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
      if(ask<=e720+tol)  OpenLeg(i,true,1,InpLot,e1440);
      if(ask<=e1440+tol) OpenLeg(i,true,2,InpLot,e1440);
   }

   // ---------- SELL setup ----------
   if(dnTrend && c1<loEma && !HasLeg(tfn,"S1") && !HasLeg(tfn,"S2"))
   {
      if(!g_tf[i].sellArmed){ g_tf[i].sellArmed=true; SetLegDone(tfn,"S1",false); SetLegDone(tfn,"S2",false); }
   }
   if(!dnTrend) g_tf[i].sellArmed=false;
   if(g_tf[i].sellArmed)
   {
      if(bid>=e720-tol)  OpenLeg(i,false,1,InpLot,e1440);
      if(bid>=e1440-tol) OpenLeg(i,false,2,InpLot,e1440);
   }
}
//+------------------------------------------------------------------+
void OnTick()
{
   for(int i=0;i<2;i++) ProcessTf(i);
}

//+------------------------------------------------------------------+
//| DASHBOARD (same look as Tomahawk PRO)                            |
//+------------------------------------------------------------------+
color CBG  = C'10,16,28';
color CCARD = C'16,24,40';
color CBRD = C'34,46,68';
color CTTL = C'70,150,225';
color CLBL = C'150,160,178';
color CVAL = clrWhite;
color CGRN = C'60,205,120';
color CRED = C'240,85,85';
color CORG = C'240,170,60';

void Rect(const string id,const int x,const int y,const int w,const int h,const color bg,const color bd)
{
   string n=PFX+id;
   if(ObjectFind(0,n)<0)
   {
      ObjectCreate(0,n,OBJ_RECTANGLE_LABEL,0,0,0);
      ObjectSetInteger(0,n,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
      ObjectSetInteger(0,n,OBJPROP_BORDER_TYPE,BORDER_FLAT);
   }
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,n,OBJPROP_XSIZE,w);
   ObjectSetInteger(0,n,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,n,OBJPROP_BGCOLOR,bg);
   ObjectSetInteger(0,n,OBJPROP_COLOR,bd);
}
void Lbl(const string id,const int x,const int y,const string txt,const color c,
         const ENUM_ANCHOR_POINT anchor=ANCHOR_LEFT_UPPER,const int fs=9,const bool bold=false)
{
   string n=PFX+id;
   if(ObjectFind(0,n)<0)
   {
      ObjectCreate(0,n,OBJ_LABEL,0,0,0);
      ObjectSetInteger(0,n,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
   }
   ObjectSetInteger(0,n,OBJPROP_ANCHOR,anchor);
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,n,OBJPROP_COLOR,c);
   ObjectSetInteger(0,n,OBJPROP_FONTSIZE,fs);
   ObjectSetString(0,n,OBJPROP_FONT,bold?InpFont+" Bold":InpFont);
   ObjectSetString(0,n,OBJPROP_TEXT,StringLen(txt)==0?" ":txt);
}
void Btn(const string id,const int x,const int y,const int w,const int h,const string txt,const color bg,const color fg)
{
   string n=PFX+id;
   if(ObjectFind(0,n)<0)
   {
      ObjectCreate(0,n,OBJ_BUTTON,0,0,0);
      ObjectSetInteger(0,n,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
   }
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,n,OBJPROP_XSIZE,w);
   ObjectSetInteger(0,n,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,n,OBJPROP_BGCOLOR,bg);
   ObjectSetInteger(0,n,OBJPROP_COLOR,fg);
   ObjectSetInteger(0,n,OBJPROP_BORDER_COLOR,bg);
   ObjectSetInteger(0,n,OBJPROP_FONTSIZE,9);
   ObjectSetString(0,n,OBJPROP_FONT,InpFont);
   ObjectSetString(0,n,OBJPROP_TEXT,txt);
}
void Row(const string id,const int x,const int y,const int w,const string lab,const string val,const color vc=clrWhite)
{
   Lbl(id+"L",x+10,y,lab,CLBL);
   Lbl(id+"V",x+w-10,y,val,vc,ANCHOR_RIGHT_UPPER);
}
void Card(const string id,const int x,const int y,const int w,const int h,const string title)
{
   Rect(id,x,y,w,h,CCARD,CBRD);
   Lbl(id+"T",x+10,y+6,title,CTTL,ANCHOR_LEFT_UPPER,10,true);
}
string F(const double v,const int d){ return DoubleToString(v,d); }
string Money(const double v){ return (v>=0?"+$":"-$")+DoubleToString(MathAbs(v),2); }
color  PL(const double v){ return v>0?CGRN:(v<0?CRED:CVAL); }
string Age(const datetime t)
{
   long d=(long)(TimeCurrent()-t); if(d<0) d=0;
   if(d<3600) return IntegerToString((int)(d/60))+"m";
   if(d<86400) return IntegerToString((int)(d/3600))+"h"+IntegerToString((int)((d%3600)/60))+"m";
   return IntegerToString((int)(d/86400))+"d";
}
string StateTxt(const int i)
{
   if(!g_tf[i].enabled) return "OFF";
   string tr=(g_v[i][2]>g_v[i][3])?"UP":"DOWN";
   string st=g_tf[i].buyArmed?"BUY wait":(g_tf[i].sellArmed?"SELL wait":"idle");
   return tr+" / "+st;
}
string LegTxt(const int i,const string side)
{
   string tfn=TfName(g_tf[i].tf);
   string a=HasLeg(tfn,side+"1")?"open":(LegDone(tfn,side+"1")?"done":"-");
   string b=HasLeg(tfn,side+"2")?"open":(LegDone(tfn,side+"2")?"done":"-");
   return side+"1:"+a+" "+side+"2:"+b;
}
// today's closed-deal stats of this EA
void TodayStats(int &n,int &wins,int &losses,double &net)
{
   n=0; wins=0; losses=0; net=0;
   MqlDateTime d; TimeToStruct(TimeCurrent(),d); d.hour=0; d.min=0; d.sec=0;
   if(!HistorySelect(StructToTime(d),TimeCurrent()+60)) return;
   for(int k=HistoryDealsTotal()-1;k>=0;k--)
   {
      ulong t=HistoryDealGetTicket(k);
      if(t==0) continue;
      if(HistoryDealGetInteger(t,DEAL_MAGIC)!=InpMagic) continue;
      if(HistoryDealGetString(t,DEAL_SYMBOL)!=_Symbol) continue;
      if(HistoryDealGetInteger(t,DEAL_ENTRY)!=DEAL_ENTRY_OUT) continue;
      double pr=HistoryDealGetDouble(t,DEAL_PROFIT)+HistoryDealGetDouble(t,DEAL_SWAP)+HistoryDealGetDouble(t,DEAL_COMMISSION);
      n++; net+=pr; if(pr>=0) wins++; else losses++;
   }
}
void CloseAll(const string why)
{
   for(int p=PositionsTotal()-1;p>=0;p--)
   {
      ulong t=PositionGetTicket(p);
      if(t==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol || PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      trade.PositionClose(t);
   }
   g_lastAction="CLOSE ALL ("+why+")";
}
void PushLog()
{
   datetime now=TimeCurrent();
   if(now-g_lastLogT<InpLogEverySec) return;
   g_lastLogT=now; g_iter++;
   for(int i=19;i>0;i--) g_log[i]=g_log[i-1];
   g_log[0].n=g_iter;
   g_log[0].t=TimeToString(now,TIME_SECONDS);
   g_log[0].bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   g_log[0].sprd=(int)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD);
   g_log[0].s5=StateTxt(0);
   g_log[0].s15=StateTxt(1);
   g_log[0].pos=CountOwn();
   g_log[0].act=g_lastAction;
   if(g_logCnt<20) g_logCnt++;
}
void ClearDash(){ RemoveDash(); }

void DrawDash()
{
   if(!InpShowDash || g_dead) return;
   const int pad=8,W=920,LH=18;
   int X=InpPanelX,Y=InpPanelY;
   int cw=(W-4*pad)/3;
   int dg=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID),ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   int sprd=(int)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD);

   // ---- header
   Rect("BG",X,Y,W,g_minimized?38:900,CBG,CBRD);
   Lbl("H_T",X+14,Y+9,"EA-lnW",CORG,ANCHOR_LEFT_UPPER,12,true);
   Lbl("H_S",X+110,Y+12,StringFormat("%s %s | Iter #%d | %s | EMA 55/253/720/1440",_Symbol,StringSubstr(EnumToString(Period()),7),g_iter,
                                    TimeToString(TimeCurrent(),TIME_DATE|TIME_SECONDS)),CLBL);
   Lbl("H_L",X+W-330,Y+11,g_paused?"PAUSED":"LIVE",g_paused?CRED:CGRN,ANCHOR_RIGHT_UPPER,10,true);
   Btn("BTN_PAUSE",X+W-320,Y+6,100,26,g_paused?"RESUME":"PAUSE",C'130,100,30',clrWhite);
   Btn("BTN_CLOSE",X+W-212,Y+6,110,26,"CLOSE ALL",C'150,40,45',clrWhite);
   Btn("BTN_MIN",X+W-92,Y+6,34,26,g_minimized?"+":"-",C'30,40,60',clrWhite);
   if(g_minimized) return;

   // ---- row 1: ACCOUNT / MARKET / STRATEGY
   int y1=Y+44,ch=160;
   int x1=X+pad,x2=X+2*pad+cw,x3=X+3*pad+2*cw;
   double bal=AccountInfoDouble(ACCOUNT_BALANCE),eq=AccountInfoDouble(ACCOUNT_EQUITY);
   double fl=AccountInfoDouble(ACCOUNT_PROFIT),fm=AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   double ml=AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
   int tn,tw,tl; double tnet; TodayStats(tn,tw,tl,tnet);
   Card("C1",x1,y1,cw,ch,"ACCOUNT  ("+AccountInfoString(ACCOUNT_CURRENCY)+")");
   Row("A1",x1,y1+30,cw,"Balance",F(bal,2));
   Row("A2",x1,y1+30+LH,cw,"Equity",F(eq,2));
   Row("A3",x1,y1+30+2*LH,cw,"Floating P/L",Money(fl),PL(fl));
   Row("A4",x1,y1+30+3*LH,cw,"Free margin",F(fm,2));
   Row("A5",x1,y1+30+4*LH,cw,"Margin level",ml>0?F(ml,1)+"%":"-");
   Row("A6",x1,y1+30+5*LH,cw,"Today net",Money(tnet+fl),PL(tnet+fl));
   Row("A7",x1,y1+30+6*LH,cw,"Lot per order",F(InpLot,2)+" fixed");

   Card("C2",x2,y1,cw,ch,"MARKET");
   Row("M1",x2,y1+30,cw,"Symbol / TF",_Symbol+" / "+StringSubstr(EnumToString(Period()),7));
   Row("M2",x2,y1+30+LH,cw,"Bid",F(bid,dg),CRED);
   Row("M3",x2,y1+30+2*LH,cw,"Ask",F(ask,dg),CGRN);
   Row("M4",x2,y1+30+3*LH,cw,"Spread (pts)",StringFormat("%d / max %d",sprd,InpMaxSpreadPts),(InpMaxSpreadPts>0&&sprd>InpMaxSpreadPts)?CRED:CGRN);
   Row("M5",x2,y1+30+4*LH,cw,"Trade TFs",string(InpTradeM5?"M5 ":"")+string(InpTradeM15?"M15":""));
   Row("M6",x2,y1+30+5*LH,cw,"Open / max",StringFormat("%d / %d",CountOwn(),InpMaxPositions));
   Row("M7",x2,y1+30+6*LH,cw,"Magic",IntegerToString((int)InpMagic));

   Card("C3",x3,y1,cw,ch,"STRATEGY");
   Lbl("S_B",x3+10,y1+30,"BUY",CGRN,ANCHOR_LEFT_UPPER,9,true);
   Lbl("S_B1",x3+52,y1+30,"above EMA720/1440, pullback",CLBL);
   Lbl("S_B2",x3+52,y1+30+LH,"#1 @ EMA720   #2 @ EMA1440",CVAL);
   Lbl("S_B3",x3+52,y1+30+2*LH,"TP = swing high",CLBL);
   Lbl("S_S",x3+10,y1+30+3*LH+4,"SELL",CRED,ANCHOR_LEFT_UPPER,9,true);
   Lbl("S_S1",x3+52,y1+30+3*LH+4,"below EMA720/1440, bounce",CLBL);
   Lbl("S_S2",x3+52,y1+30+4*LH+4,"#1 @ EMA720   #2 @ EMA1440",CVAL);
   Lbl("S_S3",x3+52,y1+30+5*LH+4,"TP = swing low",CLBL);
   Lbl("S_SL",x3+10,y1+30+6*LH+4,InpSLBeyondEma>0?StringFormat("SL: EMA1440 +%.0f pts",InpSLBeyondEma):(InpSLPoints>0?StringFormat("SL: %.0f pts",InpSLPoints):"SL: none"),CORG);

   // ---- row 2: EMA table + TODAY
   int y2=y1+ch+pad,ch2=136;
   int w2=2*cw+pad;
   Card("C4",x1,y2,w2,ch2,"EMA LEVELS & SETUP");
   int ec[8]={10,45,120,195,270,350,430,520};
   string eh[8]={"TF","EMA55","EMA253","EMA720","EMA1440","Trend","State","Legs"};
   for(int c=0;c<8;c++) Lbl("EH"+IntegerToString(c),x1+ec[c],y2+28,eh[c],CLBL);
   for(int i=0;i<2;i++)
   {
      int yy=y2+28+LH*(1+i);
      string r="ER"+IntegerToString(i)+"_";
      Lbl(r+"0",x1+ec[0],yy,TfName(g_tf[i].tf),CORG);
      if(g_tf[i].enabled && g_v[i][3]>0)
      {
         Lbl(r+"1",x1+ec[1],yy,F(g_v[i][0],dg-1),CVAL);
         Lbl(r+"2",x1+ec[2],yy,F(g_v[i][1],dg-1),CVAL);
         Lbl(r+"3",x1+ec[3],yy,F(g_v[i][2],dg-1),CVAL);
         Lbl(r+"4",x1+ec[4],yy,F(g_v[i][3],dg-1),CVAL);
         bool up=g_v[i][2]>g_v[i][3];
         Lbl(r+"5",x1+ec[5],yy,up?"UP":"DOWN",up?CGRN:CRED);
         Lbl(r+"6",x1+ec[6],yy,g_tf[i].buyArmed?"BUY wait":(g_tf[i].sellArmed?"SELL wait":"idle"),g_tf[i].buyArmed?CGRN:(g_tf[i].sellArmed?CRED:CLBL));
         Lbl(r+"7",x1+ec[7],yy,LegTxt(i,up?"B":"S"),CVAL);
      }
      else
      {
         for(int c=1;c<8;c++) Lbl(r+IntegerToString(c),x1+ec[c],yy,c==1?(g_tf[i].enabled?"loading...":"OFF"):"",CLBL);
      }
   }
   // distance of price to the entry levels + swing TP preview
   for(int i=0;i<2;i++)
   {
      int yy=y2+28+LH*(3+i);
      string r="EP"+IntegerToString(i)+"_";
      string tfn=TfName(g_tf[i].tf);
      if(!g_tf[i].enabled || g_v[i][3]<=0){ Lbl(r+"a",x1+10,yy," ",CLBL); continue; }
      double sh=FindSwing(g_tf[i].tf,true,ask,InpMinTPPts*_Point);
      double sl=FindSwing(g_tf[i].tf,false,bid,InpMinTPPts*_Point);
      Lbl(r+"a",x1+10,yy,StringFormat("%s  dist→720: %.2f  dist→1440: %.2f   swingH: %s   swingL: %s",tfn,
          (bid-g_v[i][2]),(bid-g_v[i][3]),sh>0?F(sh,dg-1):"-",sl>0?F(sl,dg-1):"-"),CLBL);
   }
   Lbl("E_LA",x1+10,y2+28+LH*5+2,"last: "+g_lastAction,CVAL);

   Card("C5",x3,y2,cw,ch2,"TODAY");
   Row("T1",x3,y2+30,cw,"Closed trades",IntegerToString(tn));
   Row("T2",x3,y2+30+LH,cw,"Win / Loss",StringFormat("%d / %d",tw,tl));
   Row("T3",x3,y2+30+2*LH,cw,"Win rate",tn>0?F(100.0*tw/tn,0)+"%":"-");
   Row("T4",x3,y2+30+3*LH,cw,"Net (closed)",Money(tnet),PL(tnet));
   Row("T5",x3,y2+30+4*LH,cw,"Floating",Money(fl),PL(fl));

   // ---- row 3: open positions
   int y3=y2+ch2+pad,px0=X+pad+10,rows=InpMaxPositions;
   int ph=28+LH*(rows+1)+LH+10;
   Rect("C6",X+pad,y3,W-2*pad,ph,CCARD,CBRD);
   Lbl("P_T",X+pad+10,y3+6,"OPEN POSITIONS",CTTL,ANCHOR_LEFT_UPPER,10,true);
   int pc[9]={0,95,200,265,335,420,510,600,700};
   string phd[9]={"Ticket","Setup","Type","Lot","Open","SL","TP","P/L","Age"};
   for(int c=0;c<9;c++) Lbl("PH"+IntegerToString(c),px0+pc[c],y3+28,phd[c],CLBL);
   int shown=0;
   for(int p=0;p<PositionsTotal() && shown<rows;p++)
   {
      ulong tk=PositionGetTicket(p);
      if(tk==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol || PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      int yy=y3+28+LH*(1+shown);
      string r="PR"+IntegerToString(shown)+"_";
      bool lg=PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY;
      double sl=PositionGetDouble(POSITION_SL),tp=PositionGetDouble(POSITION_TP);
      double pr=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
      Lbl(r+"0",px0+pc[0],yy,IntegerToString((long)tk),CVAL);
      Lbl(r+"1",px0+pc[1],yy,PositionGetString(POSITION_COMMENT),CORG);
      Lbl(r+"2",px0+pc[2],yy,lg?"BUY":"SELL",lg?CGRN:CRED);
      Lbl(r+"3",px0+pc[3],yy,F(PositionGetDouble(POSITION_VOLUME),2),CVAL);
      Lbl(r+"4",px0+pc[4],yy,F(PositionGetDouble(POSITION_PRICE_OPEN),dg),CVAL);
      Lbl(r+"5",px0+pc[5],yy,sl>0?F(sl,dg):"-",CVAL);
      Lbl(r+"6",px0+pc[6],yy,tp>0?F(tp,dg):"-",CVAL);
      Lbl(r+"7",px0+pc[7],yy,Money(pr),PL(pr));
      Lbl(r+"8",px0+pc[8],yy,Age((datetime)PositionGetInteger(POSITION_TIME)),CVAL);
      shown++;
   }
   for(int k=shown;k<rows;k++)
   {
      string r="PR"+IntegerToString(k)+"_";
      for(int c=0;c<9;c++) Lbl(r+IntegerToString(c),px0+pc[c],y3+28+LH*(1+k),(k==0&&c==0)?"no open positions":"",CLBL);
   }
   Lbl("P_LR",X+W-pad-10,y3+ph-LH-4,"Last result: "+g_lastResult,CLBL,ANCHOR_RIGHT_UPPER);

   // ---- row 4: iteration log (newest first)
   int y4=y3+ph+pad,lh=16;
   Rect("C7",X+pad,y4,W-2*pad,28+lh+20*lh+10,CCARD,CBRD);
   Lbl("L_T",X+pad+10,y4+6,"ITERATION LOG",CTTL,ANCHOR_LEFT_UPPER,10,true);
   Lbl("L_SUB",X+pad+150,y4+7,"(newest first, every "+IntegerToString(InpLogEverySec)+"s)",CLBL);
   int lc[8]={0,40,130,210,265,420,575,640};
   string lhd[8]={"#","Time","Bid","Spr","M5 trend / state","M15 trend / state","Pos","Action"};
   for(int c=0;c<8;c++) Lbl("LH"+IntegerToString(c),px0+lc[c],y4+28,lhd[c],CLBL,ANCHOR_LEFT_UPPER,8);
   for(int k=0;k<20;k++)
   {
      int yy=y4+28+lh*(1+k);
      string r="LR"+IntegerToString(k)+"_";
      if(k<g_logCnt)
      {
         Lbl(r+"0",px0+lc[0],yy,IntegerToString(g_log[k].n),CLBL,ANCHOR_LEFT_UPPER,8);
         Lbl(r+"1",px0+lc[1],yy,g_log[k].t,CVAL,ANCHOR_LEFT_UPPER,8);
         Lbl(r+"2",px0+lc[2],yy,F(g_log[k].bid,dg),CVAL,ANCHOR_LEFT_UPPER,8);
         Lbl(r+"3",px0+lc[3],yy,IntegerToString(g_log[k].sprd),(InpMaxSpreadPts>0&&g_log[k].sprd>InpMaxSpreadPts)?CRED:CVAL,ANCHOR_LEFT_UPPER,8);
         Lbl(r+"4",px0+lc[4],yy,g_log[k].s5,CVAL,ANCHOR_LEFT_UPPER,8);
         Lbl(r+"5",px0+lc[5],yy,g_log[k].s15,CVAL,ANCHOR_LEFT_UPPER,8);
         Lbl(r+"6",px0+lc[6],yy,IntegerToString(g_log[k].pos),CVAL,ANCHOR_LEFT_UPPER,8);
         Lbl(r+"7",px0+lc[7],yy,g_log[k].act,CORG,ANCHOR_LEFT_UPPER,8);
      }
      else for(int c=0;c<8;c++) Lbl(r+IntegerToString(c),px0+lc[c],yy,"",CLBL,ANCHOR_LEFT_UPPER,8);
   }
   Rect("BG",X,Y,W,(y4+28+lh+20*lh+10+pad)-Y,CBG,CBRD);
   ChartRedraw(0);
}
//+------------------------------------------------------------------+
void OnTimer()
{
   DrawEma(false);
   PushLog();
   DrawDash();
}
//+------------------------------------------------------------------+
void OnChartEvent(const int id,const long &lparam,const double &dparam,const string &sparam)
{
   if(id!=CHARTEVENT_OBJECT_CLICK) return;
   if(sparam==PFX+"BTN_PAUSE")
   {
      g_paused=!g_paused;
      g_lastAction=g_paused?"PAUSED by user":"RESUMED";
      ObjectSetInteger(0,sparam,OBJPROP_STATE,false);
      DrawDash();
   }
   else if(sparam==PFX+"BTN_CLOSE")
   {
      CloseAll("manual button");
      ObjectSetInteger(0,sparam,OBJPROP_STATE,false);
      DrawDash();
   }
   else if(sparam==PFX+"BTN_MIN")
   {
      g_minimized=!g_minimized;
      ClearDash();
      DrawDash();
   }
}
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//| EMA lines drawn by the EA itself (fixed colours, every TF)       |
//+------------------------------------------------------------------+
#define EPFX "LNWE_"
datetime g_emaBar = 0;
void RemoveEmaLines()
{
   for(int i=ObjectsTotal(0,-1,-1)-1;i>=0;i--)
   {
      string nm=ObjectName(0,i,-1,-1);
      if(StringFind(nm,EPFX)==0) ObjectDelete(0,nm);
   }
}
void SetSeg(const string nm,const datetime t1,const double v1,const datetime t2,const double v2,const color c,const int w)
{
   if(ObjectFind(0,nm)<0)
   {
      ObjectCreate(0,nm,OBJ_TREND,0,t1,v1,t2,v2);
      ObjectSetInteger(0,nm,OBJPROP_RAY_RIGHT,false);
      ObjectSetInteger(0,nm,OBJPROP_RAY_LEFT,false);
      ObjectSetInteger(0,nm,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,nm,OBJPROP_HIDDEN,true);
      ObjectSetInteger(0,nm,OBJPROP_BACK,true);
      ObjectSetInteger(0,nm,OBJPROP_COLOR,c);
      ObjectSetInteger(0,nm,OBJPROP_WIDTH,w);
   }
   else
   {
      ObjectSetInteger(0,nm,OBJPROP_TIME,0,t1);  ObjectSetDouble(0,nm,OBJPROP_PRICE,0,v1);
      ObjectSetInteger(0,nm,OBJPROP_TIME,1,t2);  ObjectSetDouble(0,nm,OBJPROP_PRICE,1,v2);
   }
}
void DrawEma(const bool full)
{
   if(!InpDrawEMA || g_dead) return;
   datetime t0=iTime(_Symbol,_Period,0);
   bool redraw=full || t0!=g_emaBar;
   g_emaBar=t0;
   color col[4]={C'135,206,250',C'255,235,0',C'170,70,255',C'255,255,255'};   // 55 light-blue, 253 yellow, 720 purple, 1440 white
   int   wid[4]={1,1,2,2};
   int N=MathMax(10,InpEmaBars);
   datetime t[];
   ArraySetAsSeries(t,true);
   if(CopyTime(_Symbol,_Period,0,N+1,t)<N+1){ g_emaBar=0; return; }
   int last=redraw?N-1:0;
   for(int k=0;k<4;k++)
   {
      if(g_chartH[k]==INVALID_HANDLE) continue;
      double b[];
      ArraySetAsSeries(b,true);
      if(CopyBuffer(g_chartH[k],0,0,N+1,b)<N+1){ g_emaBar=0; continue; }
      for(int i=0;i<=last;i++)
      {
         if(b[i]<=0 || b[i+1]<=0 || b[i]==EMPTY_VALUE || b[i+1]==EMPTY_VALUE) continue;
         SetSeg(EPFX+IntegerToString(k)+"_"+IntegerToString(i),t[i+1],b[i+1],t[i],b[i],col[k],wid[k]);
      }
   }
   if(redraw) ChartRedraw(0);
}
//+------------------------------------------------------------------+
