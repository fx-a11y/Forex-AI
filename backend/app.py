from flask import Flask, request, jsonify
import requests
import os
ACTIVE_SIGNALS = {}

app = Flask(__name__)

BOT_TOKEN = os.getenv("BOT_TOKEN")
CHAT_ID = os.getenv("CHAT_ID")

API_KEY = os.getenv("TWELVE_DATA_API_KEY")

def get_forex_price(symbol="XAU/USD"):
    url = f"https://api.twelvedata.com/price?symbol={symbol}&apikey={API_KEY}"
    response = requests.get(url)
    return response.json()

def get_market_data(symbol="XAU/USD", interval="15min", outputsize=100):
    url = "https://api.twelvedata.com/time_series"

    params = {
        "symbol": symbol,
        "interval": interval,
        "outputsize": outputsize,
        "apikey": API_KEY
    }

    response = requests.get(url, params=params, timeout=30)

    if response.status_code != 200:
        return {
            "error": response.text
        }

    return response.json()

def get_multi_timeframe_data(symbol):
    """
    Mengambil data market dari 3 timeframe:
    5M  = momentum / entry
    15M = setup utama
    1H  = trend utama
    """

    timeframes = {
        "5min": 100,
        "15min": 100,
        "1h": 100
    }

    result = {}

    for interval, outputsize in timeframes.items():

        try:
            data = get_market_data(
                symbol=symbol,
                interval=interval,
                outputsize=outputsize
            )

            if "error" in data:
                result[interval] = {
                    "error": data["error"]
                }
                continue

            result[interval] = data

        except Exception as e:

            result[interval] = {
                "error": str(e)
            }

    return result

def calculate_indicators(market_data):
    try:
        import pandas as pd

        values = market_data.get("values", [])

        if len(values) < 50:
            return {
                "error": "Data candle tidak cukup untuk menghitung indikator"
            }

        df = pd.DataFrame(values)

        # Pastikan urutan candle dari lama → terbaru
        df = df.iloc[::-1].reset_index(drop=True)

        df["close"] = pd.to_numeric(df["close"])
        df["high"] = pd.to_numeric(df["high"])
        df["low"] = pd.to_numeric(df["low"])

        # =========================
        # EMA
        # =========================

        df["ema50"] = df["close"].ewm(
            span=50,
            adjust=False
        ).mean()

        df["ema200"] = df["close"].ewm(
            span=200,
            adjust=False
        ).mean()

        # =========================
        # RSI 14
        # =========================

        delta = df["close"].diff()

        gain = delta.clip(lower=0)
        loss = -delta.clip(upper=0)

        avg_gain = gain.rolling(14).mean()
        avg_loss = loss.rolling(14).mean()

        rs = avg_gain / avg_loss

        df["rsi14"] = 100 - (100 / (1 + rs))

        # =========================
        # MACD
        # =========================

        ema12 = df["close"].ewm(
            span=12,
            adjust=False
        ).mean()

        ema26 = df["close"].ewm(
            span=26,
            adjust=False
        ).mean()

        df["macd"] = ema12 - ema26

        df["macd_signal"] = df["macd"].ewm(
            span=9,
            adjust=False
        ).mean()

        df["macd_histogram"] = (
            df["macd"] - df["macd_signal"]
        )

        # =========================
        # ATR 14
        # =========================

        previous_close = df["close"].shift(1)

        tr1 = df["high"] - df["low"]

        tr2 = (
            df["high"] - previous_close
        ).abs()

        tr3 = (
            df["low"] - previous_close
        ).abs()

        true_range = pd.concat(
            [tr1, tr2, tr3],
            axis=1
        ).max(axis=1)

        df["atr14"] = true_range.rolling(14).mean()

        # =========================
        # Support / Resistance
        # =========================

        support = df["low"].tail(20).min()

        resistance = df["high"].tail(20).max()

        # =========================
        # Data terbaru
        # =========================

        latest = df.iloc[-1]

        # =========================
        # Trend
        # =========================

        if latest["ema50"] > latest["ema200"]:
            trend = "BULLISH"
        elif latest["ema50"] < latest["ema200"]:
            trend = "BEARISH"
        else:
            trend = "SIDEWAYS"

        return {
            "price": float(latest["close"]),

            "ema50": round(float(latest["ema50"]), 5),
            "ema200": round(float(latest["ema200"]), 5),

            "rsi14": round(float(latest["rsi14"]), 2),

            "macd": round(float(latest["macd"]), 5),
            "macd_signal": round(
                float(latest["macd_signal"]), 5
            ),
            "macd_histogram": round(
                float(latest["macd_histogram"]), 5
            ),

            "atr14": round(float(latest["atr14"]), 5),

            "support": round(float(support), 5),
            "resistance": round(float(resistance), 5),

            "trend": trend
        }

    except Exception as e:

        return {
            "error": f"Indicator error: {str(e)}"
        }

def calculate_multi_timeframe_indicators(market_data):
    """
    Menghitung indikator untuk 5M, 15M dan 1H.
    """

    result = {}

    for timeframe, data in market_data.items():

        if "error" in data:
            result[timeframe] = {
                "error": data["error"]
            }
            continue

        indicators = calculate_indicators(data)

        result[timeframe] = indicators

    return result

            
