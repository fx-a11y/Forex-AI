import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

void main() => runApp(const ForexAiApp());

const bg = Color(0xFF07131D);
const panel = Color(0xFF102331);
const accent = Color(0xFF45D6C5);
const pairs = <String>['XAUUSD', 'USDJPY', 'EURUSD', 'GBPUSD'];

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
            filled: true, fillColor: panel,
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
  String backendUrl = '';
  String apiKey = '';
  bool loading = false;
  String connectionStatus = 'Belum diuji';
  Map<String, dynamic>? analysis;
  Map<String, dynamic>? backtest;
  String backtestInterval = '15min';
  String backtestPair = 'XAUUSD';
  final urlController = TextEditingController();
  final keyController = TextEditingController();
  final geminiController = TextEditingController();
  final twelveController = TextEditingController();
  final marketauxController = TextEditingController();
  final secureStorage = const FlutterSecureStorage();
  bool showGemini = false, showTwelve = false, showMarketaux = false;

  @override
  void initState() { super.initState(); _loadSettings(); }
  @override
  void dispose() { urlController.dispose(); keyController.dispose(); geminiController.dispose(); twelveController.dispose(); marketauxController.dispose(); super.dispose(); }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final gemini = await secureStorage.read(key: 'gemini_api_key') ?? '';
    final twelve = await secureStorage.read(key: 'twelve_data_api_key') ?? '';
    final marketaux = await secureStorage.read(key: 'marketaux_api_key') ?? '';
    setState(() {
      backendUrl = prefs.getString('backend_url') ?? '';
      apiKey = prefs.getString('api_key') ?? '';
      urlController.text = backendUrl;
      keyController.text = apiKey;
      geminiController.text = gemini;
      twelveController.text = twelve;
      marketauxController.text = marketaux;
    });
  }

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (apiKey.isNotEmpty) 'X-API-KEY': apiKey,
  };

  String get _baseUrl => backendUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    backendUrl = urlController.text.trim().replaceAll(RegExp(r'/+$'), '');
    apiKey = keyController.text.trim();
    await prefs.setString('backend_url', backendUrl);
    await prefs.setString('api_key', apiKey);
    await secureStorage.write(key: 'gemini_api_key', value: geminiController.text.trim());
    await secureStorage.write(key: 'twelve_data_api_key', value: twelveController.text.trim());
    await secureStorage.write(key: 'marketaux_api_key', value: marketauxController.text.trim());
    if (mounted) setState(() => connectionStatus = 'Pengaturan tersimpan');
    _message('Pengaturan backend tersimpan di perangkat.');
  }

  Future<void> _testConnection() async {
    await _saveSettings();
    if (_baseUrl.isEmpty) { _message('Isi URL backend terlebih dahulu.'); return; }
    setState(() { loading = true; connectionStatus = 'Menghubungkan...'; });
    try {
      final response = await http.get(Uri.parse('$_baseUrl/api/health'), headers: _headers).timeout(const Duration(seconds: 20));
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['status'] == 'ok') {
        setState(() => connectionStatus = 'Terhubung');
      } else {
        setState(() => connectionStatus = 'Gagal: ${data['message'] ?? response.statusCode}');
      }
    } catch (e) {
      setState(() => connectionStatus = 'Tidak terhubung: periksa URL/backend');
    } finally { if (mounted) setState(() => loading = false); }
  }

  Future<void> _runAnalysis() async {
    if (_baseUrl.isEmpty) { _message('Atur URL backend di menu Lainnya terlebih dahulu.'); setState(() => tab = 4); return; }
    setState(() { loading = true; analysis = null; });
    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/api/analyze'), headers: _headers,
        body: jsonEncode({'pair': selectedPair}),
      ).timeout(const Duration(seconds: 90));
      final decoded = jsonDecode(response.body);
      if (response.statusCode == 200 && decoded['status'] == 'success') {
        setState(() => analysis = Map<String, dynamic>.from(decoded));
      } else {
        _message(decoded['message']?.toString() ?? 'Analisis gagal. Kode ${response.statusCode}');
      }
    } catch (e) {
      _message('Gagal meminta analisis. Periksa koneksi dan log backend.');
    } finally { if (mounted) setState(() => loading = false); }
  }

  Future<void> _runBacktest() async {
    if (_baseUrl.isEmpty) { _message('Atur URL backend di menu Lainnya terlebih dahulu.'); setState(() => tab = 4); return; }
    setState(() { loading = true; backtest = null; });
    try {
      final response = await http.post(Uri.parse('$_baseUrl/api/backtest'), headers: _headers,
        body: jsonEncode({'pair': backtestPair, 'interval': backtestInterval, 'outputsize': 1000, 'spread': 0.0}),
      ).timeout(const Duration(seconds: 90));
      final decoded = jsonDecode(response.body);
      if (response.statusCode == 200 && decoded['status'] == 'success') {
        setState(() => backtest = Map<String, dynamic>.from(decoded));
      } else { _message(decoded['message']?.toString() ?? 'Backtest gagal (${response.statusCode})'); }
    } catch (e) { _message('Backtest gagal. Periksa koneksi backend dan log hosting.'); }
    finally { if (mounted) setState(() => loading = false); }
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  String _value(String key) {
    final value = analysis?[key];
    if (value == null || value.toString().isEmpty) return '—';
    return value.toString();
  }

  @override
  Widget build(BuildContext context) {
    const titles = ['Dashboard', 'Analisis', 'Backtest', 'Riwayat', 'Lainnya'];
    return Scaffold(
      appBar: AppBar(title: const Text('FOREX AI', style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.4)), backgroundColor: const Color(0xFF0B1D29)),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('AI FOREX ANALYST', style: TextStyle(color: accent, letterSpacing: 2, fontSize: 11, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text(titles[tab], style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
        const SizedBox(height: 16),
        if (tab == 0) ...[
          _InfoCard(title: 'PAIR TERPILIH', value: selectedPair, subtitle: 'XAUUSD · USDJPY · EURUSD · GBPUSD'),
          _InfoCard(title: 'STATUS BACKEND', value: connectionStatus, subtitle: 'Alamat backend diatur melalui menu Lainnya'),
          const _InfoCard(title: 'TIMEFRAME', value: '1H · 15M · 5M', subtitle: 'Trend utama, setup, dan entry'),
          const _InfoCard(title: 'KEPUTUSAN AI', value: '—', subtitle: 'Jalankan analisis untuk memperoleh keputusan terbaru'),
        ] else if (tab == 1) ...[
          const Text('PILIH INSTRUMEN', style: TextStyle(color: accent, fontWeight: FontWeight.bold, fontSize: 12)),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(value: selectedPair, decoration: const InputDecoration(labelText: 'Pair'), items: pairs.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(), onChanged: loading ? null : (v) { if (v != null) setState(() { selectedPair = v; analysis = null; }); }),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: loading ? null : _runAnalysis, icon: loading ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome), label: Text(loading ? 'Menganalisis...' : 'JALANKAN ANALISIS AI'))),
          const SizedBox(height: 16),
          _InfoCard(title: 'KEPUTUSAN', value: _value('decision'), subtitle: 'Confidence: ${_value('confidence')}%'),
          _InfoCard(title: 'HARGA TERBARU', value: _value('price'), subtitle: selectedPair),
          _InfoCard(title: 'ENTRY ZONE', value: '${_value('entry_zone_low')} – ${_value('entry_zone_high')}', subtitle: 'Area rencana masuk'),
          _InfoCard(title: 'STOP LOSS', value: _value('stop_loss'), subtitle: 'Batas risiko'),
          _InfoCard(title: 'TAKE PROFIT', value: 'TP1: ${_value('take_profit_1')}  |  TP2: ${_value('take_profit_2')}', subtitle: 'Risk/Reward: ${_value('risk_reward')}'),
          _InfoCard(title: 'ALASAN AI', value: _value('reason'), subtitle: 'Hasil analisis backend'),
        ] else if (tab == 2) ...[
          const Text('BACKTEST PER INSTRUMEN', style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(value: backtestPair, decoration: const InputDecoration(labelText: 'Pilih pair'), items: pairs.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(), onChanged: loading ? null : (v) { if (v != null) setState(() { backtestPair = v; backtest = null; }); }),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(value: backtestInterval, decoration: const InputDecoration(labelText: 'Timeframe'), items: const [DropdownMenuItem(value: '5min', child: Text('5 Menit')), DropdownMenuItem(value: '15min', child: Text('15 Menit')), DropdownMenuItem(value: '1h', child: Text('1 Jam'))], onChanged: loading ? null : (v) { if (v != null) setState(() { backtestInterval = v; backtest = null; }); }),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: loading ? null : _runBacktest, icon: loading ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.play_arrow), label: Text(loading ? 'Menghitung...' : 'JALANKAN BACKTEST'))),
          if (backtest != null) ...[
            _InfoCard(title: 'PAIR / STRATEGI', value: '${backtest!['pair']}', subtitle: '${backtest!['strategy']}'),
            _InfoCard(title: 'TOTAL TRANSAKSI', value: '${backtest!['total_trades']}', subtitle: 'Candle digunakan: ${backtest!['candles_used']}'),
            _InfoCard(title: 'WIN RATE', value: '${backtest!['win_rate']}%', subtitle: 'Menang: ${backtest!['wins']} · Kalah: ${backtest!['losses']}'),
            _InfoCard(title: 'PROFIT FACTOR', value: '${backtest!['profit_factor'] ?? '—'}', subtitle: 'Net hasil: ${backtest!['net_profit_r']} R'),
            _InfoCard(title: 'MAX DRAWDOWN', value: '${backtest!['max_drawdown_r']} R', subtitle: 'Asumsi spread: ${backtest!['spread_cost_assumption']}'),
            _InfoCard(title: 'CATATAN', value: 'Backtest teknikal', subtitle: '${backtest!['disclaimer']}'),
            const Text('TRANSAKSI TERAKHIR', style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
            ...((backtest!['trades'] as List? ?? []).reversed.take(10).map((t) => _InfoCard(title: '${t['direction']} · ${t['result']}', value: '${t['r_multiple']} R', subtitle: 'Entry ${t['entry']} → Exit ${t['exit']}'))),
          ] else ...[
            const _InfoCard(title: 'METODE', value: 'EMA50 / EMA200 + RSI14', subtitle: 'Entry candle berikutnya · SL 1,5 ATR · TP 2R'),
            const _InfoCard(title: 'PILIHAN INSTRUMEN', value: 'XAUUSD · USDJPY · EURUSD · GBPUSD', subtitle: 'Jalankan backtest satu per satu agar hasil tiap instrumen tidak tercampur.'),
            const _InfoCard(title: 'CATATAN', value: 'Technical Backtest dahulu', subtitle: 'AI/Gemini tidak dipanggil untuk candle historis. AI Backtest memerlukan metode historis tersendiri dan pengujian biaya API.'),
          ],
        ] else if (tab == 3) ...[
          const _InfoCard(title: 'RIWAYAT SINYAL', value: 'Belum tersedia', subtitle: 'Penyimpanan riwayat akan ditambahkan setelah koneksi analisis stabil'),
        ] else ...[
          const Text('KONEKSI BACKEND', style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          TextField(controller: urlController, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'URL backend', hintText: 'https://alamat-backend-kamu')),
          const SizedBox(height: 10),
          TextField(controller: keyController, obscureText: true, decoration: const InputDecoration(labelText: 'API Access Key (opsional)')),
          const SizedBox(height: 10),
          SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: loading ? null : _testConnection, icon: const Icon(Icons.link), label: const Text('UJI KONEKSI BACKEND'))),
          const SizedBox(height: 18),
          const Text('API PROVIDER', style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          _providerKeyField(title: 'Gemini API Key', subtitle: 'Mesin analisis dan keputusan AI', controller: geminiController, visible: showGemini, toggle: () => setState(() => showGemini = !showGemini)),
          const SizedBox(height: 10),
          _providerKeyField(title: 'Twelve Data API Key', subtitle: 'Harga dan data candle 5M, 15M, 1H', controller: twelveController, visible: showTwelve, toggle: () => setState(() => showTwelve = !showTwelve)),
          const SizedBox(height: 10),
          _providerKeyField(title: 'Marketaux API Key', subtitle: 'Berita pasar dan sentimen', controller: marketauxController, visible: showMarketaux, toggle: () => setState(() => showMarketaux = !showMarketaux)),
          const SizedBox(height: 14),
          SizedBox(width: double.infinity, child: OutlinedButton.icon(onPressed: loading ? null : _saveSettings, icon: const Icon(Icons.save), label: const Text('SIMPAN SEMUA API KEY'))),
          const SizedBox(height: 10),
          const _InfoCard(title: 'PENYIMPANAN', value: 'Penyimpanan aman perangkat', subtitle: 'Ketiga key disimpan menggunakan Android secure storage, bukan SharedPreferences.'),
          const _InfoCard(title: 'PENTING UNTUK BACKEND', value: 'Atur juga di hosting', subtitle: 'Salin key ke Environment Variables backend: GEMINI_API_KEY, TWELVE_DATA_API_KEY, dan MARKETAUX_API_KEY. Key di perangkat belum otomatis dikirim ke backend.'),
          const _InfoCard(title: 'STATUS KONEKSI', value: connectionStatus, subtitle: 'Backend API /api/health'),
          const _InfoCard(title: 'NOTIFIKASI', value: 'Telegram dipertahankan', subtitle: 'Integrasi notifikasi aplikasi akan dikerjakan berikutnya.'),
        ],
        const SizedBox(height: 12),
        const Text('Forex AI • Data analisis berasal dari backend yang kamu konfigurasi.', style: TextStyle(color: Colors.white60, fontSize: 12)),
      ])),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF0B1D29), selectedIndex: tab,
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

Widget _providerKeyField({required String title, required String subtitle, required TextEditingController controller, required bool visible, required VoidCallback toggle}) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
    const SizedBox(height: 4),
    Text(subtitle, style: const TextStyle(color: Colors.white60, fontSize: 12)),
    const SizedBox(height: 6),
    TextField(controller: controller, obscureText: !visible, decoration: InputDecoration(hintText: 'Masukkan $title', suffixIcon: IconButton(icon: Icon(visible ? Icons.visibility_off : Icons.visibility), onPressed: toggle))),
  ],
);

class _InfoCard extends StatelessWidget {
  final String title, value, subtitle;
  const _InfoCard({required this.title, required this.value, required this.subtitle});
  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1)),
      const SizedBox(height: 8), Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
      const SizedBox(height: 5), Text(subtitle, style: const TextStyle(color: Colors.white60, fontSize: 12)),
    ])),
  );
}
