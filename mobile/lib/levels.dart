import 'dart:math' as math;
import 'indicators.dart';

/// Mesin level gaya institusional (Smart Money Concepts):
/// struktur pasar 1H, zona pullback (FVG / Order Block / EMA50) di area
/// discount, SL di balik origin struktur, dan TP di bawah likuiditas.
/// Semua angka dihitung di sini; Gemini hanya menilai kelayakan setup.
///
/// Logika ditulis untuk arah BUY. Arah SELL dihitung dengan membalik harga
/// (mirror), lalu hasilnya dibalik kembali.

class Swing {
  final int i;
  final double p;
  const Swing(this.i, this.p);
}

List<Swing> swingHighs(List<Candle> c, int k) {
  final out = <Swing>[];
  for (var i = k; i < c.length - k; i++) {
    var ok = true;
    for (var j = 1; j <= k; j++) {
      if (c[i].high <= c[i - j].high || c[i].high < c[i + j].high) {
        ok = false;
        break;
      }
    }
    if (ok) out.add(Swing(i, c[i].high));
  }
  return out;
}

List<Swing> swingLows(List<Candle> c, int k) {
  final out = <Swing>[];
  for (var i = k; i < c.length - k; i++) {
    var ok = true;
    for (var j = 1; j <= k; j++) {
      if (c[i].low >= c[i - j].low || c[i].low > c[i + j].low) {
        ok = false;
        break;
      }
    }
    if (ok) out.add(Swing(i, c[i].low));
  }
  return out;
}

/// Struktur pasar: HH+HL = BULLISH, LH+LL = BEARISH, selain itu NEUTRAL.
String structureBias(List<Candle> c, {int k = 3}) {
  final h = swingHighs(c, k);
  final l = swingLows(c, k);
  if (h.length < 2 || l.length < 2) return 'NEUTRAL';
  final hh = h.last.p > h[h.length - 2].p;
  final hl = l.last.p > l[l.length - 2].p;
  if (hh && hl) return 'BULLISH';
  if (!hh && !hl) return 'BEARISH';
  return 'NEUTRAL';
}

/// Tren EMA50 vs EMA200 pada penutupan candle terakhir.
String emaTrend(List<Candle> c) {
  if (c.isEmpty) return 'SIDEWAYS';
  final cl = c.map((x) => x.close).toList();
  final e50 = ema(cl, 50).last;
  final e200 = ema(cl, 200).last;
  return e50 > e200 ? 'BULLISH' : (e50 < e200 ? 'BEARISH' : 'SIDEWAYS');
}

/// Arah dari struktur 1H; jika netral, dari EMA 1H dan 15M yang searah.
/// Struktur yang berlawanan dengan kedua EMA dianggap tidak jelas.
String? decideDirection(String structure, dynamic trend1h, dynamic trend15m) {
  if (structure == 'BULLISH') return (trend1h == 'BEARISH' && trend15m == 'BEARISH') ? null : 'BUY';
  if (structure == 'BEARISH') return (trend1h == 'BULLISH' && trend15m == 'BULLISH') ? null : 'SELL';
  if (trend1h == 'BULLISH' && trend15m == 'BULLISH') return 'BUY';
  if (trend1h == 'BEARISH' && trend15m == 'BEARISH') return 'SELL';
  return null;
}

class TradePlan {
  final String direction;
  final double entryLow, entryHigh, stopLoss, tp1, tp2, rr1, rr2;
  final String zoneKind;
  final bool discount;
  final List<String> notes;
  const TradePlan({
    required this.direction,
    required this.entryLow,
    required this.entryHigh,
    required this.stopLoss,
    required this.tp1,
    required this.tp2,
    required this.rr1,
    required this.rr2,
    required this.zoneKind,
    required this.discount,
    required this.notes,
  });
}

class PlanOutcome {
  final TradePlan? plan;
  final String reason;
  const PlanOutcome(this.plan, this.reason);
}