def has_market_momentum(indicators):

    try:

        m5 = indicators.get("5min", {})
        m15 = indicators.get("15min", {})
        h1 = indicators.get("1h", {})

        # =========================
        # CEK DATA
        # =========================

        if (
            "error" in m5
            or "error" in m15
            or "error" in h1
        ):
            return False

        trend_5m = m5.get("trend", "SIDEWAYS")
        trend_15m = m15.get("trend", "SIDEWAYS")
        trend_1h = h1.get("trend", "SIDEWAYS")

        rsi_5m = float(m5.get("rsi14", 50))

        macd_5m = float(
            m5.get("macd_histogram", 0)
        )

        macd_15m = float(
            m15.get("macd_histogram", 0)
        )

        macd_1h = float(
            h1.get("macd_histogram", 0)
        )

        # =========================
        # BUY SCORE
        # =========================

        buy_score = 0

        if trend_1h == "BULLISH":
            buy_score += 2

        if trend_15m == "BULLISH":
            buy_score += 2

        if trend_5m == "BULLISH":
            buy_score += 1

        if macd_1h > 0:
            buy_score += 1

        if macd_15m > 0:
            buy_score += 1

        if macd_5m > 0:
            buy_score += 1

        if 45 <= rsi_5m <= 70:
            buy_score += 1

        # =========================
        # SELL SCORE
        # =========================

        sell_score = 0

        if trend_1h == "BEARISH":
            sell_score += 2

        if trend_15m == "BEARISH":
            sell_score += 2

        if trend_5m == "BEARISH":
            sell_score += 1

        if macd_1h < 0:
            sell_score += 1

        if macd_15m < 0:
            sell_score += 1

        if macd_5m < 0:
            sell_score += 1

        if 30 <= rsi_5m <= 55:
            sell_score += 1

        # =========================
        # DEBUG
        # =========================

        print(
            f"FILTER SCORE | "
            f"BUY={buy_score} | "
            f"SELL={sell_score} | "
            f"1H={trend_1h} | "
            f"15M={trend_15m} | "
            f"5M={trend_5m}"
        )

        # =========================
        # SETUP UTAMA
        # =========================

        bullish_setup = (
            trend_1h == "BULLISH"
            and trend_15m == "BULLISH"
        )

        bearish_setup = (
            trend_1h == "BEARISH"
            and trend_15m == "BEARISH"
        )

        # =========================
        # FILTER FINAL
        # =========================

        # 1H + 15M searah = cukup menarik
        # Gemini akan menentukan BUY / SELL / NO TRADE

        if bullish_setup:
            return True

        if bearish_setup:
            return True

        # Score minimal 5 juga bisa diteruskan
        # untuk menangkap peluang momentum

        if buy_score >= 5:
            return True

        if sell_score >= 5:
            return True

        return False

    except Exception as e:

        print(
            f"MOMENTUM FILTER ERROR: {e}"
        )

        return False


MARKETAUX_API_KEY = os.getenv("MARKETAUX_API_KEY")
DATASECTORS_API_KEY = os.getenv("DATASECTORS_API_KEY")
ANTHROPIC_API_KEY = os.getenv("ANTHROPIC_API_KEY")
GEMINI_API_KEY = os.getenv("GEMINI_API_KEY")

def get_market_news():
    url = f"https://api.marketaux.com/v1/news/all?api_token={MARKETAUX_API_KEY}&symbols=USD,XAU,EUR,GBP,JPY&language=en&limit=5"
    response = requests.get(url)
    return response.json()

def get_calendar():
    try:
        url = "https://api.datasectors.com/api/calendar"

        headers = {
            "Authorization": f"Bearer {DATASECTORS_API_KEY}"
        }

        response = requests.get(
            url,
            headers=headers,
            timeout=15
        )

        if response.status_code != 200:
            return {
                "events": [],
                "error": response.text,
                "status_code": response.status_code
            }

        data = response.json()

        # DEBUG
        print("CALENDAR TYPE:", type(data))
        print("CALENDAR KEYS:", data.keys())

        inner = data.get("data")

        print("INNER TYPE:", type(inner))

        if isinstance(inner, dict):
            print("INNER KEYS:", inner.keys())
            print("EVENT DATA TYPE:", type(inner.get("data")))

        # Ambil daftar event
        events = (
            data
            .get("data", {})
            .get("data", [])
        )

        # Pastikan events berupa LIST
        if not isinstance(events, list):
            return {
                "events": [],
                "error": "Format calendar tidak sesuai",
                "raw_type": str(type(events))
            }

        return {
            "events": events
        }

    except Exception as e:
        return {
            "events": [],
            "error": str(e)
        }


from datetime import datetime, timezone, timedelta

PAIR_CURRENCIES = {
    "XAUUSD": ["USD"],
    "EURUSD": ["EUR", "USD"],
    "GBPUSD": ["GBP", "USD"],
    "USDJPY": ["USD", "JPY"]
}


def get_relevant_events(pair):
    pair = pair.upper().replace("/", "")

    currencies = PAIR_CURRENCIES.get(pair, [])

    calendar = get_calendar()
    events = calendar.get("events", [])

    relevant_events = []

    for event in events:
        currency = str(event.get("currencyCode", "")).upper()
        volatility = str(event.get("volatility", "")).upper()

        if currency in currencies and volatility == "HIGH":
            relevant_events.append(event)

    return relevant_events

def is_news_pause(pair):
    events = get_relevant_events(pair)

    now = datetime.now(timezone.utc)

    for event in events:
        date_utc = event.get("dateUtc")

        if not date_utc:
            continue

        try:
            event_time = datetime.fromisoformat(
                date_utc.replace("Z", "+00:00")
            )
        except ValueError:
            continue

        difference_seconds = (
            event_time - now
        ).total_seconds()

        time_difference = abs(difference_seconds)

        if time_difference <= 30 * 60:

            minutes = round(time_difference / 60)

            if difference_seconds > 0:
                status = "BEFORE"
                message = f"{minutes} menit sebelum berita"
            else:
                status = "AFTER"
                message = f"{minutes} menit setelah berita"

            return {
                "pause": True,
                "status": status,
                "reason": event.get("name"),
                "currency": event.get("currencyCode"),
                "volatility": event.get("volatility"),
                "event_time": date_utc,
                "minutes": minutes,
                "message": message
            }

    return {
        "pause": False,
        "status": None,
        "reason": None,
        "currency": None,
        "volatility": None,
        "event_time": None,
        "minutes": None,
        "message": None
        }

