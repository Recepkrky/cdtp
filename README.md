# MediBot — Ev İçi İlaç Taşıma Denge Robotu (ÇDTP)

Yıldız Teknik Üniversitesi, Elektrik-Elektronik Fakültesi, Çok Disiplinli Tasarım Projesi (ÇDTP) kapsamında geliştirilen iki tekerlekli, kendini aktif olarak dengeleyen ev içi ilaç taşıma robotunun **yazılım deposu**.

Bu depo projenin yazılım ve değerlendirme bileşenlerini içerir:
- **Flutter Mobil Değerlendirme Uygulaması** (`app/`) — iOS ve Android uyumlu
- **Robot ESP32 BLE Telemetri Modülü** (`firmware/robot/`) — kontrol ekibinin denge koduna 3 satırla eklenen bağımsız FreeRTOS modülü
- **Protokol ve Teknik Dokümantasyon** (`docs/`)

---

## Sistem Mimarisi

```text
Eldiven (ESP32-C3 + IMU)
   │  ESP-NOW: forward / backward / left / right / stop
   ▼
Robot (ESP32 + IMU + LQR Denge + Motor Sürücü)
   │  BLE Notify (1 Hz, UTF-8 JSON): pil, voltaj, şarj, eğim, durum, encoder yolu, son komut
   ▼
Akıllı Telefon (Flutter Uygulaması + OpenCV ArUco Kamera Takibi + SHA-256 Rapor Zinciri)
```

---

## Klasör Yapısı

- `app/` — Flutter mobil uygulaması (BLE, simülasyon modu, OpenCV ArUco takibi, 4 görevli test akışı, MP4 kayıt/oynatma, SHA-256 değiştirilemez rapor zinciri). Ayrıntılar: [`app/README.md`](app/README.md)
- `firmware/robot/` — ESP32 için çekirdek 0'da çalışan düşük öncelikli NimBLE telemetri modülü ve örnek taslak. Ayrıntılar: [`firmware/robot/README.md`](firmware/robot/README.md)
- `docs/` — BLE haberleşme sözleşmesi ([`docs/ble-protocol.md`](docs/ble-protocol.md)) ve 12 × 16 cm mavi tabla için basıma hazır A4 ArUco PDF'leri (`docs/isaretleyiciler/`)
- `.github/workflows/build-android-apk.yml` — Push edildiğinde bulutta otomatik Android ARM64 `.apk` üreten GitHub Actions iş akışı

---

## Öne Çıkan Özellikler

### 1. Kablosuz Bağlantı (Wi-Fi + BLE + Simülasyon) ve Canlı Telemetri
- **Wi-Fi Modu (Varsayılan — Enes'in ESP32'siyle birebir uyumlu):** Robotun `Denge-Enes` Wi-Fi AP'sine bağlanıldığında salt okunur `GET http://192.168.5.1/s` ucundan 1 Hz canlı telemetri (`a`, `sp`, `v`, `x`, `bal`, `mot` ve opsiyonel `bat`/`vbat`/`chg`) alır; arayüzden IP değiştirilebilir. Kabul testi gereği sürüş uçlarına (`/d`, `/c`) asla istek göndermez.
- **BLE Modu:** Benzersiz servis UUID'sine göre otomatik BLE tarama (`MEDIBOT-ROBOT`); laboratuvardaki diğer ekiplerin robotlarıyla karışmaz.
- 1 Hz sıklıkla pil yüzdesi, pil gerilimi, şarj durumu, gövde eğimi (görsel kadran ile), robot durumu, eldiven komutu ve encoder/step yolu (`odo`) gösterimi.
- 2,5 sn veri gelmezse **bayat veri uyarısı**, kopma hâlinde otomatik hızlı yeniden bağlanma, kesinti süresi (ms) kaydı ve `ping` sağlık testi.
- Donanım yokken tüm arayüz ve test akışlarını denemek için dahili **Simülasyon Modu** (kopma ve mod enjeksiyonu dahil).

