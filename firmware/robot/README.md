# Robot ESP32 BLE Telemetri Modülü

Kontrol ekibinin denge kodunu değiştirmeden ve gerçek zamanlı denge döngüsünü yavaşlatmadan akıllı telefona **1 Hz** telemetri gönderen bağımsız FreeRTOS BLE modülü.

Protokol sözleşmesi: [`../../docs/ble-protocol.md`](../../docs/ble-protocol.md)

## Dosyalar

- `medibot_ble.h` / `medibot_ble.cpp` — Çekirdek 0 üzerinde düşük öncelikli ayrı bir FreeRTOS görevinde çalışan `NimBLE-Arduino` 2.x modülü.
- `medibot_ble_config.h` — Projeye özel BLE UUID'leri, pil ADC pini, şarj STAT pini, eğim işareti (`TILT_SIGN`) ve yayın gücü (+9 dBm).
- `medibot_ble_example.ino` — Boş bir ESP32 kartında telefon uygulamasıyla BLE bağlantısını denemek için tek başına çalışan örnek taslak.

## Neden Denge Döngüsünü Yavaşlatmaz?

- Arduino `loop()` (denge kontrolcüsü) **Çekirdek 1**'de çalışır; BLE görevi **Çekirdek 0**'a sabitlenir (`BLE_TASK_CORE = 0`, `BLE_TASK_PRIORITY = 1`).
- `medibotBleUpdate(...)` yalnızca mikrosaniyelik kritik bölgede 3 değişkeni kopyalar ve hemen döner; bekleme yapmaz.
- 16 örneklik ADC pil ortalaması, JSON biçimlendirme ve BLE `notify()` işlemleri tamamen Çekirdek 0'daki görevde yapılır.

## Kontrol Ekibi İçin 3 Satırlık Entegrasyon

1. `medibot_ble.h`, `medibot_ble.cpp` ve `medibot_ble_config.h` dosyalarını denge `.ino` klasörüne kopyalayın.
2. Arduino IDE → **Kütüphane Yöneticisi**'nden **NimBLE-Arduino** (h2zero, 2.x) kurun (PlatformIO için `h2zero/NimBLE-Arduino@^2.1.0`).
3. Denge koduna yalnızca şu 3 çağrıyı ekleyin:

```cpp
#include "medibot_ble.h"

void setup() {
  // ... mevcut kurulum ...
  medibotBleStart();
}

void loop() {
  // ... mevcut denge kontrol adımı ...
  medibotBleUpdate(tiltDeg, currentMode, encoderDistanceMeters);
}

// Eldiven (ESP-NOW) alıcı fonksiyonunda:
void onGloveCommand(MediBotGloveCmd cmd) {
  medibotBleSetCommand(cmd);
}
```

## Elektronik Ekibi İçin Donanım Ayarları (`medibot_ble_config.h`)

Henüz bağlanmamış sensörler `-1` bırakılır; o alanlar JSON'a eklenmez ve mobil uygulama uydurma değer göstermez.

- **Pil ölçümü (`BATTERY_ADC_PIN`):** BLE açıkken ESP32'de yalnızca **ADC1** pinleri (GPIO 32–39; boş giriş pinleri genelde **GPIO 34, 35, 36, 39**) çalışır; ADC2 çalışmaz. Gerilim bölücü çıkışı tam şarjda 3,3 V altında olmalıdır (ör. 3S Li-ion 12,6 V için `100k / 22k` bölücüde `BATTERY_DIVIDER_RATIO = 5.545f`, pinde 2,27 V).
- **Şarj sinyali (`CHG_STAT_PIN`):** Şarj devresinin CHG/STAT çıkışını bağlayıp pini ve aktif seviyesini (`CHG_ACTIVE_LOW`) girin.
- **Eğim yönü (`TILT_SIGN`):** Robot öne eğildiğinde uygulamada pozitif (`+`) görünmelidir; tersse `TILT_SIGN = -1.0f` yapın.

## Hızlı Doğrulama (nRF Connect veya MediBot Uygulaması)

1. `medibot_ble_example.ino` taslağını bir ESP32'ye yükleyin (115200 baud seri monitör).
2. iPhone/Android'de MediBot uygulamasını açın (Simülasyon kapalı); cihaz adı `MEDIBOT-ROBOT` olarak otomatik bağlanır ve saniyede bir eğim + `odo` akmaya başlar.
3. Uygulamada **Ping**'e basın; seri monitörde `[medibot-ble] ping` görünmeli ve hemen ek bir telemetri paketi gelmelidir.
