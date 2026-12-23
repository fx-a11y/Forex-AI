import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'indicators.dart';

class ApiException implements Exception {
  final String message;
  ApiException(this.message);
  @override
  String toString() => message;
}

Future<http.Response> _send(
  Future<http.Response> Function() call,
  String name, {
  int seconds = 30,
}) async {
  try {
    return await call().timeout(Duration(seconds: seconds));
  } on TimeoutException {
    throw ApiException('$name tidak merespons (timeout).');
  } catch (e) {
    var detail = '$e'.replaceAll(RegExp(r'\s+'), ' ');
    if (detail.length > 160) detail = detail.substring(0, 160);
    throw ApiException('Tidak dapat terhubung ke $name. Periksa koneksi internet. [$detail]');
  }
}

dynamic _decode(String body) {
  try {
    return jsonDecode(body);
  } catch (_) {
    return null;
  }
}

String _apiMessage(dynamic d, String fallback) {
  if (d is Map) {
    final err = d['error'];
    if (err is Map && err['message'] != null) return '${err['message']}';
    if (d['message'] != null) return '${d['message']}';
  }
  return fallback;
}

// ---------------------------------------------------------------- Twelve Data

class TwelveDataClient {
  final String apiKey;
  TwelveDataClient(this.apiKey);

  Future<Map<String, dynamic>> _get(String path, Map<String, String> query) async {
    if (apiKey.isEmpty) {
      throw ApiException('Twelve Data API Key belum diisi (menu Lainnya).');
    }
    final uri = Uri.https('api.twelvedata.com', path, {...query, 'apikey': apiKey});
    final res = await _send(() => http.get(uri), 'Twelve Data');
    final d = _decode(res.body);
    if (d is! Map) {
      throw ApiException('Twelve Data mengirim respons tidak valid (${res.statusCode}).');
    }
    if (d['status'] == 'error' || res.statusCode != 200) {
      final code = d['code'];
      final msg = _apiMessage(d, 'Permintaan gagal (${res.statusCode}).');
      if (code == 429) {
        throw ApiException('Batas request Twelve Data tercapai. Tunggu sekitar satu menit lalu coba lagi. ($msg)');
      }
      throw ApiException('Twelve Data: $msg');
    }
    return Map<String, dynamic>.from(d);
  }

  Future<double> price(String symbol) async {
    final m = await _get('/price', {'symbol': symbol});
    final p = double.tryParse('${m['price']}');
    if (p == null) throw ApiException('Harga $symbol tidak tersedia dari Twelve Data.');
    return p;
  }

  /// Ambil riwayat 15M mundur per 5000 candle sampai [target].
  /// Jeda antar request menjaga batas per menit paket gratis.
  Future<List<Candle>> history15m(String symbol, {int target = 25000}) async {
    final byTime = <String, Candle>{};
    String? end;
    while (byTime.length < target) {
      final before = byTime.length;
      final List<Candle> page;
      try {
        page = await series(symbol, '15min', 5000, endDate: end);
      } on ApiException {
        if (byTime.isEmpty) rethrow;
        // Jangan diam-diam memakai data terpotong.
        throw ApiException('Riwayat $symbol berhenti di ${byTime.length} candle. Cek kuota Twelve Data lalu coba lagi.');
      }
      for (final c in page) {
        byTime[c.time] = c;
      }
      if (byTime.length == before) break;
      end = page.first.time;
      if (byTime.length < target) await Future.delayed(const Duration(seconds: 8));
    }
    final out = byTime.values.toList()..sort((a, b) => a.time.compareTo(b.time));
    final last = DateTime.tryParse('${out.last.time.replaceFirst(' ', 'T')}Z');
    if (last != null && last.add(const Duration(minutes: 15)).isAfter(DateTime.now().toUtc())) {
      out.removeLast();
    }
    return out;
  }

  /// Candle urut dari lama ke terbaru.
  Future<List<Candle>> series(String symbol, String interval, int size, {String? endDate}) async {
    final m = await _get('/time_series', {
      'symbol': symbol,
      'interval': interval,
      'outputsize': '$size',
      'timezone': 'UTC',
      if (endDate != null) 'end_date': endDate,
    });
    final values = m['values'];
    if (values is! List || values.isEmpty) {
      throw ApiException('Data candle $symbol $interval tidak tersedia.');
    }
    final out = <Candle>[];
    for (final v in values.reversed) {
      if (v is! Map) continue;
      final o = double.tryParse('${v['open']}');
      final h = double.tryParse('${v['high']}');
      final l = double.tryParse('${v['low']}');
      final c = double.tryParse('${v['close']}');
      if (o == null || h == null || l == null || c == null) continue;
      out.add(Candle('${v['datetime'] ?? ''}', o, h, l, c));
    }
    return out;
  }
}

// --------------------------------------------------------------------- Gemini

class GeminiClient {
  final String apiKey;
  final String model;
  GeminiClient(this.apiKey, this.model);

  Future<void> _backoff(int attempt) async {
    if (attempt < 2) await Future.delayed(Duration(seconds: 1 << attempt));
  }

