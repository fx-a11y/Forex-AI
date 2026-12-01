import 'package:flutter/material.dart';

void main() => runApp(const ForexAiApp());

class ForexAiApp extends StatelessWidget {
  const ForexAiApp({super.key});

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF07131D);
    const panel = Color(0xFF102331);
    const accent = Color(0xFF45D6C5);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Forex AI',
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: bg,
        colorScheme: ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark),
        cardTheme: CardThemeData(color: panel, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;
  final pages = const ['Dashboard', 'Analisis', 'Backtest', 'Riwayat', 'Pengaturan'];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('FOREX AI', style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.4)), backgroundColor: const Color(0xFF0B1D29)),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('AI FOREX ANALYST', style: TextStyle(color: Color(0xFF45D6C5), letterSpacing: 2, fontSize: 11, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text(pages[tab], style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
        const SizedBox(height: 16),
        if (tab == 0) ...[
          const _InfoCard(title: 'PAIR AKTIF', value: 'XAUUSD', subtitle: 'Fondasi strategi dari bot Telegram lama'),
          const _InfoCard(title: 'STATUS ANALISIS', value: 'BELUM TERHUBUNG', subtitle: 'Menunggu API backend Forex AI'),
          const _InfoCard(title: 'TIMEFRAME', value: '1H · 15M · 5M', subtitle: 'Trend utama, setup, dan entry'),
          const _InfoCard(title: 'KEPUTUSAN AI', value: '—', subtitle: 'BUY / SELL / NO TRADE / PAUSE'),
        ] else if (tab == 1) ...[
          const _InfoCard(title: 'ANALISIS XAUUSD', value: 'Menunggu koneksi', subtitle: 'EMA, RSI, MACD, ATR, support/resistance'),
          const _InfoCard(title: 'RENCANA TRANSAKSI', value: '—', subtitle: 'Entry zone · Stop Loss · TP1 · TP2 · Risk/Reward'),
        ] else if (tab == 2) ...[
          const _InfoCard(title: 'BACKTEST', value: 'Belum tersedia', subtitle: 'Akan menguji strategi yang sama dengan bot live'),
          const _InfoCard(title: 'METRIK', value: '—', subtitle: 'Win rate · Profit factor · Max drawdown · Total trade'),
        ] else if (tab == 3) ...[
          const _InfoCard(title: 'RIWAYAT SINYAL', value: 'Belum ada data', subtitle: 'Akan tampil setelah backend dan penyimpanan terhubung'),
        ] else ...[
          const _InfoCard(title: 'KONEKSI BACKEND', value: 'Belum dikonfigurasi', subtitle: 'Alamat API akan diatur setelah backend siap'),
          const _InfoCard(title: 'NOTIFIKASI', value: 'Tahap berikutnya', subtitle: 'Telegram tetap dipertahankan sebagai kanal notifikasi'),
        ],
        const SizedBox(height: 12),
        const Text('Versi awal tampilan. Data live dan backtest belum diaktifkan.', style: TextStyle(color: Colors.white60, fontSize: 12)),
      ])),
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

class _InfoCard extends StatelessWidget {
  final String title, value, subtitle;
  const _InfoCard({required this.title, required this.value, required this.subtitle});
  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(color: Color(0xFF45D6C5), fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1)),
      const SizedBox(height: 8), Text(value, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
      const SizedBox(height: 5), Text(subtitle, style: const TextStyle(color: Colors.white60, fontSize: 12)),
    ])),
  );
}
