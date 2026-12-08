# Perbaikan Forex AI – Backtest

## Perubahan
- Setiap metode manajemen posisi (BE, tanpa BE, TP 1.5R, TP 2R, TP1 saja) kini memiliki jalur transaksi dan perhitungan ekuitas sendiri.
- Transaksi berikutnya untuk suatu metode baru dimulai setelah posisi metode tersebut selesai. Sebelumnya, seluruh metode memakai jadwal transaksi baseline BE; hal itu dapat membuat hasil pembanding memiliki posisi yang tumpang tindih.
- Label "kombinasi terbaik" tidak lagi memilih konfigurasi yang sebenarnya masih rugi. Aplikasi hanya menampilkan kombinasi lolos jika memiliki minimal 15 transaksi, PF > 1, dan net R positif.
- Ringkasan menampilkan evaluasi strategi secara eksplisit.
- Disclaimer menjelaskan bahwa sesi mengasumsikan timestamp UTC dan hasil masih perlu diuji out-of-sample/forward test.

## Yang tidak diubah
- Logika sinyal utama struktur 1H, FVG/OB, likuiditas, zona entry, dan parameter risiko tetap dipertahankan.
- Backtest tetap tidak memanggil Gemini dan tidak mencakup filter momentum 5M.
- Tidak ada klaim bahwa strategi sekarang sudah profit. Perubahan memperbaiki validitas perbandingan backtest, bukan menjamin hasil positif.

## Catatan pengujian
- Jalankan GitHub Actions untuk membangun APK.
- Setelah APK terpasang, jalankan ulang backtest untuk setiap pair dengan data yang sama.
- Bandingkan hasil lama dan baru. Hasil mode selain baseline dapat berubah karena sekarang dihitung sebagai portofolio mandiri.


## Tahap lanjutan – filter kualitas entry
- Backtest kini membandingkan filter Discount saja, FVG/OB saja, Liquidity Sweep saja, konfirmasi struktur 15M saja, dan gabungan semua filter.
- Filter dibandingkan dengan entry limit/konfirmasi 15M dan manajemen TP1 50% + BE + TP2 yang sama agar dampak filter lebih mudah diisolasi.
- Sweep menggunakan pivot yang sudah terkonfirmasi (dua candle kanan) dan hanya data yang tersedia sampai candle sinyal; ini mengurangi risiko memakai pivot yang belum diketahui saat itu.
- Hasil filter ditampilkan terpisah dari matriks manajemen posisi baseline. Filter gabungan belum tentu lebih baik; jumlah transaksi dan drawdown tetap harus diperiksa.
- Perubahan hanya pada `engine_backtest.dart` dan tampilan hasil backtest di `main.dart`. `analysis_service.dart` dan `levels.dart` tidak diubah; analisis LIVE tidak berubah.
- Hasil tetap eksploratif: belum ada walk-forward/out-of-sample otomatis, biaya masih asumsi R tetap, dan sesi mengasumsikan timestamp UTC.


## Tahap 2 — kombinasi filter dan validasi kronologis

- Menambahkan enam kombinasi pasangan: Discount+FVG/OB, Discount+Sweep, Discount+Struktur, FVG/OB+Sweep, FVG/OB+Struktur, dan Sweep+Struktur.
- Mempertahankan pengujian filter tunggal dan gabungan seluruh filter.
- Menambahkan pemisahan kronologis 70% in-sample dan 30% out-of-sample.
- Pada pengujian OOS, candle sebelum batas split hanya dipakai sebagai warm-up indikator; transaksi OOS baru boleh dimulai setelah batas split.
- Pemilihan filter kualitas terbaik dilakukan berdasarkan hasil in-sample, lalu hasil out-of-sample ditampilkan terpisah. OOS tidak dipakai untuk memilih filter.
- Ranking manajemen posisi yang tampil di ringkasan seluruh periode bersifat deskriptif, bukan dasar final memilih strategi.

Catatan: 5.000 candle 15 menit hanya mencakup rentang historis terbatas (tergantung ketersediaan data dan sesi). Jika jumlah transaksi OOS belum cukup, hasilnya harus dianggap belum konklusif. Belum ada klaim PF, win rate, atau profit aktual sebelum aplikasi menjalankan backtest dengan API key dan data riil.


## Audit GBPUSD — koreksi candle 1H belum selesai

- Timestamp candle Twelve Data digunakan sebagai waktu pembukaan candle 15M. Bucket 1H yang masih memuat candle 15M saat ini sebelumnya ikut dipakai sebagai data 1H, padahal jam tersebut belum selesai.
- Perhitungan kini hanya memakai candle 1H yang bucket-nya telah berakhir sebelum candle 15M saat ini. Ini mencegah struktur/EMA 1H membaca candle jam yang masih berjalan pada titik simulasi historis.
- Perubahan ini berlaku umum untuk backtest engine semua pair, bukan hanya GBPUSD. Mesin LIVE tidak diubah.
- Biaya masih asumsi tetap 0,05R per transaksi; belum merepresentasikan spread broker GBPUSD yang sebenarnya. Hasil baru perlu dibandingkan dengan spread dan slippage sesuai akun broker sebelum mengambil keputusan.

## Tahap optimasi sesi dan validasi sesi
- Backtest kini menguji setiap sesi (Asia, London, overlap, New York, malam) sebagai filter entry tersendiri.
- Matriks sesi dipisahkan menurut entry Limit/Konfirmasi dan lima mode manajemen posisi.
- Validasi 70/30 juga melaporkan in-sample dan out-of-sample untuk setiap sesi dan jenis entry.
- Pemilihan sesi tidak dilakukan berdasarkan hasil OOS; semua sesi ditampilkan agar mengurangi bias pemilihan.
- Jam sesi tetap mengasumsikan timestamp candle UTC. Hasil bergantung pada zona waktu timestamp yang diberikan API.
- Perubahan hanya pada mesin dan tampilan backtest; LIVE tidak diubah.
