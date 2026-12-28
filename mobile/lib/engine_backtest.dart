import 'dart:isolate';
import 'dart:math' as math;
import 'api_clients.dart' show ApiException;
import 'indicators.dart';
import 'levels.dart';

class _Signal {
  final TradePlan plan;
  final Map<String, bool> passes;
  final double atrRatio, atr;
  const _Signal(this.plan, this.passes, this.atrRatio, this.atr);
}

final _signals = <int, _Signal?>{};

class _Hour {
  final Candle bar;
  final int endIdx;
  const _Hour(this.bar, this.endIdx);
}

/// Gabungkan candle 15M menjadi candle 1H. [endIdx] = indeks candle 15M terakhir
/// pada jam itu, dipakai agar 1H yang belum selesai tidak ikut (tanpa lookahead).
List<_Hour> _hourly(List<Candle> m) {
  final out = <_Hour>[];
  String? key;
  var o = 0.0, h = 0.0, l = 0.0, c = 0.0;
  var t = '';
  var end = 0;
  for (var i = 0; i < m.length; i++) {
    final x = m[i];
    final k = x.time.length >= 13 ? x.time.substring(0, 13) : x.time;
    if (key != k) {
      if (key != null) out.add(_Hour(Candle(t, o, h, l, c), end));
      key = k;
      t = '$k:00:00';
      o = x.open;
      h = x.high;
      l = x.low;
      c = x.close;
      end = i;
    } else {
      if (x.high > h) h = x.high;
      if (x.low < l) l = x.low;
      c = x.close;
      end = i;
    }
  }
  if (key != null) out.add(_Hour(Candle(t, o, h, l, c), end));
  return out;
}

double _round(double v, int d) => double.parse(v.toStringAsFixed(d));

// Sesi diklasifikasikan dari jam lokal pusat finansial, bukan blok UTC tetap.
// Ini menangani DST London dan New York sehingga label sesi tidak bergeser
// satu jam selama pergantian musim. Timestamp data API diperlakukan sebagai UTC.
int _lastSundayOfMonth(int year, int month) {
  final lastDay = DateTime.utc(year, month + 1, 0);
  return lastDay.day - lastDay.weekday % 7;
}

int _nthSundayOfMonth(int year, int month, int n) {
  final first = DateTime.utc(year, month, 1);
  final firstSunday = 1 + (7 - first.weekday) % 7;
  return firstSunday + (n - 1) * 7;
}

bool _isLondonDst(DateTime utc) {
  final startDay = _lastSundayOfMonth(utc.year, 3);
  final endDay = _lastSundayOfMonth(utc.year, 10);
  final start = DateTime.utc(utc.year, 3, startDay, 1);
  final end = DateTime.utc(utc.year, 10, endDay, 1);
  return !utc.isBefore(start) && utc.isBefore(end);
}

bool _isNewYorkDst(DateTime utc) {
  final startDay = _nthSundayOfMonth(utc.year, 3, 2);
  final endDay = _nthSundayOfMonth(utc.year, 11, 1);
  final start = DateTime.utc(utc.year, 3, startDay, 7);
  final end = DateTime.utc(utc.year, 11, endDay, 6);
  return !utc.isBefore(start) && utc.isBefore(end);
}

DateTime? _asUtc(String time) {
  final parsed = DateTime.tryParse(time.trim().replaceFirst(' ', 'T'));
  if (parsed == null) return null;
  // Twelve Data diminta dengan timezone UTC; pertahankan komponen timestamp
  // sebagai UTC sekalipun string respons tidak menyertakan akhiran Z.
  return DateTime.utc(parsed.year, parsed.month, parsed.day,
      parsed.hour, parsed.minute, parsed.second, parsed.millisecond);
}

String _sessionOf(String time) {
  final utc = _asUtc(time);
  if (utc == null) return 'MALAM';
  final londonHour = (utc.hour + (_isLondonDst(utc) ? 1 : 0)) % 24;
  final nyHour = (utc.hour + (_isNewYorkDst(utc) ? 20 : 19)) % 24;
  final tokyoHour = (utc.hour + 9) % 24;
  final london = londonHour >= 8 && londonHour < 17;
  final newYork = nyHour >= 8 && nyHour < 17;
  final tokyo = tokyoHour >= 9 && tokyoHour < 18;
  if (london && newYork) return 'OVERLAP';
  if (london) return 'LONDON';
  if (newYork) return 'NY';
  if (tokyo) return 'ASIA';
  return 'MALAM';
}

bool _inSession(String time) {
  final s = _sessionOf(time);
  return s == 'LONDON' || s == 'OVERLAP' || s == 'NY';
}

Map<String, dynamic> _stats(List<Map<String, dynamic>> trades) {
  // Posisi yang masih terbuka di ujung data tidak boleh dicampur dengan
  // transaksi selesai ketika menghitung win rate dan profit factor.
  final closed = trades.where((t) => t['status'] != 'OPEN').toList();
  final open = trades.where((t) => t['status'] == 'OPEN').toList();
  var wins = 0, losses = 0, breakeven = 0;
  var gp = 0.0, gl = 0.0, eq = 0.0, peak = 0.0, dd = 0.0;
  var floating = 0.0;
  var gapExits = 0;
  for (final t in closed) {
    if (t['exit_reason'] == 'STOP_GAP' || t['exit_reason'] == 'TARGET_GAP') gapExits++;
    final r = t['r_multiple'] as double;
    if (r > 0.0005) {
      wins++;
      gp += r;
    } else if (r < -0.0005) {
      losses++;
      gl += -r;
    } else {
      breakeven++;
    }
    eq += r;
    if (eq > peak) peak = eq;
    if (peak - eq > dd) dd = peak - eq;
  }
  for (final t in open) {
    floating += t['r_multiple'] as double;
  }
  dynamic pf;
  if (gl > 0) {
    pf = _round(gp / gl, 3);
  } else if (gp > 0) {
    pf = 'Infinity';
  }
  final decided = wins + losses;
  return {
    'total': trades.length,
    'closed_total': closed.length,
    'open_total': open.length,
    'wins': wins,
    'losses': losses,
    'breakeven': breakeven,
    'gap_exits': gapExits,
    'win_rate': decided == 0 ? 0 : _round(wins / decided * 100, 2),
    'profit_factor': pf,
    'net_r': _round(eq, 3),
    'floating_r': _round(floating, 3),
    'net_r_including_open': _round(eq + floating, 3),
    'max_dd': _round(dd, 3),
  };
}

/// Biaya pulang-pergi (spread + slippage) dalam satuan harga. ASUMSI:
/// sesuaikan dengan akun broker Anda.
const _costByPair = <String, double>{
  'XAUUSD': 0.30, 'USDJPY': 0.012, 'EURUSD': 0.00010, 'GBPUSD': 0.00013,
};
var _costPrice = 0.0; // diisi per isolate oleh runEngineBacktest

