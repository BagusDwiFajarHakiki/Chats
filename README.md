# Chats (iOS 12 / iPhone 5s)

Client Matrix/Beeper Cloud bergaya WhatsApp untuk **iPhone 5s (iOS 12)** yang terhubung ke **`https://matrix.beeper.com`**.

Dibangun menggunakan **Swift + UIKit murni** dan **`MatrixSDK 0.23.19`** (mendukung iOS 12 + enkripsi *End-to-End* `OLMKit`), serta dikompilasi otomatis menjadi file `.ipa` melalui **GitHub Actions** tanpa membutuhkan Mac.

## Fitur Utama
- **Login ke `https://matrix.beeper.com`** (kredensial disimpan aman di iOS Keychain).
- **Tampilan ala WhatsApp Resmi:** header hijau `#075E54`, bubble hijau/putih (`#DCF8C6` / `#FFFFFF`), avatar inisial, badge unread, dan pengelompokan tanggal (`HARI INI`, `KEMARIN`).
- **Chat Lengkap:** kirim/balas teks, edit pesan, hapus pesan, reaksi emoji, pratinjau link, kirim & tampilkan foto/video, rekam & putar voice note, serta mulai chat ke nomor WA baru langsung lewat tombol `+` (`@whatsappbot`).
- **Ringan di RAM 1 GB (iPhone 5s):** memakai *lazy-loading sync filter* (`15` pesan per room saat awal sinkron), tanpa VoIP/Jitsi, dan menyembunyikan room *Space* / chat kosong secara default.
- **Dukungan E2EE Lengkap:** Verifikasi perangkat interaktif (7 emoji SAS) langsung dari aplikasi, serta opsi pemulihan *Key Backup* (Recovery Key / Passphrase).
- **Pengaturan Teks Nyaman Dibaca:** Pilihan ukuran teks (*Kecil*, *Normal*, *Besar*) lewat menu **Atur**.
- **Balas & Kirim Gambar:** Dukungan balas pesan (*reply*), salin teks, dan kirim/lihat gambar terenkripsi.

## Cara Build `.ipa` di GitHub Actions
1. Buat repository baru di GitHub dan *push* seluruh isi folder ini ke branch `main` (atau `master`).
2. Buka tab **Actions** di repository GitHub kamu, lalu jalankan workflow **Build iOS 12 IPA** (otomatis jalan saat `git push` atau bisa manual via **Run workflow**).
3. Setelah selesai, unduh artifact **`BeeperLite-iOS12-unsigned-ipa`** lalu ekstrak file `BeeperLite-iOS12-unsigned.ipa`.

## Cara Install ke iPhone 5s
1. Gunakan **Sideloadly** (Windows) atau **AltStore** untuk memasang `BeeperLite-iOS12-unsigned.ipa` ke iPhone 5s dengan Apple ID kamu.
2. Di iPhone 5s, buka **Settings → General → Device Management / Profiles** dan klik **Trust** pada profil Apple ID-mu.
   *(Catatan: Apple ID gratis perlu re-sign tiap 7 hari, kecuali perangkat sudah jailbreak dengan AppSync).*

## Cara Login & Verifikasi Pertama Kali
1. Buka **Beeper Lite** → biarkan Homeserver di `https://matrix.beeper.com` → masukkan username (`@kamu:beeper.com`) dan password Matrix Beeper.
2. Setelah masuk, ketuk banner kuning **"Perangkat belum diverifikasi"** (atau menu **Atur → Verifikasi Emoji via Beeper**).
3. Setujui permintaan verifikasi yang muncul di aplikasi Beeper di HP utamamu, lalu cocokkan **7 emoji** yang tampil.
4. Setelah terverifikasi, semua pesan WhatsApp terenkripsi akan otomatis terbuka.

## Kustomisasi Tampilan
Kamu bisa mengubah warna, sudut bubble, atau ukuran font di [Sources/Models/Theme.swift](Sources/Models/Theme.swift).
