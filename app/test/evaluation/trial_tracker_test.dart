import 'dart:io';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/ble/telemetry.dart';
import 'package:medibot/evaluation/mission_type.dart';
import 'package:medibot/evaluation/report_ledger.dart';
import 'package:medibot/evaluation/test_recorder.dart';
import 'package:medibot/evaluation/trial_tracker.dart';
import 'package:medibot/vision/field_config.dart';
import 'package:medibot/vision/robot_localizer.dart';

TestRecorder _integratedRun({required bool pass, required TrialBadge badge}) {
  const field = FieldConfig(widthCm: 150, depthCm: 100);
  var now = DateTime.utc(2026, 12, 20, 15, 0, 0);
  return withClock(Clock(() => now), () {
    final r = TestRecorder(mission: MissionType.integrated);
    r.start(
      cameraCalibrated: true,
      simulatedRobot: false,
      fieldConfigJson: field.toJson(),
      trialJson: badge.toJson(),
    );
    r.recordTelemetry(
      TelemetrySample(
        robotMillis: 0,
        tiltDeg: pass ? 1.0 : 50.0,
        isCharging: false,
      ),
    );
    now = DateTime.utc(2026, 12, 20, 15, 0, 2);
    r.recordTelemetry(
      const TelemetrySample(robotMillis: 2000, tiltDeg: 2.0, isCharging: true),
    );
    r.recordPose(
      const RobotPose(
        timestamp: Duration(seconds: 2),
        positionCm: Point(5, 50),
        headingDeg: 180,
      ),
    );
    now = DateTime.utc(2026, 12, 20, 15, 0, 5);
    r.recordTelemetry(
      const TelemetrySample(robotMillis: 5000, tiltDeg: 2.1, isCharging: true),
    );
    r.finish(autoFinished: true);
    return r;
  });
}

void main() {
  test('TrialSeriesSummary 4 denemeyi ve /20 ön puanı raporlardan çıkarır', () {
    final dir = Directory.systemTemp.createTempSync('medibot_trial_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ledger = ReportLedger(Directory('${dir.path}/raporlar'));

    expect(TrialSeriesSummary.nextTrial(const []).displayLabel, 'Deneme 1/4 · Seri 1');

    // Seri 1: 3 geçti, 1 kaldı -> 15/20
    final outcomes = [true, false, true, true];
    for (final ok in outcomes) {
      final next = TrialSeriesSummary.nextTrial(ledger.audit().reports);
      ledger.commit(_integratedRun(pass: ok, badge: next));
    }

    final series = TrialSeriesSummary.extractAll(ledger.audit().reports);
    expect(series.length, 1);
    expect(series.first.isComplete, isTrue);
    expect(series.first.preliminaryPoints, 15);

    // 4 deneme bitince otomatik Seri 2'ye geçer
    final nextAfter = TrialSeriesSummary.nextTrial(ledger.audit().reports);
    expect(nextAfter.series, 2);
    expect(nextAfter.attempt, 1);
  });
}
