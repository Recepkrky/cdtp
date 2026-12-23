import 'dart:convert';

enum RobotMode {
  idle('Beklemede'),
  balance('Dengede'),
  moving('Hareket Ediyor'),
  turning('Dönüyor'),
  recovering('Toparlanıyor'),
  docking('İstasyona Yerleşiyor'),
  charging('Şarj Oluyor');

  const RobotMode(this.label);
  final String label;

  static RobotMode? tryParse(Object? raw) {
    if (raw is! String) return null;
    for (final mode in values) {
      if (mode.name == raw) return mode;
    }
    return null;
  }
}

enum GloveDirection {
  none('Yok'),
  forward('İleri'),
  backward('Geri'),
  left('Sol'),
  right('Sağ'),
  stop('Dur');

  const GloveDirection(this.label);
  final String label;

  static GloveDirection? tryParse(Object? raw) {
    if (raw is! String) return null;
    for (final dir in values) {
      if (dir.name == raw) return dir;
    }
    return null;
  }
}

/// Robottan 1 Hz sıklıkla gelen tek bir telemetri paketi.
/// Hem standart MediBot BLE/Wi-Fi JSON'ını hem Enes'in ESP32 `/s` JSON'ını
/// (`a`, `sp`, `v`, `x`, `bal`, `mot`) otomatik destekler.
class TelemetrySample {
  const TelemetrySample({
    this.robotMillis,
    this.batteryPercent,
    this.batteryVolts,
    this.isCharging,
    this.tiltDeg,
    this.mode,
    this.odometerMeters,
    this.gloveCommand,
  });

  /// Enes'in step motor kodundaki 1 metre başına adım sayısı (`SPM = 15670`).
  static const double stepsPerMeter = 15670.0;

  final int? robotMillis;
  final int? batteryPercent;
  final double? batteryVolts;
  final bool? isCharging;
  final double? tiltDeg;
  final RobotMode? mode;
  final double? odometerMeters;
  final GloveDirection? gloveCommand;

  factory TelemetrySample.parseJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Telemetri JSON nesnesi bekleniyordu');
    }
    return TelemetrySample.fromMap(decoded);
  }

  factory TelemetrySample.fromMap(Map<String, dynamic> map) {
    final charging = _toBool(map['chg']);

    // Eğim: doğrudan `tilt` varsa onu al; yoksa Enes'in `a - sp` sapmasını kullan.
    double? tilt = _toDouble(map['tilt']);
    if (tilt == null) {
      final rawAngle = _toDouble(map['a']);
      if (rawAngle != null) {
        final sp = _toDouble(map['sp']) ?? 0.0;
        tilt = ((rawAngle - sp) * 10.0).round() / 10.0;
      }
    }

    // Encoder/step yolu: doğrudan `odo` varsa onu al; yoksa `x / 15670` (metre).
    double? odo = _toDouble(map['odo']);
    if (odo == null) {
      final rawSteps = _toDouble(map['x']);
      if (rawSteps != null) {
        odo = ((rawSteps / stepsPerMeter) * 100.0).round() / 100.0;
      }
    }

    // Robot durumu: `state` varsa onu al; yoksa Enes'in `bal`, `v`, `a-sp` alanlarından çıkar.
    RobotMode? mode = RobotMode.tryParse(map['state']);
    if (mode == null && map.containsKey('bal')) {
      final bal = _toBool(map['bal']) ?? false;
      final speedSteps = _toDouble(map['v']) ?? 0.0;
      if (charging == true) {
        mode = RobotMode.charging;
      } else if (!bal) {
        mode = RobotMode.idle;
      } else if (tilt != null && tilt.abs() > 5.0) {
        mode = RobotMode.recovering;
      } else if (speedSteps.abs() > 150.0) {
        mode = RobotMode.moving;
      } else {
        mode = RobotMode.balance;
      }
    }

    return TelemetrySample(
      robotMillis: _toInt(map['t']),
      batteryPercent: _toInt(map['bat']),
      batteryVolts: _toDouble(map['vbat']),
      isCharging: charging,
      tiltDeg: tilt,
      mode: mode,
      odometerMeters: odo,
      gloveCommand: GloveDirection.tryParse(map['cmd']),
    );
  }

  Map<String, Object?> toJson() => {
    if (robotMillis != null) 't': robotMillis,
    if (batteryPercent != null) 'bat': batteryPercent,
    if (batteryVolts != null) 'vbat': batteryVolts,
    if (isCharging != null) 'chg': isCharging,
    if (tiltDeg != null) 'tilt': tiltDeg,
    if (mode != null) 'state': mode!.name,
    if (odometerMeters != null) 'odo': odometerMeters,
    if (gloveCommand != null) 'cmd': gloveCommand!.name,
  };

  static int? _toInt(Object? value) => value is num ? value.toInt() : null;
  static double? _toDouble(Object? value) =>
      value is num ? value.toDouble() : null;

  static bool? _toBool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    return null;
  }
}
