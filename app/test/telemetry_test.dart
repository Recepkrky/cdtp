import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/ble/telemetry.dart';

void main() {
  group('TelemetrySample', () {
    test('tam JSON paketini doğru çözer ve geri yazar', () {
      const raw =
          '{"t":12400,"bat":84,"vbat":11.9,"chg":false,"tilt":-0.8,"state":"balance","odo":0.45,"cmd":"stop"}';
      final sample = TelemetrySample.parseJson(raw);

      expect(sample.robotMillis, 12400);
      expect(sample.batteryPercent, 84);
      expect(sample.batteryVolts, 11.9);
      expect(sample.isCharging, false);
      expect(sample.tiltDeg, -0.8);
      expect(sample.mode, RobotMode.balance);
      expect(sample.odometerMeters, 0.45);
      expect(sample.gloveCommand, GloveDirection.stop);

      final roundTrip = sample.toJson();
      expect(roundTrip['bat'], 84);
      expect(roundTrip['state'], 'balance');
      expect(roundTrip['cmd'], 'stop');
    });

    test('eksik ve bilinmeyen alanlarda hata fırlatmaz (ileriye uyumluluk)', () {
      const raw = '{"t":500,"tilt":2.1,"state":"future_mode","extra_sensor":42}';
      final sample = TelemetrySample.parseJson(raw);

      expect(sample.robotMillis, 500);
      expect(sample.tiltDeg, 2.1);
      expect(sample.batteryPercent, isNull);
      expect(sample.isCharging, isNull);
      expect(sample.mode, isNull);
      expect(sample.gloveCommand, isNull);
    });

    test('JSON nesnesi olmayan girdide FormatException fırlatır', () {
      expect(() => TelemetrySample.parseJson('[1, 2, 3]'), throwsFormatException);
      expect(() => TelemetrySample.parseJson('bozuk'), throwsFormatException);
    });
  });
}