String _verdict(Map<String, dynamic> s) {
  if ((s['closed_total'] as int) < 30) return 'SAMPEL KURANG';
  final net = s['net_r'] as double;
  return _pfValue(s['profit_factor']) >= 1.5 && net > 0 ? 'LAYAK DIUJI LANJUT' : 'TOLAK';
}

Map<String, dynamic> _lossAnalysis(List<Map<String, dynamic>> trades) {
  final closed = trades.where((t) => t['status'] != 'OPEN').toList();
  Map<String, dynamic> group(String key) {
    final names = closed.map((t) => '${t[key]}').toSet().toList()..sort();
    return {for (final n in names) n: _stats(closed.where((t) => '${t[key]}' == n).toList())};
  }
  return {
    'Arah': group('direction'),
    'Sesi': group('session'),
    'Volatilitas': group('volatility'),
    'Zona': group('result'),
    'Cara keluar': group('exit_reason'),
  };
}

class _Sim {
  final double r;
  final int idx;
  final bool openAtEnd;
  final double? exitPrice;
  final String exitReason;
  const _Sim(this.r, this.idx, {
    this.openAtEnd = false,
    this.exitPrice,
    this.exitReason = 'UNKNOWN',
  });
}

/// Simulasi satu posisi dari candle [from]. [targets] berurutan dengan bobot [weights].
/// SL diperiksa lebih dulu pada setiap candle; gap pada SL/TP memakai harga open; satu target per candle.
/// Jika [moveBe], SL pindah ke harga entry setelah target pertama.
/// Jika [skipTargetsFirst], candle pertama hanya memeriksa SL (candle isi order limit).
_Sim _simulate(
  List<Candle> m,
  int from,
  bool isBuy,
  double entry,
  double sl0,
  double risk,
  List<double> targets,
  List<double> weights,
  bool moveBe,
  bool skipTargetsFirst, {
  bool legacy = false,
  int? endExclusive,
}) {
  final end = math.min(m.length, endExclusive ?? m.length);
  if (from >= end) {
    final markIndex = math.max(0, end - 1);
    final mark = m[markIndex].close;
    final openR = (isBuy ? mark - entry : entry - mark) / risk;
    return _Sim(openR, markIndex, openAtEnd: false, exitPrice: mark, exitReason: 'FOLD_MARK_TO_MARKET');
  }
  var sl = sl0;
  var realized = 0.0;
  var remaining = 1.0;
  var next = 0;
  for (var j = from; j < end; j++) {
    final b = m[j];
    // Stop order gap handling: bila candle dibuka melewati SL, eksekusi
    // diasumsikan pada harga open, bukan harga SL yang sudah terlewati.
    // Jika hanya wick menyentuh SL, eksekusi tetap pada level SL.
    final stopHit = isBuy ? b.low <= sl : b.high >= sl;
    if (stopHit) {
      final exit = isBuy
          ? (b.open < sl ? b.open : sl)
          : (b.open > sl ? b.open : sl);
      final slR = (isBuy ? exit - entry : entry - exit) / risk;
      return _Sim(realized + remaining * slR, j,
          exitPrice: exit,
          exitReason: (isBuy ? b.open < sl : b.open > sl) ? 'STOP_GAP' : (sl == entry ? 'BREAKEVEN' : 'STOP_LOSS'));
    }
    if (skipTargetsFirst && j == from) continue;
    final tgt = targets[next];
    final targetHit = isBuy ? b.high >= tgt : b.low <= tgt;
    if (targetHit) {
      // OHLC tidak mengungkap urutan intrabar. Jika TP1 dan harga entry
      // (calon BE) sama-sama tersentuh dalam candle yang sama, ambil skenario
      // konservatif: BE dianggap tersentuh lebih dahulu, sehingga TP1 tidak
      // dikreditkan. Ini mencegah hasil optimistis akibat asumsi urutan harga.
      final beAlsoHit = moveBe && next == 0 &&
          (isBuy ? b.low <= entry : b.high >= entry);
      // BE baru aktif SETELAH TP1, jadi TP1 pasti terisi (SL awal tidak
      // tersentuh). Skenario konservatif: sisa posisi keluar di entry.
      if (beAlsoHit) {
        if (legacy) return _Sim(realized, j, exitPrice: entry, exitReason: 'AMBIGUOUS_TP1_BE');
        final partR = weights[0] * (isBuy ? tgt - entry : entry - tgt) / risk;
        return _Sim(realized + partR, j, exitPrice: entry, exitReason: 'TP1_THEN_BE');
      }

      // Target limit dapat memperoleh harga open yang lebih baik jika pasar
      // gap melewati target. Jika hanya wick menyentuh, gunakan harga target.
      final fill = isBuy
          ? (b.open > tgt ? b.open : tgt)
          : (b.open < tgt ? b.open : tgt);
      final tR = (isBuy ? fill - entry : entry - fill) / risk;
      realized += weights[next] * tR;
      remaining -= weights[next];
      next++;
      if (next >= targets.length) return _Sim(realized, j, exitPrice: fill,
          exitReason: (isBuy ? b.open > tgt : b.open < tgt) ? 'TARGET_GAP' : 'TAKE_PROFIT');
      if (moveBe && next == 1) sl = entry;
    }
  }
  // Mark-to-market tepat pada candle terakhir yang termasuk periode uji.
  // Jangan biarkan posisi fold ini memakai harga dari fold berikutnya.
  final lastIndex = end - 1;
  final last = m[lastIndex].close;
  final openR = (isBuy ? last - entry : entry - last) / risk;
  if (endExclusive != null) {
    return _Sim(realized + remaining * openR, lastIndex, openAtEnd: false, exitPrice: last, exitReason: 'FOLD_MARK_TO_MARKET');
  }
  return _Sim(realized + remaining * openR, lastIndex, openAtEnd: true, exitPrice: null, exitReason: 'OPEN_AT_END');
}


const _qualityLabels = <String, String>{
  'BASE': 'Baseline (tanpa filter tambahan)',
  'DISCOUNT': 'Discount saja',
  'FVG_OB': 'FVG / Order Block saja',
  'SWEEP': 'Liquidity Sweep saja',
  'STRUCTURE': 'Konfirmasi struktur 15M saja',
  'DISCOUNT_FVG_OB': 'Discount + FVG/OB',
  'DISCOUNT_SWEEP': 'Discount + Liquidity Sweep',
  'DISCOUNT_STRUCTURE': 'Discount + Struktur 15M',
  'FVG_OB_SWEEP': 'FVG/OB + Liquidity Sweep',
  'FVG_OB_STRUCTURE': 'FVG/OB + Struktur 15M',
  'SWEEP_STRUCTURE': 'Liquidity Sweep + Struktur 15M',
  'COMBINED': 'Gabungan semua filter',
};

