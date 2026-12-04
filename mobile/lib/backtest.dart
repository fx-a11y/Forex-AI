import 'api_clients.dart' show ApiException;
import 'indicators.dart';

class _Row {
  final Candle c;
  final double ema50, ema200, rsi, atr;
  const _Row(this.c, this.ema50, this.ema200, this.rsi, this.atr);
}

double _round(double v, int d) => double.parse(v.toStringAsFixed(d));

/// Backtest EMA50/EMA200 + RSI14, entry di open candle berikutnya,
/// SL 1,5 ATR, TP 2R. Jika SL dan TP tersentuh pada candle yang sama, SL dihitung.
/// [raw] urut dari lama ke terbaru. Hasil dalam satuan R.
Map<String, dynamic> runTechnicalBacktest(
  String pair,
  String interval,
  List<Candle> raw, {
  double spread = 0.0,
}) {
  if (raw.length < 230) {
    throw ApiException('Data candle hanya ${raw.length}. Minimal 230 candle diperlukan.');
  }
  final close = raw.map((c) => c.close).toList();
  final e50 = ema(close, 50);
  final e200 = ema(close, 200);
  final rsi = rsiSeries(close, zeroLossIsNaN: true);
  final atr = atrSeries(raw);

  final rows = <_Row>[];
  for (var i = 0; i < raw.length; i++) {
    if (rsi[i].isNaN || atr[i].isNaN) continue;
    rows.add(_Row(raw[i], e50[i], e200[i], rsi[i], atr[i]));
  }

  final sp = spread < 0 ? 0.0 : spread;
  final trades = <Map<String, dynamic>>[];
  var i = 1;
  while (i < rows.length - 1) {
    final r = rows[i];
    String? side;
    if (r.ema50 > r.ema200 && r.rsi >= 50 && r.rsi <= 68 && r.c.close > r.ema50) {
      side = 'BUY';
    } else if (r.ema50 < r.ema200 && r.rsi >= 32 && r.rsi <= 50 && r.c.close < r.ema50) {
      side = 'SELL';
    }
    if (side == null || r.atr <= 0) {
      i++;
      continue;
    }
    final isBuy = side == 'BUY';
    final eb = rows[i + 1];
    final entry = eb.c.open + (isBuy ? sp / 2 : -sp / 2);
    final risk = r.atr * 1.5;
    final sl = isBuy ? entry - risk : entry + risk;
    final tp = isBuy ? entry + 2 * risk : entry - 2 * risk;

    var exitPrice = rows.last.c.close;
    var reason = 'END_OF_DATA';
    var exitIdx = rows.length - 1;
    for (var j = i + 1; j < rows.length; j++) {
      final b = rows[j].c;
      final hitSl = isBuy ? b.low <= sl : b.high >= sl;
      final hitTp = isBuy ? b.high >= tp : b.low <= tp;
      if (hitSl) {
        exitPrice = sl;
        reason = 'SL';
        exitIdx = j;
        break;
      }
      if (hitTp) {
        exitPrice = tp;
        reason = 'TP';
        exitIdx = j;
        break;
      }
    }
    final pnl = isBuy ? exitPrice - entry : entry - exitPrice;
    trades.add({
      'direction': side,
      'entry': _round(entry, 6),
      'exit': _round(exitPrice, 6),
      'stop_loss': _round(sl, 6),
      'take_profit': _round(tp, 6),
      'result': reason,
      'r_multiple': _round((pnl - sp) / risk, 3),
      'entry_time': eb.c.time,
      'exit_time': rows[exitIdx].c.time,
    });
    i = exitIdx + 1;
  }

  var wins = 0;
  var grossProfit = 0.0;
  var grossLoss = 0.0;
  var equity = 0.0;
  var peak = 0.0;
  var maxDd = 0.0;
  for (final t in trades) {
    final r = t['r_multiple'] as double;
    if (r > 0) {
      wins++;
      grossProfit += r;
    } else if (r < 0) {
      grossLoss += -r;
    }
    equity += r;
    if (equity > peak) peak = equity;
    if (peak - equity > maxDd) maxDd = peak - equity;
  }

  dynamic profitFactor;
  if (grossLoss > 0) {
    profitFactor = _round(grossProfit / grossLoss, 3);
  } else if (grossProfit > 0) {
    profitFactor = 'Infinity';
  }

  return {
    'status': 'success',
    'pair': pair,
    'strategy': 'EMA50/EMA200 + RSI14; SL 1.5 ATR; TP 2R',
    'interval': interval,
    'candles_used': rows.length,
    'total_trades': trades.length,
    'wins': wins,
    'losses': trades.length - wins,
    'win_rate': trades.isEmpty ? 0 : _round(wins / trades.length * 100, 2),
    'profit_factor': profitFactor,
    'net_profit_r': _round(equity, 3),
    'max_drawdown_r': _round(maxDd, 3),
    'spread_cost_assumption': sp,
    'trades': trades.length > 100 ? trades.sublist(trades.length - 100) : trades,
    'disclaimer':
        'Backtest teknikal historis, bukan hasil AI/Gemini. Belum memasukkan komisi, swap, slippage variabel, dan kualitas eksekusi broker.',
  };
}
