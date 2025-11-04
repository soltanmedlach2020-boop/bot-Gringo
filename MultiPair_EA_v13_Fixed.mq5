//+------------------------------------------------------------------+
//| Expert Advisor: EMA (Risk Managed) - Multi-Pair Version          |
//| Version: 13.0 (PROFESSIONAL - FIXED ALL ISSUES)                 |
//| Author: Forex EA Expert                                         |
//| Fix: Independent Risk Management + Daily Reset + Trade Control  |
//+------------------------------------------------------------------+
#property copyright "Multi-Pair Forex EA - Professional Edition"
#property version    "13.0"
#property strict

#include <Trade/Trade.mqh>
#include <Trade/AccountInfo.mqh>

CTrade trade;
CAccountInfo account;

//+------------------------------------------------------------------+
//| STRATEGY INPUTS - 9-LEVEL MARTINGALE SERIES                      |
//+------------------------------------------------------------------+
input double Lot_Initial             = 0.01; // اللوت الأولي
input double Lot_Loss_1              = 0.02; // اللوت بعد الخسارة الكاملة 1
input double Lot_Loss_2              = 0.03; // اللوت بعد الخسارة الكاملة 2
input double Lot_Loss_3              = 0.04; // اللوت بعد الخسارة الكاملة 3
input double Lot_Loss_4              = 0.05; // اللوت بعد الخسارة الكاملة 4
input double Lot_Loss_5              = 0.06; // اللوت بعد الخسارة الكاملة 5
input double Lot_Loss_6              = 0.07; // اللوت بعد الخسارة الكاملة 6
input double Lot_Loss_7              = 0.08; // اللوت بعد الخسارة الكاملة 7
input double Lot_Loss_8              = 0.09; // اللوت بعد الخسارة الكاملة 8
input double Lot_Loss_9              = 0.11; // اللوت بعد الخسارة الكاملة 9

//+------------------------------------------------------------------+
//| STRATEGY INPUTS - EMA & RISK MANAGEMENT                          |
//+------------------------------------------------------------------+
input int    EMA_Fast_M1             = 50;   // EMA سريع على M1
input int    EMA_Mid_M1              = 100;  // EMA متوسط على M1
input int    EMA_Slow_M1             = 200;  // EMA بطيء على M1
input ENUM_TIMEFRAMES Filter_Timeframe = PERIOD_H1; // الإطار الزمني للفلتر
input int    SL_Pips                 = 7;    // حجم الاستوب لوس بالنقاط
input int    TP_Pips                 = 11;   // حجم التيك بروفت بالنقاط

//+------------------------------------------------------------------+
//| BREAK-EVEN INPUTS                                                |
//+------------------------------------------------------------------+
input bool   UseBreakEven            = true;  // تفعيل البريك إيفن
input double BreakEvenPercent        = 30.0;  // نسبة الربح لتفعيل البريك إيفن
input int    BreakEvenPips           = 1;     // عدد النقاط للبريك إيفن

//+------------------------------------------------------------------+
//| DAILY RESET INPUT                                                |
//+------------------------------------------------------------------+
input bool   UseDailyReset           = true;  // إعادة تعيين العدادات يومياً
input int    ResetHour               = 0;     // ساعة إعادة التعيين (GMT)

//+------------------------------------------------------------------+
//| GLOBAL VARIABLES                                                 |
//+------------------------------------------------------------------+
int emaHandleFast_M1      = INVALID_HANDLE;
int emaHandleMid_M1       = INVALID_HANDLE;
int emaHandleSlow_M1      = INVALID_HANDLE;
int emaHandle_Filter_200  = INVALID_HANDLE;

double point_multiplier;
int    magicNumber;

// Unique variable names for each symbol
string LOSS_COUNTER_NAME;
string LAST_LOT_SIZE_NAME;
string LAST_RESET_DAY_NAME;
string LAST_POSITION_TICKET_NAME;
string TRADE_ALLOWED_NAME;

#define MAX_LOSS_STREAK 9

