import 'dart:math' as math;

class Candle {
  final String time;
  final double open, high, low, close;
  const Candle(this.time, this.open, this.high, this.low, this.close);
}

/// EMA setara pandas `ewm(span, adjust=False).mean()`.
List<double> ema(List<double> v, int span) {
  final out = List<double>.filled(v.length, 0.0);
  if (v.isEmpty) return out;
  final a = 2.0 / (span + 1);
  out[0] = v[0];
  for (var i = 1; i < v.length; i++) {
    out[i] = a * v[i] + (1 - a) * out[i - 1];
  }
  return out;
}

/// Rata-rata bergulir setara pandas `rolling(w).mean()` (NaN jika data belum cukup).
List<double> rollingMean(List<double> v, int w) {
  final out = List<double>.filled(v.length, double.nan);
  for (var i = w - 1; i < v.length; i++) {
    var sum = 0.0;
    var ok = true;
    for (var k = i - w + 1; k <= i; k++) {
      if (v[k].isNaN) {
        ok = false;
        break;
      }
      sum += v[k];
    }
    if (ok) out[i] = sum / w;
  }
  return out;
}

/// RSI14 berbasis SMA (sama dengan backend lama).
/// [zeroLossIsNaN] true meniru backtest lama (loss 0 -> NaN, baris dibuang);
/// false meniru analisis lama (loss 0 dan gain > 0 -> RSI 100).
List<double> rsiSeries(List<double> close, {required bool zeroLossIsNaN}) {
  final n = close.length;
  final gain = List<double>.filled(n, double.nan);
  final loss = List<double>.filled(n, double.nan);
  for (var i = 1; i < n; i++) {
    final d = close[i] - close[i - 1];
    gain[i] = d > 0 ? d : 0.0;
    loss[i] = d < 0 ? -d : 0.0;
  }
  final ag = rollingMean(gain, 14);
  final al = rollingMean(loss, 14);
  final out = List<double>.filled(n, double.nan);
  for (var i = 0; i < n; i++) {
    final g = ag[i];
    final l = al[i];
    if (g.isNaN || l.isNaN) continue;
    if (l == 0) {
      if (zeroLossIsNaN || g == 0) continue;
      out[i] = 100.0;
    } else {
      out[i] = 100 - 100 / (1 + g / l);
    }
  }
  return out;
}

List<double> atrSeries(List<Candle> c) {
  final tr = List<double>.filled(c.length, 0.0);
  for (var i = 0; i < c.length; i++) {
    final hl = c[i].high - c[i].low;
    if (i == 0) {
      tr[i] = hl;
      continue;
    }
    final pc = c[i - 1].close;
    tr[i] = math.max(hl, math.max((c[i].high - pc).abs(), (c[i].low - pc).abs()));
  }
  return rollingMean(tr, 14);
}

double? _rd(double v, int d) =>
    (v.isNaN || v.isInfinite) ? null : double.parse(v.toStringAsFixed(d));

/// Indikator candle terakhir. [candles] urut dari lama ke terbaru.
Map<String, dynamic> calculateIndicators(List<Candle> candles) {
  if (candles.length < 50) {
    return {'error': 'Data candle tidak cukup untuk menghitung indikator'};
  }
  try {
    final close = candles.map((c) => c.close).toList();
    final e50 = ema(close, 50);
    final e200 = ema(close, 200);
    final rsi = rsiSeries(close, zeroLossIsNaN: false);
    final e12 = ema(close, 12);
    final e26 = ema(close, 26);
    final macd = List<double>.generate(close.length, (i) => e12[i] - e26[i]);
    final signal = ema(macd, 9);
    final atr = atrSeries(candles);
    final last = close.length - 1;
    final tail = candles.sublist(candles.length - 20);
    final support = tail.map((c) => c.low).reduce(math.min);
    final resistance = tail.map((c) => c.high).reduce(math.max);
    final String trend = e50[last] > e200[last]
        ? 'BULLISH'
        : (e50[last] < e200[last] ? 'BEARISH' : 'SIDEWAYS');
    return {
      'price': close[last],
      'ema50': _rd(e50[last], 5),
      'ema200': _rd(e200[last], 5),
      'rsi14': _rd(rsi[last], 2),
      'macd': _rd(macd[last], 5),
      'macd_signal': _rd(signal[last], 5),
      'macd_histogram': _rd(macd[last] - signal[last], 5),
      'atr14': _rd(atr[last], 5),
      'support': _rd(support, 5),
      'resistance': _rd(resistance, 5),
      'trend': trend,
    };
  } catch (e) {
    return {'error': 'Indicator error: $e'};
  }
}

double _n(dynamic v, double fallback) => v is num ? v.toDouble() : fallback;

/// Filter momentum yang sama dengan backend lama.
bool hasMarketMomentum(Map<String, Map<String, dynamic>> ind) {
  try {
    final m5 = ind['5min'] ?? const <String, dynamic>{};
    final m15 = ind['15min'] ?? const <String, dynamic>{};
    final h1 = ind['1h'] ?? const <String, dynamic>{};
    if (m5.containsKey('error') || m15.containsKey('error') || h1.containsKey('error')) {
      return false;
    }
    final t5 = m5['trend'] ?? 'SIDEWAYS';
    final t15 = m15['trend'] ?? 'SIDEWAYS';
    final t1 = h1['trend'] ?? 'SIDEWAYS';
    final rsi5 = _n(m5['rsi14'], 50);
    final macd5 = _n(m5['macd_histogram'], 0);
    final macd15 = _n(m15['macd_histogram'], 0);
    final macd1 = _n(h1['macd_histogram'], 0);

    var buy = 0;
    if (t1 == 'BULLISH') buy += 2;
    if (t15 == 'BULLISH') buy += 2;
    if (t5 == 'BULLISH') buy += 1;
    if (macd1 > 0) buy += 1;
    if (macd15 > 0) buy += 1;
    if (macd5 > 0) buy += 1;
    if (rsi5 >= 45 && rsi5 <= 70) buy += 1;

    var sell = 0;
    if (t1 == 'BEARISH') sell += 2;
    if (t15 == 'BEARISH') sell += 2;
    if (t5 == 'BEARISH') sell += 1;
    if (macd1 < 0) sell += 1;
    if (macd15 < 0) sell += 1;
    if (macd5 < 0) sell += 1;
    if (rsi5 >= 30 && rsi5 <= 55) sell += 1;

    if (t1 == 'BULLISH' && t15 == 'BULLISH') return true;
    if (t1 == 'BEARISH' && t15 == 'BEARISH') return true;
    if (buy >= 5) return true;
    if (sell >= 5) return true;
    return false;
  } catch (_) {
    return false;
  }
}
