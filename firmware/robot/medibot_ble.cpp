#include "medibot_ble.h"

#include <Arduino.h>
#include <NimBLEDevice.h>

#include <cmath>
#include <string>

#include "medibot_ble_config.h"

static_assert(BATTERY_ADC_PIN < 0 || BATTERY_DIVIDER_RATIO > 0.0f,
              "BATTERY_ADC_PIN tanimlandiysa BATTERY_DIVIDER_RATIO > 0 olmali");

namespace {

constexpr uint32_t kTelemetryPeriodMs = 1000;
constexpr uint16_t kDesiredMtu = 185;

portMUX_TYPE gLock = portMUX_INITIALIZER_UNLOCKED;
bool gHasMotionData = false;
float gTiltDeg = 0.0f;
float gOdoMeters = 0.0f;
MediBotMode gMode = MediBotMode::Idle;
MediBotGloveCmd gCmd = MediBotGloveCmd::None;

TaskHandle_t gBleTask = nullptr;
NimBLEServer *gServer = nullptr;
NimBLECharacteristic *gTelemetryChar = nullptr;
volatile uint16_t gConnHandle = BLE_HS_CONN_HANDLE_NONE;

const char *modeToString(MediBotMode m) {
  switch (m) {
    case MediBotMode::Idle: return "idle";
    case MediBotMode::Balance: return "balance";
    case MediBotMode::Moving: return "moving";
    case MediBotMode::Turning: return "turning";
    case MediBotMode::Recovering: return "recovering";
    case MediBotMode::Docking: return "docking";
    case MediBotMode::Charging: return "charging";
  }
  return "idle";
}

const char *cmdToString(MediBotGloveCmd c) {
  switch (c) {
    case MediBotGloveCmd::None: return "none";
    case MediBotGloveCmd::Forward: return "forward";
    case MediBotGloveCmd::Backward: return "backward";
    case MediBotGloveCmd::Left: return "left";
    case MediBotGloveCmd::Right: return "right";
    case MediBotGloveCmd::Stop: return "stop";
  }
  return "none";
}

float readBatteryVoltage() {
  uint32_t sumMv = 0;
  for (int i = 0; i < 16; ++i) {
    sumMv += analogReadMilliVolts(BATTERY_ADC_PIN);
  }
  return (sumMv / 16.0f / 1000.0f) * BATTERY_DIVIDER_RATIO;
}

int voltageToPercent(float volts) {
  const float pct =
      (volts - BATTERY_EMPTY_V) / (BATTERY_FULL_V - BATTERY_EMPTY_V) * 100.0f;
  return constrain(static_cast<int>(lroundf(pct)), 0, 100);
}

int formatJson(char *buf, size_t len) {
  portENTER_CRITICAL(&gLock);
  const bool hasMotion = gHasMotionData;
  const float tilt = gTiltDeg;
  const float odo = gOdoMeters;
  const MediBotMode mode = gMode;
  const MediBotGloveCmd cmd = gCmd;
  portEXIT_CRITICAL(&gLock);

  int n = snprintf(buf, len, "{\"t\":%lu", static_cast<unsigned long>(millis()));
  if (BATTERY_ADC_PIN >= 0) {
    const float v = readBatteryVoltage();
    n += snprintf(buf + n, len - n, ",\"bat\":%d,\"vbat\":%.1f",
                  voltageToPercent(v), v);
  }
  if (CHG_STAT_PIN >= 0) {
    const bool charging =
        digitalRead(CHG_STAT_PIN) == (CHG_ACTIVE_LOW ? LOW : HIGH);
    n += snprintf(buf + n, len - n, ",\"chg\":%s", charging ? "true" : "false");
  }
  if (hasMotion) {
    n += snprintf(buf + n, len - n,
                  ",\"tilt\":%.1f,\"state\":\"%s\",\"odo\":%.2f",
                  TILT_SIGN * tilt, modeToString(mode), odo);
  }
  n += snprintf(buf + n, len - n, ",\"cmd\":\"%s\"}", cmdToString(cmd));
  return n;
}

void publishTelemetry() {
  char payload[160];
  const int n = formatJson(payload, sizeof(payload));
  if (n <= 0 || n >= static_cast<int>(sizeof(payload))) {
    Serial.println("[medibot-ble] payload overflow");
    return;
  }

  gTelemetryChar->setValue(reinterpret_cast<const uint8_t *>(payload), n);

  const uint16_t handle = gConnHandle;
  if (handle == BLE_HS_CONN_HANDLE_NONE) return;

  const uint16_t mtu = gServer->getPeerMTU(handle);
  if (n > mtu - 3) {
    Serial.printf("[medibot-ble] MTU %u too small for %d-byte packet\n", mtu, n);
    return;
  }
  gTelemetryChar->notify();
}

void bleWorkerTask(void *) {
  uint32_t nextTick = millis() + kTelemetryPeriodMs;
  for (;;) {
    const int32_t remaining = static_cast<int32_t>(nextTick - millis());
    if (remaining > 0 && ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(remaining)) > 0) {
      publishTelemetry();  // ping isteğine anında yanıt
      continue;
    }
    publishTelemetry();
    nextTick += kTelemetryPeriodMs;
    if (static_cast<int32_t>(millis() - nextTick) > 0) {
      nextTick = millis() + kTelemetryPeriodMs;
    }
  }
}

