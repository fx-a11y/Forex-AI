import 'dart:convert';
import 'api_clients.dart';
import 'indicators.dart';

const supportedPairs = <String>['XAUUSD', 'USDJPY', 'EURUSD', 'GBPUSD'];

/// Nama model bawaan sama dengan backend lama. Bisa diubah di menu Lainnya.
const defaultGeminiModel = 'gemini-3.6-flash';

String toSymbol(String pair) => '${pair.substring(0, 3)}/${pair.substring(3)}';

double _num(dynamic v) => v is num ? v.toDouble() : (double.tryParse('$v') ?? 0.0);

String entryZoneStatus(String decision, double price, double low, double high) {
  if (decision != 'BUY' && decision != 'SELL') return 'NO TRADE';
  if (price >= low && price <= high) return 'ENTRY HIT';
  if (decision == 'BUY') return price < low ? 'MISSED' : 'WAITING';
  return price > high ? 'MISSED' : 'WAITING';
}

class AnalysisService {
  final TwelveDataClient twelve;
  final GeminiClient gemini;
  final MarketauxClient marketaux;
  AnalysisService({required this.twelve, required this.gemini, required this.marketaux});

  Map<String, dynamic> _noTrade(String pair, double price, String reason, Map<String, dynamic> extra) => {
        'status': 'success',
        'pair': pair,
        'decision': 'NO TRADE',
        'confidence': 0,
        'entry_zone_low': 0,
        'entry_zone_high': 0,
        'stop_loss': 0,
        'take_profit_1': 0,
        'take_profit_2': 0,
        'risk_reward': 0,
        'reason': reason,
        'price': price,
        'zone_status': 'NO TRADE',
        ...extra,
      };

  Future<Map<String, dynamic>> analyze(String pair) async {
    final symbol = toSymbol(pair);
    final price = await twelve.price(symbol);

    // Berita bersifat pelengkap: kegagalan tidak membatalkan analisis.
    var news = <NewsItem>[];
    String? newsError;
    try {
      news = await marketaux.latest();
    } catch (e) {
      newsError = e.toString();
    }
    final newsExtra = <String, dynamic>{
      'news': news.map((n) => n.toMap()).toList(),
      'news_error': newsError,
    };

    final indicators = <String, Map<String, dynamic>>{};
    String? firstError;
    for (final tf in const ['5min', '15min', '1h']) {
      try {
        final candles = await twelve.series(symbol, tf, 100);
        indicators[tf] = calculateIndicators(candles);
      } catch (e) {
        indicators[tf] = {'error': e.toString()};
      }
      if (indicators[tf]!.containsKey('error')) {
        firstError ??= '${indicators[tf]!['error']}';
      }
    }

    final valid = indicators.values.where((m) => !m.containsKey('error')).length;
    if (valid == 0) {
      return _noTrade(
        pair,
        price,
        'Tidak ada data indikator yang berhasil. ${firstError ?? ''}'.trim(),
        newsExtra,
      );
    }

    if (!hasMarketMomentum(indicators)) {
      return _noTrade(pair, price, 'Tidak ada momentum/setup yang cukup kuat.', newsExtra);
    }

    final prompt = _buildPrompt(pair, price, indicators, news);
    Map<String, dynamic> ai;
    try {
      ai = await gemini.generateJson(prompt);
    } catch (e) {
      return _noTrade(pair, price, 'Gemini error: $e', newsExtra);
    }
    return {..._validate(pair, price, ai), ...newsExtra};
  }

