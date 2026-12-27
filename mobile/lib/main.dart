import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'analysis_service.dart';
import 'api_clients.dart';
import 'backtest.dart';
import 'engine_backtest.dart';

void main() => runApp(const ForexAiApp());

const bg = Color(0xFF07131D);
const panel = Color(0xFF102331);
const accent = Color(0xFF45D6C5);
const pairs = supportedPairs;

String _wrPf(dynamic m) => m is Map ? 'Win rate ${m['win_rate']}% · PF ${m['profit_factor'] ?? '—'}' : '—';
String _detail(dynamic m) => m is Map ? '${m['total']} transaksi · Net ${m['net_r']} R · Max DD ${m['max_dd']} R' : '';

String _matrixLines(dynamic matrix, String entry) {
  if (matrix is! List) return '';
  return matrix
      .where((r) => r is Map && r['entry'] == entry)
      .map((r) => '${r['label'].toString().split(' · ').last}: ${r['total']} trx · WR ${r['win_rate']}% · PF ${r['profit_factor'] ?? '—'} · Net ${r['net_r']} R')
      .join('\n');
}


String _qualityLines(dynamic matrix) {
  if (matrix is! List || matrix.isEmpty) return 'Belum ada hasil filter.';
  return matrix
      .where((r) => r is Map)
      .map((r) => '${r['label']}: ${r['total']} trx · WR ${r['win_rate']}% · PF ${r['profit_factor'] ?? '—'} · Net ${r['net_r']} R · DD ${r['max_dd']} R')
      .join('\n');
}

String _validationLines(dynamic matrix) {
  if (matrix is! List || matrix.isEmpty) return 'Belum ada hasil validasi.';
  return matrix.where((r) => r is Map).map((r) {
    final isStats = r['in_sample'] is Map ? r['in_sample'] as Map : const {};
    final oos = r['out_of_sample'] is Map ? r['out_of_sample'] as Map : const {};
    return '${r['label']}\nIS: ${isStats['total'] ?? 0} trx · PF ${isStats['profit_factor'] ?? '—'} · Net ${isStats['net_r'] ?? 0} R · DD ${isStats['max_dd'] ?? 0} R\nOOS: ${oos['total'] ?? 0} trx · PF ${oos['profit_factor'] ?? '—'} · Net ${oos['net_r'] ?? 0} R · DD ${oos['max_dd'] ?? 0} R';
  }).join('\n\n');
}

String _sessionWalkForwardLines(dynamic matrix) {
  if (matrix is! List || matrix.isEmpty) return 'Belum ada hasil walk-forward per sesi.';
  const order = ['ASIA', 'LONDON', 'OVERLAP', 'NY', 'MALAM'];
  final groups = <String>[];
  for (final session in order) {
    final rows = matrix.where((r) => r is Map && r['session'] == session).toList();
    if (rows.isEmpty) continue;
    final lines = rows.map((r) {
      final isStats = r['in_sample'] is Map ? r['in_sample'] as Map : const {};
      final oos = r['out_of_sample'] is Map ? r['out_of_sample'] as Map : const {};
      final baseline = r['baseline_out_of_sample'] is Map ? r['baseline_out_of_sample'] as Map : const {};
      final selected = r['selection_passed'] == true ? '${r['selected']}' : 'Tidak lolos seleksi IS; baseline OOS dilaporkan';
      final reason = r['selection_passed'] == true ? '' : '\nCatatan: kandidat IS terbaik tetap ditampilkan; syarat seleksi minimal 8 trx, Net positif, PF > 1.';
      return 'F${r['fold']}: $selected\nIS kandidat terbaik: ${isStats['total'] ?? 0} trx · PF ${isStats['profit_factor'] ?? '—'} · Net ${isStats['net_r'] ?? 0} R\nOOS terpilih/baseline: ${oos['total'] ?? 0} trx · PF ${oos['profit_factor'] ?? '—'} · Net ${oos['net_r'] ?? 0} R · DD ${oos['max_dd'] ?? 0} R\nOOS baseline: ${baseline['total'] ?? 0} trx · PF ${baseline['profit_factor'] ?? '—'} · Net ${baseline['net_r'] ?? 0} R$reason';
    }).join('\n\n');
    groups.add('$session\n$lines');
  }
  return groups.isEmpty ? 'Belum ada hasil walk-forward per sesi.' : groups.join('\n\n');
}