/// Sweep harus sudah terlihat pada candle yang telah selesai sebelum entry.
/// Pivot memakai 2 candle kanan untuk menghindari pivot yang belum terkonfirmasi.
bool _hasRecentLiquiditySweep(List<Candle> c, String direction, {int lookback = 16}) {
  if (c.length < 12) return false;
  final end = c.length - 1;
  final start = math.max(0, end - lookback);
  if (direction == 'BUY') {
    for (final pivot in swingLows(c, 2)) {
      if (pivot.i < start || pivot.i >= end - 2) continue;
      for (var j = pivot.i + 3; j <= end; j++) {
        if (c[j].low < pivot.p && c[j].close > pivot.p) return true;
      }
    }
  } else {
    for (final pivot in swingHighs(c, 2)) {
      if (pivot.i < start || pivot.i >= end - 2) continue;
      for (var j = pivot.i + 3; j <= end; j++) {
        if (c[j].high > pivot.p && c[j].close < pivot.p) return true;
      }
    }
  }
  return false;
}

bool _passesQualityFilter(String filter, TradePlan plan, List<Candle> m15w) {
  final isDiscount = plan.discount;
  final isFvgOrOb = plan.zoneKind == 'FVG' || plan.zoneKind == 'OB';
  final hasSweep = _hasRecentLiquiditySweep(m15w, plan.direction);
  final m15Bias = structureBias(m15w, k: 2);
  final structureAligned = plan.direction == 'BUY'
      ? m15Bias == 'BULLISH'
      : m15Bias == 'BEARISH';
  switch (filter) {
    case 'DISCOUNT': return isDiscount;
    case 'FVG_OB': return isFvgOrOb;
    case 'SWEEP': return hasSweep;
    case 'STRUCTURE': return structureAligned;
    case 'DISCOUNT_FVG_OB': return isDiscount && isFvgOrOb;
    case 'DISCOUNT_SWEEP': return isDiscount && hasSweep;
    case 'DISCOUNT_STRUCTURE': return isDiscount && structureAligned;
    case 'FVG_OB_SWEEP': return isFvgOrOb && hasSweep;
    case 'FVG_OB_STRUCTURE': return isFvgOrOb && structureAligned;
    case 'SWEEP_STRUCTURE': return hasSweep && structureAligned;
    case 'COMBINED': return isDiscount && isFvgOrOb && hasSweep && structureAligned;
    default: return true;
  }
}

/// Satu putaran backtest berjalan maju. [confirm] false = order limit di tengah zona;
/// true = tunggu harga menyentuh zona lalu masuk di penutupan candle 15M yang menunjukkan reaksi
/// (bullish menutup di atas tengah zona untuk BUY, kebalikannya untuk SELL, maksimal 8 candle).
/// Setup dibatalkan jika TP1 dan pemicu entry terjadi dalam candle yang sama karena urutannya tidak diketahui.
/// Semua entry wajib memiliki RR TP1 minimal 1.2 dihitung dari harga fill aktual.
/// Setiap transaksi dihitung untuk lima cara manajemen posisi sekaligus.
/// Urutan wajib setelah sinyal: harga masuk zona FVG/OB, menyapu swing low
/// (ditutup kembali di atasnya), lalu candle berikutnya ditutup di atas swing
/// high terakhir (CHoCH). SELL dicerminkan lewat tanda [s].
({int index, int done, double extreme, int stage}) _sweepChoch(
    List<Candle> m15, TradePlan p, int t, int expire) {
  final isBuy = p.direction == 'BUY';
  final s = isBuy ? 1.0 : -1.0;
  double lo(int i) => isBuy ? m15[i].low : -m15[i].high;
  double hi(int i) => isBuy ? m15[i].high : -m15[i].low;
  double close(int i) => s * m15[i].close;

  // Swing terbaru yang sudah terkonfirmasi (2 candle kiri-kanan) sebelum [end].
  double? pivot(int end, bool low) {
    double v(int i) => low ? lo(i) : -hi(i);
    for (var i = end - 2; i >= math.max(2, end - 50); i--) {
      if (v(i) < v(i - 1) && v(i) < v(i - 2) && v(i) < v(i + 1) && v(i) < v(i + 2)) {
        return low ? lo(i) : hi(i);
      }
    }
    return null;
  }

  final zoneTop = isBuy ? p.entryHigh : -p.entryLow;
  final zoneBottom = isBuy ? p.entryLow : -p.entryHigh;
  var touched = false;
  // Tahap terjauh: 0 tidak menyentuh zona, 1 zona, 2 sweep, 3 CHoCH.
  double? choch;
  var extreme = double.infinity;
  final last = math.min(expire, m15.length - 2);
  for (var j = t + 1; j <= last; j++) {
    // Candle harus benar-benar beririsan dengan rentang zona, bukan sekadar
    // berada di bawah/di atas salah satu batasnya.
    touched = touched || (hi(j) >= zoneBottom && lo(j) <= zoneTop);
    // Batal: zona jebol (close melewati SL) atau TP1 tercapai sebelum entry.
    if (close(j) < s * p.stopLoss || hi(j) >= s * p.tp1) {
      return (index: -1, done: j, extreme: 0.0, stage: choch != null ? 2 : (touched ? 1 : 0));
    }
    if (choch != null) {
      extreme = math.min(extreme, lo(j));
      if (close(j) > choch) return (index: j, done: j, extreme: s * extreme, stage: 3);
    } else if (touched) {
      final ref = pivot(j - 1, true);
      if (ref != null && lo(j) < ref && close(j) > ref) {
        choch = pivot(j - 2, false);
        extreme = lo(j);
      }
    }
  }
  return (index: -1, done: expire, extreme: 0.0, stage: choch != null ? 2 : (touched ? 1 : 0));
}