  Map<String, dynamic> _validate(String pair, double price, Map<String, dynamic> ai) {
    var decision = '${ai['decision'] ?? 'NO TRADE'}'.toUpperCase().trim();
    if (decision != 'BUY' && decision != 'SELL' && decision != 'NO TRADE') decision = 'NO TRADE';

    var reason = '${ai['reason'] ?? 'Tidak ada alasan dari Gemini.'}';
    var conf = _num(ai['confidence']).clamp(0.0, 100.0).toDouble();
    var low = _num(ai['entry_zone_low']);
    var high = _num(ai['entry_zone_high']);
    var sl = _num(ai['stop_loss']);
    var tp1 = _num(ai['take_profit_1']);
    var tp2 = _num(ai['take_profit_2']);
    var rr = _num(ai['risk_reward']);

    bool ok;
    if (decision == 'BUY') {
      ok = low > 0 && high > low && sl > 0 && sl < low && tp1 > high && tp2 > tp1 && rr > 0;
    } else if (decision == 'SELL') {
      ok = low > 0 && high > low && sl > high && tp1 < low && tp1 > 0 && tp2 < tp1 && tp2 > 0 && rr > 0;
    } else {
      ok = false;
    }

    if (decision != 'NO TRADE' && !ok) {
      reason = 'Sinyal $decision tidak memiliki Entry, Stop Loss, Take Profit atau Risk/Reward yang valid.';
      decision = 'NO TRADE';
      conf = 0;
    }
    if (decision == 'NO TRADE') {
      low = 0.0;
      high = 0.0;
      sl = 0.0;
      tp1 = 0.0;
      tp2 = 0.0;
      rr = 0.0;
    }

    return {
      'status': 'success',
      'pair': pair,
      'decision': decision,
      'confidence': conf == conf.roundToDouble() ? conf.toInt() : conf,
      'entry_zone_low': low,
      'entry_zone_high': high,
      'stop_loss': sl,
      'take_profit_1': tp1,
      'take_profit_2': tp2,
      'risk_reward': rr,
      'reason': reason,
      'price': price,
      'zone_status': entryZoneStatus(decision, price, low, high),
    };
  }

  String _buildPrompt(
    String pair,
    double price,
    Map<String, Map<String, dynamic>> ind,
    List<NewsItem> news,
  ) {
    final data = jsonEncode({
      'signal': {'source': 'FOREX_AI_MOBILE', 'symbol': pair},
      'timeframes': {
        '5M': ind['5min'] ?? {},
        '15M': ind['15min'] ?? {},
        '1H': ind['1h'] ?? {},
      },
    });
    final newsText = news.isEmpty
        ? 'Tidak ada berita tersedia.'
        : news
            .map((n) =>
                '- ${n.title} (${n.source}${n.sentiment == null ? '' : ', sentimen ${n.sentiment!.toStringAsFixed(2)}'})')
            .join('\n');

    return '''
Kamu adalah AI trading analyst profesional untuk Forex.

PAIR:
$pair

HARGA SAAT INI:
$price

DATA MARKET:
$data

BERITA TERBARU (konteks tambahan, bukan alasan tunggal):
$newsText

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

Gunakan berita hanya untuk menilai risiko tambahan. Keputusan utama tetap berdasarkan data teknikal.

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

{
    "decision": "BUY",
    "confidence": 80,
    "entry_zone_low": 4550.00,
    "entry_zone_high": 4555.00,
    "stop_loss": 4542.00,
    "take_profit_1": 4570.00,
    "take_profit_2": 4585.00,
    "risk_reward": 2.0,
    "reason": "Trend dan momentum bullish..."
}
{
    "decision": "SELL",
    "confidence": 80,
    "entry_zone_low": 4565.00,
    "entry_zone_high": 4570.00,
    "stop_loss": 4578.00,
    "take_profit_1": 4555.00,
    "take_profit_2": 4540.00,
    "risk_reward": 2.0,
    "reason": "..."
}
{
    "decision": "NO TRADE",
    "confidence": 0,
    "entry_zone_low": 0,
    "entry_zone_high": 0,
    "stop_loss": 0,
    "take_profit_1": 0,
    "take_profit_2": 0,
    "risk_reward": 0,
    "reason": "Kondisi market belum memenuhi syarat entry."
}

Decision hanya boleh:

BUY
SELL
NO TRADE
''';
  }
}
