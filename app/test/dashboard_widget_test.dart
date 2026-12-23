import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/ble/simulated_robot_connection.dart';
import 'package:medibot/evaluation/report_ledger.dart';
import 'package:medibot/main.dart';
import 'package:medibot/vision/config_repository.dart';

void main() {
  testWidgets('DashboardScreen simülasyon verilerini, Ping ve Kurulum ekranını açar', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('medibot_dash_test_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final repo = ConfigRepository(File('${tmp.path}/kurulum.json'));
    final ledger = ReportLedger(Directory('${tmp.path}/raporlar'));
    final sim = SimulatedRobotConnection(random: Random(1));
    await tester.pumpWidget(
      MediBotApp(
        configRepository: repo,
        ledger: ledger,
        initialConnection: sim,
        enableCamera: false,
      ),
    );
    final startFuture = sim.start();
    await tester.pump(const Duration(milliseconds: 600));
    await startFuture;
    await tester.pump();

    expect(find.text('MediBot'), findsOneWidget);
    expect(find.text('Wi-Fi'), findsOneWidget);
    expect(find.text('BLE'), findsOneWidget);
    expect(find.text('Pil'), findsOneWidget);
    expect(find.text('Eğim'), findsOneWidget);
    expect(find.text('Ping'), findsOneWidget);

    final before = sim.packetCount;
    await tester.tap(find.text('Ping'));
    await tester.pump();
    expect(sim.packetCount, greaterThan(before));

    await tester.scrollUntilVisible(find.text('Simülasyon Araçları'), 200);
    expect(find.text('Simülasyon Araçları'), findsOneWidget);

    await tester.tap(find.byTooltip('Kurulum Ölçüleri'));
    await tester.pumpAndSettle();
    expect(find.text('Kurulum Ölçüleri'), findsOneWidget);
    expect(find.text('Üst Tek (ID 10)'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