def analyze_with_claude(pair, signal_data, price):
    try:
        url = "https://api.anthropic.com/v1/messages"

        headers = {
            "x-api-key": ANTHROPIC_API_KEY,
            "anthropic-version": "2023-06-01",
            "content-type": "application/json"
        }

        prompt = f"""
Kamu adalah AI trading analyst.

Analisa market berikut:

PAIR:
{pair}

HARGA:
{price}

DATA SIGNAL:
{signal_data}

Tugas:
Tentukan hanya satu keputusan:

BUY
SELL
NO TRADE

Pertimbangkan:
- arah signal
- kondisi market
- risiko false signal
- jangan memaksakan entry

Jawab dalam format JSON persis:

{{
  "decision": "BUY/SELL/NO TRADE",
  "confidence": 0-100,
  "reason": "alasan singkat"
}}
"""

        payload = {
            "model": "claude-sonnet-4-20250514",
            "max_tokens": 500,
            "messages": [
                {
                    "role": "user",
                    "content": prompt
                }
            ]
        }

        response = requests.post(
            url,
            headers=headers,
            json=payload,
            timeout=30
        )

        if response.status_code != 200:
            return {
                "decision": "NO TRADE",
                "confidence": 0,
                "reason": f"Claude API error: {response.text}"
            }

        result = response.json()

        ai_text = result["content"][0]["text"]

        import json

        ai_result = json.loads(ai_text)

        return {
            "decision": ai_result.get("decision", "NO TRADE"),
            "confidence": ai_result.get("confidence", 0),
            "reason": ai_result.get("reason", "")
        }

    except Exception as e:
        return {
            "decision": "NO TRADE",
            "confidence": 0,
            "reason": f"AI error: {str(e)}"
        }

