#property copyright "Multi-Pair Forex EA"
#property version    "12.2"
#property strict

#include <Trade/Trade.mqh>
#include <Trade/AccountInfo.mqh>

CTrade trade;
CAccountInfo account;

//--- Strategy Lot Sizes (9-Level Martingale Series)
input double Lot_Initial             = 0.01;
input double Lot_Loss_1              = 0.02;
input double Lot_Loss_2              = 0.03;
input double Lot_Loss_3              = 0.04;
input double Lot_Loss_4              = 0.05;
input double Lot_Loss_5              = 0.06;
input double Lot_Loss_6              = 0.07;
input double Lot_Loss_7              = 0.08;
input double Lot_Loss_8              = 0.09;
input double Lot_Loss_9              = 0.11;

//--- Strategy Inputs
input int    EMA_Fast_M1             = 50;
input int    EMA_Mid_M1              = 100;
input int    EMA_Slow_M1             = 200;
input ENUM_TIMEFRAMES Filter_Timeframe = PERIOD_H1;
input int    SL_Pips                 = 7;
input int    TP_Pips                 = 11;

//--- Break-Even Inputs
input bool   UseBreakEven            = true;
input double BreakEvenPercent        = 30.0;
input int    BreakEvenPips           = 1;

//--- Global variables
int emaHandleFast_M1      = INVALID_HANDLE;
int emaHandleMid_M1       = INVALID_HANDLE;
int emaHandleSlow_M1      = INVALID_HANDLE;
int emaHandle_Filter_200  = INVALID_HANDLE;

double point_multiplier;
int    magicNumber;

string LOSS_COUNTER_NAME;
string LAST_LOT_SIZE_NAME;
string RESET_DAY_NAME;
string LAST_PROCESSED_DEAL_NAME;

#define MAX_LOSS_STREAK 9

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
    string currentSymbol = CleanSymbolName(_Symbol);
    magicNumber = GetMagicNumberForSymbol(currentSymbol);

    long accountLogin = AccountInfoInteger(ACCOUNT_LOGIN);
    string baseKey = StringFormat("EA_%s_%d_%I64d", currentSymbol, magicNumber, accountLogin);

    LOSS_COUNTER_NAME        = baseKey + "_LossCounter";
    LAST_LOT_SIZE_NAME       = baseKey + "_LastLotSize";
    RESET_DAY_NAME           = baseKey + "_ResetDay";
    LAST_PROCESSED_DEAL_NAME = baseKey + "_LastDeal";

    if(!GlobalVariableCheck(LOSS_COUNTER_NAME))
        GlobalVariableSet(LOSS_COUNTER_NAME, 0);

    if(!GlobalVariableCheck(LAST_LOT_SIZE_NAME))
        GlobalVariableSet(LAST_LOT_SIZE_NAME, Lot_Initial);

    int currentDay = (int)(TimeCurrent() / 86400);
    GlobalVariableSet(RESET_DAY_NAME, currentDay);
    if(!GlobalVariableCheck(LAST_PROCESSED_DEAL_NAME))
        GlobalVariableSet(LAST_PROCESSED_DEAL_NAME, 0);

    emaHandleFast_M1  = iMA(_Symbol, _Period, EMA_Fast_M1, 0, MODE_EMA, PRICE_CLOSE);
    emaHandleMid_M1   = iMA(_Symbol, _Period, EMA_Mid_M1,  0, MODE_EMA, PRICE_CLOSE);
    emaHandleSlow_M1  = iMA(_Symbol, _Period, EMA_Slow_M1, 0, MODE_EMA, PRICE_CLOSE);
    emaHandle_Filter_200 = iMA(_Symbol, PERIOD_H1, 200, 0, MODE_EMA, PRICE_CLOSE);

    if(emaHandleFast_M1 == INVALID_HANDLE || emaHandleMid_M1 == INVALID_HANDLE ||
       emaHandleSlow_M1 == INVALID_HANDLE || emaHandle_Filter_200 == INVALID_HANDLE)
    {
        Print("Failed to create indicators. Error: ", GetLastError());
        return(INIT_FAILED);
    }

    point_multiplier = CalculatePointMultiplier();

    Print("=== Multi-Pair Forex EA v12.2 Initialized ===");
    Print("Symbol: ", _Symbol, " | Clean Symbol: ", currentSymbol);
    Print("Magic Number: ", magicNumber);
    Print("Unique Loss Counter: ", LOSS_COUNTER_NAME);
    Print("Unique Lot Size: ", LAST_LOT_SIZE_NAME);
    Print("Current Loss Streak: ", (int)GlobalVariableGet(LOSS_COUNTER_NAME));
    Print("Last Lot Size: ", GlobalVariableGet(LAST_LOT_SIZE_NAME));
    Print("Point Multiplier: ", point_multiplier, " | Digits: ", _Digits);
    Print("Risk Settings - SL: ", SL_Pips, " pips, TP: ", TP_Pips, " pips");

    return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Get magic number for specific symbol                             |
