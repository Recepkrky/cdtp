# MediBot BLE Haberleşme Protokolü (v1)

Robot (ESP32) ile mobil değerlendirme uygulaması (iOS / Android) arasındaki BLE sözleşmesi.

## Roller ve Yayın

- **Robot (ESP32):** GATT sunucu (`NimBLE-Arduino`), yayın adı `MEDIBOT-ROBOT`, yayın gücü +9 dBm, yayın aralığı 100 ms.
- **Telefon (Flutter):** GATT istemci (`flutter_blue_plus`), yalnızca servis UUID'sine göre filtreleyerek tarar.
- **MTU:** En az 128 bayt (robot 185 önerir; iOS otomatik müzakere eder, Android bağlandıktan sonra ister).

## Servis ve Karakteristikler

- **Servis UUID:** `335d1bfe-17eb-4725-8e33-cfeacb887096`
- **Telemetry (Read, Notify):** `19a19764-a383-4af4-b9c2-8011c85d5e7b`
- **Control (Write with response):** `bd06222c-612d-44b6-9a44-41864b91bab2`

## `telemetry` Paketi (1 Hz, UTF-8 JSON)

```json
{"t":12400,"bat":84,"vbat":11.9,"chg":false,"tilt":-0.8,"state":"balance","odo":0.45,"cmd":"stop"}
```

- `t` (`int`, ms): Robotun `millis()` zaman sayacı.
- `bat` (`int`, %, 0–100, opsiyonel): Pil yüzdesi. Sensör bağlı değilse gönderilmez.
- `vbat` (`double`, V, opsiyonel): Pil gerilimi.
- `chg` (`bool`, opsiyonel): Şarj devresinin CHG/STAT sinyali (`true` = şarj oluyor).
- `tilt` (`double`, derece, opsiyonel): Gövde eğimi (`0` = dik, `+` = öne eğik).
- `state` (`string`, opsiyonel): `idle`, `balance`, `moving`, `turning`, `recovering`, `docking`, `charging`.
- `odo` (`double`, m, opsiyonel): Tekerlek encoder yolu (yalnızca gözlem/karşılaştırma için; değerlendirmede kamera mesafesi kullanılır).
- `cmd` (`string`, opsiyonel): Eldivenden gelen son komut: `none`, `forward`, `backward`, `left`, `right`, `stop`.

## `control` Komutları (Telefon → Robot)

Kabul testinde telefondan hareket komutu verilmez. Yalnızca bağlantı sağlık kontrolü için:
- `ping` → Robot anında fazladan bir `telemetry` bildirimi gönderir.

## Bağlantı Sürekliliği

- **Bayat veri eşiği:** Son paketten 2,5 sn sonra veri bayat işaretlenir.
- **Otomatik yeniden bağlanma:** Bağlantı kopunca cihaz kimliği biliniyorsa yeniden taramadan doğrudan tekrar bağlanılır ve kesinti süresi olay günlüğüne (ms) kaydedilir.
