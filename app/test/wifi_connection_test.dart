import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/ble/robot_connection.dart';
import 'package:medibot/ble/telemetry.dart';
import 'package:medibot/ble/wifi_robot_connection.dart';

void main() {
  group('WifiRobotConnection + Enes /s JSON', () {
    test('Enes ESP32 /s JSON çıktısını ve opsiyonel pil/şarj alanlarını doğru okur', () {
      const enesRaw =
          '{"a":2.35,"sp":0.50,"v":1200,"x":15670,"bal":1,"mot":1,'
          '"kp":6000.0,"kd":500.0,"kv":1.00,"kx":0.00,"inv":1}';
      final s1 = TelemetrySample.parseJson(enesRaw);
      expect(s1.tiltDeg, closeTo(1.9, 0.05));
      expect(s1.odometerMeters, closeTo(1.0, 0.01));
      expect(s1.mode, RobotMode.moving);
      expect(s1.batteryPercent, isNull);

      const enesWithBattery =
          '{"a":0.40,"sp":0.00,"v":0,"x":0,"bal":0,"mot":0,'
          '"bat":82,"vbat":11.8,"chg":1}';
      final s2 = TelemetrySample.parseJson(enesWithBattery);
      expect(s2.batteryPercent, 82);
      expect(s2.batteryVolts, 11.8);
      expect(s2.isCharging, isTrue);
      expect(s2.mode, RobotMode.charging);
    });

    test('yerel HTTP /s sunucusuna bağlanır, kopmayı algılar ve yeniden bağlanır', () async {
      var failRequests = false;
      var payload =
          '{"a":1.20,"sp":0.20,"v":0,"x":7835,"bal":1,"mot":1,"kp":6000,"kd":500,"kv":1,"kx":0,"inv":1}';

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) {
        if (failRequests) {
          req.response
            ..statusCode = HttpStatus.serviceUnavailable
            ..write('offline')
            ..close();
          return;
        }
        expect(req.uri.path, '/s');
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(payload)
          ..close();
      });

      final conn = WifiRobotConnection(
        host: server.address.address,
        port: server.port,
        pollInterval: const Duration(milliseconds: 80),
        requestTimeout: const Duration(milliseconds: 500),
      );
      addTearDown(conn.dispose);

      await conn.start();
      await Future<void>.delayed(const Duration(milliseconds: 220));
      expect(conn.phase, ConnectionPhase.connected);
      expect(conn.latestTelemetry?.tiltDeg, closeTo(1.0, 0.05));
      expect(conn.latestTelemetry?.odometerMeters, closeTo(0.5, 0.01));
      expect(conn.latestTelemetry?.mode, RobotMode.balance);

      // Kopma -> yeniden bağlanma testi
      failRequests = true;
      await Future<void>.delayed(const Duration(milliseconds: 220));
      expect(conn.phase, ConnectionPhase.reconnecting);

      payload = '{"a":6.50,"sp":0.00,"v":0,"x":7835,"bal":1,"mot":1,"bat":77,"vbat":11.6,"chg":0}';
      failRequests = false;
      await Future<void>.delayed(const Duration(milliseconds: 220));
      expect(conn.phase, ConnectionPhase.connected);
      expect(conn.lastOutageMs, isNotNull);
      expect(conn.latestTelemetry?.mode, RobotMode.recovering);
      expect(conn.latestTelemetry?.batteryPercent, 77);
      expect(conn.latestTelemetry?.isCharging, isFalse);
    });
  });
}
