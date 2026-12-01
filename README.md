# Forex AI

Proyek aplikasi Android Forex AI yang mengembangkan bot Telegram menjadi aplikasi analisis.

## Instrumen yang didukung
- XAUUSD
- USDJPY
- EURUSD
- GBPUSD

## Struktur
- `backend/`: Flask API dan logika analisis bot lama.
- `mobile/`: aplikasi Flutter Android.
- `.github/workflows/build-apk.yml`: build APK otomatis melalui GitHub Actions.

## API backend
Jalankan backend dengan Python dan dependensi di `backend/requirements.txt`.

Environment variables yang diperlukan:
- `TWELVE_DATA_API_KEY`: API key Twelve Data.
- `GEMINI_API_KEY`: API key Gemini.
- `BOT_TOKEN` dan `CHAT_ID`: tetap digunakan untuk notifikasi Telegram dari webhook lama.
- `API_ACCESS_KEY`: opsional tetapi disarankan saat backend dibuka ke internet. Jika diisi, aplikasi wajib mengirimkannya sebagai header `X-API-KEY`.

Endpoint aplikasi:
- `GET /api/health`: pemeriksaan koneksi dan daftar pair.
- `POST /api/analyze`: menerima JSON `{"pair":"XAUUSD"}` dan menjalankan analisis untuk pair tersebut. Endpoint ini tidak mengirim notifikasi Telegram.

Contoh menjalankan backend dari folder `backend`:

```bash
pip install -r requirements.txt
python app.py
```

## Menghubungkan aplikasi Android
1. Deploy backend ke layanan hosting yang mendukung aplikasi Flask (misalnya layanan hosting aplikasi Python).
2. Pastikan URL backend menggunakan HTTPS dan dapat diakses dari internet.
3. Buka Forex AI → Lainnya.
4. Isi URL backend, misalnya `https://domain-backend-kamu` (tanpa `/` di akhir).
5. Jika `API_ACCESS_KEY` diaktifkan pada backend, isi key yang sama pada kolom API Access Key.
6. Tekan **Simpan Pengaturan**, lalu **Uji Koneksi**.
7. Buka Analisis, pilih pair, lalu tekan **Jalankan Analisis AI**.

Jangan menaruh `GEMINI_API_KEY` atau `TWELVE_DATA_API_KEY` di aplikasi Android. Simpan kedua key tersebut hanya sebagai environment variables di backend. Untuk penggunaan internet publik, aktifkan `API_ACCESS_KEY` dan gunakan HTTPS.

## Build APK melalui GitHub Actions
1. Upload isi repository ke branch `main`.
2. Buka tab Actions dan jalankan workflow `Build Forex AI APK`, atau push perubahan pada folder `mobile/`.
3. Unduh artifact `forex-ai-apk` dari hasil workflow yang berhasil.

## Status fitur
- Pilihan empat instrumen: tersedia.
- Form URL backend dan API access key: tersedia.
- Uji koneksi backend: tersedia.
- Permintaan analisis dari aplikasi: tersedia setelah backend di-deploy dan API key data dikonfigurasi.
- Backtest, riwayat persisten, dan notifikasi push aplikasi: belum diimplementasikan.

Catatan: GitHub Actions hanya membangun APK; GitHub bukan server backend yang berjalan terus-menerus. Backend harus di-host terpisah agar aplikasi dapat meminta analisis.
