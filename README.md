# Forex AI

Aplikasi Android Flutter dan backend Flask untuk analisis XAUUSD, USDJPY, EURUSD, dan GBPUSD.

## Isi pembaruan
- Logo launcher Forex AI baru (hitam, biru neon, perak, emas).
- Pemilihan empat instrumen di aplikasi.
- Endpoint backend `GET /api/health` dan `POST /api/analyze`.
- Konfigurasi deployment backend melalui `render.yaml`.
- Telegram webhook lama tetap dipertahankan.

## Build APK melalui GitHub Actions
1. Upload isi folder repository ini ke repository GitHub `Forex-AI`.
2. Buka **Actions** dan jalankan workflow **Build Forex AI APK**.
3. Unduh artifact `forex-ai-apk` setelah workflow berhasil.

## Deploy backend (Render)
1. Buat Web Service baru dari repository GitHub ini.
2. Pilih konfigurasi dari `render.yaml` jika tersedia, atau atur:
   - Root Directory: `backend`
   - Build Command: `pip install -r requirements.txt`
   - Start Command: `gunicorn app:app --bind 0.0.0.0:$PORT --workers 1 --threads 4 --timeout 120`
3. Tambahkan Environment Variables yang diperlukan di dashboard hosting:
   - `TWELVE_DATA_API_KEY`
   - `GEMINI_API_KEY`
   - `API_ACCESS_KEY`
   - `BOT_TOKEN` dan `CHAT_ID` jika notifikasi Telegram digunakan
   - `MARKETAUX_API_KEY`, `DATASECTORS_API_KEY`, `ANTHROPIC_API_KEY` jika fitur terkait digunakan
4. Deploy. Uji URL `https://alamat-backend/api/health`.
5. Masukkan URL backend di aplikasi Forex AI → Lainnya → Koneksi Backend → Uji Koneksi.

Catatan: layanan gratis dapat mengalami sleep/cold start dan batas pemakaian. Analisis live hanya berjalan ketika backend aktif dan API pihak ketiga tersedia.

## Endpoint aplikasi
- `GET /api/health`
- `POST /api/analyze` dengan JSON `{"pair":"XAUUSD"}` (pair yang didukung: XAUUSD, USDJPY, EURUSD, GBPUSD).
- Jika `API_ACCESS_KEY` diatur pada backend, request aplikasi harus mengirim header `X-API-KEY` dengan nilai yang sama.

## Keamanan
Simpan API provider di Environment Variables backend, jangan commit file `.env` atau API key ke GitHub. `API_ACCESS_KEY` yang dimasukkan ke APK dapat diekstrak dari perangkat; ini hanya penghalang dasar, bukan autentikasi kuat. Untuk penggunaan publik, gunakan autentikasi pengguna/token server-side dan pembatasan request.

## Backtest per instrumen (Update 4)

Endpoint `POST /api/backtest` menerima JSON: `{"pair":"XAUUSD","interval":"15min","outputsize":1000,"spread":0.0}`. Pair yang didukung: XAUUSD, USDJPY, EURUSD, GBPUSD. Timeframe: `5min`, `15min`, `1h`.

Strategi awal bersifat teknikal dan deterministik: EMA50/EMA200 + RSI14, entry pada open candle berikutnya, SL 1.5 ATR dan TP 2R. Jika SL dan TP tersentuh pada candle yang sama, hasil dihitung SL terlebih dahulu. Metrik disajikan dalam satuan R, bukan persentase modal. Hasil ini belum memasukkan komisi, swap, slippage variabel, dan detail eksekusi broker. Backtest ini bukan AI/Gemini backtest.

Aplikasi: buka tab Backtest, pilih satu pair dan timeframe, lalu tekan Jalankan Backtest. Jalankan masing-masing instrumen secara terpisah.