def analyze_with_gemini(pair, signal_data, price):
    import json
    import time

    url = "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.6-flash:generateContent"

    params = {
        "key": GEMINI_API_KEY
    }

    prompt = f"""
Kamu adalah AI trading analyst profesional untuk Forex.

PAIR:
{pair}

HARGA SAAT INI:
{price}

DATA MARKET:
{signal_data}

HIRARKI TIMEFRAME:
1H = trend utama
15M = setup
5M = entry dan momentum

================================
ATURAN ANALISA
================================

BUY jika:
- Bias 1H mendukung bullish
- 15M memberikan setup bullish atau mulai reversal
- 5M memberikan momentum/konfirmasi
- MACD dan RSI mendukung
- Risk/reward masuk akal

SELL jika:
- Bias 1H mendukung bearish
- 15M memberikan setup bearish atau mulai reversal
- 5M memberikan momentum/konfirmasi
- MACD dan RSI mendukung
- Risk/reward masuk akal

Tidak wajib 1H, 15M dan 5M semuanya sama arah.

Jika timeframe berbeda arah:
- gunakan 1H sebagai bias utama
- 15M sebagai setup
- 5M sebagai trigger
- jangan langsung NO TRADE hanya karena satu timeframe berlawanan.

================================
RISK MANAGEMENT
================================

================================
ENTRY ZONE
================================

Jangan selalu memberikan entry tepat pada harga saat ini.

Jika kondisi BUY tetapi harga saat ini sudah terlalu jauh
dari area entry yang ideal, berikan ENTRY ZONE untuk pullback.

ENTRY ZONE harus terdiri dari:

entry_zone_low
entry_zone_high

Untuk BUY:
- Entry zone berada di bawah atau dekat harga saat ini.
- Entry zone harus berada pada area teknikal yang masuk akal.
- Jangan membuat entry zone terlalu jauh tanpa alasan teknikal.

Untuk SELL:
- Entry zone berada di atas atau dekat harga saat ini.
- Entry zone harus berada pada area teknikal yang masuk akal.

Jika harga saat ini sudah berada di area entry yang ideal,
entry zone boleh berada dekat harga saat ini.

Jangan menggunakan angka entry secara sembarangan.
Gunakan support, resistance, momentum, trend dan data market.

================================
SIGNAL STATUS
================================

Decision BUY atau SELL berarti setup tersedia,
BUKAN berarti langsung entry.

Bot akan menunggu harga masuk ke ENTRY ZONE.

Jika belum masuk ENTRY ZONE:
status = "WAITING"

Jika harga sudah masuk ENTRY ZONE:
status = "ENTRY_READY"

================================
CONFIDENCE
================================

Berikan confidence 0 sampai 100.

Confidence harus selalu berupa angka.

Confidence menunjukkan tingkat keyakinan terhadap keputusan.

Jangan selalu memberikan confidence 0.

================================
FORMAT OUTPUT
================================

Jawab HANYA JSON VALID.

Jangan gunakan markdown.

Jangan gunakan ```json.

Format:

{{
    "decision": "BUY",
    "confidence": 80,
    "entry_zone_low": 4550.00,
    "entry_zone_high": 4555.00,
    "stop_loss": 4542.00,
    "take_profit_1": 4570.00,
    "take_profit_2": 4585.00,
    "risk_reward": 2.0,
    "reason": "Trend dan momentum bullish..."
}}
{{
    "decision": "SELL",
    "confidence": 80,
    "entry_zone_low": 4565.00,
    "entry_zone_high": 4570.00,
    "stop_loss": 4578.00,
    "take_profit_1": 4555.00,
    "take_profit_2": 4540.00,
    "risk_reward": 2.0,
    "reason": "..."
}}
{{
    "decision": "NO TRADE",
    "confidence": 0,
    "entry_zone_low": 0,
    "entry_zone_high": 0,
    "stop_loss": 0,
    "take_profit_1": 0,
    "take_profit_2": 0,
    "risk_reward": 0,
    "reason": "Kondisi market belum memenuhi syarat entry."
    }}

Decision hanya boleh:

BUY
SELL
NO TRADE

Jika NO TRADE:

"entry": 0,
"stop_loss": 0,
"take_profit_1": 0,
"take_profit_2": 0,
"risk_reward": 0
"""

    payload = {
        "contents": [
            {
                "parts": [
                    {
                        "text": prompt
                    }
                ]
            }
        ]
    }

    for attempt in range(3):

        try:

            response = requests.post(
                url,
                params=params,
                json=payload,
                timeout=20
            )
            print(
                f"GEMINI ATTEMPT {attempt + 1}/3 | "
                f"STATUS={response.status_code}"
            )
            print(
                f"GEMINI RESPONSE: {response.text[:1000]}"
            )
            
            # =========================
            # GEMINI BERHASIL
            # =========================

            if response.status_code == 200:

                result = response.json()

                ai_text = (
                    result["candidates"][0]
                    ["content"]["parts"][0]["text"]
                )

                ai_text = ai_text.strip()

                if ai_text.startswith("```"):

                    ai_text = (
                        ai_text
                        .replace("```json", "")
                        .replace("```", "")
                        .strip()
                    )

                ai_result = json.loads(ai_text)
                print("GEMINI JSON:", ai_result)

                # =========================
                # DECISION
                # =========================

                decision = str(
                    ai_result.get(
                        "decision",
                        "NO TRADE"
                    )
                ).upper().strip()

                if decision not in [
                    "BUY",
                    "SELL",
                    "NO TRADE"
                ]:

                    decision = "NO TRADE"

                # =========================
                # REASON
                # =========================

                reason = ai_result.get(
                   "reason",
                   "Tidak ada alasan dari Gemini."
                 )

                # =========================
                # CONFIDENCE
                # =========================

                confidence = ai_result.get(
                    "confidence",
                    0
                )

                try:
                    confidence = float(confidence)
                except:
                    confidence = 0

                confidence = max(
                    0,
                    min(100, confidence)
                )

                if confidence.is_integer():
                    confidence = int(confidence)

                # =========================
                # ENTRY
                # =========================
                entry = ai_result.get(
                   "entry",
                   0
                )

                entry_zone_low = ai_result.get(
                       "entry_zone_low",
                       0
                )

                entry_zone_high = ai_result.get(
                        "entry_zone_high",
                        0
                )

                stop_loss = ai_result.get(
                    "stop_loss",
                    0
                )

                take_profit_1 = ai_result.get(
                    "take_profit_1",
                    0
                )

                take_profit_2 = ai_result.get(
                    "take_profit_2",
                    0
                )

                risk_reward = ai_result.get(
                    "risk_reward",
                    0
                )

                # =========================
                # CONVERT NUMBER
                # =========================
                try:
                    entry_zone_low = float(entry_zone_low)
                except:
                    entry_zone_low = 0

                try:
                    entry_zone_high = float(entry_zone_high)
                except:
                    entry_zone_high = 0
        
                try:
                    entry = float(entry)
                except:
                    entry = 0

                try:
                    stop_loss = float(stop_loss)
                except:
                    stop_loss = 0

                try:
                    take_profit_1 = float(
                        take_profit_1
                    )
                except:
                    take_profit_1 = 0

                try:
                    take_profit_2 = float(
                        take_profit_2
                    )
                except:
                    take_profit_2 = 0

                try:
                    risk_reward = float(
                        risk_reward
                    )
                except:
                    risk_reward = 0
                    

                # =========================
                # VALIDASI NO TRADE
                # =========================

                if decision == "NO TRADE":

                     entry_zone_low = 0
                     entry_zone_high = 0
                     stop_loss = 0
                     take_profit_1 = 0
                     take_profit_2 = 0
                     risk_reward = 0

                # =========================
                # VALIDASI BUY
                # =========================

                elif decision == "BUY":

                    valid_buy = (
                       entry_zone_low > 0
                       and entry_zone_high > entry_zone_low
                       and stop_loss < entry_zone_low
                       and take_profit_1 > entry_zone_high
                       and take_profit_2 > take_profit_1
                       and risk_reward > 0
                    )

                    if not valid_buy:

                        decision = "NO TRADE"
                        confidence = 0

                        entry = 0
                        stop_loss = 0
                        take_profit_1 = 0
                        take_profit_2 = 0
                        risk_reward = 0

                        reason = (
                            "Sinyal BUY tidak memiliki "
                            "Entry, Stop Loss, Take Profit "
                            "atau Risk/Reward yang valid."
                        )

                    else:

                        reason = ai_result.get(
                            "reason",
                            "Tidak ada alasan dari Gemini."
                        )

                # =========================
                # VALIDASI SELL
                # =========================

                else:

                    valid_sell = (
                        entry_zone_low > 0
                        and entry_zone_high > entry_zone_low
                        and stop_loss > entry_zone_high
                        and take_profit_1 < entry_zone_low
                        and take_profit_2 < take_profit_1
                        and risk_reward > 0
                    )

                    if not valid_sell:

                        decision = "NO TRADE"
                        confidence = 0

                        entry = 0
                        stop_loss = 0
                        take_profit_1 = 0
                        take_profit_2 = 0
                        risk_reward = 0

                        reason = (
                            "Sinyal SELL tidak memiliki "
                            "Entry, Stop Loss, Take Profit "
                            "atau Risk/Reward yang valid."
                        )

                    else:

                        reason = ai_result.get(
                            "reason",
                            "Tidak ada alasan dari Gemini."
                        )

                # =========================
                # RETURN GEMINI
                # =========================

                return {

                    "decision": decision,

                    "confidence": confidence,

                    "entry_zone_low": entry_zone_low,

                    "entry_zone_high": entry_zone_high,

                    "stop_loss": stop_loss,

                    "take_profit_1": take_profit_1,

                    "take_profit_2": take_profit_2,

                    "risk_reward": risk_reward,

                    "reason": reason
                }

            # =========================
            # GEMINI 503
            # =========================

            if response.status_code == 503:

                if attempt < 2:

                    time.sleep(
                        2 ** attempt
                    )

                    continue

                return {

                    "decision": "NO TRADE",

                    "confidence": 0,

                    "entry": 0,

                    "stop_loss": 0,

                    "take_profit_1": 0,

                    "take_profit_2": 0,

                    "risk_reward": 0,

                    "reason": (
                        "Gemini sedang high demand."
                    )
                }

            # =========================
            # API ERROR
            # =========================

            return {

                "decision": "NO TRADE",

                "confidence": 0,

                "entry": 0,

                "stop_loss": 0,

                "take_profit_1": 0,

                "take_profit_2": 0,

                "risk_reward": 0,

                "reason": (
                    f"Gemini API error: "
                    f"{response.text}"
                )
            }

        # =========================
        # EXCEPTION
        # =========================

        except Exception as e:
            print(
        f"GEMINI ATTEMPT {attempt + 1}/3 ERROR: {e}"
            )
            
            if attempt < 2:

                time.sleep(
                    2 ** attempt
                )

                continue

            return {

                "decision": "NO TRADE",

                "confidence": 0,

                "entry": 0,

                "stop_loss": 0,

                "take_profit_1": 0,

                "take_profit_2": 0,

                "risk_reward": 0,

                "reason": (
                    f"Gemini AI error: "
                    f"{str(e)}"
                )
    }

    # =========================
    # FINAL FALLBACK
    # =========================

    return {
        "decision": "NO TRADE",
        "confidence": 0,
        "entry": 0,
        "stop_loss": 0,
        "take_profit_1": 0,
        "take_profit_2": 0,
        "risk_reward": 0,
        "reason": "Gemini tidak memberikan response setelah beberapa percobaan."
    }