List<Candle> _mirror(List<Candle> c) =>
    c.map((x) => Candle(x.time, -x.open, -x.low, -x.high, -x.close)).toList();

/// [m15] dan [h1] urut dari lama ke terbaru. [price] harga terkini.
/// [useEma50] bawaan true agar mesin LIVE tidak berubah.
PlanOutcome buildPlan(String direction, List<Candle> m15, List<Candle> h1, double price, {bool useEma50 = true}) {
  if (direction == 'BUY') return _planLong(m15, h1, price, useEma50);
  final r = _planLong(_mirror(m15), _mirror(h1), -price, useEma50);
  final p = r.plan;
  if (p == null) return r;
  return PlanOutcome(
    TradePlan(
      direction: 'SELL',
      entryLow: -p.entryHigh,
      entryHigh: -p.entryLow,
      stopLoss: -p.stopLoss,
      tp1: -p.tp1,
      tp2: -p.tp2,
      rr1: p.rr1,
      rr2: p.rr2,
      zoneKind: p.zoneKind,
      discount: p.discount,
      notes: p.notes,
    ),
    '',
  );
}

class _Zone {
  double lo, hi;
  final double originLo;
  final int idx;
  final String kind;
  int score = 0;
  _Zone(this.lo, this.hi, this.originLo, this.idx, this.kind);
}

List<_Zone> _demandZones(List<Candle> c, List<double> atr) {
  final zones = <_Zone>[];
  final start = math.max(2, c.length - 150);

  // Bullish Fair Value Gap yang belum terisi penuh.
  for (var i = start; i < c.length - 1; i++) {
    final a = c[i - 1];
    final b = c[i];
    final d = c[i + 1];
    if (atr[i].isNaN) continue;
    // FVG baru sah setelah candle ketiga (d) selesai. Karena c hanya
    // berisi candle sampai waktu evaluasi, d tidak boleh candle masa depan.
    if (d.low > a.high && b.close > b.open && (d.low - a.high) >= 0.1 * atr[i]) {
      var fullyFilled = false;
      for (var j = i + 2; j < c.length; j++) {
        if (c[j].low <= a.high) {
          fullyFilled = true;
          break;
        }
      }
      if (!fullyFilled) zones.add(_Zone(a.high, d.low, a.low, i, 'FVG'));
    }
  }

  // Bullish Order Block: candle turun terakhir sebelum displacement yang menembus high terdekat.
  for (var j = start; j < c.length; j++) {
    if (atr[j].isNaN) continue;
    final x = c[j];
    if (x.close - x.open < 1.2 * atr[j]) continue;
    var hh = double.negativeInfinity;
    for (var k = math.max(0, j - 10); k < j; k++) {
      if (c[k].high > hh) hh = c[k].high;
    }
    if (x.close <= hh) continue;
    for (var k = j - 1; k >= math.max(0, j - 5); k--) {
      if (c[k].close < c[k].open) {
        var invalidated = false;
        // Setelah displacement, OB bullish tidak lagi dianggap fresh jika
        // harga sudah kembali menyentuh zona atau menutup di bawah origin.
        // Candle displacement (j) dikecualikan karena dapat overlap dengan
        // candle origin secara normal.
        for (var m = k + 1; m < c.length; m++) {
          if (m == j) continue;
          if (c[m].low <= c[k].high || c[m].close < c[k].low) {
            invalidated = true;
            break;
          }
        }
        if (!invalidated) {
          zones.add(_Zone(c[k].low, c[k].high, c[k].low, k, 'OB'));
        }
        break;
      }
    }
  }
  return zones;
}

double? _prevDayHigh(List<Candle> c) {
  if (c.isEmpty || c.last.time.length < 10) return null;
  final today = c.last.time.substring(0, 10);
  String? prev;
  for (var i = c.length - 1; i >= 0; i--) {
    if (c[i].time.length >= 10 && c[i].time.substring(0, 10) != today) {
      prev = c[i].time.substring(0, 10);
      break;
    }
  }
  if (prev == null) return null;
  double? hi;
  for (final x in c) {
    if (x.time.startsWith(prev)) hi = hi == null ? x.high : math.max(hi, x.high);
  }
  return hi;
}