List<Map<String, dynamic>> _runPass(
  List<Candle> m15,
  List<_Hour> hours,
  bool confirm,
  double costR,
  String sequenceMode, {
  String qualityFilter = 'BASE',
  String? sessionFilter,
  int startAt = 400,
  int? entryEnd,
  int? exitEnd, // batas eksklusif candle untuk menutup/menilai posisi di fold yang sama
  bool legacy = false,
  bool sweep = false, // entry: zona -> liquidity sweep -> CHoCH 15M
  Map<String, int>? funnel,
}) {
  final trades = <Map<String, dynamic>>[];
  var hp = 0;
  var t = math.max(400, startAt);
  while (t < math.min(m15.length - 20, entryEnd ?? m15.length)) {
    // Candle 15M bertimestamp pada waktu pembukaan. Karena itu, candle 1H
    // yang memuat candle 15M saat ini belum selesai dan tidak boleh dipakai.
    // Hanya masukkan bucket 1H setelah ada candle 15M dari jam berikutnya.
    while (hp < hours.length && hours[hp].endIdx < t) {
      hp++;
    }
    if (hp < 100) {
      t += 2;
      continue;
    }
    // Sinyal hanya bergantung pada candle sampai [t], jadi aman di-cache
    // dan dipakai ulang oleh semua kombinasi serta fold.
    final sig = _signals.putIfAbsent(t, () {
      final h1w = <Candle>[for (var k = math.max(0, hp - 300); k < hp; k++) hours[k].bar];
      final m15w = m15.sublist(t - 299, t + 1);
      final dir = decideDirection(structureBias(h1w), emaTrend(h1w), emaTrend(m15w));
      if (dir == null) return null;
      final plan = buildPlan(dir, m15w, h1w, m15[t].close, useEma50: false).plan;
      if (plan == null) return null;
      final atrs = atrSeries(m15w).where((v) => !v.isNaN).toList();
      final recent = atrs.sublist(math.max(0, atrs.length - 100));
      return _Signal(
        plan,
        {for (final f in _qualityLabels.keys) f: _passesQualityFilter(f, plan, m15w)},
        atrs.last / (recent.reduce((a, b) => a + b) / recent.length),
        atrs.last,
      );
    });
    if (sig == null || !sig.passes[qualityFilter]!) {
      t += 2;
      continue;
    }
    final plan = sig.plan;
    final p = plan;
    final isBuy = p.direction == 'BUY';
    final mid = (p.entryLow + p.entryHigh) / 2;
    // Tolak setup jika biaya melebihi 10% jarak SL (diketahui saat sinyal).
    if (!sweep && _costPrice > 0.10 * (mid - p.stopLoss).abs()) {
      t += 2;
      continue;
    }
    // Batas entry fold bersifat eksklusif. Jangan mencari fill memakai candle
    // dari fold berikutnya: itu dapat membocorkan informasi masa depan dan
    // menghentikan loop terlalu awal ketika setup lama baru terisi setelah fold.
    final entryLast = entryEnd == null ? m15.length - 1 : entryEnd - 1;
    final expire = math.min(math.min(m15.length - 1, t + 48), entryLast);

    var entry = mid;
    var startIdx = 0;
    var skipFirst = true;
    var fillIdx = -1;
    // Candle saat order berakhir. Order baru tidak boleh dibuat sebelum itu.
    var done = expire;
    var stop = p.stopLoss;

    if (sweep) {
      final entryAt = _sweepChoch(m15, p, t, expire);
      done = entryAt.done;
      void count(String k) {
        if (funnel != null) funnel[k] = (funnel[k] ?? 0) + 1;
      }
      count('Sinyal dengan zona FVG/OB');
      if (entryAt.stage >= 1) count('Harga masuk zona');
      if (entryAt.stage >= 2) count('Terjadi sweep');
      if (entryAt.stage >= 3) count('Terjadi CHoCH');
      if (entryAt.index < 0) {
        t = math.max(done + 1, t + 2);
        continue;
      }
      fillIdx = entryAt.index;
      entry = m15[fillIdx].close;
      startIdx = fillIdx + 1;
      skipFirst = false;
      stop = isBuy ? entryAt.extreme - 0.1 * sig.atr : entryAt.extreme + 0.1 * sig.atr;
      if (_costPrice > 0.10 * (entry - stop).abs()) {
        count('Ditolak: biaya > 10% SL');
        t = fillIdx + 1;
        continue;
      }
    } else if (!confirm) {
      for (var j = t + 1; j <= expire; j++) {
        final b = m15[j];
        // OHLC tidak dapat memastikan apakah TP1 terjadi sebelum limit tersentuh.
        // Jika keduanya terjadi pada candle yang sama, batalkan setup secara
        // konservatif; jangan mengasumsikan order limit terisi lebih dahulu.
        final targetBeforeOrSameCandle = isBuy ? b.high >= p.tp1 : b.low <= p.tp1;
        if (targetBeforeOrSameCandle) {
          done = j;
          break;
        }
        final touched = isBuy ? b.low <= mid : b.high >= mid;
        if (touched) {
          // Limit order yang dilewati gap memperoleh harga open yang lebih baik.
          // Jika open sudah menembus SL, setup dilewati: urutan intrabar tidak
          // diketahui dan tidak boleh mengasumsikan fill yang menguntungkan.
          final gappedThroughStop = isBuy
              ? b.open <= p.stopLoss
              : b.open >= p.stopLoss;
          if (gappedThroughStop) {
            done = j;
            break;
          }
          entry = isBuy
              ? (b.open < mid ? b.open : mid)
              : (b.open > mid ? b.open : mid);
          fillIdx = j;
          break;
        }
        if (isBuy ? b.high >= p.tp1 : b.low <= p.tp1) break;
      }
      if (fillIdx < 0) {
        t = legacy ? t + 2 : math.max(done + 1, t + 2);
        continue;
      }
      startIdx = fillIdx;
    } else {
      var touch = -1;
      for (var j = t + 1; j <= expire; j++) {
        final b = m15[j];
        if (isBuy ? b.low <= p.entryHigh : b.high >= p.entryLow) {
          touch = j;
          break;
        }
        if (isBuy ? b.high >= p.tp1 : b.low <= p.tp1) {
          done = j;
          break;
        }
      }
      if (touch < 0) {
        t = legacy ? t + 2 : math.max(done + 1, t + 2);
        continue;
      }
      var conf = -1;
      final lastK = math.min(m15.length - 2, touch + 8);
      done = lastK;
      for (var k = touch; k <= lastK; k++) {
        done = k;
        final b = m15[k];
        if (isBuy ? b.low <= p.stopLoss : b.high >= p.stopLoss) break;
        // Konfirmasi tidak sah bila TP1 sudah tersentuh sebelum entry pada
        // penutupan candle yang sama. OHLC tidak memberi urutan intrabar.
        if (isBuy ? b.high >= p.tp1 : b.low <= p.tp1) break;
        final reacted = isBuy ? (b.close > b.open && b.close > mid) : (b.close < b.open && b.close < mid);
        if (reacted) {
          conf = k;
          break;
        }
      }
      if (conf < 0) {
        t = legacy ? t + 2 : math.max(done + 1, t + 2);
        continue;
      }
      entry = m15[conf].close;
      startIdx = conf + 1;
      skipFirst = false;
      fillIdx = conf;
    }

    // Secara defensif, entry di luar fold tidak boleh dicatat. Gunakan continue,
    // bukan break, agar satu setup yang kedaluwarsa tidak menghentikan pencarian
    // sinyal lain yang masih dapat terisi di dalam fold yang sama.
    if (entryEnd != null && fillIdx >= entryEnd) {
      t = math.max(fillIdx + 1, t + 2);
      continue;
    }
    // Sesi ditentukan dari candle fill aktual, bukan candle sesudahnya.
    final execIdx = fillIdx;

    // Filter sesi diterapkan berdasarkan waktu entry aktual, bukan waktu sinyal.
    if (sessionFilter != null && _sessionOf(m15[execIdx].time) != sessionFilter) {
      t = math.max(fillIdx + 1, t + 2);
      continue;
    }

    final risk = isBuy ? entry - stop : stop - entry;
    if (risk <= 0) {
      t += 2;
      continue;
    }
    // Audit 3I.1: ukur reward/risk dari harga fill aktual untuk KEDUA
    // jenis entry. Limit dapat terisi pada harga yang memburuk/lebih baik,
    // sedangkan konfirmasi sering masuk setelah harga menjauh dari zona.
    // Menilai RR dari titik tengah zona saja dapat melebih-lebihkan kualitas.
    // Sweep + CHoCH: target dalam kelipatan R dari harga entry aktual.
    final dirSign = isBuy ? 1.0 : -1.0;
    final tp1 = sweep ? entry + dirSign * 1.5 * risk : p.tp1;
    final tp2 = sweep ? entry + dirSign * 3.0 * risk : p.tp2;
    final rrAtFill = (isBuy ? tp1 - entry : entry - tp1) / risk;
    if (!rrAtFill.isFinite || rrAtFill < 1.2) {
      t = math.max(fillIdx + 1, t + 2);
      continue;
    }

    final cost = legacy ? costR : _costPrice / risk;
    final ratio = sig.atrRatio;
    final sign = isBuy ? 1.0 : -1.0;
    _Sim sim(List<double> tg, List<double> w, bool be) =>
        _simulate(m15, startIdx, isBuy, entry, stop, risk, tg, w, be, skipFirst, legacy: legacy, endExclusive: exitEnd);
    final base = sim([tp1, tp2], [0.5, 0.5], true);
    final noBe = sim([tp1, tp2], [0.5, 0.5], false);
    final t15 = sim([entry + sign * 1.5 * risk], [1.0], false);
    final t2 = sim([entry + sign * 2.0 * risk], [1.0], false);
    final tp1Only = sim([tp1], [1.0], false);

    final selectedSim = switch (sequenceMode) {
      'NOBE' => noBe,
      'T15' => t15,
      'T2' => t2,
      'TP1' => tp1Only,
      _ => base,
    };
    final selectedR = switch (sequenceMode) {
      'NOBE' => noBe.r,
      'T15' => t15.r,
      'T2' => t2.r,
      'TP1' => tp1Only.r,
      _ => base.r,
    };

    trades.add({
      'direction': p.direction,
      'entry': _round(entry, 5),
      'exit': selectedSim.exitPrice == null ? '—' : _round(selectedSim.exitPrice!, 5),
      'exit_reason': selectedSim.exitReason,
      'stop_loss': _round(stop, 5),
      'take_profit': _round(tp1, 5),
      // Metadata untuk audit kualitas entry; tidak dipakai untuk memilih hasil.
      'rr1_at_fill': _round(rrAtFill, 3),
      'zone_width': _round((p.entryHigh - p.entryLow).abs(), 5),
      'entry_mid_deviation': _round((entry - mid).abs(), 5),
      'result': p.zoneKind,
      'r_multiple': _round(selectedR - cost, 3),
      'status': selectedSim.openAtEnd ? 'OPEN' : 'CLOSED',
      'modes': <String, double>{
        'BE': base.r - cost,
        'NOBE': noBe.r - cost,
        'T15': t15.r - cost,
        'T2': t2.r - cost,
        'TP1': tp1Only.r - cost,
      },
      'volatility': ratio < 0.8 ? 'RENDAH' : (ratio > 1.2 ? 'TINGGI' : 'NORMAL'),
      'entry_time': m15[execIdx].time,
      'entry_fill_type': confirm ? 'CONFIRM_CLOSE' :
          (entry == mid ? 'LIMIT_ZONE' : 'LIMIT_GAP_PRICE_IMPROVEMENT'),
      'exit_time': m15[selectedSim.idx].time,
      'in_session': _inSession(m15[execIdx].time),
      'session': _sessionOf(m15[execIdx].time),
      'discount': p.discount,
    });
    t = math.max(selectedSim.idx + 1, t + 2);
  }
  return trades;
}

