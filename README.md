# bots

MetaTrader 5 Expert Advisors (EAs).

| File | EA | Timeframe | Concept |
|---|---|---|---|
| [AsiaRangeBreakout.mq5](AsiaRangeBreakout.mq5) | Asia Range Breakout | Any (uses M1 data for the range) | Stop orders at the Asia session high/low |
| [CCI_Hull.mq5](CCI_Hull.mq5) | TSI CCI Hull | Any | TSI signal slope + Hull-based CCI and Hull MA direction, stop-and-reverse |
| [CRT.mq5](CRT.mq5) | CRT OTE | M15 / H1 / H4 | Candle Range Theory sweep of the higher-timeframe candle + OTE limit entries |
| [QT.mt5](QT.mt5) | Quarterly Theory CRT | M15 | CRT sweep of the previous 6-hour session high/low |
| [PnLDashboard.mq5](PnLDashboard.mq5) | PnL Dashboard | Any | No trading – chart table with the closed and open PnL per trade comment + symbol of all EAs |
| [DailyKeyZones.mq5](DailyKeyZones.mq5) | Daily EMA Zone Engulfing | Any lower TF (zones from D1) | Engulfing candle inside a daily order block / FVG, in the direction of the daily EMA |
| [GoldSwingBreakout.mq5](GoldSwingBreakout.mq5) | Gold Swing Breakout | Any (swings from H1, scans on H1 / M15) | XAUUSD only – stop orders just before unbroken H1 swing highs / lows, four independent modules, trailing stop |
| [TDM.mq5](TDM.mq5) | TD Sequential (XAUUSD) | Any | Entry on a completed TD Sequential buy or sell setup |
| [TelegramSignal.mq5](TelegramSignal.mq5) | Telegram Signal | Any | Executes BUY / SELL signals posted in a Telegram channel, with control commands |
| [TT.mq5](TT.mq5) | Turtle Trader | D1 (original rules) | Donchian channel breakout, Turtle System 1 + 2 with N-based sizing |
| [ValueAreaReversion.mq5](ValueAreaReversion.mq5) | Value Area Reversion | Intraday (M5 – H1) | Engulfing reclaim of the daily volume-profile value area after a breakout with slowing volume |

Folders:

