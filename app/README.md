# MediBot Flutter Mobil Uygulaması

iOS ve Android için tek kod tabanlı mobil değerlendirme ve kamera takip uygulaması.

## Modül Mimarisi (`lib/`)

- `lib/ble/` — BLE haberleşme katmanı
  - `protocol.dart`: Benzersiz servis/karakteristik UUID'leri, MTU (185) ve bayat veri (2,5 sn) sabitleri
  - `telemetry.dart`: İleriye uyumlu 1 Hz JSON telemetri modeli (`TelemetrySample`, `RobotMode`, `GloveDirection`)
  - `robot_connection.dart`: Bağlantı durum makinesi, olay günlüğü, kesinti süresi takibi
  - `ble_robot_connection.dart`: `flutter_blue_plus` ile UUID filtreli tarama ve taramasız hızlı yeniden bağlanma
  - `simulated_robot_connection.dart`: Donanımsız test için 1 Hz sahte telemetri ve kopma/mod simülasyonu
- `lib/vision/` — Kamera ve OpenCV ArUco takip motoru
  - `field_config.dart` & `config_repository.dart`: Alan ölçüleri, takip yöntemi (`ArUco` / `ArUco'suz Renk`), `Üst Tek (ID 10)` / `4 Yan Yüz (ID 10–13)` düzeni, paralaks parametreleri ve `kurulum.json` kalıcılığı
  - `projective_transform.dart`: 4 köşeden 3×3 homografi çözücü
  - `frame_converter.dart`: iOS BGRA8888 / Android YUV420 dönüştürücü ve önizleme koordinat eşleyici
  - `aruco_engine.dart`: `dartcv4` (`DICT_4X4_50`) ile asenkron ArUco algılama
  - `color_blob_engine.dart`: Saha ROI maskeli OpenCV HSV renk takipçisi, ekrandan renk örnekleme ve Hue 0/180 kırmızı ön bant desteği
  - `robot_localizer.dart`: Hem ArUco (üst/4 yan) hem ArUco'suz renk + 4 dokunuş için 3B paralaks düzeltmeli poz hesaplayıcı
  - `kinematics_analyzer.dart`: Hız, dönüş hızı, hareket durumu, yön, 3 cm titreşim filtreli yol ve net mesafe
  - `vision_session.dart`: Kamera akışı, kare atlama koruması ve eşzamanlı MP4 video kaydı
- `lib/evaluation/` — Görev yönetimi, değerlendirme ve kriptografik raporlama
  - `mission_type.dart` & `test_recorder.dart`: 4 görev tanımı ve zaman damgalı olay kaydı
  - `mission_evaluator.dart`: Otomatik bitiş (`AutoFinishMonitor`) ve kural tabanlı ön değerlendirme (`medibot-rules-v1`)
  - `video_artifact.dart`: Ayrı Isolate'te streaming SHA-256 hesaplama
  - `report_ledger.dart`: SHA-256 hash zincirli rapor deposu, bütünlük denetimi (`audit`) ve video doğrulama
  - `trial_tracker.dart`: Bütünleşik Görev 4 deneme serisi ve `/20` ön puan hesabı
- `lib/ui/` — Kullanıcı arayüzü ekranları
  - `dashboard_screen.dart`: Ana canlı telemetri ve bağlantı paneli
  - `camera_tracking_screen.dart`: Canlı kamera, kalibrasyon, hareket analizi ve 2B kuş bakışı saha haritası
  - `setup_screen.dart`: Saha, işaretleyici modu, paralaks ve şarj istasyonu ölçüleri
  - `mission_select_screen.dart` & `mission_run_screen.dart`: Görev seçimi ve canlı test/kayıt akışı
  - `report_history_screen.dart` & `video_player_screen.dart`: Salt okunur rapor listesi, zincir denetimi, paylaşım ve uygulama içi video oynatıcı

## Geliştirme ve Test

```sh
flutter pub get
flutter analyze
flutter test
```

Test paketi (`test/`) toplam **32 otomatik test** içerir:
- BLE JSON ayrıştırma ve ileriye uyumluluk
- Homografi, 3B iğne deliği kamera paralaksı (hem Üst Tek hem 4 Yan Yüz)
- Gerçek OpenCV (`dartcv4`) ArUco piksel algılama ve stride doğrulaması
- Gerçek OpenCV (`dartcv4`) ArUco'suz HSV renk takibi, saha dışı ROI maskeleme, kırmızı ön bant (Hue 0/180) 360° yön açısı ve iOS/Android koordinat eşlemesi
- Kinematik hız/yön/±180° dönüş/titreşim filtresi
- 4 görevin tüm geçti/kaldı/değerlendirilmedi ve otomatik bitiş kuralları
- SHA-256 zincir bozulma ve video bayt manipülasyon tespiti
- Uçtan uca widget test akışı

## Saha Eşiklerinin Ayarlanması

Gerçek robotla saha testlerinden sonra eşikleri tek yerden güncelleyebilirsiniz:
- Hareket / dönüş / titreşim eşikleri: `lib/vision/kinematics_analyzer.dart`
- Süre / düşme / mesafe / şarj istasyonu eşikleri: `lib/evaluation/mission_evaluator.dart` (kural değiştiğinde `evaluationRulesVersion` artırılmalıdır)

## iOS ve Android Derleme

```sh
# iOS (Mac + Xcode + CMake)
flutter build ios --release
xcrun devicectl device install app --device <UDID> build/ios/iphoneos/Runner.app

# Android (yerel Android SDK + NDK varsa)
flutter build apk --release --target-platform android-arm64
```

Yerel Android SDK kurmadan APK almak için üst klasördeki `.github/workflows/build-android-apk.yml` iş akışı kullanılır.