const _mgmtLabels = <String, String>{
  'BE': 'TP1 50% + BE + TP2',
  'NOBE': 'TP1 50% tanpa BE + TP2',
  'T15': 'Satu TP 1,5R',
  'T2': 'Satu TP 2R',
  'TP1': 'Satu TP di likuiditas',
};

double _pfValue(dynamic pf) => pf is num ? pf.toDouble() : (pf == 'Infinity' ? 99.0 : 0.0);

/// Skor seleksi IS yang tidak hanya mengejar PF. Sampel kecil mendapat penalti,
/// drawdown mengurangi skor, dan kandidat tanpa expectancy positif ditolak.
double _selectionScore(Map<String, dynamic> stats) {
  final n = (stats['closed_total'] as int?) ?? (stats['total'] as int? ?? 0);
  final net = (stats['net_r'] as num?)?.toDouble() ?? 0.0;
  final pf = _pfValue(stats['profit_factor']);
  final dd = (stats['max_dd'] as num?)?.toDouble() ?? 0.0;
  if (n < 8 || net <= 0 || pf <= 1.0) return double.negativeInfinity;
  // Delapan transaksi hanya ambang seleksi eksploratif; penalti sampel tetap
  // besar dan hasilnya tidak boleh dianggap bukti statistik yang kuat.
  final sampleReliability = n / (n + 40.0);
  final pfQuality = math.min(pf, 3.0);
  return (net / (1.0 + dd)) * sampleReliability * math.sqrt(pfQuality);
}

/// Validasi integritas candle sebelum dipakai backtest. Gap waktu diperbolehkan
/// karena pasar forex tutup pada akhir pekan/libur, tetapi timestamp harus unik
/// dan naik, serta OHLC harus masuk akal.
void _validateCandles(List<Candle> candles) {
  if (candles.length < 800) {
    throw ApiException('Data 15M hanya ${candles.length} candle; minimal 800 diperlukan.');
  }
  DateTime? previous;
  final seen = <String>{};
  for (var i = 0; i < candles.length; i++) {
    final c = candles[i];
    final rawTime = c.time.trim();
    final parsed = DateTime.tryParse(rawTime.contains('T')
        ? rawTime
        : rawTime.replaceFirst(' ', 'T'));
    if (parsed == null) {
      throw ApiException('Timestamp candle tidak valid pada indeks $i: "$rawTime".');
    }
    if (!seen.add(rawTime)) {
      throw ApiException('Timestamp candle duplikat: "$rawTime". Muat ulang data.');
    }
    if (previous != null && !parsed.isAfter(previous)) {
      throw ApiException('Urutan timestamp candle tidak kronologis pada indeks $i.');
    }
    previous = parsed;
    final values = [c.open, c.high, c.low, c.close];
    if (values.any((v) => !v.isFinite || v <= 0) ||
        c.high < c.low || c.high < c.open || c.high < c.close ||
        c.low > c.open || c.low > c.close) {
      throw ApiException('Nilai OHLC candle tidak valid pada indeks $i ($rawTime).');
    }
  }
}

