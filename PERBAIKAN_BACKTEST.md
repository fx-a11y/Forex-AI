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
