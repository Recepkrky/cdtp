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
/// Bilinmeyen alanlar yok sayılır; eksik alanlar null bırakılır.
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
    return TelemetrySample(
      robotMillis: _toInt(map['t']),
      batteryPercent: _toInt(map['bat']),
      batteryVolts: _toDouble(map['vbat']),
      isCharging: map['chg'] is bool ? map['chg'] as bool : null,
      tiltDeg: _toDouble(map['tilt']),
      mode: RobotMode.tryParse(map['state']),
      odometerMeters: _toDouble(map['odo']),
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
  static double? _toDouble(Object? value) => value is num ? value.toDouble() : null;
}
