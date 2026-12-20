import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'protocol.dart';
import 'telemetry.dart';

enum ConnectionPhase {
  idle('Hazır'),
  bluetoothOff('Bluetooth Kapalı'),
  scanning('Robot Aranıyor'),
  connecting('Bağlanıyor'),
  connected('Bağlı'),
  reconnecting('Yeniden Bağlanıyor'),
  error('Hata');

  const ConnectionPhase(this.label);
  final String label;
}

class LinkLogEntry {
  const LinkLogEntry(this.timestamp, this.message);

  final DateTime timestamp;
  final String message;
}

/// Gerçek BLE bağlantısı ile simülasyon bağlantısının ortak arayüzü.
abstract class RobotConnection extends ChangeNotifier {
  static const int _maxLogs = 200;

  ConnectionPhase _phase = ConnectionPhase.idle;
  String? _deviceName;
  TelemetrySample? _latest;
  DateTime? _lastPacketAt;
  int _packetCount = 0;
  int? _lastOutageMs;
  bool _disposed = false;
  final List<LinkLogEntry> _logs = [];

  bool get isSimulated;
  ConnectionPhase get phase => _phase;
  String? get deviceName => _deviceName;
  TelemetrySample? get latestTelemetry => _latest;
  DateTime? get lastPacketAt => _lastPacketAt;
  int get packetCount => _packetCount;
  int? get lastOutageMs => _lastOutageMs;
  List<LinkLogEntry> get logs => List.unmodifiable(_logs);

  Duration? get timeSinceLastPacket {
    final ts = _lastPacketAt;
    if (ts == null) return null;
    final delta = clock.now().difference(ts);
    return delta.isNegative ? Duration.zero : delta;
  }

  /// Bağlıyken 2,5 sn'den uzun süredir veri gelmiyorsa true döner.
  bool get isStale {
    if (_phase != ConnectionPhase.connected) return false;
    final age = timeSinceLastPacket;
    if (age == null) return false;
    return age > BleProtocol.staleThreshold;
  }

  Future<void> start();
  Future<void> stop();
  Future<bool> sendPing();

  @protected
  void updatePhase(ConnectionPhase next) {
    if (_phase == next || _disposed) return;
    _phase = next;
    notifyListeners();
  }

  @protected
  void updateDeviceName(String? name) {
    if (_deviceName == name || _disposed) return;
    _deviceName = name;
    notifyListeners();
  }

  @protected
  void recordOutageMs(int ms) {
    if (_disposed) return;
    _lastOutageMs = ms;
    notifyListeners();
  }

  @protected
  void pushTelemetry(TelemetrySample sample) {
    if (_disposed) return;
    final prevMs = _latest?.robotMillis;
    final curMs = sample.robotMillis;
    if (prevMs != null && curMs != null && curMs < prevMs) {
      addLog('Robot zaman sayacı sıfırlandı (yeniden başlamış olabilir)');
    }
    _latest = sample;
    _lastPacketAt = clock.now();
    _packetCount++;
    notifyListeners();
  }

  @protected
  void addLog(String message) {
    if (_disposed) return;
    _logs.add(LinkLogEntry(clock.now(), message));
    if (_logs.length > _maxLogs) {
      _logs.removeAt(0);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