def check_entry_zone_status(
    decision,
    price,
    entry_zone_low,
    entry_zone_high
):
    if decision not in ["BUY", "SELL"]:
        return "NO TRADE"

    if decision == "BUY":

        if entry_zone_low <= price <= entry_zone_high:
            return "ENTRY HIT"

        if price < entry_zone_low:
            return "MISSED"

        return "WAITING"

    if decision == "SELL":

        if entry_zone_low <= price <= entry_zone_high:
            return "ENTRY HIT"

        if price > entry_zone_high:
            return "MISSED"

        return "WAITING"

    return "WAITING"

def monitor_entry_zone(pair, current_price):
    signal = ACTIVE_SIGNALS.get(pair)

    if not signal:
        return None

    status = check_entry_zone_status(
        signal["decision"],
        current_price,
        signal["entry_zone_low"],
        signal["entry_zone_high"]
    )

    old_status = signal.get("status", "WAITING")

    # =========================
    # ENTRY HIT
    # =========================

    if status == "ENTRY HIT" and old_status == "WAITING":

        signal["status"] = "ENTRY HIT"

        return {
            "status": "ENTRY HIT",
            "decision": signal["decision"],
            "message": (
                f"🟢 ENTRY HIT\n\n"
                f"Pair: {pair}\n"
                f"Harga: {current_price}\n\n"
                f"Entry Zone: "
                f"{signal['entry_zone_low']} - "
                f"{signal['entry_zone_high']}\n\n"
                f"STOP LOSS: {signal['stop_loss']}\n"
                f"TAKE PROFIT 1: {signal['take_profit_1']}\n"
                f"TAKE PROFIT 2: {signal['take_profit_2']}"
            )
        }

    # =========================
    # WAITING
    # =========================

    if status == "WAITING":
        signal["status"] = "WAITING"

    return None
              