String _sessionValidationLines(dynamic matrix, String entry) {
  if (matrix is! List || matrix.isEmpty) return 'Belum ada hasil validasi sesi.';
  return matrix.where((r) => r is Map && r['entry'] == entry).map((r) {
    final isStats = r['in_sample'] is Map ? r['in_sample'] as Map : const {};
    final oos = r['out_of_sample'] is Map ? r['out_of_sample'] as Map : const {};
    return '${r['session']}\nIS: ${isStats['total'] ?? 0} trx · WR ${isStats['win_rate'] ?? 0}% · PF ${isStats['profit_factor'] ?? '—'} · Net ${isStats['net_r'] ?? 0} R\nOOS: ${oos['total'] ?? 0} trx · WR ${oos['win_rate'] ?? 0}% · PF ${oos['profit_factor'] ?? '—'} · Net ${oos['net_r'] ?? 0} R';
  }).join('\n\n');
}

String _sessionMatrixLines(dynamic matrix, String entry) {
  if (matrix is! List || matrix.isEmpty) return 'Belum ada matriks sesi.';
  return matrix.where((r) => r is Map && r['entry'] == entry && r['mgmt'] == 'BE').map((r) =>
      '${r['session']}: ${r['total']} trx · WR ${r['win_rate']}% · PF ${r['profit_factor'] ?? '—'} · Net ${r['net_r']} R · DD ${r['max_dd']} R').join('\n');
}

String _sessionLines(dynamic sessions, String entry) {
  final s = sessions is Map ? sessions[entry] : null;
  if (s is! Map) return 'Tidak ada transaksi.';
  // Engine Audit 3E mengembalikan key kanonis tanpa rentang UTC tetap,
  // karena jam sesi London/New York berubah mengikuti daylight saving time.
  const labels = <String, String>{
    'ASIA': 'ASIA (Tokyo)',
    'LONDON': 'LONDON (waktu lokal)',
    'OVERLAP': 'OVERLAP (London + New York)',
    'NY': 'NEW YORK (waktu lokal)',
    'MALAM': 'MALAM (di luar sesi utama)',
  };
  const order = ['ASIA', 'LONDON', 'OVERLAP', 'NY', 'MALAM'];
  final lines = order.where((k) => s[k] is Map).map((k) {
    final m = s[k] as Map;
    return '${labels[k]}: ${m['total']} trx · WR ${m['win_rate']}% · PF ${m['profit_factor'] ?? '—'} · Net ${m['net_r']} R';
  });
  return lines.isEmpty ? 'Tidak ada transaksi.' : lines.join('\n');
}

class ForexAiApp extends StatelessWidget {
  const ForexAiApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Forex AI',
        theme: ThemeData.dark().copyWith(
          scaffoldBackgroundColor: bg,
          colorScheme: ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark),
          cardTheme: CardThemeData(color: panel, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: panel,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        home: const HomePage(),
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;
  String selectedPair = 'XAUUSD';
  bool loading = false;
  String? lastError;
  String settingsStatus = 'Belum disimpan';
  Map<String, dynamic>? analysis;
  Map<String, dynamic>? backtest;
  String backtestInterval = '15min';
  String backtestPair = 'XAUUSD';
  String backtestMethod = 'engine';

  // Nilai tersimpan (dipakai saat memanggil API).
  String geminiKey = '', twelveKey = '', marketauxKey = '';
  String geminiModel = defaultGeminiModel;

  final geminiController = TextEditingController();
  final twelveController = TextEditingController();
  final marketauxController = TextEditingController();
  final modelController = TextEditingController();
  final secureStorage = const FlutterSecureStorage();
  bool showGemini = false, showTwelve = false, showMarketaux = false;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    geminiController.dispose();
    twelveController.dispose();
    marketauxController.dispose();
    modelController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    // Sisa pengaturan backend dari versi lama dihapus.
    await prefs.remove('backend_url');
    await prefs.remove('api_key');
    final gemini = await secureStorage.read(key: 'gemini_api_key') ?? '';
    final twelve = await secureStorage.read(key: 'twelve_data_api_key') ?? '';
    final marketaux = await secureStorage.read(key: 'marketaux_api_key') ?? '';
    final model = prefs.getString('gemini_model') ?? defaultGeminiModel;
    if (!mounted) return;
    setState(() {
      geminiKey = gemini;
      twelveKey = twelve;
      marketauxKey = marketaux;
      geminiModel = model;
      geminiController.text = gemini;
      twelveController.text = twelve;
      marketauxController.text = marketaux;
      modelController.text = model;
      settingsStatus = (gemini.isNotEmpty || twelve.isNotEmpty || marketaux.isNotEmpty) ? 'Tersimpan' : 'Belum disimpan';
    });
  }