### 2. Sabit Telefon Kamerasıyla Robot Takibi (ArUco + ArUco'suz Çift Mod)
- **Mod 1 — ArUco İşaretleyici (En yüksek hassasiyet):**
  - OpenCV (`dartcv4`, `DICT_4X4_50`) ile hızlı algılama, yerdeki 4 referans işaretleyicisinden (ID 0–3) 3×3 homografi kalibrasyonu (`ID 0 → ID 1` ileri `+x`, `ID 0 → ID 3` sol `+y`).
  - İki robot düzeni (Kurulum Ekranı'ndan tek dokunuşla seçilebilir):
    - **Üst Tek İşaretleyici (Düz, ID 10):** 12 × 16 cm mavi tabla için, merkezden kayık yapıştırma ofset (`dx`, `dy`) destekli.
    - **4 Yan Yüz (Dik, ID 10–13):** İlaç kutusu üst yüzeyi kapattığında dört dik yan yüzden köşe bazlı paralaks düzeltmesi ve çoklu yüz ortalaması.
- **Mod 2 — ArUco'suz Mod (4 Dokunuş + Renk Takibi):**
  - Yerde ve robotta hiç kâğıt/ArUco olmadan: kamera önizlemesinde 4 köşeye parmakla dokunarak (`0 → 1 → 2 → 3`) homografi kalibrasyonu ve saha dışı ROI maskeleme.
  - Ekranda robotun mavi tablasına (veya ilaç kutusuna) tek dokunuşla ortam ışığına uyarlanmış HSV renk öğrenme + opsiyonel ön kenar bant rengiyle 360° yön açısı.
- Canlı kamera üstü çizim (saha çerçevesi, algılanan işaretleyici/hedef), 3B paralaks düzeltmesi (`C`, `H`, `h`), canlı hız/yön/mesafe analizi ve 2B kuş bakışı saha haritası.

### 3. Görev Yönetimi, Otomatik Değerlendirme ve Değiştirilemez Raporlama
- **4 Kabul Görevi:**
  - **Statik Denge (Modül A):** 30 sn süre dolunca otomatik bitiş, < 45° eğim ve ≤ 3 sn telemetri boşluğu kontrolü.
  - **Robot Yönlendirmesi (Modül B):** 80–120 cm net mesafe + seçilen beklenen yön kontrolü, 80 cm sonrası 3 sn sabit durunca otomatik bitiş.
  - **Şarj Etme (Modül C):** Üç kaynaklı doğrulama (`chg` `false → true` geçişi + istasyona ≤ 15 cm kamera uzaklığı + şarj sonrası ≤ 2° eğim sabitliği), şarjdan 3 sn sonra otomatik bitiş.
  - **Bütünleşik Görev (Modül E):** Düşmeme + üç kaynaklı şarj doğrulaması, doğrudan raporlardan türetilen **4 bağımsız deneme serisi** ve `/20` ön puan takibi.
- **Eşzamanlı Video Kaydı ve Ekran Koruması:** "Testi Başlat" anında ArUco takibini kesmeden MP4 video kaydı başlar; kamera ve test ekranlarında `wakelock_plus` ile ekranın kapanması engellenir.
- **Değiştirilemez SHA-256 Rapor Zinciri:** Her rapor (`rapor-NNNN-<gorev>.json`), önceki raporun SHA-256 özetini (`prev_sha256`) ve kendi videosunun ayrı Isolate'te hesaplanan SHA-256 özetini taşır. Geçmiş Raporlar ekranında zincir denetimi, **Videoyu Doğrula**, uygulama içi **Videoyu İzle** ve **Paylaş** (JSON + MP4) düğmeleri bulunur.

---

## Kurulum ve Çalıştırma

Gerekenler: **Flutter 3.50+**, **CMake** (OpenCV derlemesi için), iOS için **Xcode**.

```sh
# 1. Bağımlılıklar ve testler
cd app
flutter pub get
flutter analyze
flutter test

# 2. iPhone'a bağımsız (release) kurulum
flutter build ios --release
xcrun devicectl device install app --device <IPHONE_UDID> build/ios/iphoneos/Runner.app
```

### Android APK Alma (GitHub Actions — Yerel Android SDK Gerekmeden)
1. Bu repoda **Actions** sekmesine girin → **Build Android APK** iş akışını açın (her `main` push'unda otomatik çalışır veya **Run workflow** ile elle tetiklenir).
2. İş akışı bitince alt kısımdaki **Artifacts** bölümünden `medibot-android-arm64-apk` dosyasını indirin.
3. İçindeki `app-release.apk` dosyasını Android telefona aktarıp dokunarak kurun.

---

## Jüri Günü Kontrol Listesi

- [ ] **Bir gün önce (iOS):** Ücretsiz Apple imzası 7 gün geçerli olduğu için iPhone'a `flutter build ios --release` ile yeniden kurulum yapın.
- [ ] **Temiz zincir:** Deneme test raporlarını ve videolarını `raporlar` klasöründen taşıyarak final raporlarının `0001`'den başlamasını sağlayın.
- [ ] **Simülasyon kapalı:** Ana ekrandaki **Simülasyon** anahtarının kapalı olduğundan emin olun (açıksa test ekranında sarı uyarı görünür ve rapora `simulated_robot: true` yazılır).
- [ ] **Kurulum ölçüleri:** Sahadaki gerçek alan genişliği/derinliği, kamera `C(x, y)`, `H`, işaretleyici yüksekliği `h`, düzen (`Üst Tek` / `4 Yan`) ve şarj istasyonu noktasını girip kamerayı **Kalibre Et** ile doğrulayın.
- [ ] **Tutanak özeti:** Her test bitişinde ekranda görünen 16 hanelik SHA-256 özetini jüri tutanağına not alın.