// Trade control flag
bool g_tradeAllowed = true;
ulong g_lastPositionTicket = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
    // Get current symbol and set magic number
    string currentSymbol = CleanSymbolName(_Symbol);
    magicNumber = GetMagicNumberForSymbol(currentSymbol);

    // Initialize UNIQUE persistent variable names for this symbol
    LOSS_COUNTER_NAME = "EA_LossCounter_" + currentSymbol + "_" + IntegerToString(magicNumber);
    LAST_LOT_SIZE_NAME = "EA_LastLotSize_" + currentSymbol + "_" + IntegerToString(magicNumber);
    LAST_RESET_DAY_NAME = "EA_LastResetDay_" + currentSymbol + "_" + IntegerToString(magicNumber);
    LAST_POSITION_TICKET_NAME = "EA_LastPosTicket_" + currentSymbol + "_" + IntegerToString(magicNumber);
    TRADE_ALLOWED_NAME = "EA_TradeAllowed_" + currentSymbol + "_" + IntegerToString(magicNumber);

    // Initialize persistent variables if they don't exist
    if(!GlobalVariableCheck(LOSS_COUNTER_NAME))
        GlobalVariableSet(LOSS_COUNTER_NAME, 0);

    if(!GlobalVariableCheck(LAST_LOT_SIZE_NAME))
        GlobalVariableSet(LAST_LOT_SIZE_NAME, Lot_Initial);

    if(!GlobalVariableCheck(LAST_RESET_DAY_NAME))
        GlobalVariableSet(LAST_RESET_DAY_NAME, 0);

    if(!GlobalVariableCheck(LAST_POSITION_TICKET_NAME))
        GlobalVariableSet(LAST_POSITION_TICKET_NAME, 0);

    if(!GlobalVariableCheck(TRADE_ALLOWED_NAME))
        GlobalVariableSet(TRADE_ALLOWED_NAME, 1);

    // Load state
    g_tradeAllowed = (GlobalVariableGet(TRADE_ALLOWED_NAME) > 0);
    g_lastPositionTicket = (ulong)GlobalVariableGet(LAST_POSITION_TICKET_NAME);

    // Setup indicators
    emaHandleFast_M1  = iMA(_Symbol, _Period, EMA_Fast_M1, 0, MODE_EMA, PRICE_CLOSE);
    emaHandleMid_M1   = iMA(_Symbol, _Period, EMA_Mid_M1,  0, MODE_EMA, PRICE_CLOSE);
    emaHandleSlow_M1  = iMA(_Symbol, _Period, EMA_Slow_M1, 0, MODE_EMA, PRICE_CLOSE);
    emaHandle_Filter_200 = iMA(_Symbol, Filter_Timeframe, 200, 0, MODE_EMA, PRICE_CLOSE);

    if(emaHandleFast_M1 == INVALID_HANDLE || emaHandleMid_M1 == INVALID_HANDLE ||
       emaHandleSlow_M1 == INVALID_HANDLE || emaHandle_Filter_200 == INVALID_HANDLE)
    {
        Print("❌ Failed to create indicators. Error: ", GetLastError());
        return(INIT_FAILED);
    }

    // Calculate point multiplier
    point_multiplier = CalculatePointMultiplier();

    // Check for daily reset
    CheckDailyReset();

    // Print initialization info
    Print("═══════════════════════════════════════════════════════════");
    Print("✅ Multi-Pair Forex EA v13.0 PROFESSIONAL - Initialized");
    Print("═══════════════════════════════════════════════════════════");
    Print("📊 Symbol: ", _Symbol, " | Clean Symbol: ", currentSymbol);
    Print("🔢 Magic Number: ", magicNumber);
    Print("📝 Unique Loss Counter: ", LOSS_COUNTER_NAME);
    Print("📝 Unique Lot Size: ", LAST_LOT_SIZE_NAME);
    Print("📈 Current Loss Streak: ", (int)GlobalVariableGet(LOSS_COUNTER_NAME));
    Print("💰 Last Lot Size: ", DoubleToString(GlobalVariableGet(LAST_LOT_SIZE_NAME), 2));
    Print("🎯 Point Multiplier: ", point_multiplier, " | Digits: ", _Digits);
    Print("🛡️ Risk Settings - SL: ", SL_Pips, " pips, TP: ", TP_Pips, " pips");
    Print("✅ Trade Allowed: ", (g_tradeAllowed ? "YES" : "NO"));
    Print("═══════════════════════════════════════════════════════════");

    return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
    // Release indicators
    IndicatorRelease(emaHandleFast_M1);
    IndicatorRelease(emaHandleMid_M1);
    IndicatorRelease(emaHandleSlow_M1);
    IndicatorRelease(emaHandle_Filter_200);

    Print("═══════════════════════════════════════════════════════════");
    Print("🛑 Expert Advisor stopped for symbol: ", _Symbol);
    Print("📊 Final Loss Streak: ", (int)GlobalVariableGet(LOSS_COUNTER_NAME));
    Print("💰 Final Lot Size: ", DoubleToString(GlobalVariableGet(LAST_LOT_SIZE_NAME), 2));
    Print("🔢 Reason Code: ", reason);
    Print("═══════════════════════════════════════════════════════════");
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

    // Generate unique magic number for unknown symbols
    int hash = 0;
    for(int i = 0; i < StringLen(cleanSymbol); i++)
    {
        hash = hash * 31 + StringGetCharacter(cleanSymbol, i);
    }
    return MathAbs(hash % 1000000) + 70000000;
}

