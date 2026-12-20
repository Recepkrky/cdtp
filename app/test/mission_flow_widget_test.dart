import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/ble/simulated_robot_connection.dart';
import 'package:medibot/ble/telemetry.dart';
import 'package:medibot/evaluation/report_ledger.dart';
import 'package:medibot/main.dart';
import 'package:medibot/vision/config_repository.dart';

void main() {
  testWidgets('Uçtan uca test akışı: Statik Denge 30 sn otomatik bitiş ve zincir doğrulama', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('medibot_flow_test_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final repo = ConfigRepository(File('${tmp.path}/kurulum.json'));
    final ledger = ReportLedger(Directory('${tmp.path}/raporlar'));
    final sim = SimulatedRobotConnection(random: Random(3));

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
    sim.setForcedMode(RobotMode.balance);
    await tester.pump();

    // Görev seçimi -> Statik Denge
    await tester.tap(find.byTooltip('Test Başlat'));
    await tester.pumpAndSettle();
    expect(find.text('Statik Denge'), findsOneWidget);

    await tester.tap(find.text('Statik Denge'));
    await tester.pumpAndSettle();
    expect(find.text('Testi Başlat'), findsOneWidget);

    // Testi başlat ve 30,5 sn ilerlet (otomatik bitiş)
    await tester.tap(find.text('Testi Başlat'));
    await tester.pump();
    for (var i = 0; i < 31; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();

    expect(find.textContaining('GEÇTİ'), findsOneWidget);
    expect(find.textContaining('SHA-256 Özeti:'), findsOneWidget);
    expect(ledger.audit().reports.length, 1);
    expect(ledger.audit().isIntact, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
