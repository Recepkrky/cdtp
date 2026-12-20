#pragma once

// MediBot ESP32 BLE Telemetri Modülü.
//
// Kontrol ekibinin denge döngüsünü yavaşlatmaz: BLE gönderimi ve ADC okuma
// çekirdek 0'da düşük öncelikli ayrı bir FreeRTOS görevinde çalışır.
// Denge koduna yalnızca 3 çağrı eklenir:
//   1) setup() sonunda:      medibotBleStart();
//   2) denge döngüsünde:     medibotBleUpdate(tiltDeg, mode, odoMeters);
//   3) eldiven alıcısında:   medibotBleSetCommand(cmd);

enum class MediBotMode {
  Idle,
  Balance,
  Moving,
  Turning,
  Recovering,
  Docking,
  Charging,
};

enum class MediBotGloveCmd {
  None,
  Forward,
  Backward,
  Left,
  Right,
  Stop,
};

void medibotBleStart();
void medibotBleUpdate(float tiltDeg, MediBotMode mode, float odoMeters);
void medibotBleSetCommand(MediBotGloveCmd cmd);