//+------------------------------------------------------------------+
//| Clean symbol name from broker prefix/suffix                      |
//+------------------------------------------------------------------+
string CleanSymbolName(string symbol)
{
    string clean = symbol;

    // Remove common prefixes
    string prefixes[] = {"FXCM:", "OANDA:", "FX:", "MT:", "ICMARKETS:", "XM:", "EXNESS:", "PEPPERSTONE:", "FXTM:"};
    for(int i = 0; i < ArraySize(prefixes); i++)
    {
        if(StringFind(clean, prefixes[i]) == 0)
        {
            clean = StringSubstr(clean, StringLen(prefixes[i]));
            break;
        }
    }

    // Remove common suffixes
    string suffixes[] = {"m", "f", "a", "b", "c", "d", "e", "micro", "mini", "cfd", "pro"};
    for(int i = 0; i < ArraySize(suffixes); i++)
    {
        int suffix_len = StringLen(suffixes[i]);
        int clean_len = StringLen(clean);
        if(clean_len > suffix_len)
        {
            string end = StringSubstr(clean, clean_len - suffix_len);
            StringToLower(end);
            if(end == suffixes[i])
            {
                clean = StringSubstr(clean, 0, clean_len - suffix_len);
                break;
            }
        }
    }

    // Additional cleaning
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

    // For JPY pairs
    if(StringFind(clean_symbol, "JPY") >= 0)
    {
        if(digits == 3 || MathAbs(point - 0.001) < 0.0001)
            multiplier = 10.0;
        else if(digits == 2 || MathAbs(point - 0.01) < 0.001)
            multiplier = 1.0;
    }
    // For other pairs
    else
    {
        if(digits == 5 || MathAbs(point - 0.00001) < 0.000001)
            multiplier = 10.0;
        else if(digits == 4 || MathAbs(point - 0.0001) < 0.00001)
            multiplier = 1.0;
        else if(digits == 3 || MathAbs(point - 0.001) < 0.0001)
            multiplier = 1.0;
    }

    return multiplier;
}

//+------------------------------------------------------------------+
//| Check and perform daily reset if needed                          |
//+------------------------------------------------------------------+
void CheckDailyReset()
{
    if(!UseDailyReset) return;

    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);

    int current_day = dt.day_of_year;
    int last_reset_day = (int)GlobalVariableGet(LAST_RESET_DAY_NAME);

    // Check if new day and reset hour reached
    if(current_day != last_reset_day)
    {
        if(dt.hour >= ResetHour)
        {
            // Reset loss counter and lot size
            GlobalVariableSet(LOSS_COUNTER_NAME, 0);
            GlobalVariableSet(LAST_LOT_SIZE_NAME, Lot_Initial);
            GlobalVariableSet(LAST_RESET_DAY_NAME, current_day);

            Print("═══════════════════════════════════════════════════════════");
            Print("🔄 DAILY RESET PERFORMED");
            Print("📅 Date: ", TimeToString(TimeCurrent(), TIME_DATE));
            Print("🔢 Symbol: ", _Symbol, " | Magic: ", magicNumber);
            Print("📊 Loss Counter: RESET TO 0");
            Print("💰 Lot Size: RESET TO ", DoubleToString(Lot_Initial, 2));
            Print("═══════════════════════════════════════════════════════════");
        }
    }
}

