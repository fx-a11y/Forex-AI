import 'dart:convert';
import 'api_clients.dart';
import 'indicators.dart';
import 'levels.dart';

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

int _priceDigits(String pair) => pair == 'XAUUSD' ? 2 : (pair == 'USDJPY' ? 3 : 5);

double _px(String pair, double v) => double.parse(v.toStringAsFixed(_priceDigits(pair)));

String? _decideDirection(List<Candle> h1, Map<String, Map<String, dynamic>> ind) =>
    decideDirection(structureBias(h1), ind['1h']?['trend'], ind['15min']?['trend']);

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
    final candlesByTf = <String, List<Candle>>{};
    const sizes = {'5min': 200, '15min': 300, '1h': 300};
    String? firstError;
    for (final tf in const ['5min', '15min', '1h']) {
      try {
        final candles = await twelve.series(symbol, tf, sizes[tf]!);
        candlesByTf[tf] = candles;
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

    final h1 = candlesByTf['1h']!;
    final m15 = candlesByTf['15min']!;
    final structure = structureBias(h1);
    final direction = _decideDirection(h1, indicators);
    final ctx = <String, dynamic>{...newsExtra, 'bias': structure};
    if (direction == null) {
      return _noTrade(pair, price, 'Struktur 1H belum jelas atau bertentangan dengan EMA 15M/1H. Tunggu arah yang lebih bersih.', ctx);
    }

    final outcome = buildPlan(direction, m15, h1, price);
    final plan = outcome.plan;
    if (plan == null) {
      return _noTrade(pair, price, 'Bias $direction (struktur 1H $structure), tetapi ${outcome.reason}', ctx);
    }

    final prompt = _buildPrompt(pair, price, indicators, news, plan, structure);
    Map<String, dynamic> ai;
    try {
      ai = await gemini.generateJson(prompt);
    } catch (e) {
      return _noTrade(pair, price, 'Gemini error: $e', ctx);
    }
    return {..._finalize(pair, price, plan, ai), ...ctx};
  }

  /// Level selalu berasal dari mesin hitung; Gemini hanya menyetujui atau menolak setup.
  Map<String, dynamic> _finalize(String pair, double price, TradePlan plan, Map<String, dynamic> ai) {
    var decision = '${ai['decision'] ?? 'NO TRADE'}'.toUpperCase().trim();
    var reason = '${ai['reason'] ?? 'Tidak ada alasan dari Gemini.'}';
    var conf = _num(ai['confidence']).clamp(0.0, 100.0).toDouble();

    if (decision != plan.direction) {
      if (decision == 'BUY' || decision == 'SELL') {
        reason = 'Gemini mengusulkan arah berlawanan dengan struktur pasar, setup dibatalkan. $reason';
      }
      decision = 'NO TRADE';
    }
    if (decision == 'NO TRADE') {
      return {
        'status': 'success',
        'pair': pair,
        'decision': 'NO TRADE',
        'confidence': conf == conf.roundToDouble() ? conf.toInt() : conf,
        'entry_zone_low': 0,
        'entry_zone_high': 0,
        'stop_loss': 0,
        'take_profit_1': 0,
        'take_profit_2': 0,
        'risk_reward': 0,
        'reason': reason,
        'price': price,
        'zone_status': 'NO TRADE',
        'plan_notes': plan.notes,
      };
    }

    final lo = _px(pair, plan.entryLow);
    final hi = _px(pair, plan.entryHigh);
    return {
      'status': 'success',
      'pair': pair,
      'decision': decision,
      'confidence': conf == conf.roundToDouble() ? conf.toInt() : conf,
      'entry_zone_low': lo,
      'entry_zone_high': hi,
      'stop_loss': _px(pair, plan.stopLoss),
      'take_profit_1': _px(pair, plan.tp1),
      'take_profit_2': _px(pair, plan.tp2),
      'risk_reward': double.parse(plan.rr2.toStringAsFixed(2)),
      'rr_tp1': double.parse(plan.rr1.toStringAsFixed(2)),
      'rr_tp2': double.parse(plan.rr2.toStringAsFixed(2)),
      'zone_kind': plan.zoneKind,
      'reason': reason,
      'price': price,
      'zone_status': entryZoneStatus(decision, price, lo, hi),
      'plan_notes': plan.notes,
    };
  }

  String _buildPrompt(
    String pair,
    double price,
    Map<String, Map<String, dynamic>> ind,
    List<NewsItem> news,
    TradePlan plan,
    String structure,
  ) {
    final data = jsonEncode({
      'symbol': pair,
      'structure_1h': structure,
      'timeframes': {
        '5M': ind['5min'] ?? {},
        '15M': ind['15min'] ?? {},
        '1H': ind['1h'] ?? {},
      },
    });
    final engine = jsonEncode({
      'direction': plan.direction,
      'zone_type': plan.zoneKind,
      'entry_zone': [_px(pair, plan.entryLow), _px(pair, plan.entryHigh)],
      'stop_loss': _px(pair, plan.stopLoss),
      'take_profit_1': _px(pair, plan.tp1),
      'take_profit_2': _px(pair, plan.tp2),
      'rr_tp1': double.parse(plan.rr1.toStringAsFixed(2)),
      'rr_tp2': double.parse(plan.rr2.toStringAsFixed(2)),
      'notes': plan.notes,
    });
    final newsText = news.isEmpty
        ? 'Tidak ada berita tersedia.'
        : news
            .map((n) =>
                '- ${n.title} (${n.source}, ${n.publishedAt} UTC${n.sentiment == null ? '' : ', sentimen ${n.sentiment!.toStringAsFixed(2)}'})')
            .join('\n');

    return '''
Kamu adalah analis forex institusional (Smart Money Concepts dan manajemen risiko ketat).

PAIR: $pair
HARGA SAAT INI: $price

DATA INDIKATOR:
$data

RENCANA TRADE DARI ENGINE KUANTITATIF (sudah dihitung dari struktur pasar, FVG/Order Block, likuiditas, dan premium/discount):
$engine

BERITA 72 JAM TERAKHIR (konteks risiko tambahan; abaikan jika tidak relevan langsung dengan pair ini):
$newsText

TUGASMU:
Menilai apakah setup dari engine layak diambil sekarang. JANGAN membuat, mengubah, atau mengusulkan angka entry, stop loss, atau take profit; semua level sudah final.

Setujui arah ${plan.direction} hanya jika:
- bias 1H dan struktur mendukung arah tersebut
- 15M dan 5M tidak menunjukkan pembalikan yang jelas melawan arah
- MACD dan RSI tidak bertentangan secara kuat
- tidak ada risiko berita yang jelas melawan setup
Jika ragu atau ada konflik besar, jawab NO TRADE.

CONFIDENCE (0 sampai 100) mencerminkan konfluensi: struktur, zona, momentum, dan RR. Selalu berupa angka.

FORMAT OUTPUT:
Jawab HANYA JSON valid tanpa markdown dan tanpa ```json.

{
    "decision": "${plan.direction}",
    "confidence": 75,
    "reason": "Penjelasan singkat dalam Bahasa Indonesia tentang konfluensi dan risiko."
}

decision hanya boleh: ${plan.direction} atau NO TRADE.
''';
  }
}