  Future<Map<String, dynamic>> generateJson(String prompt) async {
    if (apiKey.isEmpty) {
      throw ApiException('Gemini API Key belum diisi (menu Lainnya).');
    }
    final uri = Uri.https(
      'generativelanguage.googleapis.com',
      '/v1beta/models/${model.trim()}:generateContent',
    );
    final payload = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': prompt}
          ]
        }
      ],
      'generationConfig': {'responseMimeType': 'application/json'},
    });

    ApiException? last;
    for (var attempt = 0; attempt < 3; attempt++) {
      http.Response? res;
      try {
        res = await _send(
          () => http.post(
            uri,
            headers: {'Content-Type': 'application/json', 'x-goog-api-key': apiKey},
            body: payload,
          ),
          'Gemini',
          seconds: 45,
        );
      } on ApiException catch (e) {
        last = e;
      }
      if (res == null) {
        await _backoff(attempt);
        continue;
      }
      if (res.statusCode == 200) return _parse(res.body);
      if (res.statusCode == 503 || res.statusCode == 500) {
        last = ApiException('Gemini sedang sibuk (${res.statusCode}).');
        await _backoff(attempt);
        continue;
      }
      final d = _decode(res.body);
      throw ApiException(
          'Gemini API error ${res.statusCode}: ${_apiMessage(d, res.body.length > 200 ? res.body.substring(0, 200) : res.body)}');
    }
    throw last ?? ApiException('Gemini tidak memberikan response setelah beberapa percobaan.');
  }

  Map<String, dynamic> _parse(String body) {
    final d = _decode(body);
    final cands = d is Map ? d['candidates'] : null;
    if (cands is! List || cands.isEmpty) {
      throw ApiException('Gemini tidak mengembalikan jawaban (kosong atau diblokir).');
    }
    final content = cands[0] is Map ? cands[0]['content'] : null;
    final parts = content is Map ? content['parts'] : null;
    final buf = StringBuffer();
    if (parts is List) {
      for (final p in parts) {
        if (p is Map && p['thought'] != true && p['text'] is String) buf.write(p['text']);
      }
    }
    var text = buf.toString().trim();
    if (text.startsWith('```')) {
      text = text.replaceAll('```json', '').replaceAll('```', '').trim();
    }
    final direct = _decode(text);
    if (direct is Map) return Map<String, dynamic>.from(direct);
    final s = text.indexOf('{');
    final e = text.lastIndexOf('}');
    if (s >= 0 && e > s) {
      final inner = _decode(text.substring(s, e + 1));
      if (inner is Map) return Map<String, dynamic>.from(inner);
    }
    throw ApiException('Jawaban Gemini bukan JSON yang valid.');
  }
}

// ------------------------------------------------------------------- Marketaux

class NewsItem {
  final String title, source, publishedAt, url;
  final double? sentiment;
  const NewsItem(this.title, this.source, this.publishedAt, this.url, this.sentiment);

  Map<String, dynamic> toMap() => {
        'title': title,
        'source': source,
        'published_at': publishedAt,
        'url': url,
        'sentiment': sentiment == null ? null : double.parse(sentiment!.toStringAsFixed(2)),
      };
}

class MarketauxClient {
  final String apiKey;
  MarketauxClient(this.apiKey);

  Future<List<NewsItem>> latest() async {
    if (apiKey.isEmpty) {
      throw ApiException('Marketaux API Key belum diisi; berita dilewati.');
    }
    final since = DateTime.now().toUtc().subtract(const Duration(hours: 72));
    String two(int v) => v.toString().padLeft(2, '0');
    final publishedAfter =
        '${since.year}-${two(since.month)}-${two(since.day)}T${two(since.hour)}:${two(since.minute)}:00';
    final uri = Uri.https('api.marketaux.com', '/v1/news/all', {
      'api_token': apiKey,
      'published_after': publishedAfter,
      'symbols': 'USD,XAU,EUR,GBP,JPY',
      'language': 'en',
      'limit': '5',
    });
    final res = await _send(() => http.get(uri), 'Marketaux');
    final d = _decode(res.body);
    if (res.statusCode != 200 || d is! Map) {
      throw ApiException('Marketaux: ${_apiMessage(d, 'Permintaan gagal (${res.statusCode}).')}');
    }
    final data = d['data'];
    if (data is! List) return const [];
    final items = <NewsItem>[];
    for (final a in data) {
      if (a is! Map) continue;
      final scores = <double>[];
      final entities = a['entities'];
      if (entities is List) {
        for (final e in entities) {
          if (e is Map && e['sentiment_score'] is num) {
            scores.add((e['sentiment_score'] as num).toDouble());
          }
        }
      }
      var published = '${a['published_at'] ?? ''}';
      if (published.length >= 16) published = published.substring(0, 16).replaceFirst('T', ' ');
      items.add(NewsItem(
        '${a['title'] ?? ''}',
        '${a['source'] ?? ''}',
        published,
        '${a['url'] ?? ''}',
        scores.isEmpty ? null : scores.reduce((x, y) => x + y) / scores.length,
      ));
    }
    return items;
  }
}
