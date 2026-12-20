// MediBot BLE protokol sabitleri.
// Doküman: docs/ble-protocol.md (v1).
// Bu UUID'ler yalnızca bizim projemize özgüdür; aynı laboratuvardaki diğer
// ekiplerin robotlarıyla karışmaz.
abstract final class BleProtocol {
  static const String deviceName = 'MEDIBOT-ROBOT';

  static const String serviceUuid = '335d1bfe-17eb-4725-8e33-cfeacb887096';
  static const String telemetryCharUuid = '19a19764-a383-4af4-b9c2-8011c85d5e7b';
  static const String controlCharUuid = 'bd06222c-612d-44b6-9a44-41864b91bab2';

  static const String pingCommand = 'ping';

  // JSON paketi ~120 bayta kadar çıkabilir; Android tarafında 185 istenir.
  static const int requestedMtu = 185;

  // 1 Hz telemetride bir paket kaçsa bile hemen alarm üretmemek için 2,5 sn.
  static const Duration staleThreshold = Duration(milliseconds: 2500);

  // Kopma sonrası yeniden deneme aralığı.
  static const Duration reconnectDelay = Duration(milliseconds: 300);
}
