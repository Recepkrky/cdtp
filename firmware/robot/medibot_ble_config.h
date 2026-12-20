#pragma once

// MediBot ESP32 BLE Telemetri Modülü Ayarları
// Protokol: docs/ble-protocol.md (v1)
//
// Sensör pini henüz bağlı değilse -1 bırakın: o alan JSON'a eklenmez,
// uygulama uydurma değer yerine "bilinmiyor" gösterir.

// --- Kimlik ve UUID'ler (bizim uygulamamızla birebir aynı) ---
constexpr const char *MEDIBOT_DEVICE_NAME = "MEDIBOT-ROBOT";
constexpr const char *MEDIBOT_SERVICE_UUID = "335d1bfe-17eb-4725-8e33-cfeacb887096";
constexpr const char *MEDIBOT_TELEMETRY_UUID = "19a19764-a383-4af4-b9c2-8011c85d5e7b";
constexpr const char *MEDIBOT_CONTROL_UUID = "bd06222c-612d-44b6-9a44-41864b91bab2";

// --- Pil Ölçümü (Elektronik ekibinden pin teyit edilecek) ---
// DİKKAT: BLE açıkken ESP32'de yalnızca ADC1 pinleri (GPIO 32–39) çalışır!
// Giriş pinleri olarak genelde GPIO 34, 35, 36, 39 önerilir.
constexpr int BATTERY_ADC_PIN = -1;
// Gerilim bölücü oranı = (R1 + R2) / R2. Pindeki gerilim asla 3,3 V'u geçmemeli.
// Örnek (3S Li-ion 12,6 V için R1=100k, R2=22k): oran = 122.0f / 22.0f = 5.545f
constexpr float BATTERY_DIVIDER_RATIO = 0.0f;
constexpr float BATTERY_EMPTY_V = 9.0f;
constexpr float BATTERY_FULL_V = 12.6f;

// --- Şarj Sinyali (CHG/STAT) ---
// Şarj devresinin şarj LED / STAT çıkışı (3,3 V seviyesine uygun olmalı).
constexpr int CHG_STAT_PIN = -1;
constexpr bool CHG_ACTIVE_LOW = true;

// --- Eğim İşareti ---
// Uygulama robot öne eğilince pozitif (+) bekler; ters çıkarsa -1.0f yapın.
constexpr float TILT_SIGN = 1.0f;

// --- BLE Görev Ayarları ---
constexpr int BLE_TX_POWER_DBM = 9;   // ESP32 maksimum gücü (kopmayı önlemek için)
constexpr int BLE_TASK_CORE = 0;      // Denge loop() çekirdek 1'de çalışır
constexpr int BLE_TASK_PRIORITY = 1;  // Düşük öncelik: denge döngüsünü engellemez
