# Forex AI v5

Aplikasi Android Flutter untuk analisis XAUUSD, USDJPY, EURUSD, dan GBPUSD.
**Tanpa backend dan tanpa Render**: aplikasi memanggil API langsung dari HP.

## Isi Update 5
- Gemini API dipanggil langsung dari aplikasi (analisis dan keputusan BUY / SELL / NO TRADE).
- Twelve Data langsung untuk harga dan candle historis (5M, 15M, 1H).
- Marketaux langsung untuk berita; headline ikut menjadi konteks tambahan bagi Gemini.
- Tiga API key disimpan di Android Secure Storage (`flutter_secure_storage`).
- Backtest EMA50/EMA200 + RSI14 untuk empat instrumen dihitung langsung di HP.
- Logo dan semua tab sebelumnya dipertahankan (Dashboard, Analisis, Backtest, Riwayat, Lainnya).
- Backend Flask, `render.yaml`, dan `Procfile` dihapus dari paket ini.

## Build APK melalui GitHub Actions
1. Upload isi folder ini ke repository GitHub `Forex-AI`. Hapus folder `backend/` dan file `render.yaml` lama dari repository.
2. Buka **Actions**, jalankan workflow **Build Forex AI APK**.
3. Unduh artifact `forex-ai-apk`.

Workflow juga menambahkan izin INTERNET pada build release dan membuat ikon launcher dari `mobile/assets/forex_ai_icon.png`.

## Penggunaan
1. Buka **Lainnya**, isi Gemini, Twelve Data, dan Marketaux API key, lalu **Simpan Pengaturan**.
2. **Analisis**: pilih pair, tekan *Jalankan Analisis AI*.
3. **Backtest**: pilih pair dan timeframe, tekan *Jalankan Backtest*; jalankan per instrumen.

Gemini dan Twelve Data wajib; Marketaux opsional (tanpa key, berita dilewati). Nama model Gemini bawaan `gemini-3.6-flash` (sama dengan backend lama) dan dapat diubah di menu Lainnya.

## Mesin level institusional
Level entry, stop loss, dan take profit tidak lagi dibuat oleh Gemini. Aplikasi menghitungnya dari data (`mobile/lib/levels.dart`):
- **Arah**: struktur pasar 1H (HH+HL = BUY, LH+LL = SELL), dikonfirmasi EMA 15M/1H.
- **Entry zone**: zona pullback 15M berupa Fair Value Gap, Order Block, atau EMA50, hanya di area *discount* untuk BUY dan *premium* untuk SELL. Zona dengan konfluensi mendapat skor lebih tinggi.
- **Stop loss**: di balik origin struktur zona + buffer 0,3 ATR. Setup dengan SL lebih dari 3,5 ATR ditolak.
- **Take profit**: tepat sebelum likuiditas terdekat (swing high/low 15M dan 1H, previous day high/low). TP1 minimal RR 1,5 dan TP2 minimal RR 2,5. Jika tidak ada likuiditas yang masuk akal, dipakai 2R dan 3R.
- **Gemini**: hanya menilai kelayakan setup (setuju atau NO TRADE), confidence, dan alasan. Angka level tidak dapat diubah Gemini.

Data candle yang diambil: 200 (5M), 300 (15M), 300 (1H), dalam zona waktu UTC.

### Backtest mesin institusional
Tab Backtest punya pilihan metode. **Mesin institusional** (bawaan) memakai logika arah dan level yang sama persis dengan analisis live, dijalankan berjalan maju (tanpa melihat data masa depan) pada hingga 5000 candle 15M; candle 1H dibentuk dari 15M. Aturan simulasi: order limit di tengah zona berlaku 4 jam, 50% posisi ditutup di TP1 lalu SL dipindah ke breakeven, sisanya menuju TP2; bila SL dan target tersentuh di candle yang sama, SL dihitung lebih dulu; biaya 0,05 R per transaksi. Hasil dipisah juga untuk sesi London/NY (07-20 UTC). Gemini dan filter momentum 5M tidak ikut karena tidak tersedia untuk data historis. Metode *EMA/RSI lama* tetap tersedia sebagai pembanding.

## Kuota API
- Satu analisis: 4 request Twelve Data (1 harga + 3 timeframe), 1 request Marketaux, 1 request Gemini bila lolos filter momentum.
- Satu backtest: 1 request Twelve Data (1000 candle).
- Periksa batas paket gratis masing-masing provider. Jika Twelve Data menolak karena batas per menit, tunggu sekitar satu menit.

## Perubahan perilaku dibanding v4
- Jeda berita kalender (Datasectors) dan notifikasi Telegram berjalan di backend lama dan tidak ikut di v5.
- Backtest memakai logika yang sama dengan v4 (EMA50/EMA200 + RSI14, entry di open candle berikutnya, SL 1,5 ATR, TP 2R, SL didahulukan bila SL dan TP tersentuh pada candle yang sama, hasil dalam R).
- Backtest bukan AI/Gemini, belum memasukkan komisi, swap, slippage, atau kualitas eksekusi broker.

## Keamanan
API key disimpan terenkripsi di perangkat dan dikirim hanya ke Twelve Data, Marketaux, dan Google Gemini melalui HTTPS. Jangan commit API key ke GitHub. Karena aplikasi memegang key langsung, siapa pun yang memiliki akses ke HP yang sudah di-root dapat membacanya; gunakan key dengan batas kuota dan cabut bila perlu.


### Backtest tahap 2

Mesin backtest menguji filter tunggal, enam kombinasi pasangan filter, serta gabungan seluruh filter. Hasil juga dipisah secara kronologis 70% in-sample dan 30% out-of-sample. Performa OOS ditampilkan terpisah dan tidak digunakan untuk memilih filter terbaik. Pengujian tetap memerlukan validasi data riil, biaya spread/slippage aktual, serta forward test.
