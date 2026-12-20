import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/ble/robot_connection.dart';
import 'package:medibot/ble/simulated_robot_connection.dart';
import 'package:medibot/ble/telemetry.dart';

void main() {
  group('SimulatedRobotConnection', () {
    test('bağlanır, paket üretir, ping yanıtlar ve kopma sonrası geri bağlanır', () async {
      final sim = SimulatedRobotConnection(random: Random(7));
      addTearDown(sim.dispose);

      await sim.start();
      expect(sim.phase, ConnectionPhase.connected);
      expect(sim.packetCount, greaterThanOrEqualTo(1));
      expect(sim.latestTelemetry, isNotNull);

      final countBeforePing = sim.packetCount;
      final ok = await sim.sendPing();
      expect(ok, isTrue);
      expect(sim.packetCount, countBeforePing + 1);

      sim.setForcedMode(RobotMode.charging);
      expect(sim.latestTelemetry?.mode, RobotMode.charging);
      expect(sim.latestTelemetry?.isCharging, isTrue);

      await sim.simulateDrop(duration: const Duration(milliseconds: 80));
      expect(sim.phase, ConnectionPhase.connected);
      expect(sim.lastOutageMs, isNotNull);
      expect(sim.lastOutageMs!, greaterThanOrEqualTo(50));
    });
  });
}