class ServerEvents : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer *s, NimBLEConnInfo &info) override {
    gConnHandle = info.getConnHandle();
    // 30–50 ms aralık, 0 gecikme, 2000 ms supervision timeout (iOS alt sınırı).
    s->updateConnParams(info.getConnHandle(), 24, 40, 0, 200);
    Serial.println("[medibot-ble] phone connected");
  }

  void onDisconnect(NimBLEServer *, NimBLEConnInfo &, int reason) override {
    gConnHandle = BLE_HS_CONN_HANDLE_NONE;
    Serial.printf("[medibot-ble] disconnected (%d), re-advertising\n", reason);
  }
};

class ControlEvents : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic *c, NimBLEConnInfo &) override {
    const NimBLEAttValue &val = c->getValue();
    std::string text(val.c_str(), val.length());
    while (!text.empty() && isspace(static_cast<unsigned char>(text.back()))) {
      text.pop_back();
    }
    while (!text.empty() && isspace(static_cast<unsigned char>(text.front()))) {
      text.erase(0, 1);
    }

    if (text == "ping") {
      Serial.println("[medibot-ble] ping");
      if (gBleTask != nullptr) xTaskNotifyGive(gBleTask);
    } else {
      Serial.printf("[medibot-ble] ignored command: %s\n", text.c_str());
    }
  }
};

}  // namespace

void medibotBleStart() {
  if (CHG_STAT_PIN >= 0) {
    pinMode(CHG_STAT_PIN, INPUT);
  }

  NimBLEDevice::init(MEDIBOT_DEVICE_NAME);
  NimBLEDevice::setPower(BLE_TX_POWER_DBM);
  NimBLEDevice::setMTU(kDesiredMtu);

  gServer = NimBLEDevice::createServer();
  gServer->setCallbacks(new ServerEvents());
  gServer->advertiseOnDisconnect(true);

  NimBLEService *service = gServer->createService(MEDIBOT_SERVICE_UUID);
  gTelemetryChar = service->createCharacteristic(
      MEDIBOT_TELEMETRY_UUID, NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY);

  NimBLECharacteristic *controlChar = service->createCharacteristic(
      MEDIBOT_CONTROL_UUID, NIMBLE_PROPERTY::WRITE);
  controlChar->setCallbacks(new ControlEvents());

  NimBLEAdvertising *adv = NimBLEDevice::getAdvertising();
  adv->enableScanResponse(true);
  NimBLEAdvertisementData advData;
  advData.setFlags(BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP);
  advData.addServiceUUID(MEDIBOT_SERVICE_UUID);
  adv->setAdvertisementData(advData);

  NimBLEAdvertisementData scanData;
  scanData.setName(MEDIBOT_DEVICE_NAME);
  adv->setScanResponseData(scanData);
  adv->setMinInterval(160);  // 100 ms
  adv->setMaxInterval(160);
  adv->start();

  xTaskCreatePinnedToCore(bleWorkerTask, "medibot_ble", 4096, nullptr,
                          BLE_TASK_PRIORITY, &gBleTask, BLE_TASK_CORE);
  Serial.printf("[medibot-ble] advertising as %s\n", MEDIBOT_DEVICE_NAME);
}

void medibotBleUpdate(float tiltDeg, MediBotMode mode, float odoMeters) {
  portENTER_CRITICAL(&gLock);
  gTiltDeg = tiltDeg;
  gMode = mode;
  gOdoMeters = odoMeters;
  gHasMotionData = true;
  portEXIT_CRITICAL(&gLock);
}

void medibotBleSetCommand(MediBotGloveCmd cmd) {
  portENTER_CRITICAL(&gLock);
  gCmd = cmd;
  portEXIT_CRITICAL(&gLock);
}