- `sets/` – saved `.set` input files (see [naming of set files](tests/README.md#naming-of-set-files))
- `tests/` – backtest / optimization reports, test log and the [test procedure](tests/README.md)
- `tools/` – helper scripts (e.g. Telegram export → tester replay file)

## Installation

1. Copy the EA source into `<MT5 data folder>/MQL5/Experts/`.
   `QT.mt5` must be saved as `QT.mq5`, otherwise MetaEditor will not compile it.
2. Open it in MetaEditor and compile (F7).
3. Attach the EA to a chart of the intended timeframe and enable Algo Trading.

Every EA only manages orders and positions with its own magic number on the chart symbol, so several EAs can run in parallel as long as the magic numbers differ.

Every EA writes its trade comment input plus the timeframe it trades on as a suffix into the order comment (e.g. `AsiaBreakout_H1`, `my_crt_strategy_MKT_H4`, `QT CRT Long 618_M15`). MT5 cuts comments after 31 characters, so keep the comment input short.

---

## Asia Range Breakout

[AsiaRangeBreakout.mq5](AsiaRangeBreakout.mq5)

**Logic**

1. After the Asia session ends, the session high and low are calculated from M1 data.
2. A buy stop is placed at the Asia high and a sell stop at the Asia low (only if price is not already beyond the level).
3. SL is the opposite side of the range, TP is `TP_RR` × range.
4. Optional one-cancels-other: once one stop is filled, the other one is deleted.
5. Unfilled stop orders are deleted at the cancel time.
6. One setup per day; the EA detects an existing setup after a restart.

**Inputs**

| Group | Input | Description |
|---|---|---|
| Asia Session (server time) | `AsiaStartHour` / `AsiaStartMinute` | Session start |
| | `AsiaEndHour` / `AsiaEndMinute` | Session end – orders are placed after this time |
| | `CancelHour` / `CancelMinute` | Delete unfilled stop orders (must be after session end) |
| Risk | `RiskPercent` | Risk per trade in % of balance |
| | `TP_RR` | Take profit as multiple of risk |
| Filters | `OneCancelsOther` | Delete the opposite stop order once one is filled |
| Trend Filter | `UseTrendFilter` | Only place the stop order in the trend direction (checked with the last Asia-session close) |
| | `TrendMode`, `TrendTF`, `EMAPeriod`, `STC*`, `ADX*`, `TSI*` | Same trend filters as [Daily EMA Zone Engulfing](#daily-ema-zone-engulfing) |
| Break-Even | `UseBreakEven` / `BreakEvenAtR` | Move SL to entry once price moved `BreakEvenAtR` × risk |
| Market Close | `CloseTradesBeforeClose` / `MinutesBeforeClose` | Close all open trades shortly before the symbol's trade session ends |
| Trade Settings | `MagicNumber`, `TradeComment` | EA identity |

---

## TSI CCI Hull

[CCI_Hull.mq5](CCI_Hull.mq5) – ported from the "TSI CCI Hull" Pine Script strategy.

**Logic** (evaluated once per new bar of the chart timeframe)

All indicators are calculated over the last `InpCalcBars` bars of the `InpPrice` source. With the default source (open), the current bar's open is used, as in the script. With any other source, only closed bars are used.

1. **TSI:** double-smoothed momentum (`InpTSILong`, `InpTSIShort`). Its signal line is an EMA of length 5 × `InpTSISignal`.
2. **Hull CCI:** `n1` = Hull MA of the source over `InpPeriod`. The CCI measures the distance of the source from `n1`. A second Hull MA smooths `n1`.
3. **Long:** TSI signal line higher than 2 bars ago, smoothed Hull below the source, CCI > 0 and rising, `n1` rising.
   **Short:** mirror image.
4. With `InpCloseOnOpposite`, an opposite signal closes open positions (stop-and-reverse like the script).
5. Entry: market order, only one position at a time. With `InpFreshSignalOnly`, only on the first bar of a signal, so there is no re-entry after a stop-out while the signal persists.
6. SL at `InpSLATRMult` × ATR (last closed bar), optional TP at `InpTPRR` × risk. Lot size risks `InpRiskPercent` of balance.
7. Optional break-even (checked every tick) and ATR trailing stop (updated once per bar, only in the trade's favour).

**Inputs**

| Group | Input | Description |
|---|---|---|
| TSI | `InpTSILong`, `InpTSIShort` | TSI smoothing lengths |
| | `InpTSISignal` | Signal length (the EMA uses 5 × this value, as in the script) |
| Hull CCI | `InpPeriod` | Hull MA / CCI period |
| | `InpPrice` | Source price (open = evaluated on the new bar) |
| | `InpCalcBars` | Bars used for the calculation (EMA warm-up) |
| Entry | `InpTradeLongs`, `InpTradeShorts` | Enable directions |
| | `InpFreshSignalOnly` | Enter only on the first bar of a signal |
| | `InpCloseOnOpposite` | Close positions on an opposite signal |
| | `InpMaxSpreadPoints` | Max spread for entries (0 = ignore) |
| Trend Filter | `InpUseTrendFilter` | Only enter in the trend direction (checked with the last closed chart bar close) |
| | `InpTrendMode`, `InpTrendTF`, `InpEMAPeriod`, `InpSTC*`, `InpADX*` | Same trend filters as [Daily EMA Zone Engulfing](#daily-ema-zone-engulfing) |
| | `InpTrendTSILong`, `InpTrendTSIShort`, `InpTrendTSISignal`, `InpTSIUseSignal` | TSI trend filter settings (separate from the entry TSI) [TSI] |
| Stop Loss / Take Profit | `InpATRPeriod` / `InpSLATRMult` | SL distance in ATR |
| | `InpTPRR` | TP as R multiple (0 = no TP, exit on opposite signal / SL) |
| | `InpUseBreakEven` / `InpBreakEvenAtR` | Move SL to entry after trigger R |
| | `InpTrailATRMult` | ATR trailing stop distance (0 = off) |
| Risk | `InpRiskPercent` | Risk per trade in % of balance |
| EA Identity | `InpMagicNumber`, `InpSlippagePoints`, `InpTradeComment` | EA identity / execution |

---

## CRT

[CRT.mq5](CRT.mq5)

**Logic**

The higher timeframe (HTF) is chosen from the chart timeframe:

| Chart | HTF levels |
|---|---|
| M15 | H4 |
| H1 | Daily |
| H4 | Weekly |

1. Track the high and low of the previous completed HTF candle.
2. **Bearish:** a closed bar sweeps the HTF high, then within `MaxConfirmBars` a bar closes below the sweep candle's low → sell.
   **Bullish:** mirror image on the HTF low → buy.
3. Entries on confirmation:
   - #1 market order
   - #2–#4 limit orders at the 0.618 / 0.705 / 0.786 Fibonacci retracement of the sweep extreme → confirmation low/high
4. Common SL at the sweep extreme (+ buffer); each entry has its own risk % and TP R:R.
5. While price extends further without reaching 0.618, the Fibonacci levels and pending limits are moved. Once 0.618 is reached the levels are frozen.
6. A close beyond the SL invalidates the setup and cancels the remaining limits.
7. One setup per direction per HTF period.

**Inputs**

| Group | Input | Description |
|---|---|---|
| Entry Settings | `MaxConfirmBars` | Max bars after the sweep for confirmation |
| | `SlBufferPoints` | SL buffer beyond the sweep (points) |
| Entry Toggles | `UseMarketEntry`, `UseLimit618`, `UseLimit705`, `UseLimit786` | Enable the individual entries |
| Order Block Filter | `RequireOBForLimits`, `OBLookbackBars`, `OBTolerancePoints` | Only place a limit if an order block to the left covers the price |
| Fair Value Gap Filter | `RequireFVGForLimits`, `FVGLookbackBars`, `FVGTolerancePoints` | Only place a limit if an FVG to the left covers the price |
| Risk Settings | `RiskPct_Market`, `RiskPct_618`, `RiskPct_705`, `RiskPct_786` | Risk % per entry |
| | `TP_R_Market`, `TP_R_618`, `TP_R_705`, `TP_R_786` | TP R:R per entry |
| Break-Even | `UseBreakEven` / `BreakEvenAtR` | Move SL to entry after trigger R |
| Partial Close | `UsePartialClose` / `PartialCloseAtR` | Close 50 % of the position after trigger R |
| Pending Limit Cut-off (server time) | `CancelBeforeDailyClose`, `DailyCancelHour`, `DailyCancelMinute` | Delete pending limits before the daily close |
| | `CancelBeforeWeekend`, `FridayCancelHour`, `FridayCancelMinute` | Delete pending limits before the weekend |
| Direction Filter | `AllowLongs`, `AllowShorts` | Enable directions |
| | `UseTrendFilter` | Only take confirmations in the trend direction (checked with the confirmation close) |
| | `TrendMode`, `TrendTF`, `EMAPeriod`, `STC*`, `ADX*`, `TSI*` | Same trend filters as [Daily EMA Zone Engulfing](#daily-ema-zone-engulfing) |
| Trade Settings | `MagicNumber`, `SlippagePoints`, `TradeComment` | EA identity / execution |

---

## Quarterly Theory CRT

[QT.mt5](QT.mt5) – ported from the "Quarterly Theory CRT" Pine Script indicator.

**Logic** (evaluated on closed M15 bars)

The day is split into four 6-hour sessions (in the target timezone, see `InpSessionGMTOffset`):

| Session | Time |
|---|---|
| Asian | 00:00 – 06:00 |
| London | 06:00 – 12:00 |
| New York | 12:00 – 18:00 |
| Fourth | 18:00 – 00:00 |

1. Track the previous session's high and low.
2. **Bearish:** sweep of the previous session high, then within `InpMaxConfirmBars` a candle closes below the sweep candle's low → sell.
   **Bullish:** sweep of the previous session low, then a candle closes above the sweep candle's high → buy.
3. Entries: market order and/or limits at 0.618 / 0.705 / 0.786 of the session extreme → confirmation candle range. Unfilled limits are cancelled at the next session roll-over.
4. SL beyond the current session extreme (+ buffer), TP at `InpTakeProfitRR` × risk from each entry.
5. One trade per direction per session.

**Inputs**

| Group | Input | Description |
|---|---|---|
| Risk Management | `InpRiskPercent` | Risk per trade in % of balance |
| | `InpSLBufferPoints` | Extra SL buffer beyond the session extreme (points) |
| | `InpTakeProfitRR` | Take profit as R multiple |
| Session Settings | `InpSessionGMTOffset` | Hours added to broker time to get the session timezone |
| | `InpTradeAsian`, `InpTradeLondon`, `InpTradeNewYork`, `InpTradeFourth` | Enable new entries per session |
| Entry Settings | `InpMaxConfirmBars` | Max bars after the sweep for confirmation |
| | `InpUseMarketEntry`, `InpUseLimit618`, `InpUseLimit705`, `InpUseLimit786` | Enable the individual entries |
| | `InpLimitRequireOB`, `InpLimitRequireFVG` | Only place limits if an order block / FVG formed in the sweep leg |
| Market Close | `InpCancelLimitsBeforeClose` / `InpMinutesBeforeClose` | Delete pending limits shortly before the symbol's trade session ends |
| Break-Even | `InpUseBreakEven` / `InpBreakEvenAtR` | Move SL to entry after trigger R |
| Direction Filter | `InpTradeShorts`, `InpTradeLongs` | Enable directions |
| | `InpUseTrendFilter` | Only take confirmations in the trend direction (checked with the confirmation close) |
| | `InpTrendMode`, `InpTrendTF`, `InpEMAPeriod`, `InpSTC*`, `InpADX*`, `InpTSI*` | Same trend filters as [Daily EMA Zone Engulfing](#daily-ema-zone-engulfing) |
| EA Identity | `InpMagicNumber`, `InpMaxSlippage`, `InpTradeComment` | EA identity / execution |

---

## Daily EMA Zone Engulfing

[DailyKeyZones.mq5](DailyKeyZones.mq5)

**Logic** (evaluated once per new bar of the signal timeframe)

1. **Trend** on `InpTrendTF`, selected with `InpTrendMode`:
   - EMA: the signal candle closes above (long) / below (short) the `InpEMAPeriod` EMA.
   - STC (Schaff Trend Cycle): longs when STC > `InpSTCBuyLevel`, shorts when STC < `InpSTCSellLevel`.
   - ADX: ADX ≥ `InpADXMin`, longs when +DI > −DI, shorts when −DI > +DI.
   - TSI (True Strength Index): longs when TSI > 0, shorts when TSI < 0; optionally also above/below its signal line.
   - STC, ADX and TSI are read from the last closed trend-timeframe bar.
2. **Zone:** the two-candle pattern overlaps a zone on `InpZoneTF` scanned over the last `InpZoneLookback` completed bars of that timeframe:
   - Bullish order block: bearish candle followed by a candle closing above its high (bearish OB mirrored).
   - Bullish FVG: gap between the high of candle 1 and the low of candle 3 (bearish FVG mirrored).
   - Optionally, zones already broken by an HTF close are ignored.
3. **Trigger:** engulfing candle on the signal timeframe, optionally with tick volume above the average of the previous `InpVolumePeriod` bars.
4. Market entry. SL beyond the engulfed candle (or both candles), an ATR distance, or candle + ATR buffer. TP at `InpRiskReward` × risk.
5. Optional break-even with lock-in offset; optionally only one open position at a time.

**Inputs**

| Group | Input | Description |
|---|---|---|
| Trend filter | `InpTrendMode` | EMA / Schaff Trend Cycle / ADX / True Strength Index |
| | `InpTrendTF` | Timeframe of the trend filter |
| | `InpEMAPeriod` | EMA period [EMA] |
| | `InpSTCFast`, `InpSTCSlow`, `InpSTCCycle`, `InpSTCFactor` | STC MACD EMAs, cycle length, smoothing [STC] |
| | `InpSTCBuyLevel`, `InpSTCSellLevel` | STC thresholds for longs / shorts [STC] |
| | `InpADXPeriod`, `InpADXMin` | ADX period and minimum trend strength [ADX] |
| | `InpTSILong`, `InpTSIShort`, `InpTSISignal` | TSI smoothings and signal period [TSI] |
| | `InpTSIUseSignal` | Also require TSI above/below its signal line [TSI] |
| Daily zones | `InpZoneTF` | Timeframe the order blocks / FVGs are scanned on |
| | `InpZoneMode` | Order blocks and FVGs / OB only / FVG only |
| | `InpZoneLookback` | Zone-timeframe bars to scan for zones |
| | `InpRemoveMitigated` | Ignore zones broken by an HTF close |
| Entry | `InpSignalTF` | Engulfing (signal) timeframe |
| | `InpEnableBuy`, `InpEnableSell` | Enable directions |
| | `InpOnePosition` | Only one open position at a time |
| Volume filter | `InpUseVolumeFilter` / `InpVolumePeriod` | Require above-average tick volume on the engulfing candle |
| Stop loss / Take profit | `InpSLMode` | Beyond engulfed candle / ATR distance / candle + ATR buffer |
| | `InpSLUsePattern` | Use the extreme of both candles instead of only the engulfed one |
| | `InpSLBufferPips` | Extra buffer beyond the candle (pips) |
| | `InpATRPeriod` / `InpATRMult` | ATR settings (signal timeframe) |
| | `InpRiskReward` | TP as R multiple |
| Breakeven | `InpUseBreakeven`, `InpBETriggerRR`, `InpBEOffsetPips` | Move SL to entry + offset after trigger R |
| Money management | `InpLotMode` | Fixed lots / risk % of balance |
| | `InpLots`, `InpRiskPercent` | Fixed lot size / risk per trade |
| | `InpMagic`, `InpTradeComment` | Magic number / trade comment |

---

## Gold Swing Breakout

[GoldSwingBreakout.mq5](GoldSwingBreakout.mq5) – XAUUSD breakout EA with four independent entry modules (A–D). The input names and texts are German.

**Requirements**

- Gold quoted in USD (base currency `XAU`, profit currency `USD`).
- Hedging account – every module holds its own positions.
- Strategy Tester or demo account. A real account is refused unless `AllowRealAccount = true`.
- Only one instance per account + symbol + `MagicBase` (live only).

All price distances (offset, SL, TP, trailing, spread) are in **USD per ounce**, not in points.

**Modules**

Each module trades with its own magic number (`MagicBase` + 1 … + 4). All modules detect swings on **H1** bars. Only the scan timing differs.

| Module | Scan on new | Max positions + pending orders | Special rules |
|---|---|---|---|
| A – Short-term H1 swings | H1 bar | 5 | Profiles (see below), enabled by default |
| B – Session | M15 bar | 3 | Trading window, double confirmation, cooldown, close at session end |
| C – Medium H1 swings | M15 bar | 3 | Spread filter `MaxSpreadCD` |
| D – Large H1 swings | H1 bar | 3 | Spread filter `MaxSpreadCD` |

**Logic**

1. **Swing:** an H1 bar within the last `Lookback` bars is a swing high if its high is above the highs of the `PivotWidth` bars before it and has not been exceeded by any later bar (including the forming one). At least `PivotWidth` closed bars must follow it. Swing lows are mirrored.
2. **Entry:** buy stop at swing high − `EntryOffset`, sell stop at swing low + `EntryOffset`, i.e. slightly *before* the level. The order must be beyond the current price by at least the broker stop level. Of all valid swings the one closest to price is used (fixed A profiles: the most recent one).
3. **SL / TP:** `Stop` / `Target` USD from the entry, set on the pending order.
4. **Order book per module:** one pending stop per side. Module A may add a better-priced stop while one is pending (except tuned profile with `A_OnePendingPerSide`). If both sides are found but only one slot is left, the side closer to price is placed first.
5. **One entry per swing:** a filled swing is not traded again by the same module. The swing time is stored in the order comment (`GSB:<unix time>`) and restored from the last 45 days of history after a restart.
6. **Pending expiry:** after `OrderHours`, before the Friday cut-off, and (B) at the session end – set as broker expiration where supported and enforced by the EA.
7. **Trailing stop:** once a position is `TrailStart` USD in profit, the SL is moved to `TrailDistance` USD behind price, in steps of at least `TrailStep`. If the broker rejects the change or price is inside the stop / freeze level, `VirtualTrailing` keeps the level in the EA and closes at market when it is hit (live: stored in global variables, survives a restart).

**Module A profiles** (`A_Profile`)

| Profile | Swing definition | Long | Short | Used inputs |
|---|---|---|---|---|
| `A_CUSTOM` | `A_Lookback`, `A_PivotWidth` on both sides | `A_EntryOffset`, `A_Stop`, `A_Target`, `A_Trail*` (same for both sides) | same | Group *Benutzerdefinierte Swing-Werte* |
| `A_FIXED_ENTRY` | 50 bars, 10 before / 7 after | offset 2.70, SL 3.00, TP 11.00 | offset 2.40, SL 8.25, TP 20.00 | `A_LongTrail*`, `A_ShortTrail*` |
| `A_TUNED_ENTRY` (default) | as fixed | as fixed, offset from `A_FixedEntryOffset` if ≥ 0 | SL `A_ShortStopDistance`, offset from `A_FixedEntryOffset` if ≥ 0 | Trailing inputs and group *Optimierter Fixed Entry* |

Fixed profiles (`A_FIXED_ENTRY`, `A_TUNED_ENTRY`):

- No new order on a side while a position on that side is open.
- Friday cut-off is the earlier of the broker cut-off and 22:00 server time.
- Pending orders are Good-Till-Cancelled (no lifetime) unless `A_PendingLifetimeHours` > 0 or `A_ServerFridayExpiry` (tuned only).
- In the tuned profile, the trailing start / distance of both sides are multiplied by `A_TrailStartScale` / `A_TrailDistanceScale`.

**Module B session**

- New orders only between `B_SessionStart` and `B_SessionEnd` (broker time, `HH:MM`) and not within `B_CooldownMinutes` after the last B exit. Outside these times B's pending orders are deleted.
- Double M15 confirmation: the same swing must be found on two consecutive M15 scans.
- Open B positions are closed at the session end and at the Friday cut-off.

**Protection**

- **Daily loss limit:** the start balance of the server day is the current balance minus today's closed PnL. If equity falls to `DailyLossPercent` % below it, all pending orders are deleted, no new orders are placed for the rest of the day and, with `CloseOnDailyLoss`, all positions are closed. Live, the lock survives a restart.
- **Weekend:** no new orders and all pending orders deleted from `FridayBufferMinutes` before the broker's Friday session close (22:00 server time if the broker publishes none) until Monday. Open positions (except B) are kept.
- **Spread:** C and D skip a scan while the spread is above `MaxSpreadCD`.

**Position sizing** (`*_Size` per module)

| Mode | Lots |
|---|---|
| `FIXED_LOT` | `FixedLot` |
| `LOT_PER_BALANCE` | `FixedLot` × balance / `BalancePerBaseLot` |
| `PERCENT_RISK` | Risks `RiskPercent` % of equity between entry and SL |

The result is reduced by `LotScale` (25 % / 50 %), rounded down to the volume step and capped at the broker maximum. Orders below the minimum lot are skipped.

**Inputs**

| Group | Input | Description |
|---|---|---|
| Betrieb und Positionsgroesse | `AllowRealAccount` | Allow running on a real account |
| | `MagicBase` | Base magic number; modules use + 1 to + 4 |
| | `FixedLot`, `RiskPercent`, `BalancePerBaseLot`, `LotScale` | Position sizing (see above) |
| | `CloseDeviationPoints` | Max slippage for market closes (points) |
| Handelsschutz | `DailyLossPercent` / `CloseOnDailyLoss` | Daily loss limit in % (0 = off), close positions when reached |
| | `MaxSpreadCD` | Max spread for modules C and D in USD (0 = off) |
| | `FridayBufferMinutes` | Stop trading this many minutes before the Friday close |
| | `VirtualTrailing` | Keep the trailing stop in the EA if the broker rejects it |
| | `ShowStatus` | Status panel on the chart (live and visual tester) |
| A – Kurzfristige H1-Swings | `EnableA`, `A_Direction`, `A_Size`, `A_Profile` | Enable, direction, sizing mode, profile |
| A – Fixed Entry, Trailing-Kalibrierung | `A_LongTrailStart/Distance/Step`, `A_ShortTrailStart/Distance/Step` | Trailing per side [fixed profiles] |
| A – Optimierter Fixed Entry | `A_OneEntryPerSwing`, `A_OnePendingPerSide` | Trade a swing only once / no stacked stops [tuned] |
| | `A_FixedEntryOffset` | Entry offset for both sides (−1 = profile values) [tuned] |
| | `A_PendingLifetimeHours`, `A_ServerFridayExpiry` | Pending lifetime (0 = until filled or Friday), send the Friday expiry to the broker [tuned] |
| | `A_ShortStopDistance` | Short SL distance [tuned] |
| | `A_TrailStartScale`, `A_TrailDistanceScale` | Multipliers for the trailing start / distance [tuned] |
| A – Benutzerdefinierte Swing-Werte | `A_Lookback`, `A_PivotWidth`, `A_EntryOffset`, `A_Stop`, `A_Target`, `A_Trail*`, `A_OrderHours` | Swing and order settings [`A_CUSTOM`] |
| B – Session mit doppelter M15-Bestaetigung | `EnableB`, `B_Direction`, `B_Size` | Enable, direction, sizing mode |
| | `B_SessionStart`, `B_SessionEnd`, `B_CooldownMinutes` | Trading window (broker time) and pause after an exit |
| | `B_Lookback`, `B_PivotWidth`, `B_EntryOffset`, `B_Stop`, `B_Target`, `B_Trail*`, `B_OrderHours` | Swing and order settings |
| C – Mittlere H1-Swings, Scan auf M15 | `EnableC`, `C_Direction`, `C_Size`, `C_Lookback`, … , `C_OrderHours` | Same as B without session |
| D – Grosse H1-Swings | `EnableD`, `D_Direction`, `D_Size`, `D_Lookback`, … , `D_OrderHours` | Same as C |

Limits checked on start: `Lookback` ≤ 600, `PivotWidth` 1–40, `OrderHours` 1–120 (fixed A: 0–120).

Order comments are `GSB:<swing time>` (no timeframe suffix). EA closes are commented `GSB Daily loss`, `GSB Session end` or `GSB Virtual trail`. In the tester, `OnTester` returns the net profit as the custom optimization criterion.

---

## TD Sequential

[TDM.mq5](TDM.mq5)

**Logic** (evaluated once per closed bar of the chart timeframe)

1. **Setup:** a TD Sequential setup completes on the last closed bar – exactly 9 consecutive bars with `close < close[4]` (buy) or `close > close[4]` (sell). A 10th bar would mean the setup already fired earlier.
2. Optional trend filter (`InpUseTrendFilter`): trade only in the trend direction, checked with the setup bar close. Same filters as [Daily EMA Zone Engulfing](#daily-ema-zone-engulfing).
3. Market order, lot size risks `InpRiskPercent` of balance.
   - SL (`InpSLMode`): `InpATRMultiplier` × ATR from the entry, or beyond the wick of the setup bar (+ `InpWickBufferPts`).
   - TP (`InpTPMode`): `InpRRMultiple` × SL distance, or the most recent pivot high (buy) / low (sell) beyond the entry. Without such a pivot the trade is skipped.
4. Optional risk reduction: when a new position opens, other positions of this EA that are in drawdown get their TP moved to their entry price. Optionally the SL is moved to entry once a position reaches 1R.

Multiple positions can be open at the same time – every completed setup opens a new trade.

**Inputs**

| Group | Input | Description |
|---|---|---|
| Trade Settings | `InpRiskPercent` | Risk per trade in % of balance |
| | `InpTradeLongs`, `InpTradeShorts` | Trade buy / sell setups |
| Trend Filter | `InpUseTrendFilter` | Only trade in the trend direction (checked with the setup bar close) |
| | `InpTrendMode`, `InpTrendTF`, `InpEMAPeriod`, `InpSTC*`, `InpADX*`, `InpTSI*` | Same trend filters as [Daily EMA Zone Engulfing](#daily-ema-zone-engulfing) |
| Stop Loss | `InpSLMode` | ATR distance / last candle wick |
| | `InpATRPeriod`, `InpATRMultiplier` | ATR settings [SL_ATR] |
| | `InpWickBufferPts` | Buffer beyond the wick in points [SL_WICK] |
| Take Profit | `InpTPMode` | Most recent pivot / R multiple |
| | `InpRRMultiple` | Reward:risk multiple [TP_RR] |
| | `InpPivotStrength`, `InpPivotLookback` | Bars on each side of a pivot, max bars searched [TP_PIVOT] |
| Risk Reduction | `InpTPAtEntryOnNew` | On a new position, move the TP of other losing positions to entry |
| | `InpBreakEvenAt1R` | Move SL to entry once a position reaches 1R |
| EA Identity | `InpMagicNumber`, `InpTradeComment` | Magic number / trade comment |

---

## Telegram Signal

[TelegramSignal.mq5](TelegramSignal.mq5) – signal copier that polls a Telegram channel via the Bot API (`getUpdates`) and trades every symbol listed in `InpSymbols` from a single chart.

**Setup**

1. Create a bot with @BotFather and copy its token.
2. Add the bot to the channel as an admin (for groups, disable the bot's privacy mode in BotFather).
3. In MT5: *Tools > Options > Expert Advisors > Allow WebRequest for listed URL* and add `https://api.telegram.org`.
4. Attach the EA, set `InpBotToken` and `InpChannelId`, enable Algo Trading.

To find the channel id, set `InpChannelId = 0` and `InpLogAllUpdates = true`, post a message and read `chat.id` from the Experts log (channels are large negative numbers, e.g. `-1001234567890`).

`WebRequest` is not available in the Strategy Tester. In the tester, the EA reads the messages from a file instead (see [Backtesting a channel](#backtesting-a-channel)).

**Signal format** (case-insensitive)

```
BUY XAUUSD SL 2335 TP 2360
SELL XAUUSD SL 2365
BUY LIMIT  XAUUSD @ 2340 SL 2335 TP 2360
SELL LIMIT XAUUSD @ 2360 SL 2365 TP 2340
BUY STOP   XAUUSD @ 2360 SL 2352 TP 2380
SELL STOP  XAUUSD @ 2340 SL 2348 TP 2320
```

- Direction: any word from `InpBuyKeywords` / `InpSellKeywords` (default `buy,long` / `sell,short`). Messages containing both a buy and a sell word are ignored. Matching is substring-based.
- **SL is mandatory.** Signals without `SL <price>` are rejected and the EA replies in the chat.
- `TP <price>` is optional. Without it (or with `InpUseSignalSLTP = false`) the TP is calculated from `InpTPMode`.
- Multiple TPs (`TP 2360 TP 2370`, `TP1 2360 TP2 2370`) open one position per TP, all with the same SL, splitting the trade's risk equally (2 TPs → 2 positions at half the lot each). TPs on the wrong side of the entry are dropped. If a leg would be below the broker's minimum lot, the last TPs are dropped.
- Pending orders need the direction word directly followed by `LIMIT` / `STOP` and an entry price tagged with `@`, `entry` or `price`. They are Good-Till-Cancelled and are rejected if the entry is on the wrong side of the current price.
- Separators `:`, `=`, `@` and spaces between a tag and its price are allowed.

**Logic**

1. Every `InpPollSeconds` the EA polls `getUpdates`. Messages queued before the start are skipped unless `InpTradeStartup = true`.
2. Only messages from `InpChannelId` are processed (`0` = any chat).
3. Control commands (see below) are handled first; otherwise the message is parsed as a signal.
4. The symbol comes from the message. It must contain one of `InpSymbols` (empty = chart symbol) or an alias from `InpSymbolAliases` as a whole word. Aliases are `NAME=SYMBOL` pairs, e.g. `GOLD=XAUUSD,XAU=XAUUSD`. If your broker adds a suffix, map the plain name to it, e.g. `XAUUSD=XAUUSD.m`. If several names match, the one that comes first in the message wins. Messages that name no listed symbol are ignored. One chart is enough; attach the EA only once per channel.
5. Position handling:
   - `InpPreventHedging`: close opposite positions and delete opposite pending orders before every entry (market and pending).
   - `InpCloseOpposite`: close opposite positions before market entries (only used if `InpPreventHedging` is off).
   - `InpMaxOpenPerSymbol` and `InpMaxSpreadPoints` only apply to market orders.
6. SL is the signal SL (adjusted to the broker's minimum stop distance). Lot size risks `InpRiskPercent` (or the loss-adaptive %) of balance over the entry → SL distance, or uses `InpFixedLot`; capped by `InpMaxLot`.
7. The EA replies in the chat with the opened trade / placed order or the failure retcode.
8. With `InpUseBreakEven`, the SL of each EA position on the listed symbols is moved to the entry once price has moved `InpBreakEvenAtR` × risk in profit. The EA posts a notice in the chat when it does this. This also applies in backtests.

**Control commands** (posted in the channel, the bot replies)

| Command | Action |
|---|---|
| `trade status` | Balance, equity, all open positions and pending orders of the account (EA items marked with `*`) |
| `trade pnl` | Realized P/L of this EA since server midnight (wins / losses, commission, swap, net) |
| `trade close` | Close all positions of this EA |
| `trade partials` | Close 50 % of each EA position (skipped if the remainder would be below the minimum lot) |
| `trade cancel` | Delete all pending orders of this EA |
| `trade breakeven` (`trade be`) | Move the SL of each EA position to its entry (skipped if price is too close) |
| `trade help` | List the commands |

Commands act on all symbols with the EA's magic number. Anyone who can post in the channel can trade and control the account – keep the channel private and set `InpChannelId`.

**Inputs**

| Group | Input | Description |
|---|---|---|
| Telegram | `InpBotToken` | Bot token from @BotFather |
| | `InpChannelId` | Chat id of the channel (0 = accept any chat) |
| | `InpPollSeconds` | Poll interval in seconds |
| | `InpTradeStartup` | Process messages already queued at startup |
| | `InpLogAllUpdates` | Log every update (to find the channel id) |
| Signal parsing | `InpBuyKeywords`, `InpSellKeywords` | Comma separated direction words |
| | `InpSymbols` | Comma separated symbols to trade (empty = chart symbol) |
| | `InpSymbolAliases` | Comma separated `NAME=SYMBOL` pairs for other names in messages (e.g. `GOLD=XAUUSD,XAU=XAUUSD`) |
| | `InpUseSignalSLTP` | Use the TP from the message (SL is always taken from the message) |
| Stop loss | `InpSLMode`, `InpSLPoints`, `InpAtrPeriod`, `InpSLAtrMult` | Fallback stop sizing – currently unused because the signal SL is mandatory |
| Take profit | `InpTPMode` | R:R multiple of the SL distance / fixed points (when the signal has no TP) |
| | `InpRiskReward`, `InpTPPoints` | R:R multiple / TP distance in points |
| Break-even | `InpUseBreakEven` / `InpBreakEvenAtR` | Move SL to entry once profit reaches `InpBreakEvenAtR` × the entry → SL distance (default 1R) |
| Money management | `InpRiskMode` | Fixed lot / fixed % risk / loss-adaptive % risk |
| | `InpRiskPercent` | Risk per trade in % of balance (fixed % mode) |
| | `InpLossLookback`, `InpLossRiskMin`, `InpLossRiskMax`, `InpLossRiskMaxAt` | Loss-adaptive mode: counts losing trades among the last `InpLossLookback` closed EA trades on the symbol; risk scales linearly from `InpLossRiskMin` (0 losses) to `InpLossRiskMax` (`InpLossRiskMaxAt` or more losses) |
| | `InpFixedLot`, `InpMaxLot` | Fixed lot (fixed lot mode) and lot cap (0 = broker max) |
| Trade control | `InpMagic`, `InpSlippagePoints`, `InpTradeComment` | EA identity / execution |
| | `InpMaxSpreadPoints` | Max spread for market orders (0 = ignore) |
| | `InpMaxOpenPerSymbol` | Max open positions per direction on the symbol (0 = unlimited) |
| | `InpCloseOpposite`, `InpPreventHedging` | Opposite position / order handling (see logic) |
| Backtest | `InpBacktestFile` | Replay file in `<Terminal>/Common/Files` |
| | `InpBacktestDelaySec` | Simulated latency between the message and the order |
| | `InpBacktestMaxAgeSec` | Skip messages that are older than this when the next tick arrives (e.g. posted while the market was closed); 0 = never skip |

### Backtesting a channel

In the Strategy Tester, the EA does not call Telegram. It replays a file of the channel's signals and processes each one at its original time (+ `InpBacktestDelaySec`), using the same parser and order code as live.

1. **Export the channel:** Telegram Desktop → channel → ⋮ → *Export chat history* → untick media → format **JSON**. This gives `result.json`.
2. **Convert to broker server time:**
   ```
   python3 tools/telegram_export_to_tsv.py result.json telegram_signals.tsv \
       --server-tz America/New_York --extra-hours 7 --drop-edited
   ```
   `--server-tz America/New_York --extra-hours 7` matches the usual GMT+2/+3 brokers (New York close, DST included). Use `--server-tz UTC` for GMT+0 servers. Check the offset against a known signal on the chart. If it is off by one hour, every entry is wrong.

   The script rewrites each signal in the EA's format and drops all other messages. It prints how many were dropped and why (not a signal, no SL, buy and sell in one message, SL on the wrong side, pending order without an entry):
   ```
   Sell XAUUSD Now@3651.90 / Sl@3667.37 / Tp-1@3632 / Tp-2@3587   ->  xauusd sell now SL 3668 TP 3632 TP 3587
   GOLD BUY LIMIT 3600.5 / SL: 3590.4 / TP1: 3620                 ->  xauusd buy limit @ 3600.5 SL 3590 TP 3620
   ```
   - The SL is rounded away from the entry to `--sl-step` (default `1`). Rounding is skipped where the step is above 0.1 % of the price, so FX pairs keep their exact SL. Use `--sl-step 0` to turn it off.
   - Currency pairs (`EURUSD`, `XAUUSD`, …) are recognized automatically, and `GOLD` / `SILVER` map to `XAUUSD` / `XAGUSD`. Add other names with `--alias NAME=SYMBOL` (e.g. `--alias NAS=NAS100`).
   - Every TP is kept; the EA opens one position per TP.
3. Copy `telegram_signals.tsv` to `<Terminal data folder>/../Common/Files/` (*File > Open Data Folder*, then go up one level to `Common/Files`). Only **local** tester agents can read this folder.
4. Run the tester on one of the channel's symbols with **Every tick based on real ticks**, the same date range as the file, and `InpSymbols` / `InpSymbolAliases` set to match how the channel names the symbols. `InpBotToken` is not needed.
5. Check the journal with `InpLogAllUpdates = true` once. Every replayed signal is logged, and you can see which ones were traded, ignored (wrong symbol) or skipped as too old.

Why channel results can look better than they are:

- **Edited messages:** the export only contains the final text. A channel may add the SL afterwards or move the TP after the fact. `--drop-edited` removes these messages (the converter prints how many there were).
- **Deleted messages:** losing signals that the channel deleted are not in the export. The result is an upper bound.
- **Follow-ups:** messages like "move SL to BE", "close half" or "TP1 hit" are dropped by the converter. The backtest holds every position until it reaches its TP or the SL. `InpUseBreakEven` gives an approximation of a channel's "move SL to BE" follow-ups.
- **Latency/slippage:** raise `InpBacktestDelaySec` (e.g. 10–30 s) and the tester delay to see how sensitive the channel is to late entries.

Run one channel/symbol per test. To compare channels, keep risk %, delay and the date range identical.

---

## Turtle Trader

[TT.mq5](TT.mq5) – based on the original Turtle rules and the "Turtle Trade Channels Indicator" (TuTCI).

**Logic** (evaluated once per closed bar of the working timeframe, only while the symbol's session is open)

| System | Entry | Exit |
|---|---|---|
| S1 (fast) | 20-bar breakout | 10-bar opposite breakout |
| S2 (fail-safe) | 55-bar breakout | 20-bar opposite breakout |

1. **Entry:** when flat, go long on a break above the highest high (short below the lowest low) of the previous entry-period bars. S2 is preferred if both trigger.
2. **S1 filter:** an S1 breakout is only taken if the previous S1 signal would have been a loss. This is tracked with a simulated ("phantom") S1 trade, so it works whether or not the signal was actually traded. S2 breakouts are always taken.
3. **Exit:** close on a break of the opposite exit channel (S1 or S2 length, taken from the position comment).
4. **Stops:** N = ATR. Optional hard stop at `InpStopN` × N from the entry.
5. **Sizing:** one Unit risks `InpRiskPerN_Percent` of equity per 1N move (or a fixed lot), capped at `InpMaxLot`.
6. **Pyramiding (optional):** add a Unit every `InpAddStepN` × N in favour, up to `InpMaxUnits`, and trail all stops to `InpStopN` × N from the last close.
7. **Break-even (optional):** with `InpUseBreakEven`, each position's SL is moved to its entry (checked every tick) once price has moved `InpBreakEvenAtR` × R in favour, where R = `InpStopN` × N at entry.
8. Exits are always managed. New entries and pyramiding can be blocked on Mondays and Fridays (both blocked by default) and when the spread is too high.

**Inputs**

| Group | Input | Description |
|---|---|---|
| General | `InpTimeframe` | Working timeframe (Turtles used D1) |
| System 1 | `InpUseS1`, `InpEntryS1`, `InpExitS1` | Enable S1, entry / exit channel lengths |
| | `InpUseS1Filter` | Skip S1 entries if the last S1 signal was a win |
| System 2 | `InpUseS2`, `InpEntryS2`, `InpExitS2` | Enable S2, entry / exit channel lengths |
| Volatility / Stops | `InpATRPeriod` | ATR period (N) |
| | `InpStopN` | Initial stop distance in N |
| | `InpUseHardStop` | Attach the stop-loss to the order |
| Break-Even | `InpUseBreakEven` / `InpBreakEvenAtR` | Move SL to entry after trigger R (1R = `InpStopN` × entry N) |
| Position Sizing | `InpUseRiskSizing`, `InpRiskPerN_Percent` | Volatility sizing: % of equity per 1N |
| | `InpFixedLot`, `InpMaxLot` | Fixed lot (sizing off) and hard lot cap |
| Pyramiding | `InpUsePyramiding`, `InpMaxUnits`, `InpAddStepN` | Add Units in favour of the trade |
| Trend Filter | `InpUseTrendFilter` | Only take new breakouts in the trend direction (checked with the breakout bar close; pyramiding is not filtered) |
| | `InpTrendMode`, `InpTrendTF`, `InpEMAPeriod`, `InpSTC*`, `InpADX*`, `InpTSI*` | Same trend filters as [Daily EMA Zone Engulfing](#daily-ema-zone-engulfing) |
| Trade Control | `InpMagic`, `InpSlippagePoints`, `InpTradeComment` | EA identity / execution |
| | `InpMaxSpreadPoints` | Max spread for entries (0 = ignore) |
| | `InpTradeMonday`, `InpTradeFriday` | Allow new entries on Monday / Friday (server time) |

---

## Value Area Reversion

[ValueAreaReversion.mq5](ValueAreaReversion.mq5) – ported from the "Value Area Reversion Signals" Pine Script indicator ([value_area_reversion.pine](value_area_reversion.pine)).

**Logic** (evaluated once per closed bar of the chart timeframe)

1. A volume profile (`InpRows` rows, tick or real volume) is built from the bars of each session. A session starts daily at `InpAnchorHour` server time. The indicator anchors at 18:00 New York, which is `1` on GMT+2/+3 (US DST) servers.
2. Value area: starting at the POC, rows are added until `InpValueAreaPct` of the volume is covered (same expansion as the indicator).
3. **Bullish:** bars close below VAL and the down-volume of a later breakout bar is lower than the one before (slowing). Within `InpMaxReversionBars` a bullish engulfing candle closes back inside the value area with up-volume > down-volume and > the last breakout bar's volume → buy.
   **Bearish:** mirror image above VAH → sell.
4. Signals come from the previous session's value area (indicator default), the developing current one, or both.
5. Market entry on the next bar. SL beyond the breakout extreme (+ buffer) or an ATR distance; TP at the POC, the opposite value area edge or an R multiple. Trades with invalid stops or a R:R below `InpMinRR` are skipped.
6. Unlike the indicator, bars that open long after the anchor (e.g. Monday before the anchor hour) are added to the next session instead of forming a separate one-hour profile.

**Inputs**

| Group | Input | Description |
|---|---|---|
| Profile | `InpAnchorHour` | Session anchor hour (server time) |
| | `InpRows`, `InpValueAreaPct`, `InpVolumeType` | Profile rows, value area %, tick / real volume |
| Signals | `InpSignalSource` | Previous / current / both value areas |
| | `InpMaxReversionBars` | Max bars after the breakout for the reclaim |
| | `InpTradeLongs`, `InpTradeShorts` | Enable directions |
| Stop Loss | `InpSLMode` | Beyond breakout extreme / ATR distance |
| | `InpSLBufferPoints`, `InpATRPeriod`, `InpATRMultiplier` | Buffer and ATR settings |
| Take Profit | `InpTPMode` | POC / opposite value area edge / R multiple |
| | `InpRRMultiple`, `InpMinRR` | R multiple (TP_RR) and minimum R:R filter |
| Trade Management | `InpRiskPercent` | Risk per trade in % of balance |
| | `InpAllowConcurrentSetups` | Take new setups while a position is open |
| | `InpUseBreakEven` / `InpBreakEvenAtR` | Move SL to entry after trigger R |
| | `InpCloseAtNewSession` | Close open positions when the next session starts |
| EA Identity | `InpMagicNumber`, `InpMaxSlippage`, `InpTradeComment` | EA identity / execution |

---

## PnL Dashboard

[PnLDashboard.mq5](PnLDashboard.mq5) – monitoring only, places no orders.

**Logic**

1. Reads the full deal history of the account (all symbols, all magic numbers) on start, every `RefreshSeconds` and on every new deal.
2. Deals are grouped by position. The comment is taken from the entry deal, because exit deals carry broker comments like `[tp 1.2345]`.
3. A trade is a fully closed position. Its PnL is profit + swap + commission + fee of all its deals. Partially closed positions are counted once they are fully closed.
4. Open positions add their current profit + swap to the `Open PnL` column of their comment + symbol row (entry commission is only booked once the position is closed).
5. Positions are aggregated per trade comment + symbol and drawn as a table (`Trade comment`, `Asset`, `#Trades`, `Closed PnL`, `Open PnL`) with a total row.

Since every EA writes its comment input plus the timeframe into the order comment, each EA / entry type / timeframe gets its own row (e.g. `my_crt_strategy_MKT_H4` and `my_crt_strategy_618_H4`). Trades without a comment (e.g. manual) are shown as `(no comment)`.

**Inputs**

| Group | Input | Description |
|---|---|---|
| Data | `StartDate` | Only count trades closed from this time on |
| | `RefreshSeconds` | Refresh interval |
| Layout | `XOffset`, `YOffset`, `FontName`, `FontSize` | Position and font of the table |
| | `BgColor`, `BorderColor`, `HeaderColor`, `TextColor`, `ProfitColor`, `LossColor` | Colors |
