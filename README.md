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
