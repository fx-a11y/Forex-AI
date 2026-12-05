import 'dart:isolate';
import 'dart:math' as math;
import 'api_clients.dart' show ApiException;
import 'indicators.dart';
import 'levels.dart';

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

bool _inSession(String time) {
  if (time.length < 13) return false;
  final hr = int.tryParse(time.substring(11, 13));
  return hr != null && hr >= 7 && hr < 20; // London + New York (UTC)
}

Map<String, dynamic> _stats(List<Map<String, dynamic>> trades) {
  var wins = 0;
  var gp = 0.0, gl = 0.0, eq = 0.0, peak = 0.0, dd = 0.0;
  for (final t in trades) {
    final r = t['r_multiple'] as double;
    if (r > 0) {
      wins++;
      gp += r;
    } else if (r < 0) {
      gl += -r;
    }
    eq += r;
    if (eq > peak) peak = eq;
    if (peak - eq > dd) dd = peak - eq;
  }
  dynamic pf;
  if (gl > 0) {
    pf = _round(gp / gl, 3);
  } else if (gp > 0) {
    pf = 'Infinity';
  }
  return {
    'total': trades.length,
    'wins': wins,
    'win_rate': trades.isEmpty ? 0 : _round(wins / trades.length * 100, 2),
    'profit_factor': pf,
    'net_r': _round(eq, 3),
    'max_dd': _round(dd, 3),
  };
}

/// Backtest mesin level institusional pada candle 15M ([m15] lama ke baru).
/// Candle 1H dibentuk dari 15M. Order limit di tengah zona (berlaku 12 jam),
/// SL awal, 50% posisi ditutup di TP1 lalu SL ke breakeven, sisanya ke TP2.
/// Jika SL dan target tersentuh pada candle yang sama, SL dihitung lebih dulu.
/// Gemini dan filter momentum 5M tidak ikut (tidak tersedia untuk data historis).
Map<String, dynamic> runEngineBacktest(String pair, List<Candle> m15, {double costR = 0.05}) {
  if (m15.length < 800) {
    throw ApiException('Data 15M hanya ${m15.length} candle; minimal 800 diperlukan.');
  }
  final hours = _hourly(m15);
  final trades = <Map<String, dynamic>>[];
  var hp = 0;
  var t = 400;
  while (t < m15.length - 20) {
    while (hp < hours.length && hours[hp].endIdx <= t) {
      hp++;
    }
    if (hp < 100) {
      t += 2;
      continue;
    }
    final h1w = <Candle>[for (var k = math.max(0, hp - 300); k < hp; k++) hours[k].bar];
    final m15w = m15.sublist(t - 299, t + 1);
    final dir = decideDirection(structureBias(h1w), emaTrend(h1w), emaTrend(m15w));
    if (dir == null) {
      t += 2;
      continue;
    }
    final plan = buildPlan(dir, m15w, h1w, m15[t].close).plan;
    if (plan == null) {
      t += 2;
      continue;
    }

    final isBuy = plan.direction == 'BUY';
    final mid = (plan.entryLow + plan.entryHigh) / 2;
    final risk = isBuy ? mid - plan.stopLoss : plan.stopLoss - mid;
    if (risk <= 0) {
      t += 2;
      continue;
    }

    // Tunggu harga menyentuh titik entry (maksimal 48 candle 15M = 12 jam).
    var fillIdx = -1;
    final expire = math.min(m15.length - 1, t + 48);
    for (var j = t + 1; j <= expire; j++) {
      final b = m15[j];
      if (isBuy ? b.low <= mid : b.high >= mid) {
        fillIdx = j;
        break;
      }
      final missed = isBuy ? b.high >= plan.tp1 : b.low <= plan.tp1;
      if (missed) break;
    }
    if (fillIdx < 0) {
      t += 2;
      continue;
    }

    var sl = plan.stopLoss;
    var tp1Hit = false;
    var rTotal = 0.0;
    var result = 'END_OF_DATA';
    var exitIdx = m15.length - 1;
    var closed = false;
    for (var j = fillIdx; j < m15.length; j++) {
      final b = m15[j];
      if (isBuy ? b.low <= sl : b.high >= sl) {
        rTotal = tp1Hit ? 0.5 * plan.rr1 : -1.0;
        result = tp1Hit ? 'TP1+BE' : 'SL';
        exitIdx = j;
        closed = true;
        break;
      }
      if (j == fillIdx) continue; // candle isi: hanya SL yang diperiksa
      if (!tp1Hit) {
        if (isBuy ? b.high >= plan.tp1 : b.low <= plan.tp1) {
          tp1Hit = true;
          sl = mid;
          if (isBuy ? b.low <= mid : b.high >= mid) {
            rTotal = 0.5 * plan.rr1;
            result = 'TP1+BE';
            exitIdx = j;
            closed = true;
            break;
          }
        }
      } else if (isBuy ? b.high >= plan.tp2 : b.low <= plan.tp2) {
        rTotal = 0.5 * plan.rr1 + 0.5 * plan.rr2;
        result = 'TP2';
        exitIdx = j;
        closed = true;
        break;
      }
    }
    if (!closed) {
      final last = m15.last.close;
      final open = (isBuy ? last - mid : mid - last) / risk;
      rTotal = tp1Hit ? 0.5 * plan.rr1 + 0.5 * open : open;
    }
    rTotal -= costR;

    trades.add({
      'direction': plan.direction,
      'entry': _round(mid, 5),
      'stop_loss': _round(plan.stopLoss, 5),
      'take_profit': _round(plan.tp1, 5),
      'result': '$result · ${plan.zoneKind}',
      'r_multiple': _round(rTotal, 3),
      'entry_time': m15[fillIdx].time,
      'exit_time': m15[exitIdx].time,
      'in_session': _inSession(m15[fillIdx].time),
      'discount': plan.discount,
    });
    t = math.max(exitIdx + 1, t + 2);
  }

  final all = _stats(trades);
  final ses = _stats(trades.where((x) => x['in_session'] == true).toList());
  final disc = _stats(trades.where((x) => x['discount'] == true).toList());
  final prem = _stats(trades.where((x) => x['discount'] != true).toList());
  return {
    'status': 'success',
    'pair': pair,
    'strategy': 'Mesin institusional (struktur 1H, FVG/OB, likuiditas); TP1 50% lalu BE, TP2',
    'interval': '15min',
    'candles_used': m15.length,
    'total_trades': all['total'],
    'wins': all['wins'],
    'losses': (all['total'] as int) - (all['wins'] as int),
    'win_rate': all['win_rate'],
    'profit_factor': all['profit_factor'],
    'net_profit_r': all['net_r'],
    'max_drawdown_r': all['max_dd'],
    'spread_cost_assumption': costR,
    'session': ses,
    'by_location': {'discount': disc, 'premium': prem},
    'trades': trades.length > 100 ? trades.sublist(trades.length - 100) : trades,
    'disclaimer':
        'Backtest teknikal historis atas mesin level institusional, tanpa Gemini dan tanpa filter momentum 5M. Biaya diasumsikan ${costR.toStringAsFixed(2)} R per transaksi; belum memasukkan swap dan slippage variabel.',
  };
}

/// Menjalankan backtest di isolate terpisah. Fungsi top-level ini sengaja hanya
/// menangkap [pair] dan [candles] agar tidak ikut mengirim objek UI ke isolate.
Future<Map<String, dynamic>> runEngineBacktestIsolated(String pair, List<Candle> candles) {
  return Isolate.run(() => runEngineBacktest(pair, candles));
}
