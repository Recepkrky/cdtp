// Boş bir ESP32 kartında telefon uygulamasıyla BLE bağlantısını denemek için
// tek başına çalışan örnek dosya.
// Gerekli kütüphane (Arduino IDE): NimBLE-Arduino (h2zero) 2.x

#include <Arduino.h>
#include "medibot_ble.h"

void setup() {
  Serial.begin(115200);
  delay(300);
  medibotBleStart();
}

void loop() {
  static float odo = 0.0f;
  const float t = millis() / 1000.0f;
  const float tilt = 1.5f * sinf(t);
  odo += 0.002f;

  medibotBleUpdate(tilt, MediBotMode::Balance, odo);
  delay(20);
}