PlanOutcome _planLong(List<Candle> m15, List<Candle> h1, double price, bool useEma50) {
  if (m15.length < 60 || h1.length < 60) {
    return const PlanOutcome(null, 'data candle belum cukup untuk membangun zona.');
  }
  final atrArr = atrSeries(m15);
  var atrNow = double.nan;
  for (var i = atrArr.length - 1; i >= 0; i--) {
    if (!atrArr[i].isNaN) {
      atrNow = atrArr[i];
      break;
    }
  }
  if (atrNow.isNaN || atrNow <= 0) {
    return const PlanOutcome(null, 'ATR 15M tidak dapat dihitung.');
  }
  // ATR acuan: yang terbesar antara ATR terkini dan rata-rata 100 candle terakhir,
  // agar ukuran zona/SL tidak menyesatkan saat pasar sedang sepi.
  var atrSum = 0.0;
  var atrCnt = 0;
  for (var i = math.max(0, atrArr.length - 100); i < atrArr.length; i++) {
    if (!atrArr[i].isNaN) {
      atrSum += atrArr[i];
      atrCnt++;
    }
  }
  final atr = atrCnt > 0 ? math.max(atrNow, atrSum / atrCnt) : atrNow;

  // Dealing range 1H: di atas ekuilibrium = premium, di bawah = discount.
  final h1High = swingHighs(h1, 3);
  final h1Low = swingLows(h1, 3);
  var eqLevel = double.infinity;
  if (h1High.length >= 2 && h1Low.length >= 2) {
    final hi = math.max(h1High.last.p, h1High[h1High.length - 2].p);
    final lo = math.min(h1Low.last.p, h1Low[h1Low.length - 2].p);
    eqLevel = (hi + lo) / 2;
  }

  final zones = _demandZones(m15, atrArr);
  final e50 = ema(m15.map((x) => x.close).toList(), 50).last;
  if (useEma50 && e50 < price) {
    zones.add(_Zone(e50 - 0.25 * atr, e50 + 0.25 * atr, e50 - 0.25 * atr, m15.length - 1, 'EMA50'));
  }

  final reach = 12 * atr;
  final below = zones.where((z) => z.lo < price).toList();
  final cands = below.where((z) => price - z.hi <= reach).toList();
  if (cands.isEmpty) {
    if (below.isEmpty) {
      return const PlanOutcome(null, 'tidak ada zona demand (FVG / Order Block / EMA50) di bawah harga saat ini.');
    }
    var nearest = double.infinity;
    for (final z in below) {
      nearest = math.min(nearest, price - z.hi);
    }
    return PlanOutcome(
        null, 'zona pullback terdekat berjarak ${(nearest / atr).toStringAsFixed(1)} ATR 15M di bawah harga, di luar jangkauan 12 ATR. Tunggu harga mendekat.');
  }
  for (final z in cands) {
    var s = 0;
    if (z.kind == 'OB') s += 1;
    if (z.kind == 'FVG') s += 1;
    if (z.hi <= eqLevel) s += 2;
    for (final o in cands) {
      if (!identical(o, z) && o.kind != z.kind && o.lo <= z.hi && o.hi >= z.lo) s += 2;
    }
    z.score = s;
  }
  cands.sort((a, b) {
    final c = b.score.compareTo(a.score);
    return c != 0 ? c : (price - a.hi).abs().compareTo((price - b.hi).abs());
  });

  // Target likuiditas: swing high 15M, swing high 1H, previous day high.
  final tg = <double>[];
  final recent = m15.sublist(math.max(0, m15.length - 200));
  for (final s in swingHighs(recent, 2)) {
    tg.add(s.p);
  }
  for (final s in h1High) {
    tg.add(s.p);
  }
  final pdh = _prevDayHigh(h1);
  if (pdh != null) tg.add(pdh);
  tg.sort();

  var lastReason = 'setup tidak memenuhi syarat risk/reward.';
  for (final z in cands.take(4)) {
    var lo = z.lo;
    final hi = z.hi;
    if (hi - lo > atr) lo = hi - atr;
    final mid = (lo + hi) / 2;
    var sl = z.originLo - 0.3 * atr;
    if (mid - sl < 0.8 * atr) sl = mid - 0.8 * atr;
    var risk = mid - sl;
    var slNote = 'SL di balik origin struktur + buffer 0,3 ATR';
    if (risk > 5 * atr) {
      // Origin terlalu jauh: pakai SL tepat di bawah zona.
      sl = math.min(lo - 0.5 * atr, mid - 0.8 * atr);
      risk = mid - sl;
      slNote = 'SL di bawah zona (origin struktur terlalu jauh)';
    }
    if (risk > 5 * atr) {
      lastReason = 'stop loss terlalu jauh (lebih dari 5 ATR); setup tidak efisien.';
      continue;
    }

    final levels = <double>[];
    for (final t in tg) {
      if (t > hi + 0.5 * atr && (levels.isEmpty || t - levels.last > 0.15 * atr)) levels.add(t);
    }
    double? tp1;
    double? tp2;
    var tp1Fallback = false;
    for (final t in levels) {
      final tp = t - 0.1 * atr;
      final rr = (tp - mid) / risk;
      if (tp1 == null) {
        if (rr < 1.5) continue;
        if (rr <= 5) {
          tp1 = tp;
        } else {
          tp1 = mid + 2 * risk;
          tp1Fallback = true;
        }
      } else if (rr >= 2.5 && rr <= 8 && tp > tp1) {
        tp2 = tp;
        break;
      }
    }
    if (tp1 == null) {
      if (levels.isEmpty) {
        tp1 = mid + 2 * risk;
        tp1Fallback = true;
      } else {
        lastReason = 'likuiditas terdekat di atas zona terlalu dekat (RR kurang dari 1,5); tidak layak membeli ke arah hambatan.';
        continue;
      }
    }
    var tp2v = tp2 ?? (mid + 3 * risk);
    if (tp2v <= tp1) tp2v = tp1 + risk;

    final isDiscount = z.hi <= eqLevel;
    final place = isDiscount
        ? 'di area discount'
        : (z.lo < eqLevel ? 'di sekitar ekuilibrium' : 'di area premium (kontinuasi tren, risiko lebih tinggi)');
    final dist = math.max(0.0, price - z.hi) / atr;
    final conf = cands.where((o) => !identical(o, z) && o.kind != z.kind && o.lo <= z.hi && o.hi >= z.lo).length;
    return PlanOutcome(
      TradePlan(
        direction: 'BUY',
        entryLow: lo,
        entryHigh: hi,
        stopLoss: sl,
        tp1: tp1,
        tp2: tp2v,
        rr1: (tp1 - mid) / risk,
        rr2: (tp2v - mid) / risk,
        zoneKind: z.kind,
        discount: isDiscount,
        notes: [
          'Zona ${z.kind} $place${conf > 0 ? ' dengan konfluensi $conf zona lain' : ''}; berjarak ${dist.toStringAsFixed(1)} ATR 15M dari harga, pasang limit order.',
          '$slNote (risiko ${(risk / atr).toStringAsFixed(1)} ATR 15M).',
          '${tp1Fallback ? 'TP1 berbasis 2R (tidak ada likuiditas dekat)' : 'TP1 tepat sebelum likuiditas terdekat'}; ${tp2 != null ? 'TP2 di likuiditas berikutnya' : 'TP2 berbasis 3R'}.',
        ],
      ),
      '',
    );
  }
  return PlanOutcome(null, lastReason);
}