//+------------------------------------------------------------------+
//| OnTrade: Monitor closed positions and update risk state          |
//+------------------------------------------------------------------+
void OnTrade()
{
    static datetime last_check = 0;
    datetime current_time = TimeCurrent();

    // Throttle checks to every 3 seconds
    if(current_time - last_check < 3) return;
    last_check = current_time;

    // Check for daily reset
    CheckDailyReset();

    // Check if we have an open position
    bool has_open_position = false;
    for(int i = 0; i < PositionsTotal(); i++)
    {
        ulong ticket = PositionGetTicket(i);
        if(PositionSelectByTicket(ticket))
        {
            if(PositionGetInteger(POSITION_MAGIC) == magicNumber &&
               PositionGetString(POSITION_SYMBOL) == _Symbol)
            {
                has_open_position = true;
                g_lastPositionTicket = ticket;
                GlobalVariableSet(LAST_POSITION_TICKET_NAME, (double)ticket);

                // Trading NOT allowed while position is open
                if(g_tradeAllowed)
                {
                    g_tradeAllowed = false;
                    GlobalVariableSet(TRADE_ALLOWED_NAME, 0);
                    Print("🔒 Trading LOCKED - Position Open (Ticket: ", ticket, ")");
                }
                break;
            }
        }
    }

    // If no open position but trading was locked, check if position was just closed
    if(!has_open_position && !g_tradeAllowed)
    {
        // Check if our last position was closed
        if(g_lastPositionTicket > 0)
        {
            if(HistorySelectByPosition(g_lastPositionTicket))
            {
                // Position was closed, analyze result
                ProcessClosedPosition(g_lastPositionTicket);

                // Allow trading again
                g_tradeAllowed = true;
                GlobalVariableSet(TRADE_ALLOWED_NAME, 1);
                Print("🔓 Trading UNLOCKED - Position Closed & Analyzed");
            }
        }
        else
        {
            // No tracked position, allow trading
            g_tradeAllowed = true;
            GlobalVariableSet(TRADE_ALLOWED_NAME, 1);
        }
    }
}