/// Backtest mesin level institusional pada candle 15M ([m15] lama ke baru).
/// Candle 1H dibentuk dari 15M. Dua cara entry (limit di zona, konfirmasi candle 15M)
/// dibandingkan dengan lima cara manajemen posisi. Setiap kombinasi entry/manajemen
/// memiliki urutan transaksi independen agar posisi tidak tumpang tindih dalam statistiknya.
/// Jika SL awal dan target tersentuh pada candle yang sama, SL dihitung lebih dulu. Stop/target yang dilewati saat gap dieksekusi pada harga open candle. Jika TP1 dan level BE sama-sama tersentuh dalam candle yang sama, hasil dihitung konservatif sebagai BE sebelum TP1.
/// Gemini dan filter momentum 5M tidak ikut (tidak tersedia untuk data historis).
Map<String, dynamic> runEngineBacktest(String pair, List<Candle> m15, {double costR = 0.05}) {
  _validateCandles(m15);
  if (!costR.isFinite || costR < 0) {
    throw ApiException('Asumsi biaya transaksi tidak valid.');
  }
  _costPrice = _costByPair[pair.replaceAll('/', '').toUpperCase()] ??
      (throw ApiException('Asumsi biaya untuk $pair belum ada.'));
  _signals.clear();
  final hours = _hourly(m15);
  final matrix = <Map<String, dynamic>>[];
  final sessions = <String, dynamic>{};
  final passes = <String, Map<String, List<Map<String, dynamic>>>>{};
  const entryLabels = {'limit': 'Limit di zona', 'confirm': 'Konfirmasi candle 15M'};
  for (final entry in const ['limit', 'confirm']) {
    final byMode = <String, List<Map<String, dynamic>>>{};
    for (final mode in _mgmtLabels.keys) {
      byMode[mode] = _runPass(m15, hours, entry == 'confirm', costR, mode);
      matrix.add({
        'entry': entry,
        'mgmt': mode,
        'label': '${entryLabels[entry]} · ${_mgmtLabels[mode]}',
        ..._stats(byMode[mode]!),
      });
    }
    passes[entry] = byMode;
    final bySession = <String, dynamic>{};
    for (final name in const ['ASIA', 'LONDON', 'OVERLAP', 'NY', 'MALAM']) {
      final subset = byMode['BE']!.where((x) => x['session'] == name).toList();
      if (subset.isNotEmpty) bySession[name] = _stats(subset);
    }
    sessions[entry] = bySession;
  }
  // Filter kualitas diuji satu per satu dan gabungannya, dengan entry dan
  // manajemen BE yang sama agar dampak filter dapat dibandingkan secara adil.
  final qualityMatrix = <Map<String, dynamic>>[];
  for (final filter in _qualityLabels.keys) {
    if (filter == 'BASE') continue;
    for (final entry in const ['limit', 'confirm']) {
      final rows = _runPass(m15, hours, entry == 'confirm', costR, 'BE', qualityFilter: filter);
      qualityMatrix.add({
        'entry': entry,
        'filter': filter,
        'label': '${_qualityLabels[filter]} · ${entry == 'limit' ? 'Limit' : 'Konfirmasi 15M'}',
        ..._stats(rows),
      });
    }
  }

  // Matriks sesi: setiap sesi diuji sebagai filter entry tersendiri.
  // Statistik dipisahkan per entry dan manajemen posisi.
  const sessionNames = ['ASIA', 'LONDON', 'OVERLAP', 'NY', 'MALAM'];
  final sessionMatrix = <Map<String, dynamic>>[];
  for (final sessionName in sessionNames) {
    for (final entry in const ['limit', 'confirm']) {
      for (final mode in _mgmtLabels.keys) {
        final rows = _runPass(
          m15, hours, entry == 'confirm', costR, mode,
          sessionFilter: sessionName,
        );
        sessionMatrix.add({
          'session': sessionName,
          'entry': entry,
          'mgmt': mode,
          'label': '$sessionName · ${entry == 'limit' ? 'Limit' : 'Konfirmasi 15M'} · ${_mgmtLabels[mode]}',
          ..._stats(rows),
        });
      }
    }
  }

  // Uji kronologis 70/30: 70% awal untuk in-sample, 30% akhir untuk
  // out-of-sample. OOS tetap memakai candle sebelum batas hanya sebagai
  // warm-up indikator; transaksi baru boleh dimulai setelah batas tersebut.
  final split = (m15.length * 0.70).floor();
  final inSampleCandles = m15.sublist(0, split);
  final inSampleHours = _hourly(inSampleCandles);
  final validationMatrix = <Map<String, dynamic>>[];
  final validationFilters = <String>['BASE', ..._qualityLabels.keys.where((k) => k != 'BASE')];

  // Expanding walk-forward: 50% train awal, lalu 5 blok uji berurutan.
  // Kandidat dipilih hanya dari train menggunakan skor gabungan net R,
  // drawdown, PF dan reliabilitas sampel; bukan PF tertinggi semata.
  final walkForward = <Map<String, dynamic>>[];
  final wfTrades = <Map<String, dynamic>>[];
  // Aturan tetap (tanpa seleksi), diuji pada 5 rentang fold yang sama.
  final sweepFolds = <List<Map<String, dynamic>>>[];
  final wfSessionTrades = <String, List<Map<String, dynamic>>>{};
  final foldSize = (m15.length * 0.10).floor();
  final initialTrain = m15.length - (foldSize * 5);
  if (foldSize >= 100 && initialTrain >= 800) {
    for (var fold = 0; fold < 5; fold++) {
      final testStart = initialTrain + fold * foldSize;
      final testEnd = fold == 4 ? m15.length : math.min(m15.length, testStart + foldSize);
      if (testEnd - testStart < 100) continue;
      final trainCandles = m15.sublist(0, testStart);
      final trainHours = _hourly(trainCandles);
      Map<String, dynamic>? chosen;
      Map<String, dynamic>? chosenStats;
      var chosenScore = double.negativeInfinity;
      for (final filter in validationFilters) {
        for (final entry in const ['limit', 'confirm']) {
          final rows = _runPass(trainCandles, trainHours, entry == 'confirm', costR, 'BE', qualityFilter: filter);
          final stats = _stats(rows);
          final score = _selectionScore(stats);
          if (score > chosenScore) {
            chosenScore = score;
            chosen = {'filter': filter, 'entry': entry};
            chosenStats = stats;
          }
        }
      }
      final baselineRows = _runPass(m15, hours, false, costR, 'BE', startAt: testStart, entryEnd: testEnd, exitEnd: testEnd);
      sweepFolds.add(_runPass(m15, hours, true, costR, 'BE', startAt: testStart, entryEnd: testEnd, sweep: true));
      if (chosen == null || chosenStats == null) {
        walkForward.add({
          'fold': fold + 1,
          'train_candles': testStart,
          'test_candles': testEnd - testStart,
          'selected': 'Tidak trading (tidak ada kandidat IS: minimal 8 transaksi, PF > 1, net positif)',
          'in_sample': null,
          'out_of_sample': _stats(<Map<String, dynamic>>[]),
          'baseline_out_of_sample': _stats(baselineRows),
        });
        continue;
      }
      final selectedRows = _runPass(m15, hours, chosen['entry'] == 'confirm', costR, 'BE', qualityFilter: chosen['filter'] as String, startAt: testStart, entryEnd: testEnd, exitEnd: testEnd);
      wfTrades.addAll(selectedRows);
      walkForward.add({
        'fold': fold + 1,
        'train_candles': testStart,
        'test_candles': testEnd - testStart,
        'selected': '${_qualityLabels[chosen['filter']]} · ${chosen['entry'] == 'limit' ? 'Limit' : 'Konfirmasi 15M'}',
        'selected_filter': chosen['filter'],
        'selected_entry': chosen['entry'],
        'selection_score': _round(chosenScore, 4),
        'in_sample': chosenStats,
        'out_of_sample': _stats(selectedRows),
        'baseline_out_of_sample': _stats(baselineRows),
      });
    }
  }

  // Walk-forward terpisah untuk setiap sesi. Seleksi kandidat hanya memakai
  // transaksi pada sesi yang sedang diuji; OOS juga difilter berdasarkan waktu
  // entry aktual. Dengan demikian hasil sesi tidak tercampur dengan sesi lain.
  final sessionWalkForward = <Map<String, dynamic>>[];
  for (final sessionName in sessionNames) {
    if (foldSize < 100 || initialTrain < 800) break;
    for (var fold = 0; fold < 5; fold++) {
      final testStart = initialTrain + fold * foldSize;
      final testEnd = fold == 4 ? m15.length : math.min(m15.length, testStart + foldSize);
      if (testEnd - testStart < 100) continue;
      final trainCandles = m15.sublist(0, testStart);
      final trainHours = _hourly(trainCandles);
      Map<String, dynamic>? chosen;
      Map<String, dynamic>? chosenStats;
      Map<String, dynamic>? bestObservedStats;
      var bestObservedNet = double.negativeInfinity;
      var chosenScore = double.negativeInfinity;
      for (final filter in validationFilters) {
        for (final entry in const ['limit', 'confirm']) {
          final rows = _runPass(
            trainCandles, trainHours, entry == 'confirm', costR, 'BE',
            qualityFilter: filter,
            sessionFilter: sessionName,
          );
          final stats = _stats(rows);
          final observedNet = (stats['net_r'] as num?)?.toDouble() ?? double.negativeInfinity;
          if (observedNet > bestObservedNet) {
            bestObservedNet = observedNet;
            bestObservedStats = stats;
          }
          final score = _selectionScore(stats);
          if (score > chosenScore) {
            chosenScore = score;
            chosen = {'filter': filter, 'entry': entry};
            chosenStats = stats;
          }
        }
      }
      final baselineRows = _runPass(
        m15, hours, false, costR, 'BE',
        sessionFilter: sessionName,
        startAt: testStart, entryEnd: testEnd, exitEnd: testEnd,
      );
      if (chosen == null || chosenStats == null) {
        sessionWalkForward.add({
          'session': sessionName,
          'fold': fold + 1,
          'selected': 'Tidak ada kandidat IS yang memenuhi syarat',
          // Tampilkan kandidat IS terbaik yang benar-benar terukur, bukan
          // angka nol yang memberi kesan tidak ada transaksi sama sekali.
          'in_sample': bestObservedStats ?? _stats(<Map<String, dynamic>>[]),
          'out_of_sample': _stats(<Map<String, dynamic>>[]),
          'baseline_out_of_sample': _stats(baselineRows),
          'selection_passed': false,
          'selection_reason': 'Tidak ada kandidat dengan minimal 8 transaksi, Net R positif, dan PF > 1.0',
        });
        continue;
      }
      final selectedRows = _runPass(
        m15, hours, chosen['entry'] == 'confirm', costR, 'BE',
        qualityFilter: chosen['filter'] as String,
        sessionFilter: sessionName,
        startAt: testStart, entryEnd: testEnd, exitEnd: testEnd,
      );
      (wfSessionTrades[sessionName] ??= []).addAll(selectedRows);
      sessionWalkForward.add({
        'session': sessionName,
        'fold': fold + 1,
        'selected': '${_qualityLabels[chosen['filter']]} · ${chosen['entry'] == 'limit' ? 'Limit' : 'Konfirmasi 15M'}',
        'selected_filter': chosen['filter'],
        'selected_entry': chosen['entry'],
        'selection_score': _round(chosenScore, 4),
        'in_sample': chosenStats,
        'out_of_sample': _stats(selectedRows),
        'baseline_out_of_sample': _stats(baselineRows),
        'selection_passed': true,
      });
    }
  }

  for (final filter in validationFilters) {
    for (final entry in const ['limit', 'confirm']) {
      final isRows = _runPass(
        inSampleCandles,
        inSampleHours,
        entry == 'confirm',
        costR,
        'BE',
        qualityFilter: filter,
      );
      final oosRows = _runPass(
        m15,
        hours,
        entry == 'confirm',
        costR,
        'BE',
        qualityFilter: filter,
        startAt: split,
      );
      validationMatrix.add({
        'filter': filter,
        'entry': entry,
        'label': '${_qualityLabels[filter] ?? 'Baseline'} · ${entry == 'limit' ? 'Limit' : 'Konfirmasi 15M'}',
        'in_sample': _stats(isRows),
        'out_of_sample': _stats(oosRows),
        'verdict': _verdict(_stats(oosRows)),
      });
    }
  }

  // Validasi out-of-sample per sesi. Sesi tidak dipilih berdasarkan hasil OOS;
  // seluruh sesi dilaporkan agar tidak terjadi pemilihan pemenang setelah melihat OOS.
  final sessionValidationMatrix = <Map<String, dynamic>>[];
  for (final sessionName in sessionNames) {
    for (final entry in const ['limit', 'confirm']) {
      final isRows = _runPass(
        inSampleCandles, inSampleHours, entry == 'confirm', costR, 'BE',
        sessionFilter: sessionName,
      );
      final oosRows = _runPass(
        m15, hours, entry == 'confirm', costR, 'BE',
        sessionFilter: sessionName,
        startAt: split,
      );
      sessionValidationMatrix.add({
        'session': sessionName,
        'entry': entry,
        'label': '$sessionName · ${entry == 'limit' ? 'Limit' : 'Konfirmasi 15M'}',
        'in_sample': _stats(isRows),
        'out_of_sample': _stats(oosRows),
      });
    }
  }

  // Baseline results shown on the main summary remain limit + TP1/BE/TP2.
  final limitTrades = passes['limit']!['BE']!;

  Map<String, dynamic>? bestQuality;
  for (final r in validationMatrix) {
    if (r['filter'] == 'BASE') continue;
    final isStats = r['in_sample'] as Map<String, dynamic>;
    if ((isStats['total'] as int) < 15) continue;
    if (bestQuality == null ||
        _selectionScore(isStats) > _selectionScore(bestQuality['in_sample'] as Map<String, dynamic>)) {
      bestQuality = r;
    }
  }
  final bestIsStats = bestQuality?['in_sample'] as Map<String, dynamic>?;
  final bestOosStats = bestQuality?['out_of_sample'] as Map<String, dynamic>?;
  final qualityBest = bestQuality != null &&
          _pfValue(bestIsStats?['profit_factor']) > 1.0 &&
          ((bestIsStats?['net_r'] as double?) ?? 0) > 0
      ? '${bestQuality['label']} dipilih dari IS: PF ${bestIsStats?['profit_factor']}, net ${bestIsStats?['net_r']} R (${bestIsStats?['total']} trx). Hasil OOS: PF ${bestOosStats?['profit_factor'] ?? '—'}, net ${bestOosStats?['net_r'] ?? 0} R (${bestOosStats?['total'] ?? 0} trx).'
      : 'Belum ada filter kualitas yang lolos PF > 1 dan net positif dengan minimal 15 transaksi pada in-sample.';

  final all = _stats(limitTrades);
  final ses = _stats(limitTrades.where((x) => x['in_session'] == true).toList());
  final disc = _stats(limitTrades.where((x) => x['discount'] == true).toList());
  final prem = _stats(limitTrades.where((x) => x['discount'] != true).toList());
  final wfAll = _stats(wfTrades);
  final funnel = <String, int>{};
  final sweepAll = _runPass(m15, hours, true, costR, 'BE', sweep: true, funnel: funnel);
  final sweepOos = [for (final f in sweepFolds) ...f];
  final sweepSessions = sweepOos.map((x) => '${x['session']}').toSet();
  final comparison = [
    for (final e in const ['limit', 'confirm'])
      {
        'entry': e,
        'before': _stats(_runPass(m15, hours, e == 'confirm', costR, 'BE', legacy: true)),
        'after': _stats(passes[e]!['BE']!),
        'loss': _lossAnalysis(passes[e]!['BE']!),
      }
  ];
  return {
    'status': 'success',
    'comparison': comparison,
    'sweep': {
      'all': _stats(sweepAll),
      'funnel': {...funnel, 'Jadi transaksi': sweepAll.length},
      'oos': _stats(sweepOos),
      'verdict': _verdict(_stats(sweepOos)),
      'folds': [for (final f in sweepFolds) _stats(f)],
      'sessions': {
        for (final n in sweepSessions)
          n: _stats(sweepOos.where((x) => x['session'] == n).toList())
      },
      'loss': _lossAnalysis(sweepAll),
    },
    'walk_forward_total': wfAll,
    'walk_forward_verdict': _verdict(wfAll),
    'walk_forward_sessions_total': {
      for (final x in wfSessionTrades.entries)
        x.key: {..._stats(x.value), 'verdict': _verdict(_stats(x.value))}
    },
    'pair': pair,
    'strategy': 'Mesin institusional (struktur 1H, FVG/OB, likuiditas); baseline: limit di zona, TP1 50% lalu BE, TP2',
    'interval': '15min',
    'candles_used': m15.length,
    'total_trades': all['total'],
    'wins': all['wins'],
    'losses': all['losses'],
    'breakeven': all['breakeven'],
    'open_trades': all['open_total'],
    'floating_r': all['floating_r'],
    'win_rate': all['win_rate'],
    'profit_factor': all['profit_factor'],
    'net_profit_r': all['net_r'],
    'max_drawdown_r': all['max_dd'],
    'strategy_assessment': (_pfValue(all['profit_factor']) > 1.0 && (all['net_r'] as double) > 0)
        ? 'BELUM TERVERIFIKASI: hasil baseline positif pada sampel ini; perlu uji out-of-sample.'
        : 'BELUM LAYAK: baseline belum menunjukkan profit factor di atas 1 dan net positif.',
    'spread_cost_assumption': '$_costPrice harga',
    'session': ses,
    'by_location': {'discount': disc, 'premium': prem},
    'matrix': matrix,
    'quality_matrix': qualityMatrix,
    'quality_best': qualityBest,
    'validation_split_percent': 70,
    'validation_matrix': validationMatrix,
    'walk_forward_folds': walkForward,
    'walk_forward_folds_expected': 5,
    'session_walk_forward_folds': sessionWalkForward,
    'session_walk_forward_folds_expected': 25,
    'sessions': sessions,
    'session_matrix': sessionMatrix,
    'session_validation_matrix': sessionValidationMatrix,
    'best': 'Walk-forward OOS: ${_verdict(wfAll)} · PF ${wfAll['profit_factor'] ?? '—'} · net ${wfAll['net_r']} R (${wfAll['closed_total']} trx)',
    'trades': limitTrades.length > 100 ? limitTrades.sublist(limitTrades.length - 100) : limitTrades,
    'disclaimer':
        'Backtest historis mesin level institusional, tanpa Gemini dan filter momentum 5M. Filter tunggal, enam kombinasi pasangan, gabungan seluruh filter, dan filter sesi diuji secara terpisah. Validasi kronologis 70/30 dan expanding walk-forward lima fold global dan lima fold terpisah untuk setiap sesi; kandidat sesi dipilih hanya dari transaksi sesi tersebut menggunakan skor gabungan net R, drawdown, PF, dan reliabilitas sampel; OOS memakai data sebelum batas hanya sebagai warm-up dan hanya membuka transaksi setelah batas; seluruh posisi ditutup secara mark-to-market pada candle terakhir fold agar tidak membawa hasil ke fold berikutnya. Setiap metode manajemen juga memiliki jalur transaksi independen. Sweep memakai pivot 2 candle kanan yang telah terkonfirmasi. OB yang sudah dimitigasi dibuang; FVG hanya memakai candle formasi yang sudah selesai dan zona yang belum full-fill. Limit gap memakai open jika lebih baik dan dilewati jika open sudah menembus SL. Eksekusi gap pada stop/target menggunakan open candle; slippage tambahan belum dimodelkan. Biaya per instrumen ${_costPrice} (satuan harga, asumsi), dibagi jarak SL; swap dan slippage variabel belum dihitung. Jam sesi dihitung dari jam lokal Tokyo, London, dan New York; perubahan DST London/New York diperhitungkan dari timestamp UTC. Wajib uji out-of-sample dan forward test.',
  };
}

/// Menjalankan backtest di isolate terpisah. Fungsi top-level ini sengaja hanya
/// menangkap [pair] dan [candles] agar tidak ikut mengirim objek UI ke isolate.
Future<Map<String, dynamic>> runEngineBacktestIsolated(String pair, List<Candle> candles) {
  return Isolate.run(() => runEngineBacktest(pair, candles));
}