def process_signal(pair, signal_data):

    # =========================
    # 1. CEK NEWS PAUSE
    # =========================

    news = is_news_pause(pair)

    if news["pause"]:
        return {
            "decision": "PAUSE",
            "pair": pair,
            "reason": news["reason"],
            "currency": news["currency"],
            "volatility": news["volatility"],
            "event_time": news["event_time"]
        }

    # =========================
    # 2. FORMAT SYMBOL
    # =========================

    symbol = pair.upper().replace("/", "")

    if len(symbol) == 6:
        symbol = f"{symbol[:3]}/{symbol[3:]}"

    # =========================
    # 3. HARGA TERBARU
    # =========================

    price = get_forex_price(symbol)

    # =========================
    # 4. AMBIL MULTI TIMEFRAME
    # =========================

    market_data = get_multi_timeframe_data(symbol)

    # =========================
    # 5. HITUNG INDIKATOR
    # =========================

    indicators = calculate_multi_timeframe_indicators(
        market_data
    )

    # =========================
    # 6. CEK ERROR
    # =========================

    valid_timeframes = 0

    for timeframe, data in indicators.items():

        if "error" not in data:
            valid_timeframes += 1

    if valid_timeframes == 0:

        return {
            "decision": "NO TRADE",
            "confidence": 0,
            "reason": "Tidak ada data indikator yang berhasil",
            "pair": pair,
            "price": price
        }

    # =========================
    # 6B. FILTER MOMENTUM
    # =========================

    if not has_market_momentum(indicators):

        return {
            "decision": "NO TRADE",
            "confidence": 0,
            "entry": 0,
            "stop_loss": 0,
            "take_profit_1": 0,
            "take_profit_2": 0,
            "risk_reward": 0,
            "reason": "Tidak ada momentum/setup yang cukup kuat.",
            "pair": pair,
            "price": price,
            "indicators": indicators
        }

    # =========================
    # 7. GABUNGKAN DATA
    # =========================

    signal_with_indicators = {

        "signal": signal_data,

        "timeframes": {

            "5M": indicators.get(
                "5min",
                {}
            ),

            "15M": indicators.get(
                "15min",
                {}
            ),

            "1H": indicators.get(
                "1h",
                {}
            )
        }
    }

    # =========================
    # 8. GEMINI
    # =========================
    
    print("===== PRICE DEBUG =====")
    print("PRICE:", price)
    print("PRICE TYPE:", type(price))
    print("======================")

    ai = analyze_with_gemini(
        pair=pair,
        signal_data=signal_with_indicators,
        price=price
    )
    if ai and ai.get("decision") in ["BUY", "SELL"]:
        ACTIVE_SIGNALS[pair] = {
            "decision": ai.get("decision"),
            "entry_zone_low": ai.get("entry_zone_low", 0),
            "entry_zone_high": ai.get("entry_zone_high", 0),
            "stop_loss": ai.get("stop_loss", 0),
            "take_profit_1": ai.get("take_profit_1", 0),
            "take_profit_2": ai.get("take_profit_2", 0),
            "risk_reward": ai.get("risk_reward", 0),
            "status": "WAITING"
    }
    
    print("===== GEMINI DEBUG =====")
    print("AI TYPE:", type(ai))
    print("AI RESULT:", ai)
    print("========================")

    # =========================
    # CEK RESPONSE GEMINI
    # =========================

    if ai is None:
        ai = {
            "decision": "NO TRADE",
            "confidence": 0,
            "entry_zone_low": 0,
            "entry_zone_high": 0,
            "stop_loss": 0,
            "take_profit_1": 0,
            "take_profit_2": 0,
            "risk_reward": 0,
            "reason": "Gemini tidak memberikan response."
        }

    # =========================
    # 9. RETURN
    # =========================

    return {
        "decision": ai.get(
            "decision",
            "NO TRADE"
        ),
        "confidence": ai.get(
            "confidence",
            0
        ),
        "entry_zone_low": ai.get(
           "entry_zone_low",
            0
        ),
        "entry_zone_high": ai.get(
           "entry_zone_high",
            0
        ),
        "stop_loss": ai.get(
            "stop_loss",
            0
        ),
        "take_profit_1": ai.get(
            "take_profit_1",
            0
        ),
        "take_profit_2": ai.get(
            "take_profit_2",
            0
        ),
        "risk_reward": ai.get(
            "risk_reward",
            0
        ),
        "reason": ai.get(
            "reason",
            "Tidak ada alasan."
        ),
        "price": price.get("price", "") if isinstance(price, dict) else price,
    }


   

# =========================
# API UNTUK APLIKASI FOREX AI
# =========================


def run_technical_backtest(pair, interval="15min", outputsize=1000, spread_points=0.0):
    """Backtest EMA50/EMA200 + RSI14, entry candle berikutnya, SL 1.5 ATR, TP 2R."""
    import pandas as pd
    symbol = f"{pair[:3]}/{pair[3:]}"
    raw = get_market_data(symbol=symbol, interval=interval, outputsize=outputsize)
    if not isinstance(raw, dict) or "values" not in raw:
        raise ValueError(str(raw.get("message") or raw.get("error") or "Data candle tidak tersedia"))
    df = pd.DataFrame(raw["values"])
    if len(df) < 230:
        raise ValueError(f"Data candle hanya {len(df)}. Minimal 230 candle diperlukan.")
    df = df.iloc[::-1].reset_index(drop=True)
    for col in ("open", "high", "low", "close"):
        df[col] = pd.to_numeric(df[col], errors="coerce")
    df = df.dropna(subset=["open", "high", "low", "close"]).reset_index(drop=True)
    c = df["close"]
    df["ema50"] = c.ewm(span=50, adjust=False).mean()
    df["ema200"] = c.ewm(span=200, adjust=False).mean()
    delta = c.diff()
    avg_gain = delta.clip(lower=0).rolling(14).mean()
    avg_loss = (-delta.clip(upper=0)).rolling(14).mean()
    rs = avg_gain / avg_loss.replace(0, float("nan"))
    df["rsi"] = 100 - (100 / (1 + rs))
    pc = c.shift(1)
    tr = pd.concat([(df.high-df.low), (df.high-pc).abs(), (df.low-pc).abs()], axis=1).max(axis=1)
    df["atr"] = tr.rolling(14).mean()
    df = df.dropna().reset_index(drop=True)
    trades, i = [], 1
    spread = max(0.0, float(spread_points))
    while i < len(df)-1:
        r = df.iloc[i]
        side = "BUY" if r.ema50 > r.ema200 and 50 <= r.rsi <= 68 and r.close > r.ema50 else ("SELL" if r.ema50 < r.ema200 and 32 <= r.rsi <= 50 and r.close < r.ema50 else None)
        if not side or r.atr <= 0:
            i += 1; continue
        eb = df.iloc[i+1]
        entry = float(eb.open) + (spread/2 if side == "BUY" else -spread/2)
        risk = float(r.atr) * 1.5
        sl, tp = ((entry-risk, entry+2*risk) if side == "BUY" else (entry+risk, entry-2*risk))
        exit_price, reason, exit_idx = float(df.iloc[-1].close), "END_OF_DATA", len(df)-1
        for j in range(i+1, len(df)):
            b = df.iloc[j]
            hit_sl = float(b.low) <= sl if side == "BUY" else float(b.high) >= sl
            hit_tp = float(b.high) >= tp if side == "BUY" else float(b.low) <= tp
            if hit_sl: exit_price, reason, exit_idx = sl, "SL", j; break
            if hit_tp: exit_price, reason, exit_idx = tp, "TP", j; break
        pnl = (exit_price-entry) if side == "BUY" else (entry-exit_price)
        trades.append({"direction":side,"entry":round(entry,6),"exit":round(exit_price,6),"stop_loss":round(sl,6),"take_profit":round(tp,6),"result":reason,"r_multiple":round((pnl-spread)/risk,3),"entry_time":str(eb.get("datetime",eb.get("timestamp",""))),"exit_time":str(df.iloc[exit_idx].get("datetime",df.iloc[exit_idx].get("timestamp","")))})
        i = exit_idx + 1
    wins = sum(t["r_multiple"] > 0 for t in trades)
    gp = sum(t["r_multiple"] for t in trades if t["r_multiple"] > 0)
    gl = abs(sum(t["r_multiple"] for t in trades if t["r_multiple"] < 0))
    equity = peak = maxdd = 0.0
    for t in trades:
        equity += t["r_multiple"]; peak = max(peak,equity); maxdd = max(maxdd,peak-equity)
    return {"pair":pair,"strategy":"EMA50/EMA200 + RSI14; SL 1.5 ATR; TP 2R","interval":interval,"candles_used":len(df),"total_trades":len(trades),"wins":int(wins),"losses":len(trades)-int(wins),"win_rate":round(wins/len(trades)*100,2) if trades else 0,"profit_factor":round(gp/gl,3) if gl else ("Infinity" if gp else None),"net_profit_r":round(equity,3),"max_drawdown_r":round(maxdd,3),"spread_cost_assumption":spread,"trades":trades[-100:],"disclaimer":"Backtest teknikal historis, bukan hasil AI/Gemini. Belum memasukkan komisi, swap, slippage variabel, dan kualitas eksekusi broker."}