//+------------------------------------------------------------------+
//| Process closed position and update risk management state         |
//+------------------------------------------------------------------+
void ProcessClosedPosition(ulong position_id)
{
    if(!HistorySelectByPosition(position_id))
    {
        Print("⚠️ Failed to select position history: ", position_id);
        return;
    }

    int current_losses = (int)GlobalVariableGet(LOSS_COUNTER_NAME);
    double last_lot_size = GlobalVariableGet(LAST_LOT_SIZE_NAME);

    double net_profit = 0;
    double profit_pips = 0;
    double position_lot_size = 0;
    double open_price = 0, close_price = 0;
    ENUM_POSITION_TYPE type = POSITION_TYPE_BUY;
    datetime close_time = 0;

    // Collect all deals for this position
    for(int i = 0; i < HistoryDealsTotal(); i++)
    {
        ulong deal_ticket = HistoryDealGetTicket(i);
        if(deal_ticket == 0) continue;

        if(HistoryDealGetInteger(deal_ticket, DEAL_POSITION_ID) == position_id &&
           HistoryDealGetInteger(deal_ticket, DEAL_MAGIC) == magicNumber &&
           HistoryDealGetString(deal_ticket, DEAL_SYMBOL) == _Symbol)
        {
            ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal_ticket, DEAL_ENTRY);

            if(entry == DEAL_ENTRY_IN)
            {
                position_lot_size = HistoryDealGetDouble(deal_ticket, DEAL_VOLUME);
                open_price = HistoryDealGetDouble(deal_ticket, DEAL_PRICE);
                type = (HistoryDealGetInteger(deal_ticket, DEAL_TYPE) == DEAL_TYPE_BUY) ?
                       POSITION_TYPE_BUY : POSITION_TYPE_SELL;
            }
            else if(entry == DEAL_ENTRY_OUT)
            {
                close_price = HistoryDealGetDouble(deal_ticket, DEAL_PRICE);
                close_time = (datetime)HistoryDealGetInteger(deal_ticket, DEAL_TIME);
                net_profit += HistoryDealGetDouble(deal_ticket, DEAL_PROFIT);
                net_profit += HistoryDealGetDouble(deal_ticket, DEAL_COMMISSION);
                net_profit += HistoryDealGetDouble(deal_ticket, DEAL_SWAP);
            }
        }
    }

    // Calculate profit in pips
    if(open_price > 0 && close_price > 0)
    {
        if(type == POSITION_TYPE_BUY)
            profit_pips = (close_price - open_price) / (_Point * point_multiplier);
        else
            profit_pips = (open_price - close_price) / (_Point * point_multiplier);
    }

    double sl_size_pips = SL_Pips;
    double new_lot_size = last_lot_size;

    Print("═══════════════════════════════════════════════════════════");
    Print("📊 ANALYZING CLOSED POSITION");
    Print("🎫 Position ID: ", position_id);
    Print("💰 Net Profit: ", DoubleToString(net_profit, 2), " ", AccountInfoString(ACCOUNT_CURRENCY));
    Print("📈 Profit in Pips: ", DoubleToString(profit_pips, 1));
    Print("📊 Position Type: ", (type == POSITION_TYPE_BUY ? "BUY" : "SELL"));
    Print("💵 Position Size: ", DoubleToString(position_lot_size, 2), " lots");

    // CORRECTED RISK MANAGEMENT LOGIC
    if(net_profit > 0.5) // Profit (account for small rounding)
    {
        // WIN: Reset to initial lot
        current_losses = 0;
        new_lot_size = Lot_Initial;
        Print("✅ RESULT: WIN - Resetting to initial lot");
    }
    else if(net_profit < -0.5) // Loss
    {
        // Check if it's a full loss (hit SL) or partial loss (break-even triggered)
        double loss_percentage = MathAbs(profit_pips) / sl_size_pips;

        if(loss_percentage >= 0.7) // Full loss (70% or more of SL)
        {
            // FULL LOSS: Increase lot according to martingale
            current_losses++;
            if(current_losses > MAX_LOSS_STREAK)
                current_losses = MAX_LOSS_STREAK;

            new_lot_size = GetLotSizeByLossCount(current_losses);
            Print("❌ RESULT: FULL LOSS - Loss Streak: ", current_losses);
            Print("📈 Next Lot: ", DoubleToString(new_lot_size, 2));
        }
        else
        {
            // PARTIAL LOSS (Break-Even triggered): Keep same lot
            new_lot_size = last_lot_size;
            Print("⚠️ RESULT: PARTIAL LOSS (Break-Even) - Keeping same lot");
            Print("📊 Next Lot: ", DoubleToString(new_lot_size, 2));
        }
    }
    else // Exact break-even
    {
        // BREAK-EVEN: Keep same lot
        new_lot_size = last_lot_size;
        Print("⚖️ RESULT: EXACT BREAK-EVEN - Keeping same lot");
        Print("📊 Next Lot: ", DoubleToString(new_lot_size, 2));
    }

    // Update global variables
    GlobalVariableSet(LOSS_COUNTER_NAME, current_losses);
    GlobalVariableSet(LAST_LOT_SIZE_NAME, new_lot_size);

    Print("═══════════════════════════════════════════════════════════");
    Print("📝 UPDATED STATE FOR SYMBOL: ", _Symbol);
    Print("🔢 Magic Number: ", magicNumber);
    Print("📊 Loss Counter: ", current_losses);
    Print("💰 Next Lot Size: ", DoubleToString(new_lot_size, 2));
    Print("═══════════════════════════════════════════════════════════");
}