//+------------------------------------------------------------------+
int GetMagicNumberForSymbol(string symbol)
{
    string cleanSymbol = CleanSymbolName(symbol);

    if(cleanSymbol == "EURUSD") return 10001171;
    if(cleanSymbol == "USDJPY") return 20002272;
    if(cleanSymbol == "GBPJPY") return 30003373;
    if(cleanSymbol == "AUDCAD") return 40004474;
    if(cleanSymbol == "AUDUSD") return 50005575;
    if(cleanSymbol == "USDCAD") return 60006676;

    return 10006670;
}

//+------------------------------------------------------------------+
//| Clean symbol name from broker prefix/suffix                      |
//+------------------------------------------------------------------+
string CleanSymbolName(string symbol)
{
    string clean = symbol;

    string prefixes[] = {"FXCM:", "OANDA:", "FX:", "MT:", "ICMARKETS:", "XM:", "EXNESS:"};
    for(int i = 0; i < ArraySize(prefixes); i++)
    {
        if(StringFind(clean, prefixes[i]) == 0)
        {
            clean = StringSubstr(clean, StringLen(prefixes[i]));
            break;
        }
    }

    string suffixes[] = {"m", "f", "a", "b", "c", "d", "e", "micro", "mini", "cfd"};
    for(int i = 0; i < ArraySize(suffixes); i++)
    {
        if(StringFind(clean, suffixes[i]) == StringLen(clean) - StringLen(suffixes[i]))
        {
            clean = StringSubstr(clean, 0, StringLen(clean) - StringLen(suffixes[i]));
            break;
        }
    }

    StringReplace(clean, ".", "");
    StringReplace(clean, "-", "");
    StringReplace(clean, "_", "");
    StringToUpper(clean);

    return clean;
}

//+------------------------------------------------------------------+
//| Calculate point multiplier based on symbol characteristics       |
//+------------------------------------------------------------------+
double CalculatePointMultiplier()
{
    double multiplier = 1.0;
    string clean_symbol = CleanSymbolName(_Symbol);
    double point = _Point;
    int digits = _Digits;

    if(StringFind(clean_symbol, "JPY") >= 0)
    {
        if(digits == 3 || point == 0.001)
            multiplier = 10.0;
        else if(digits == 2 || point == 0.01)
            multiplier = 1.0;
    }
    else
    {
        if(digits == 5 || point == 0.00001)
            multiplier = 10.0;
        else if(digits == 4 || point == 0.0001)
            multiplier = 1.0;
    }

    Print("Point Calculation - Symbol: ", clean_symbol, ", Point: ", point, ", Digits: ", digits, ", Multiplier: ", multiplier);
    return multiplier;
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
    IndicatorRelease(emaHandleFast_M1);
    IndicatorRelease(emaHandleMid_M1);
    IndicatorRelease(emaHandleSlow_M1);
    IndicatorRelease(emaHandle_Filter_200);

    Print("Expert Advisor stopped for symbol: ", _Symbol, " | Reason: ", reason);
}