SUPPORTED_PAIRS = {"XAUUSD", "USDJPY", "EURUSD", "GBPUSD"}

def _api_authorized():
    """Jika API_ACCESS_KEY disetel, aplikasi wajib mengirim X-API-KEY."""
    expected = os.getenv("API_ACCESS_KEY")
    if not expected:
        return True
    supplied = request.headers.get("X-API-KEY", "")
    return supplied == expected

@app.route("/api/health", methods=["GET"])
def api_health():
    if not _api_authorized():
        return jsonify({"status": "error", "message": "API key tidak valid"}), 401
    return jsonify({
        "status": "ok",
        "service": "Forex AI Backend",
        "supported_pairs": sorted(SUPPORTED_PAIRS)
    })


@app.route("/api/backtest", methods=["POST"])
def api_backtest():
    if not _api_authorized():
        return jsonify({"status":"error","message":"API key tidak valid"}), 401
    data = request.get_json(silent=True) or {}
    pair = str(data.get("pair", "")).upper().replace("/", "").strip()
    if pair not in SUPPORTED_PAIRS:
        return jsonify({"status":"error","message":"Pair tidak didukung"}), 400
    interval = str(data.get("interval", "15min"))
    if interval not in {"5min", "15min", "1h"}:
        return jsonify({"status":"error","message":"Timeframe tidak didukung"}), 400
    try:
        size = max(250, min(int(data.get("outputsize", 1000)), 5000))
        spread = max(0.0, min(float(data.get("spread", 0.0)), 100.0))
        return jsonify({"status":"success", **run_technical_backtest(pair, interval, size, spread)})
    except Exception as exc:
        app.logger.exception("Backtest gagal untuk %s", pair)
        return jsonify({"status":"error","pair":pair,"message":str(exc)}), 502

@app.route("/api/analyze", methods=["POST"])
def api_analyze():
    if not _api_authorized():
        return jsonify({"status": "error", "message": "API key tidak valid"}), 401

    data = request.get_json(silent=True) or {}
    pair = str(data.get("pair", "")).upper().replace("/", "").strip()
    if pair not in SUPPORTED_PAIRS:
        return jsonify({
            "status": "error",
            "message": "Pair tidak didukung",
            "supported_pairs": sorted(SUPPORTED_PAIRS)
        }), 400

    try:
        result = process_signal(pair, {
            "source": "FOREX_AI_MOBILE",
            "symbol": pair
        })
        return jsonify({"status": "success", **result})
    except Exception as exc:
        app.logger.exception("Gagal menjalankan analisis aplikasi untuk %s", pair)
        return jsonify({
            "status": "error",
            "pair": pair,
            "message": "Analisis gagal diproses. Periksa konfigurasi API dan log backend.",
            "detail": str(exc)
        }), 500

@app.route("/pause-debug/<pair>")
def pause_debug(pair):
    events = get_relevant_events(pair)

    now = datetime.now(timezone.utc)

    result = []

    for event in events:
        date_utc = event.get("dateUtc")

        if not date_utc:
            continue

        try:
            event_time = datetime.fromisoformat(
                date_utc.replace("Z", "+00:00")
            )
        except ValueError:
            continue

        difference_minutes = (
            event_time - now
        ).total_seconds() / 60

        result.append({
            "name": event.get("name"),
            "currency": event.get("currencyCode"),
            "volatility": event.get("volatility"),
            "event_time": date_utc,
            "minutes_to_news": round(difference_minutes, 2),
            "inside_pause_window": abs(difference_minutes) <= 30
        })

    return jsonify({
        "pair": pair.upper().replace("/", ""),
        "server_time_utc": now.isoformat(),
        "pause_window_minutes": 30,
        "events": result
    })
    
