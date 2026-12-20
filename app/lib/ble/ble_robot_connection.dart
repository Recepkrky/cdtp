import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'protocol.dart';
import 'robot_connection.dart';
import 'telemetry.dart';

/// Gerçek ESP32 robotuna BLE üzerinden bağlanır.
///
/// Servis UUID'sine göre tarar, bağlanır ve kopma hâlinde cihazı yeniden
/// taramadan doğrudan tekrar bağlanmayı dener (hedef kesinti < 2 sn).
class BleRobotConnection extends RobotConnection {
  final Guid _serviceGuid = Guid(BleProtocol.serviceUuid);
  final Guid _telemetryGuid = Guid(BleProtocol.telemetryCharUuid);
  final Guid _controlGuid = Guid(BleProtocol.controlCharUuid);

  BluetoothDevice? _device;
  BluetoothCharacteristic? _controlChar;

  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;

  bool _active = false;
  bool _connecting = false;
  DateTime? _disconnectedAt;

  @override
  bool get isSimulated => false;

  bool get _isBluetoothOn =>
      FlutterBluePlus.adapterStateNow == BluetoothAdapterState.on;

  @override
  Future<void> start() async {
    if (_active) return;
    _active = true;
    addLog('BLE bağlantısı başlatıldı');

    if (!await FlutterBluePlus.isSupported) {
      addLog('Bu cihaz Bluetooth LE desteklemiyor');
      updatePhase(ConnectionPhase.error);
      return;
    }

    _adapterSub = FlutterBluePlus.adapterState.listen(_handleAdapterState);
  }

  @override
  Future<void> stop() async {
    if (!_active) return;
    _active = false;
    await _adapterSub?.cancel();
    await _scanSub?.cancel();
    await _connSub?.cancel();
    _adapterSub = null;
    _scanSub = null;
    _connSub = null;
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    try {
      await _device?.disconnect();
    } catch (_) {}
    _device = null;
    _controlChar = null;
    addLog('BLE bağlantısı durduruldu');
    updatePhase(ConnectionPhase.idle);
  }

  @override
  Future<bool> sendPing() async {
    final control = _controlChar;
    if (control == null || phase != ConnectionPhase.connected) return false;
    try {
      await control.write(utf8.encode(BleProtocol.pingCommand));
      addLog('ping gönderildi');
      return true;
    } catch (e) {
      addLog('ping başarısız: $e');
      return false;
    }
  }

  void _handleAdapterState(BluetoothAdapterState state) {
    if (!_active) return;
    if (state != BluetoothAdapterState.on) {
      addLog('Bluetooth kapalı ($state)');
      updatePhase(ConnectionPhase.bluetoothOff);
      return;
    }
    if (_device == null) {
      _startScan();
    } else {
      _reconnectLoop();
    }
  }

  Future<void> _startScan() async {
    updatePhase(ConnectionPhase.scanning);
    await _scanSub?.cancel();
    _scanSub = FlutterBluePlus.onScanResults.listen(
      (results) {
        if (!_active || results.isEmpty || _device != null) return;
        final match = results.last;
        _device = match.device;
        final advName = match.advertisementData.advName;
        updateDeviceName(advName.isEmpty ? BleProtocol.deviceName : advName);
        addLog('Robot bulundu: ${match.device.remoteId} (RSSI ${match.rssi})');
        FlutterBluePlus.stopScan();
        _watchConnection(match.device);
        _reconnectLoop();
      },
      onError: (Object err) => addLog('Tarama hatası: $err'),
    );

    try {
      await FlutterBluePlus.startScan(withServices: [_serviceGuid]);
    } catch (e) {
      addLog('Tarama başlatılamadı: $e');
      updatePhase(ConnectionPhase.error);
    }
  }

  void _watchConnection(BluetoothDevice device) {
    _connSub?.cancel();
    _connSub = device.connectionState.listen((state) {
      if (!_active || state != BluetoothConnectionState.disconnected) return;
      if (phase != ConnectionPhase.connected) return;
      _disconnectedAt = clock.now();
      _controlChar = null;
      final reason = device.disconnectReason?.description ?? 'sebep bilinmiyor';
      addLog('Bağlantı koptu ($reason)');
      updatePhase(ConnectionPhase.reconnecting);
      _reconnectLoop();
    });
  }

  Future<void> _reconnectLoop() async {
    final device = _device;
    if (device == null || _connecting) return;
    _connecting = true;
    try {
      while (_active && _isBluetoothOn && !device.isConnected) {
        if (phase != ConnectionPhase.reconnecting) {
          updatePhase(ConnectionPhase.connecting);
        }
        try {
          await device.connect(
            license: License.nonprofit,
            timeout: const Duration(seconds: 5),
            mtu: BleProtocol.requestedMtu,
          );
          await _discoverAndSubscribe(device);
        } catch (e) {
          addLog('Bağlantı denemesi başarısız: $e');
          try {
            await device.disconnect();
          } catch (_) {}
          await Future<void>.delayed(BleProtocol.reconnectDelay);
        }
      }
    } finally {
      _connecting = false;
    }
  }

  Future<void> _discoverAndSubscribe(BluetoothDevice device) async {
    final services = await device.discoverServices();
    final service = services.where((s) => s.uuid == _serviceGuid).firstOrNull;
    if (service == null) {
      throw StateError('MediBot BLE servisi bulunamadı');
    }

    BluetoothCharacteristic? findChar(Guid uuid) =>
        service.characteristics.where((c) => c.uuid == uuid).firstOrNull;

    final telemetry = findChar(_telemetryGuid);
    final control = findChar(_controlGuid);
    if (telemetry == null || control == null) {
      throw StateError('Gerekli BLE karakteristikleri bulunamadı');
    }

    final valueSub = telemetry.onValueReceived.listen(_handleBytes);
    device.cancelWhenDisconnected(valueSub);
    await telemetry.setNotifyValue(true);
    _controlChar = control;

    final lostAt = _disconnectedAt;
    if (lostAt == null) {
      addLog('Bağlandı (MTU ${device.mtuNow})');
    } else {
      final outageMs = clock.now().difference(lostAt).inMilliseconds;
      recordOutageMs(outageMs);
      addLog('Yeniden bağlandı (kesinti $outageMs ms)');
      _disconnectedAt = null;
    }
    updatePhase(ConnectionPhase.connected);

    // İlk bildirimi beklemeden son telemetriyi hemen oku.
    try {
      final initial = await telemetry.read();
      _handleBytes(initial);
    } catch (_) {}
  }

  void _handleBytes(List<int> bytes) {
    if (bytes.isEmpty) return;
    try {
      final raw = utf8.decode(bytes);
      pushTelemetry(TelemetrySample.parseJson(raw));
    } on FormatException catch (e) {
      addLog('Geçersiz telemetri paketi: ${e.message}');
    }
  }
}