//+------------------------------------------------------------------+
//| Get lot size based on loss count (9 LEVELS)                      |
//+------------------------------------------------------------------+
double GetLotSizeByLossCount(int loss_count)
{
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
    // Check for daily reset on every tick
    CheckDailyReset();

    // CRITICAL: Do not trade if trading is locked (position is open)
    if(!g_tradeAllowed)
    {
        // Still manage open positions (break-even, etc.)
        ManagePositions();
        return;
    }

    static datetime last_time = 0;
    MqlRates rates_m1[4], rates_filter[2];

    // Copy M1 rates
    if(CopyRates(_Symbol, _Period, 0, 4, rates_m1) < 4)
    {
        Print("⚠️ Failed to copy M1 rates");
        return;
    }

    // Copy filter timeframe rates
    if(CopyRates(_Symbol, Filter_Timeframe, 0, 2, rates_filter) < 2)
    {
        Print("⚠️ Failed to copy filter timeframe rates");
        return;
    }

    // Only process on new bar
    if(last_time == rates_m1[0].time) return;
    last_time = rates_m1[0].time;

    // Copy EMA buffers
    double emaF_M1[2], emaM_M1[2], emaS_M1[2];
    if(CopyBuffer(emaHandleFast_M1, 0, 0, 2, emaF_M1) < 2 ||
       CopyBuffer(emaHandleMid_M1, 0, 0, 2, emaM_M1) < 2 ||
       CopyBuffer(emaHandleSlow_M1, 0, 0, 2, emaS_M1) < 2)
    {
        Print("⚠️ Failed to copy EMA buffers");
        return;
    }

    double ema_filter_200[2];
    if(CopyBuffer(emaHandle_Filter_200, 0, 0, 2, ema_filter_200) < 2)
    {
        Print("⚠️ Failed to copy filter EMA 200 buffer");
        return;
    }

    // Get price data
    double close0 = rates_m1[0].close;
    double close1 = rates_m1[1].close;
    double open1  = rates_m1[1].open;
    double low1   = rates_m1[1].low;
    double high1  = rates_m1[1].high;
    double close_prev = rates_m1[2].close;

    // Filter: H1 200 EMA
    bool filter_buy = (rates_filter[1].close > ema_filter_200[1]);
    bool filter_sell = (rates_filter[1].close < ema_filter_200[1]);

    // EMA trend conditions on M1
    bool trendUp = (emaF_M1[1] > emaM_M1[1]) && (emaM_M1[1] > emaS_M1[1]);
    bool trendDown = (emaF_M1[1] < emaM_M1[1]) && (emaM_M1[1] < emaS_M1[1]);

    bool basicBuySignal = false, basicSellSignal = false;

    // BUY SIGNAL CONDITIONS
    if(filter_buy)
    {
        // Condition 1: Price crosses above all EMAs
        if(close1 > emaF_M1[1] && close1 > emaM_M1[1] && close1 > emaS_M1[1] &&
           close_prev <= emaF_M1[0] && close_prev <= emaM_M1[0] && close_prev <= emaS_M1[0])
        {
            basicBuySignal = true;
        }

        // Condition 2: Pullback to EMAs in uptrend
        if(trendUp)
        {
            if(low1 <= emaM_M1[1] && close1 > emaM_M1[1])
            {
                basicBuySignal = true;
            }
            if(low1 <= emaF_M1[1] && close1 > emaF_M1[1])
            {
                basicBuySignal = true;
            }
        }
    }

    // SELL SIGNAL CONDITIONS
    if(filter_sell)
    {
        // Condition 1: Price crosses below all EMAs
        if(close1 < emaF_M1[1] && close1 < emaM_M1[1] && close1 < emaS_M1[1] &&
           close_prev >= emaF_M1[0] && close_prev >= emaM_M1[0] && close_prev >= emaS_M1[0])
        {
            basicSellSignal = true;
        }

        // Condition 2: Pullback to EMAs in downtrend
        if(trendDown)
        {
            if(high1 >= emaM_M1[1] && close1 < emaM_M1[1])
            {
                basicSellSignal = true;
            }
            if(high1 >= emaF_M1[1] && close1 < emaF_M1[1])
            {
                basicSellSignal = true;
            }
        }
    }

    // Manage existing positions (break-even)
    if(PositionsTotalByMagic() > 0)
    {
        ManagePositions();
        return; // Don't open new positions
    }

    // Open new position only if trading is allowed and no position exists
    if(PositionsTotalByMagic() == 0 && g_tradeAllowed)
    {
        if(basicBuySignal)
        {
            OpenTrade(ORDER_TYPE_BUY, SL_Pips, TP_Pips);
        }
        else if(basicSellSignal)
        {
            OpenTrade(ORDER_TYPE_SELL, SL_Pips, TP_Pips);
        }
    }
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
//| Manage open positions (Break-Even logic)                         |
//+------------------------------------------------------------------+
void ManagePositions()
{
    if(!UseBreakEven) return;

    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong ticket = PositionGetTicket(i);
        if(PositionSelectByTicket(ticket))
        {
            if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
               PositionGetInteger(POSITION_MAGIC) == magicNumber)
            {
                double open_price = PositionGetDouble(POSITION_PRICE_OPEN);
                double current_sl = PositionGetDouble(POSITION_SL);
                double current_tp = PositionGetDouble(POSITION_TP);
                ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

                if(current_tp == 0) continue;

                if(type == POSITION_TYPE_BUY)
                {
                    double current_price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
                    double tp_distance = current_tp - open_price;

                    if(tp_distance > 0 && (current_price - open_price) >= (tp_distance * (BreakEvenPercent / 100.0)))
                    {
                        double new_sl = open_price + (BreakEvenPips * point_multiplier * _Point);

                        // Only move SL if it's better than current
                        if(new_sl > current_sl || current_sl == 0)
                        {
                            if(trade.PositionModify(ticket, new_sl, current_tp))
                            {
                                Print("✅ Break-Even activated for BUY position #", ticket);
                                Print("   New SL: ", DoubleToString(new_sl, _Digits));
                            }
                        }
                    }
                }
                else // SELL
                {
                    double current_price = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
                    double tp_distance = open_price - current_tp;

                    if(tp_distance > 0 && (open_price - current_price) >= (tp_distance * (BreakEvenPercent / 100.0)))
                    {
                        double new_sl = open_price - (BreakEvenPips * point_multiplier * _Point);

                        // Only move SL if it's better than current
                        if(new_sl < current_sl || current_sl == 0)
                        {
                            if(trade.PositionModify(ticket, new_sl, current_tp))
                            {
                                Print("✅ Break-Even activated for SELL position #", ticket);
                                Print("   New SL: ", DoubleToString(new_sl, _Digits));
                            }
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
    // Get current price
    double price = (type == ORDER_TYPE_BUY) ?
                  SymbolInfoDouble(_Symbol, SYMBOL_ASK) :
                  SymbolInfoDouble(_Symbol, SYMBOL_BID);
    double sl = 0, tp = 0;

    double sl_points = sl_pips * point_multiplier;
    double tp_points = tp_pips * point_multiplier;

    // Calculate SL and TP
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

    // Calculate lot size
    double lots = CalculateLotSize();
    if(lots <= 0)
    {
        Print("❌ Invalid lot size calculated: ", lots);
        return;
    }

    // Setup trade parameters
    trade.SetExpertMagicNumber(magicNumber);
    trade.SetDeviationInPoints(10);
    trade.SetTypeFillingBySymbol(_Symbol);

    int current_losses = (int)GlobalVariableGet(LOSS_COUNTER_NAME);
    string comment = StringFormat("MultiPairEA_v13.0_L%d", current_losses);

    // Execute trade
    bool res = (type == ORDER_TYPE_BUY) ?
               trade.Buy(lots, _Symbol, 0, sl, tp, comment) :
               trade.Sell(lots, _Symbol, 0, sl, tp, comment);

    if(res)
    {
        ulong ticket = trade.ResultOrder();
        g_lastPositionTicket = ticket;
        GlobalVariableSet(LAST_POSITION_TICKET_NAME, (double)ticket);

        // Lock trading until this position closes
        g_tradeAllowed = false;
        GlobalVariableSet(TRADE_ALLOWED_NAME, 0);

        Print("═══════════════════════════════════════════════════════════");
        Print("✅ TRADE OPENED SUCCESSFULLY");
        Print("📊 Type: ", (type == ORDER_TYPE_BUY ? "BUY" : "SELL"));
        Print("💰 Lot Size: ", DoubleToString(lots, 2));
        Print("💵 Price: ", DoubleToString(price, _Digits));
        Print("🛡️ Stop Loss: ", DoubleToString(sl, _Digits), " (", sl_pips, " pips)");
        Print("🎯 Take Profit: ", DoubleToString(tp, _Digits), " (", tp_pips, " pips)");
        Print("📈 Loss Streak: ", current_losses);
        Print("🔢 Magic: ", magicNumber);
        Print("🎫 Ticket: ", ticket);
        Print("🔒 Trading LOCKED until position closes");
        Print("═══════════════════════════════════════════════════════════");
    }
    else
    {
        Print("═══════════════════════════════════════════════════════════");
        Print("❌ FAILED TO OPEN TRADE");
        Print("🔢 Error Code: ", (int)trade.ResultRetcode());
        Print("📝 Description: ", trade.ResultRetcodeDescription());
        Print("═══════════════════════════════════════════════════════════");
    }
}

//+------------------------------------------------------------------+
//| Calculate lot size based on current risk state                   |
//+------------------------------------------------------------------+
double CalculateLotSize()
{
    double calculated_lots = GlobalVariableGet(LAST_LOT_SIZE_NAME);

    // Get symbol trading limits
    double lot_min  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
    double lot_step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
    double lot_max  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);

    // Round to valid step
    calculated_lots = MathRound(calculated_lots / lot_step) * lot_step;

    // Ensure within limits
    if(calculated_lots < lot_min) calculated_lots = lot_min;
    if(calculated_lots > lot_max) calculated_lots = lot_max;

    return calculated_lots;
}

//+------------------------------------------------------------------+
//| END OF PROFESSIONAL MULTI-PAIR EA v13.0                         |
//+------------------------------------------------------------------+
