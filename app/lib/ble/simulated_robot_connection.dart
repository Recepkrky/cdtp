import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';

import 'protocol.dart';
import 'robot_connection.dart';
import 'telemetry.dart';

/// Gerçek robot olmadan geliştirme ve arayüz testi için 1 Hz telemetri üreten
/// simülasyon bağlantısı.
class SimulatedRobotConnection extends RobotConnection {
  SimulatedRobotConnection({Random? random}) : _random = random ?? Random();

  final Random _random;
  DateTime? _startedAt;
  Timer? _timer;
  bool _active = false;
  double _battery = 91.0;
  double _odoMeters = 0.0;
  int _tick = 0;
  RobotMode? _forcedMode;

  @override
  bool get isSimulated => true;

  RobotMode? get forcedMode => _forcedMode;

  void setForcedMode(RobotMode? mode) {
    _forcedMode = mode;
    addLog(mode == null ? 'Simülasyon: otomatik döngü' : 'Simülasyon modu: ${mode.label}');
    if (phase == ConnectionPhase.connected) {
      _emitPacket();
    }
  }

  @override
  Future<void> start() async {
    if (_active) return;
    _active = true;
    _startedAt = clock.now();
    addLog('Simülasyon bağlantısı başlatıldı');
    updatePhase(ConnectionPhase.scanning);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!_active) return;
    updateDeviceName('${BleProtocol.deviceName} (Simülasyon)');
    _enterConnected();
  }

  @override
  Future<void> stop() async {
    if (!_active) return;
    _active = false;
    _timer?.cancel();
    _timer = null;
    addLog('Simülasyon durduruldu');
    updatePhase(ConnectionPhase.idle);
  }

  @override
  Future<bool> sendPing() async {
    if (phase != ConnectionPhase.connected) return false;
    addLog('ping gönderildi (simülasyon)');
    _emitPacket();
    return true;
  }

  /// Kopma ve otomatik yeniden bağlanma akışını test etmek için.
  Future<void> simulateDrop({Duration duration = const Duration(seconds: 3)}) async {
    if (!_active || phase != ConnectionPhase.connected) return;
    _timer?.cancel();
    _timer = null;
    final lostAt = clock.now();
    addLog('Bağlantı koptu (simülasyon)');
    updatePhase(ConnectionPhase.reconnecting);
    await Future<void>.delayed(duration);
    if (!_active) return;
    final outageMs = clock.now().difference(lostAt).inMilliseconds;
    recordOutageMs(outageMs);
    addLog('Yeniden bağlandı (kesinti $outageMs ms)');
    _enterConnected();
  }

  void _enterConnected() {
    updatePhase(ConnectionPhase.connected);
    _emitPacket();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _emitPacket());
  }

  void _emitPacket() {
    if (!_active) return;
    _tick++;

    const autoSequence = [
      RobotMode.balance,
      RobotMode.moving,
      RobotMode.turning,
      RobotMode.recovering,
      RobotMode.docking,
      RobotMode.charging,
    ];
    final mode = _forcedMode ?? autoSequence[(_tick ~/ 6) % autoSequence.length];
    final isCharging = mode == RobotMode.charging;

    _battery = isCharging ? min(100.0, _battery + 0.4) : max(0.0, _battery - 0.08);
    if (mode == RobotMode.moving) {
      _odoMeters += 0.12;
    }

    final noise = (_random.nextDouble() - 0.5) * 0.4;
    final double tilt;
    switch (mode) {
      case RobotMode.charging:
        tilt = 2.5 + noise * 0.3;
      case RobotMode.recovering:
        tilt = 7.5 * sin(_tick * 0.9) + noise;
      case RobotMode.idle:
        tilt = 0.0;
      case RobotMode.balance:
      case RobotMode.moving:
      case RobotMode.turning:
      case RobotMode.docking:
        tilt = 1.6 * sin(_tick * 0.6) + noise;
    }

    final GloveDirection cmd = switch (mode) {
      RobotMode.moving => GloveDirection.forward,
      RobotMode.turning => GloveDirection.left,
      RobotMode.balance || RobotMode.recovering => GloveDirection.stop,
      RobotMode.docking || RobotMode.charging || RobotMode.idle => GloveDirection.none,
    };

    final volts = 9.0 + 3.6 * (_battery / 100.0);
    final elapsedMs = clock.now().difference(_startedAt ?? clock.now()).inMilliseconds;

    pushTelemetry(
      TelemetrySample(
        robotMillis: elapsedMs,
        batteryPercent: _battery.round(),
        batteryVolts: double.parse(volts.toStringAsFixed(1)),
        isCharging: isCharging,
        tiltDeg: double.parse(tilt.toStringAsFixed(1)),
        mode: mode,
        odometerMeters: double.parse(_odoMeters.toStringAsFixed(2)),
        gloveCommand: cmd,
      ),
    );
  }
}
