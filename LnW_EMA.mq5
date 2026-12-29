//+------------------------------------------------------------------+
//| LnW_EMA.mq5 - EMA 55/253/720/1440 with fixed colors (for EA-lnW) |
//+------------------------------------------------------------------+
#property copyright "EA-lnW"
#property version   "1.00"
#property indicator_chart_window
#property indicator_buffers 4
#property indicator_plots   4

#property indicator_label1  "EMA55"
#property indicator_type1   DRAW_LINE
#property indicator_color1  C'135,206,250'   // light blue
#property indicator_width1  1
#property indicator_label2  "EMA253"
#property indicator_type2   DRAW_LINE
#property indicator_color2  C'255,235,0'     // yellow
#property indicator_width2  1
#property indicator_label3  "EMA720"
#property indicator_type3   DRAW_LINE
#property indicator_color3  C'170,70,255'    // purple
#property indicator_width3  2
#property indicator_label4  "EMA1440"
#property indicator_type4   DRAW_LINE
#property indicator_color4  C'255,255,255'   // white
#property indicator_width4  2

input int InpP1 = 55;
input int InpP2 = 253;
input int InpP3 = 720;
input int InpP4 = 1440;

double b1[],b2[],b3[],b4[];

int OnInit()
{
   SetIndexBuffer(0,b1,INDICATOR_DATA);
   SetIndexBuffer(1,b2,INDICATOR_DATA);
   SetIndexBuffer(2,b3,INDICATOR_DATA);
   SetIndexBuffer(3,b4,INDICATOR_DATA);
   IndicatorSetString(INDICATOR_SHORTNAME,"LnW EMA");
   return INIT_SUCCEEDED;
}
void Calc(const double &price[],double &buf[],const int n,const int total,const int start)
{
   double a=2.0/(n+1.0);
   for(int i=start;i<total;i++)
   {
      if(i==0) buf[i]=price[0];
      else     buf[i]=a*price[i]+(1.0-a)*buf[i-1];
   }
}
int OnCalculate(const int rates_total,const int prev_calculated,const datetime &time[],
                const double &open[],const double &high[],const double &low[],const double &close[],
                const long &tick_volume[],const long &volume[],const int &spread[])
{
   if(rates_total<2) return 0;
   int start=(prev_calculated>1)?prev_calculated-1:0;
   Calc(close,b1,InpP1,rates_total,start);
   Calc(close,b2,InpP2,rates_total,start);
   Calc(close,b3,InpP3,rates_total,start);
   Calc(close,b4,InpP4,rates_total,start);
   return rates_total;
}