  Future<void> _writeKey(String name, String value) async {
    if (value.isEmpty) {
      await secureStorage.delete(key: name);
    } else {
      await secureStorage.write(key: name, value: value);
    }
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final gemini = geminiController.text.trim();
    final twelve = twelveController.text.trim();
    final marketaux = marketauxController.text.trim();
    var model = modelController.text.trim();
    if (model.isEmpty) model = defaultGeminiModel;
    await _writeKey('gemini_api_key', gemini);
    await _writeKey('twelve_data_api_key', twelve);
    await _writeKey('marketaux_api_key', marketaux);
    await prefs.setString('gemini_model', model);
    if (!mounted) return;
    setState(() {
      geminiKey = gemini;
      twelveKey = twelve;
      marketauxKey = marketaux;
      geminiModel = model;
      modelController.text = model;
      settingsStatus = 'Tersimpan';
    });
    _message('API key tersimpan di penyimpanan aman perangkat.');
  }

  Future<void> _runAnalysis() async {
    if (twelveKey.isEmpty || geminiKey.isEmpty) {
      _message('Isi Gemini dan Twelve Data API Key di menu Lainnya terlebih dahulu.');
      setState(() => tab = 4);
      return;
    }
    setState(() {
      loading = true;
      analysis = null;
      lastError = null;
    });
    try {
      final service = AnalysisService(
        twelve: TwelveDataClient(twelveKey),
        gemini: GeminiClient(geminiKey, geminiModel),
        marketaux: MarketauxClient(marketauxKey),
      );
      final result = await service.analyze(selectedPair);
      if (mounted) setState(() => analysis = result);
    } catch (e) {
      _fail('Analisis gagal: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String _short(dynamic s) => s is Map
      ? '${s['closed_total']} trx · kalah ${s['losses']} · PF ${s['profit_factor'] ?? '—'} · net ${s['net_r']} R · DD ${s['max_dd']} R'
      : '—';

  Future<void> _runBacktest() async {
    if (twelveKey.isEmpty) {
      _message('Isi Twelve Data API Key di menu Lainnya terlebih dahulu.');
      setState(() => tab = 4);
      return;
    }
    setState(() {
      loading = true;
      backtest = null;
      lastError = null;
    });
    try {
      final client = TwelveDataClient(twelveKey);
      final Map<String, dynamic> result;
      if (backtestMethod == 'engine') {
        final candles = await client.history15m(toSymbol(backtestPair));
        result = await runEngineBacktestIsolated(backtestPair, candles);
      } else {
        final candles = await client.series(toSymbol(backtestPair), backtestInterval, 1000);
        result = runTechnicalBacktest(backtestPair, backtestInterval, candles);
      }
      if (mounted) setState(() => backtest = result);
    } catch (e) {
      _fail('Backtest gagal: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _fail(String text) {
    if (!mounted) return;
    setState(() => lastError = text);
    _message(text);
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 5)));
  }

  String _value(String key) {
    final value = analysis?[key];
    if (value == null || value.toString().isEmpty) return '—';
    return value.toString();
  }

  List<Widget> _newsCards() {
    if (analysis == null) return [];
    final items = (analysis!['news'] as List?) ?? const [];
    final err = analysis!['news_error']?.toString();
    return [
      const SizedBox(height: 4),
      const Text('BERITA TERKAIT', style: TextStyle(color: accent, fontWeight: FontWeight.bold, fontSize: 12)),
      const SizedBox(height: 8),
      if (items.isEmpty)
        _InfoCard(title: 'BERITA', value: 'Tidak ada berita', subtitle: err ?? 'Marketaux tidak mengembalikan artikel.', valueSize: 15),
      ...items.map<Widget>((n) => _InfoCard(
            title: '${n['source'] ?? ''} · ${n['published_at'] ?? ''}',
            value: '${n['title'] ?? ''}',
            subtitle: n['sentiment'] == null ? 'Sentimen: —' : 'Sentimen: ${n['sentiment']}',
            valueSize: 14,
          )),
    ];
  }

  @override
  Widget build(BuildContext context) {
    const titles = ['Dashboard', 'Analisis', 'Backtest', 'Riwayat', 'Lainnya'];
    final keyCount = [geminiKey, twelveKey, marketauxKey].where((k) => k.isNotEmpty).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('FOREX AI', style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.4)),
        backgroundColor: const Color(0xFF0B1D29),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('AI FOREX ANALYST', style: TextStyle(color: accent, letterSpacing: 2, fontSize: 11, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(titles[tab], style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            if (tab == 0) ...[
              _InfoCard(title: 'PAIR TERPILIH', value: selectedPair, subtitle: 'XAUUSD · USDJPY · EURUSD · GBPUSD'),
              _InfoCard(
                title: 'STATUS API KEY',
                value: '$keyCount dari 3 key terisi',
                subtitle: 'Gemini · Twelve Data · Marketaux — aplikasi memanggil API langsung, tanpa backend',
              ),
              const _InfoCard(title: 'TIMEFRAME', value: '1H · 15M · 5M', subtitle: 'Trend utama, setup, dan entry'),
              _InfoCard(
                title: 'KEPUTUSAN AI',
                value: analysis == null ? '—' : _value('decision'),
                subtitle: analysis == null ? 'Jalankan analisis untuk memperoleh keputusan terbaru' : '${analysis!['pair']} · Confidence ${_value('confidence')}%',
              ),
            ] else if (tab == 1) ...[
              const Text('PILIH INSTRUMEN', style: TextStyle(color: accent, fontWeight: FontWeight.bold, fontSize: 12)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: selectedPair,
                decoration: const InputDecoration(labelText: 'Pair'),
                items: pairs.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
                onChanged: loading
                    ? null
                    : (v) {
                        if (v != null) setState(() { selectedPair = v; analysis = null; lastError = null; });
                      },
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: loading ? null : _runAnalysis,
                  icon: loading ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome),
                  label: Text(loading ? 'Menganalisis...' : 'JALANKAN ANALISIS AI'),
                ),
              ),
              const SizedBox(height: 16),
              if (lastError != null) _InfoCard(title: 'ERROR', value: 'Gagal', subtitle: lastError!, valueSize: 15),
              _InfoCard(title: 'KEPUTUSAN', value: _value('decision'), subtitle: 'Confidence: ${_value('confidence')}%'),
              _InfoCard(title: 'HARGA TERBARU', value: _value('price'), subtitle: selectedPair),
              _InfoCard(title: 'ENTRY ZONE', value: '${_value('entry_zone_low')} – ${_value('entry_zone_high')}', subtitle: analysis?['zone_kind'] == null ? 'Status: ${_value('zone_status')}' : 'Zona ${_value('zone_kind')} · Status: ${_value('zone_status')} · Pasang limit di dalam zona'),
              _InfoCard(title: 'STOP LOSS', value: _value('stop_loss'), subtitle: 'Batas risiko'),
              _InfoCard(title: 'TAKE PROFIT', value: 'TP1: ${_value('take_profit_1')}  |  TP2: ${_value('take_profit_2')}', subtitle: analysis?['rr_tp1'] == null ? 'Risk/Reward: ${_value('risk_reward')}' : 'RR TP1: ${_value('rr_tp1')} · RR TP2: ${_value('rr_tp2')}'),
              _InfoCard(title: 'ALASAN AI', value: _value('reason'), subtitle: 'Penilaian mesin level dan Gemini'),
              if (analysis != null)
                _InfoCard(
                  title: 'STRUKTUR & KONFLUENSI',
                  value: 'Struktur 1H: ${_value('bias')}',
                  subtitle: ((analysis!['plan_notes'] as List?) ?? const []).isEmpty ? 'Tidak ada rencana level untuk kondisi ini.' : ((analysis!['plan_notes'] as List).join('\n')),
                  valueSize: 16,
                ),
              ..._newsCards(),
            ] else if (tab == 2) ...[
              const Text('BACKTEST PER INSTRUMEN', style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: backtestPair,
                decoration: const InputDecoration(labelText: 'Pilih pair'),
                items: pairs.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
                onChanged: loading ? null : (v) { if (v != null) setState(() { backtestPair = v; backtest = null; lastError = null; }); },
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: backtestMethod,
                decoration: const InputDecoration(labelText: 'Metode'),
                items: const [
                  DropdownMenuItem(value: 'engine', child: Text('Mesin institusional (sama dengan analisis)')),
                  DropdownMenuItem(value: 'ema', child: Text('EMA/RSI lama')),
                ],
                onChanged: loading ? null : (v) { if (v != null) setState(() { backtestMethod = v; backtest = null; lastError = null; }); },
              ),
              if (backtestMethod == 'ema') ...[
                const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: backtestInterval,
                decoration: const InputDecoration(labelText: 'Timeframe'),
                items: const [
                  DropdownMenuItem(value: '5min', child: Text('5 Menit')),
                  DropdownMenuItem(value: '15min', child: Text('15 Menit')),
                  DropdownMenuItem(value: '1h', child: Text('1 Jam')),
                ],
                onChanged: loading ? null : (v) { if (v != null) setState(() { backtestInterval = v; backtest = null; lastError = null; }); },
              ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: loading ? null : _runBacktest,
                  icon: loading ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.play_arrow),
                  label: Text(loading ? 'Menghitung...' : 'JALANKAN BACKTEST'),
                ),
              ),
              const SizedBox(height: 12),
              if (lastError != null) _InfoCard(title: 'ERROR', value: 'Gagal', subtitle: lastError!, valueSize: 15),
              if (backtest != null) ...[
                _InfoCard(title: 'PAIR / STRATEGI', value: '${backtest!['pair']}', subtitle: '${backtest!['strategy']}'),
                _InfoCard(title: 'TOTAL TRANSAKSI', value: '${backtest!['total_trades']}', subtitle: 'Candle digunakan: ${backtest!['candles_used']}'),
                _InfoCard(title: 'WIN RATE', value: '${backtest!['win_rate']}%', subtitle: 'Menang: ${backtest!['wins']} · Kalah: ${backtest!['losses']}'),
                _InfoCard(title: 'PROFIT FACTOR', value: '${backtest!['profit_factor'] ?? '—'}', subtitle: 'Net hasil: ${backtest!['net_profit_r']} R'),
                _InfoCard(title: 'MAX DRAWDOWN', value: '${backtest!['max_drawdown_r']} R', subtitle: 'Asumsi biaya: ${backtest!['spread_cost_assumption']} R'),
                if (backtest!['strategy_assessment'] != null)
                  _InfoCard(title: 'EVALUASI STRATEGI', value: '${backtest!['strategy_assessment']}', subtitle: 'Hasil historis bukan jaminan performa live.', valueSize: 14),
                if (backtest!['session'] is Map)
                  _InfoCard(
                    title: 'SESI LONDON/NY (07–20 UTC)',
                    value: 'Win rate ${(backtest!['session'] as Map)['win_rate']}% · PF ${(backtest!['session'] as Map)['profit_factor'] ?? '—'}',
                    subtitle: '${(backtest!['session'] as Map)['total']} transaksi · Net ${(backtest!['session'] as Map)['net_r']} R · Max DD ${(backtest!['session'] as Map)['max_dd']} R',
                    valueSize: 16,
                  ),
                if (backtest!['by_location'] is Map) ...[
                  _InfoCard(title: 'ZONA DISCOUNT', value: _wrPf((backtest!['by_location'] as Map)['discount']), subtitle: _detail((backtest!['by_location'] as Map)['discount']), valueSize: 16),
                  _InfoCard(title: 'ZONA EKUILIBRIUM / PREMIUM', value: _wrPf((backtest!['by_location'] as Map)['premium']), subtitle: _detail((backtest!['by_location'] as Map)['premium']), valueSize: 16),
                ],
                if (backtest!['sweep'] is Map) ...[
                  _InfoCard(title: 'ENTRY SWEEP + CHoCH (TP 1,5R/3R) · OOS 5 FOLD', value: '${backtest!['sweep']['verdict']}', subtitle: 'OOS: ${_short(backtest!['sweep']['oos'])}\nSeluruh data: ${_short(backtest!['sweep']['all'])}\n${(backtest!['sweep']['folds'] as List).asMap().entries.map((e) => 'F${e.key + 1}: ${_short(e.value)}').join('\n')}\n${(backtest!['sweep']['sessions'] as Map).entries.map((e) => '${e.key}: ${_short(e.value)}').join('\n')}', valueSize: 16),
                  _InfoCard(title: 'CORONG SETUP · SWEEP + CHoCH', value: 'Candle dipakai: ${backtest!['candles_used']}', subtitle: (backtest!['sweep']['funnel'] as Map).entries.map((e) => '${e.key}: ${e.value}').join('\n'), valueSize: 14),
                  _InfoCard(title: 'ANALISIS KERUGIAN · SWEEP + CHoCH', value: 'Seluruh data', subtitle: (backtest!['sweep']['loss'] as Map).entries.map((g) => '[${g.key}]\n${(g.value as Map).entries.map((e) => '${e.key}: ${_short(e.value)}').join('\n')}').join('\n'), valueSize: 14),
                ],
                if (backtest!['comparison'] is List) ...[
                  _InfoCard(title: 'WALK-FORWARD GABUNGAN (OOS)', value: '${backtest!['walk_forward_verdict']}', subtitle: _short(backtest!['walk_forward_total']), valueSize: 16),
                  _InfoCard(title: 'WALK-FORWARD OOS PER SESI', value: 'Gabungan 5 fold', subtitle: (backtest!['walk_forward_sessions_total'] as Map).entries.map((e) => '${e.key}: ${(e.value as Map)['verdict']} · ${_short(e.value)}').join('\n'), valueSize: 14),
                  _InfoCard(title: 'DAFTAR STRATEGI (OOS 30%)', value: 'Layak / tolak / sampel kurang', subtitle: (backtest!['validation_matrix'] as List).map((r) => '${r['verdict']} — ${r['label']}: ${_short(r['out_of_sample'])}').join('\n'), valueSize: 13),
                  for (final c in backtest!['comparison'] as List) ...[
                    _InfoCard(title: 'SEBELUM vs SESUDAH · ${c['entry']}', value: 'Baseline TP1/BE/TP2', subtitle: 'Sebelum: ${_short(c['before'])}\nSesudah: ${_short(c['after'])}', valueSize: 14),
                    _InfoCard(title: 'ANALISIS KERUGIAN · ${c['entry']}', value: 'Per kelompok', subtitle: (c['loss'] as Map).entries.map((g) => '[${g.key}]\n${(g.value as Map).entries.map((e) => '${e.key}: ${_short(e.value)}').join('\n')}').join('\n'), valueSize: 14),
                  ],
                ],
                if (backtest!['matrix'] is List) ...[
                  _InfoCard(title: 'HASIL WALK-FORWARD', value: '${backtest!['best']}', subtitle: 'Gabungan 5 fold di luar data seleksi.', valueSize: 14),
                  _InfoCard(title: 'ENTRY: LIMIT DI ZONA', value: 'Perbandingan manajemen posisi', subtitle: _matrixLines(backtest!['matrix'], 'limit'), valueSize: 14),
                  _InfoCard(title: 'ENTRY: KONFIRMASI CANDLE 15M', value: 'Perbandingan manajemen posisi', subtitle: _matrixLines(backtest!['matrix'], 'confirm'), valueSize: 14),
                  _InfoCard(title: 'FILTER KUALITAS ENTRY', value: '${backtest!['quality_best'] ?? 'Belum diuji'}', subtitle: _qualityLines(backtest!['quality_matrix']), valueSize: 14),
                  _InfoCard(title: 'VALIDASI OUT-OF-SAMPLE (70/30)', value: 'Uji data berurutan', subtitle: _validationLines(backtest!['validation_matrix']), valueSize: 13),
                  _InfoCard(title: 'PER SESI · ENTRY LIMIT', value: 'TP1 50% + BE + TP2', subtitle: _sessionLines(backtest!['sessions'], 'limit'), valueSize: 14),
                  _InfoCard(title: 'PER SESI · ENTRY KONFIRMASI', value: 'TP1 50% + BE + TP2', subtitle: _sessionLines(backtest!['sessions'], 'confirm'), valueSize: 14),
                  _InfoCard(title: 'OPTIMASI SESI · ENTRY LIMIT', value: 'Filter sesi + TP1 50% / BE / TP2', subtitle: _sessionMatrixLines(backtest!['session_matrix'], 'limit'), valueSize: 13),
                  _InfoCard(title: 'OPTIMASI SESI · ENTRY KONFIRMASI', value: 'Filter sesi + TP1 50% / BE / TP2', subtitle: _sessionMatrixLines(backtest!['session_matrix'], 'confirm'), valueSize: 13),
                  _InfoCard(title: 'VALIDASI SESI IS/OOS · ENTRY LIMIT', value: '70% data awal / 30% data akhir', subtitle: _sessionValidationLines(backtest!['session_validation_matrix'], 'limit'), valueSize: 12),
                  _InfoCard(title: 'VALIDASI SESI IS/OOS · ENTRY KONFIRMASI', value: '70% data awal / 30% data akhir', subtitle: _sessionValidationLines(backtest!['session_validation_matrix'], 'confirm'), valueSize: 12),
                  _InfoCard(title: 'WALK-FORWARD 5 FOLD · PER SESI', value: 'Seleksi IS dan pengujian OOS terpisah untuk setiap sesi', subtitle: _sessionWalkForwardLines(backtest!['session_walk_forward_folds']), valueSize: 12),
                ],
                _InfoCard(title: 'CATATAN', value: 'Backtest teknikal', subtitle: '${backtest!['disclaimer']}', valueSize: 15),
                const Text('TRANSAKSI TERAKHIR', style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                ...((backtest!['trades'] as List? ?? []).reversed.take(10).map<Widget>((t) => _InfoCard(
                      title: '${t['direction']} · ${t['result']}',
                      value: '${t['r_multiple']} R',
                      subtitle: 'Entry ${t['entry']} → Exit ${t['exit']}',
                    ))),
              ] else ...[
                _InfoCard(title: 'METODE', value: backtestMethod == 'engine' ? 'Mesin institusional' : 'EMA50 / EMA200 + RSI14', subtitle: backtestMethod == 'engine' ? 'Struktur 1H · FVG/OB · likuiditas · TP1 50% lalu BE, TP2 · order limit 12 jam · data 15M hingga 25.000 candle' : 'Entry candle berikutnya · SL 1,5 ATR · TP 2R'),
                const _InfoCard(title: 'PILIHAN INSTRUMEN', value: 'XAUUSD · USDJPY · EURUSD · GBPUSD', subtitle: 'Jalankan backtest satu per satu agar hasil tiap instrumen tidak tercampur. Perhitungan berjalan di HP; data candle diambil langsung dari Twelve Data.'),
                const _InfoCard(title: 'CATATAN', value: 'Technical Backtest dahulu', subtitle: 'AI/Gemini tidak dipanggil untuk candle historis. AI Backtest memerlukan metode historis tersendiri dan pengujian biaya API.', valueSize: 15),
              ],
            ] else if (tab == 3) ...[
              const _InfoCard(title: 'RIWAYAT SINYAL', value: 'Belum tersedia', subtitle: 'Penyimpanan riwayat akan ditambahkan setelah koneksi analisis stabil'),
            ] else ...[
              const Text('API PROVIDER', style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              _providerKeyField(title: 'Gemini API Key', subtitle: 'Mesin analisis dan keputusan AI', controller: geminiController, visible: showGemini, toggle: () => setState(() => showGemini = !showGemini)),
              const SizedBox(height: 10),
              _providerKeyField(title: 'Twelve Data API Key', subtitle: 'Harga dan data candle 5M, 15M, 1H', controller: twelveController, visible: showTwelve, toggle: () => setState(() => showTwelve = !showTwelve)),
              const SizedBox(height: 10),
              _providerKeyField(title: 'Marketaux API Key', subtitle: 'Berita pasar dan sentimen (opsional)', controller: marketauxController, visible: showMarketaux, toggle: () => setState(() => showMarketaux = !showMarketaux)),
              const SizedBox(height: 14),
              const Text('Model Gemini', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              const Text('Ubah hanya jika nama model berganti atau tidak tersedia di akun Anda.', style: TextStyle(color: Colors.white60, fontSize: 12)),
              const SizedBox(height: 6),
              TextField(controller: modelController, autocorrect: false, decoration: const InputDecoration(hintText: defaultGeminiModel)),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(onPressed: loading ? null : _saveSettings, icon: const Icon(Icons.save), label: const Text('SIMPAN PENGATURAN')),
              ),
              const SizedBox(height: 10),
              _InfoCard(title: 'STATUS PENGATURAN', value: settingsStatus, subtitle: 'Gemini, Twelve Data, dan Marketaux key disimpan menggunakan Android secure storage.'),
              const _InfoCard(title: 'MODE', value: 'Tanpa backend', subtitle: 'Analisis, berita, dan backtest berjalan langsung dari aplikasi. Tidak ada URL server atau Render yang perlu diatur.', valueSize: 16),
              const _InfoCard(title: 'BATAS REQUEST', value: 'Perhatikan kuota API', subtitle: 'Satu analisis memakai 4 request Twelve Data (hingga 300 candle per timeframe) dan 1 request Marketaux. Satu backtest mesin institusional memakai sekitar 5 request Twelve Data dengan jeda antar request. Periksa batas paket masing-masing provider.', valueSize: 16),
              const _InfoCard(title: 'NOTIFIKASI', value: 'Telegram tidak aktif', subtitle: 'Notifikasi Telegram dijalankan oleh backend lama dan tidak termasuk di v5.', valueSize: 16),
            ],
            const SizedBox(height: 12),
            const Text('Forex AI • Data diambil langsung dari Twelve Data, Marketaux, dan Gemini.', style: TextStyle(color: Colors.white60, fontSize: 12)),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF0B1D29),
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.candlestick_chart), label: 'Analisis'),
          NavigationDestination(icon: Icon(Icons.query_stats), label: 'Backtest'),
          NavigationDestination(icon: Icon(Icons.history), label: 'Riwayat'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Lainnya'),
        ],
      ),
    );
  }
}

Widget _providerKeyField({
  required String title,
  required String subtitle,
  required TextEditingController controller,
  required bool visible,
  required VoidCallback toggle,
}) =>
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(subtitle, style: const TextStyle(color: Colors.white60, fontSize: 12)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: !visible,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            hintText: 'Masukkan $title',
            suffixIcon: IconButton(icon: Icon(visible ? Icons.visibility_off : Icons.visibility), onPressed: toggle),
          ),
        ),
      ],
    );

class _InfoCard extends StatelessWidget {
  final String title, value, subtitle;
  final double valueSize;
  const _InfoCard({required this.title, required this.value, required this.subtitle, this.valueSize = 19});
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1)),
            const SizedBox(height: 8),
            Text(value, style: TextStyle(fontSize: valueSize, fontWeight: FontWeight.bold)),
            const SizedBox(height: 5),
            Text(subtitle, style: const TextStyle(color: Colors.white60, fontSize: 12)),
          ]),
        ),
      );
}