//+------------------------------------------------------------------+
//| Trade transaction handler                                        |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
    if(trans.type == TRADE_TRANSACTION_DEAL_ADD)
    {
        ulong dealTicket = trans.deal;
        if(dealTicket > 0 && HistoryDealSelect(dealTicket))
        {
            if(HistoryDealGetInteger(dealTicket, DEAL_MAGIC) == magicNumber &&
               HistoryDealGetString(dealTicket, DEAL_SYMBOL) == _Symbol &&
               HistoryDealGetInteger(dealTicket, DEAL_ENTRY) == DEAL_ENTRY_OUT)
            {
                UpdateRiskStateAfterTrade(dealTicket);
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Ensure daily reset of counters                                   |
//+------------------------------------------------------------------+
void EnsureDailyReset()
{
    int currentDay = (int)(TimeCurrent() / 86400);
    int storedDay = (int)GlobalVariableGet(RESET_DAY_NAME);

    if(storedDay != currentDay)
    {
        GlobalVariableSet(LOSS_COUNTER_NAME, 0);
        GlobalVariableSet(LAST_LOT_SIZE_NAME, Lot_Initial);
        GlobalVariableSet(RESET_DAY_NAME, currentDay);
        Print("Daily reset applied. Counters restored to defaults.");
    }
}

//+------------------------------------------------------------------+
//| Process recent trade results if missed                           |
//+------------------------------------------------------------------+
void ProcessRecentTradeResults()
{
    datetime from_time = TimeCurrent() - 7 * 24 * 60 * 60;
    datetime to_time = TimeCurrent();

    if(!HistorySelect(from_time, to_time))
        return;

    ulong lastProcessed = (ulong)GlobalVariableGet(LAST_PROCESSED_DEAL_NAME);
    ulong newestProcessed = lastProcessed;

    for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
    {
        ulong dealTicket = HistoryDealGetTicket(i);
        if(dealTicket == 0)
            continue;

        if(dealTicket == lastProcessed)
            break;

        if(HistoryDealGetInteger(dealTicket, DEAL_MAGIC) == magicNumber &&
           HistoryDealGetString(dealTicket, DEAL_SYMBOL) == _Symbol &&
           HistoryDealGetInteger(dealTicket, DEAL_ENTRY) == DEAL_ENTRY_OUT)
        {
            UpdateRiskStateAfterTrade(dealTicket);
            newestProcessed = dealTicket;
            break;
        }
    }

    if(newestProcessed != lastProcessed)
        GlobalVariableSet(LAST_PROCESSED_DEAL_NAME, (double)newestProcessed);
}

//+------------------------------------------------------------------+
//| Update Risk State based on the result of the closed trade        |
//+------------------------------------------------------------------+
void UpdateRiskStateAfterTrade(ulong closed_deal_ticket)
{
    ulong position_ticket = HistoryDealGetInteger(closed_deal_ticket, DEAL_POSITION_ID);
    if(position_ticket == 0)
        return;

    if(!HistorySelectByPosition(position_ticket))
        return;

    int current_losses = (int)GlobalVariableGet(LOSS_COUNTER_NAME);
    double last_lot_size = GlobalVariableGet(LAST_LOT_SIZE_NAME);

    double net_profit = 0;
    double profit_pips = 0;
    double open_price = 0;
    double close_price = 0;
    double position_lot_size = 0;
    ENUM_POSITION_TYPE type = POSITION_TYPE_BUY;

    for(int i = 0; i < HistoryDealsTotal(); i++)
    {
        ulong temp_ticket = HistoryDealGetTicket(i);
        if(HistoryDealGetInteger(temp_ticket, DEAL_POSITION_ID) == position_ticket &&
           HistoryDealGetInteger(temp_ticket, DEAL_MAGIC) == magicNumber)
        {
            if(HistoryDealGetInteger(temp_ticket, DEAL_ENTRY) == DEAL_ENTRY_IN)
            {
                position_lot_size = HistoryDealGetDouble(temp_ticket, DEAL_VOLUME);
                open_price = HistoryDealGetDouble(temp_ticket, DEAL_PRICE);
                type = (HistoryDealGetInteger(temp_ticket, DEAL_TYPE) == DEAL_TYPE_BUY) ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
            }
            else if(HistoryDealGetInteger(temp_ticket, DEAL_ENTRY) == DEAL_ENTRY_OUT)
            {
                close_price = HistoryDealGetDouble(temp_ticket, DEAL_PRICE);
                net_profit += HistoryDealGetDouble(temp_ticket, DEAL_PROFIT) +
                              HistoryDealGetDouble(temp_ticket, DEAL_COMMISSION) +
                              HistoryDealGetDouble(temp_ticket, DEAL_SWAP);
            }
        }
    }

    if(type == POSITION_TYPE_BUY)
        profit_pips = (close_price - open_price) / (_Point * point_multiplier);
    else
        profit_pips = (open_price - close_price) / (_Point * point_multiplier);

    double new_lot_size = last_lot_size;

    if(net_profit > 0)
    {
        current_losses = 0;
        new_lot_size = Lot_Initial;
        PrintFormat("PROFIT: Reset to initial lot. Next Lot: %.2f", new_lot_size);
    }
    else if(net_profit < 0)
    {
        if(MathAbs(profit_pips) >= (SL_Pips * 0.8))
        {
            current_losses++;
            if(current_losses > MAX_LOSS_STREAK)
                current_losses = MAX_LOSS_STREAK;

            new_lot_size = GetLotSizeByLossCount(current_losses);
            PrintFormat("FULL LOSS: Loss streak: %d, Next Lot: %.2f", current_losses, new_lot_size);
        }
        else
        {
            new_lot_size = last_lot_size;
            PrintFormat("BREAKEVEN/PARTIAL LOSS: Keeping same lot: %.2f", new_lot_size);
        }
    }
    else
    {
        new_lot_size = last_lot_size;
        PrintFormat("EXACT BREAKEVEN: Keeping same lot: %.2f", new_lot_size);
    }

    GlobalVariableSet(LOSS_COUNTER_NAME, current_losses);
    GlobalVariableSet(LAST_LOT_SIZE_NAME, new_lot_size);
    GlobalVariableSet(LAST_PROCESSED_DEAL_NAME, (double)closed_deal_ticket);

    PrintFormat("SYMBOL: %s, MAGIC: %d, UPDATED: Loss Counter: %d, Next Lot Size: %.2f",
                _Symbol, magicNumber, current_losses, new_lot_size);
}

//+------------------------------------------------------------------+
//| Get lot size based on loss count (9 LEVELS)                      |
//+------------------------------------------------------------------+
double GetLotSizeByLossCount(int loss_count)
{
    if(loss_count < 0)
        return Lot_Initial;

    if(loss_count > MAX_LOSS_STREAK)
        loss_count = MAX_LOSS_STREAK;

    switch(loss_count)
    {
        case 0:  return Lot_Initial;
        case 1:  return Lot_Loss_1;
        case 2:  return Lot_Loss_2;
        case 3:  return Lot_Loss_3;
        case 4:  return Lot_Loss_4;
        case 5:  return Lot_Loss_5;
        case 6:  return Lot_Loss_6;
        case 7:  return Lot_Loss_7;
        case 8:  return Lot_Loss_8;
        case 9:  return Lot_Loss_9;
        default: return Lot_Initial;
    }
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
    EnsureDailyReset();
    ProcessRecentTradeResults();

    if(PositionsTotalByMagic() > 0)
    {
        ManagePositions();
        return;
    }

    if(OrdersTotalByMagic() > 0)
        return;

    static datetime last_time = 0;
    MqlRates rates_m1[4], rates_h1[2];

    if(CopyRates(_Symbol, _Period, 0, 4, rates_m1) < 4)
    {
        Print("Failed to copy M1 rates");
        return;
    }

    if(CopyRates(_Symbol, PERIOD_H1, 0, 2, rates_h1) < 2)
    {
        Print("Failed to copy H1 rates");
        return;
    }

    if(last_time == rates_m1[0].time)
        return;
    last_time = rates_m1[0].time;

    double emaF_M1[2], emaM_M1[2], emaS_M1[2];
    if(CopyBuffer(emaHandleFast_M1, 0, 0, 2, emaF_M1) < 2 ||
       CopyBuffer(emaHandleMid_M1, 0, 0, 2, emaM_M1) < 2 ||
       CopyBuffer(emaHandleSlow_M1, 0, 0, 2, emaS_M1) < 2)
    {
        Print("Failed to copy EMA buffers");
        return;
    }

    double ema_filter_200[2];
    if(CopyBuffer(emaHandle_Filter_200, 0, 0, 2, ema_filter_200) < 2)
    {
        Print("Failed to copy H1 EMA 200 buffer");
        return;
    }

    double close1 = rates_m1[1].close;
    double low1   = rates_m1[1].low;
    double high1  = rates_m1[1].high;
    double close_prev = rates_m1[2].close;

    bool h1_filter_buy = (rates_h1[1].close > ema_filter_200[1]);
    bool h1_filter_sell = (rates_h1[1].close < ema_filter_200[1]);

    bool trendUp = (emaF_M1[1] > emaM_M1[1]) && (emaM_M1[1] > emaS_M1[1]);
    bool trendDown = (emaF_M1[1] < emaM_M1[1]) && (emaM_M1[1] < emaS_M1[1]);

    bool basicBuySignal = false, basicSellSignal = false;

    if(h1_filter_buy)
    {
        if(close1 > emaF_M1[1] && close1 > emaM_M1[1] && close1 > emaS_M1[1] &&
           close_prev <= emaF_M1[0] && close_prev <= emaM_M1[0] && close_prev <= emaS_M1[0])
        {
            basicBuySignal = true;
        }

        if(trendUp)
        {
            if(low1 <= emaM_M1[1] && close1 > emaM_M1[1])
                basicBuySignal = true;
            if(low1 <= emaF_M1[1] && close1 > emaF_M1[1])
                basicBuySignal = true;
        }
    }

    if(h1_filter_sell)
    {
        if(close1 < emaF_M1[1] && close1 < emaM_M1[1] && close1 < emaS_M1[1] &&
           close_prev >= emaF_M1[0] && close_prev >= emaM_M1[0] && close_prev >= emaS_M1[0])
        {
            basicSellSignal = true;
        }

        if(trendDown)
        {
            if(high1 >= emaM_M1[1] && close1 < emaM_M1[1])
                basicSellSignal = true;
            if(high1 >= emaF_M1[1] && close1 < emaF_M1[1])
                basicSellSignal = true;
        }
    }

    if(basicBuySignal)
        OpenTrade(ORDER_TYPE_BUY, SL_Pips, TP_Pips);
    else if(basicSellSignal)
        OpenTrade(ORDER_TYPE_SELL, SL_Pips, TP_Pips);
}

//+------------------------------------------------------------------+
//| Count positions for current magic number                         |
//+------------------------------------------------------------------+
int PositionsTotalByMagic()
{
    int count = 0;
    for(int i = 0; i < PositionsTotal(); i++)
    {
        ulong ticket = PositionGetTicket(i);
        if(PositionSelectByTicket(ticket))
        {
            if(PositionGetInteger(POSITION_MAGIC) == magicNumber &&
               PositionGetString(POSITION_SYMBOL) == _Symbol)
            {
                count++;
            }
        }
    }
    return count;
}

//+------------------------------------------------------------------+
//| Count pending orders for current magic number                    |
//+------------------------------------------------------------------+
int OrdersTotalByMagic()
{
    int count = 0;
    for(int i = 0; i < OrdersTotal(); i++)
    {
        if(OrderSelect(i, SELECT_BY_POS, MODE_TRADES))
        {
            if(OrderGetInteger(ORDER_MAGIC) == magicNumber &&
               OrderGetString(ORDER_SYMBOL) == _Symbol)
            {
                count++;
            }
        }
    }
    return count;
}

//+------------------------------------------------------------------+
//| Manage open positions (Break-Even)                               |
//+------------------------------------------------------------------+
void ManagePositions()
{
    if(!UseBreakEven)
        return;

    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong ticket = PositionGetTicket(i);
        if(PositionSelectByTicket(ticket))
        {
            if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == magicNumber)
            {
                double open_price = PositionGetDouble(POSITION_PRICE_OPEN);
                double current_sl = PositionGetDouble(POSITION_SL);
                double current_tp = PositionGetDouble(POSITION_TP);
                ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

                if(current_tp == 0)
                    continue;

                if(type == POSITION_TYPE_BUY)
                {
                    double current_price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
                    double tp_distance = current_tp - open_price;

                    if(tp_distance > 0 && (current_price - open_price) >= (tp_distance * (BreakEvenPercent / 100.0)))
                    {
                        double new_sl = open_price + (BreakEvenPips * point_multiplier * _Point);
                        if(new_sl > current_sl || current_sl == 0)
                        {
                            if(trade.PositionModify(ticket, new_sl, current_tp))
                                Print("Break-Even activated for BUY position. New SL: ", new_sl);
                        }
                    }
                }
                else
                {
                    double current_price = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
                    double tp_distance = open_price - current_tp;

                    if(tp_distance > 0 && (open_price - current_price) >= (tp_distance * (BreakEvenPercent / 100.0)))
                    {
                        double new_sl = open_price - (BreakEvenPips * point_multiplier * _Point);
                        if(new_sl < current_sl || current_sl == 0)
                        {
                            if(trade.PositionModify(ticket, new_sl, current_tp))
                                Print("Break-Even activated for SELL position. New SL: ", new_sl);
                        }
                    }
                }
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Open a new trade                                                 |
//+------------------------------------------------------------------+
void OpenTrade(ENUM_ORDER_TYPE type, int sl_pips, int tp_pips)
{
    if(PositionsTotalByMagic() > 0 || OrdersTotalByMagic() > 0)
        return;

    double price = (type == ORDER_TYPE_BUY) ?
                  SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
    double sl = 0, tp = 0;

    double sl_points = sl_pips * point_multiplier;
    double tp_points = tp_pips * point_multiplier;

    if(type == ORDER_TYPE_BUY)
    {
        sl = price - sl_points * _Point;
        tp = price + tp_points * _Point;
    }
    else
    {
        sl = price + sl_points * _Point;
        tp = price - tp_points * _Point;
    }

    double lots = CalculateLotSize();
    if(lots <= 0)
        return;

    trade.SetExpertMagicNumber(magicNumber);
    trade.SetDeviationInPoints(10);
    trade.SetTypeFillingBySymbol(_Symbol);

    int current_losses = (int)GlobalVariableGet(LOSS_COUNTER_NAME);
    string comment = StringFormat("MultiPairEA v12.2 (LossStreak:%d)", current_losses);

    bool res = (type == ORDER_TYPE_BUY) ?
               trade.Buy(lots, _Symbol, 0, sl, tp, comment) :
               trade.Sell(lots, _Symbol, 0, sl, tp, comment);

    if(res)
    {
        PrintFormat("Trade opened: %s %.2f lot at price %.5f (SL: %.5f, TP: %.5f, LossStreak: %d, Magic: %d)",
                    (type == ORDER_TYPE_BUY ? "BUY" : "SELL"), lots, price, sl, tp, current_losses, magicNumber);
    }
    else
    {
        PrintFormat("Failed to open trade. Error: %d - %s", (int)trade.ResultRetcode(), trade.ResultRetcodeDescription());
    }
}

//+------------------------------------------------------------------+
//| Calculate lot size                                               |
//+------------------------------------------------------------------+
double CalculateLotSize()
{
    double calculated_lots = GlobalVariableGet(LAST_LOT_SIZE_NAME);

    double lot_min  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
    double lot_step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
    double lot_max  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);

    if(lot_step <= 0)
        lot_step = lot_min;

    calculated_lots = MathRound(calculated_lots / lot_step) * lot_step;

    if(calculated_lots < lot_min)
        calculated_lots = lot_min;
    if(calculated_lots > lot_max)
        calculated_lots = lot_max;

    return MathMax(calculated_lots, lot_min);
}

//+------------------------------------------------------------------+
//| END OF FILE - Multi-Pair Forex EA v12.2                          |
//+------------------------------------------------------------------+