@app.route("/webhook", methods=["POST"])
def webhook():
    data = request.json or {}

    # Ambil pair dari request/API
    pair = str(data.get("symbol", "")).upper().replace("/", "")

    if not pair:
        return {
            "status": "error",
            "message": "Symbol tidak ditemukan"
        }, 400

    # Format symbol untuk Twelve Data
    symbol = pair

    # Contoh:
    # XAUUSD -> XAU/USD
    # EURUSD -> EUR/USD
    # GBPUSD -> GBP/USD
    if len(symbol) == 6:
        symbol = f"{symbol[:3]}/{symbol[3:]}"

    # Ambil harga terbaru
    price = get_forex_price(symbol)

    # Proses signal + cek news pause
    result = process_signal(
        pair,
        data
    )

    # =========================
    # NEWS PAUSE
    # =========================

    if result["decision"] == "PAUSE":

        text = f"""
        🔴 NEWS PAUSE

Pair: {pair}

Status: PAUSE

News:
{result["reason"]}

Currency:
{result["currency"]}

Volatility:
{result["volatility"]}

Event Time:
{result["event_time"]}

Harga:
{price}
"""

    else:

        text = f"""
🤖 CLAUDE AI SIGNAL

Pair: {pair}

Harga:
{price}

━━━━━━━━━━━━━━
DECISION: {result.get("decision")}
CONFIDENCE: {result.get("confidence")}%
━━━━━━━━━━━━━━

Reason:
{result.get("reason")}
"""

    # Kirim Telegram
    requests.post(
        f"https://api.telegram.org/bot{BOT_TOKEN}/sendMessage",
        json={
            "chat_id": CHAT_ID,
            "text": text
        }
    )

    return {
        "status": "success",
        "decision": result.get("decision")
    }, 200

@app.route("/test-indicators", methods=["GET"])
def test_indicators():
    symbol = "XAU/USD"

    market_data = get_market_data(
        symbol=symbol,
        interval="15min",
        outputsize=100
    )

    indicators = calculate_indicators(market_data)

    return {
        "status": "success",
        "symbol": symbol,
        "indicators": indicators
        }


@app.route("/test-multi-timeframe", methods=["GET"])
def test_multi_timeframe():

    symbol = "XAU/USD"

    market_data = get_multi_timeframe_data(symbol)

    indicators = calculate_multi_timeframe_indicators(
        market_data
    )

    return jsonify({
        "status": "success",
        "symbol": symbol,
        "timeframes": indicators
    })

@app.route("/test-webhook/<pair>", methods=["GET"])
def test_webhook(pair):

    pair = pair.upper().replace("/", "")

    # =========================
    # 1. PROSES SIGNAL
    # =========================

    result = process_signal(
        pair,
        {
            "source": "MOBILE_TEST",
            "symbol": pair
        }
    )

    # =========================
    # 2. NEWS PAUSE
    # =========================

    if result["decision"] == "PAUSE":

        text = f"""
🔴 NEWS PAUSE

Pair: {pair}

Status: PAUSE

News:
{result.get("reason", "")}

Currency:
{result.get("currency", "")}

Volatility:
{result.get("volatility", "")}

Event Time:
{result.get("event_time", "")}
"""

    # =========================
    # 3. GEMINI SIGNAL
    # =========================

    else:

        text = f"""
🤖 GEMINI AI SIGNAL

Pair: {pair}

Harga:
{result.get("price", "")}

━━━━━━━━━━━━━━
DECISION: {result.get("decision", "NO TRADE")}
CONFIDENCE: {result.get("confidence", 0)}%
━━━━━━━━━━━━━━

ENTRY ZONE:
{result.get("entry_zone_low", 0)} - 
{result.get("entry_zone_high", 0)}

STOP LOSS:
{result.get("stop_loss", 0)}

TAKE PROFIT 1:
{result.get("take_profit_1", 0)}

TAKE PROFIT 2:
{result.get("take_profit_2", 0)}

RISK / REWARD:
{result.get("risk_reward", 0)}

━━━━━━━━━━━━━━

Reason:
{result.get("reason", "")}
"""

    # =========================
    # 4. KIRIM TELEGRAM
    # =========================

    telegram_response = requests.post(
        f"https://api.telegram.org/bot{BOT_TOKEN}/sendMessage",
        json={
            "chat_id": CHAT_ID,
            "text": text
        },
        timeout=15
    )

    # =========================
    # 5. RESPONSE TEST
    # =========================

    return jsonify({

        "status": "success",

        "pair": pair,

        "decision": result.get(
            "decision",
            "NO TRADE"
        ),

        "confidence": result.get(
            "confidence",
            0
        ),

        "entry": result.get(
            "entry",
            0
        ),

        "stop_loss": result.get(
            "stop_loss",
            0
        ),

        "take_profit_1": result.get(
            "take_profit_1",
            0
        ),

        "take_profit_2": result.get(
            "take_profit_2",
            0
        ),

        "risk_reward": result.get(
            "risk_reward",
            0
        ),

        "reason": result.get(
            "reason",
            ""
        ),

        "telegram_status": telegram_response.status_code
    })
    
@app.route("/")
def home():
    return get_forex_price("XAU/USD")
    
@app.route("/test")
def test():

    price = get_forex_price("XAU/USD")

    requests.post(
        f"https://api.telegram.org/bot{BOT_TOKEN}/sendMessage",
        json={
            "chat_id": CHAT_ID,
            "text": f"✅ Tes berhasil!\n\nHarga XAUUSD: {price['price']}"
        }
    )

    return "Pesan terkirim ke Telegram"

@app.route("/news")
def news():
    return get_market_news()
    
@app.route("/calendar")
def calendar():
    return jsonify(get_calendar())

@app.route("/pause/<pair>")
def pause_check(pair):
    return jsonify(is_news_pause(pair))
    
if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)

