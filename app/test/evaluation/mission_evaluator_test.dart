import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/ble/telemetry.dart';
import 'package:medibot/evaluation/mission_evaluator.dart';
import 'package:medibot/evaluation/mission_type.dart';
import 'package:medibot/evaluation/test_recorder.dart';
import 'package:medibot/vision/field_config.dart';
import 'package:medibot/vision/kinematics_analyzer.dart';
import 'package:medibot/vision/robot_localizer.dart';

void main() {
  group('Statik Denge', () {
    test('30 sn boyunca 45° altı eğimde GEÇTİ verir', () {
      var now = DateTime.utc(2026, 12, 20, 12, 0, 0);
      withClock(Clock(() => now), () {
        final r = TestRecorder(mission: MissionType.staticBalance);
        final auto = AutoFinishMonitor(MissionType.staticBalance);
        r.start(cameraCalibrated: false, simulatedRobot: false);

        for (var s = 0; s <= 30; s++) {
          now = DateTime.utc(2026, 12, 20, 12, 0, s);
          r.recordTelemetry(TelemetrySample(robotMillis: s * 1000, tiltDeg: 1.5));
          if (s < 30) expect(auto.shouldFinish(r), isFalse);
        }
        expect(auto.shouldFinish(r), isTrue);
        r.finish(autoFinished: true);

        final res = evaluateMission(r);
        expect(res.verdict, Verdict.pass);
      });
    });

    test('eğim 45° aşarsa KALDI verir', () {
      var now = DateTime.utc(2026, 12, 20, 12, 0, 0);
      withClock(Clock(() => now), () {
        final r = TestRecorder(mission: MissionType.staticBalance);
        r.start(cameraCalibrated: false, simulatedRobot: false);
        for (var s = 0; s <= 30; s++) {
          now = DateTime.utc(2026, 12, 20, 12, 0, s);
          r.recordTelemetry(
            TelemetrySample(robotMillis: s * 1000, tiltDeg: s == 12 ? 48.0 : 1.0),
          );
        }
        r.finish(autoFinished: true);
        expect(evaluateMission(r).verdict, Verdict.fail);
      });
    });

    test('eğim verisinde 3 sn üstü boşluk varsa DEĞERLENDİRİLMEDİ verir', () {
      var now = DateTime.utc(2026, 12, 20, 12, 0, 0);
      withClock(Clock(() => now), () {
        final r = TestRecorder(mission: MissionType.staticBalance);
        r.start(cameraCalibrated: false, simulatedRobot: false);
        r.recordTelemetry(const TelemetrySample(robotMillis: 0, tiltDeg: 1.0));
        now = DateTime.utc(2026, 12, 20, 12, 0, 30);
        r.recordTelemetry(const TelemetrySample(robotMillis: 30000, tiltDeg: 1.0));
        r.finish(autoFinished: true);
        expect(evaluateMission(r).verdict, Verdict.inconclusive);
      });
    });
  });

  group('Robot Yönlendirmesi', () {
    test('doğru yön + 100 cm net mesafe GEÇTİ ve 3 sn durunca otomatik bitiş', () {
      var now = DateTime.utc(2026, 12, 20, 12, 0, 0);
      withClock(Clock(() => now), () {
        final r = TestRecorder(mission: MissionType.guidance);
        final auto = AutoFinishMonitor(MissionType.guidance);
        r.start(
          cameraCalibrated: true,
          simulatedRobot: false,
          expectedDirection: TravelDirection.forward,
        );
        r.recordPose(
          const RobotPose(
            timestamp: Duration.zero,
            positionCm: Point(20, 50),
            headingDeg: 0,
          ),
        );

        now = DateTime.utc(2026, 12, 20, 12, 0, 5);
        const endPose = RobotPose(
          timestamp: Duration(seconds: 5),
          positionCm: Point(120, 52),
          headingDeg: 0,
        );
        r.recordPose(endPose);
        expect(
          auto.shouldFinish(
            r,
            netDistanceCm: 100.0,
            kinematicsState: KinematicsState.staticBalance,
          ),
          isFalse,
        );

        now = DateTime.utc(2026, 12, 20, 12, 0, 8);
        expect(
          auto.shouldFinish(
            r,
            netDistanceCm: 100.0,
            kinematicsState: KinematicsState.staticBalance,
          ),
          isTrue,
        );
        r.finish(totalPathCm: 102, netDistanceCm: 100.0, lastPose: endPose, autoFinished: true);

        expect(evaluateMission(r).verdict, Verdict.pass);
      });
    });

    test('ters yöne giderse KALDI verir', () {
      var now = DateTime.utc(2026, 12, 20, 12, 0, 0);
      withClock(Clock(() => now), () {
        final r = TestRecorder(mission: MissionType.guidance);
        r.start(
          cameraCalibrated: true,
          simulatedRobot: false,
          expectedDirection: TravelDirection.forward,
        );
        r.recordPose(
          const RobotPose(timestamp: Duration.zero, positionCm: Point(120, 50), headingDeg: 180),
        );
        now = DateTime.utc(2026, 12, 20, 12, 0, 5);
        const endPose = RobotPose(
          timestamp: Duration(seconds: 5),
          positionCm: Point(20, 50),
          headingDeg: 180,
        );
        r.recordPose(endPose);
        r.finish(totalPathCm: 100, netDistanceCm: 100, lastPose: endPose);
        expect(evaluateMission(r).verdict, Verdict.fail);
      });
    });
  });

  group('Şarj Etme ve Bütünleşik Görev (3 kaynaklı doğrulama)', () {
    const field = FieldConfig(widthCm: 150, depthCm: 100); // varsayılan istasyon (0, 50)

    test('chg geçişi + sabit eğim + istasyona ≤ 15 cm uzaklık GEÇTİ verir', () {
      var now = DateTime.utc(2026, 12, 20, 12, 0, 0);
      withClock(Clock(() => now), () {
        final r = TestRecorder(mission: MissionType.integrated);
        final auto = AutoFinishMonitor(MissionType.integrated);
        r.start(
          cameraCalibrated: true,
          simulatedRobot: false,
          fieldConfigJson: field.toJson(),
        );

        r.recordTelemetry(const TelemetrySample(robotMillis: 0, tiltDeg: 1.0, isCharging: false));
        now = DateTime.utc(2026, 12, 20, 12, 0, 2);
        r.recordTelemetry(const TelemetrySample(robotMillis: 2000, tiltDeg: 2.5, isCharging: true));
        r.recordPose(
          const RobotPose(
            timestamp: Duration(seconds: 2),
            positionCm: Point(6, 52), // (0, 50)'ye ~6.3 cm
            headingDeg: 180,
          ),
        );
        expect(auto.shouldFinish(r), isFalse);

        now = DateTime.utc(2026, 12, 20, 12, 0, 4);
        r.recordTelemetry(const TelemetrySample(robotMillis: 4000, tiltDeg: 2.7, isCharging: true));
        now = DateTime.utc(2026, 12, 20, 12, 0, 5);
        r.recordTelemetry(const TelemetrySample(robotMillis: 5000, tiltDeg: 2.6, isCharging: true));
        expect(auto.shouldFinish(r), isTrue);

        r.finish(autoFinished: true);
        expect(evaluateMission(r).verdict, Verdict.pass);
      });
    });

    test('robot istasyondan 40 cm uzaktaysa KALDI verir', () {
      var now = DateTime.utc(2026, 12, 20, 12, 0, 0);
      withClock(Clock(() => now), () {
        final r = TestRecorder(mission: MissionType.charging);
        r.start(
          cameraCalibrated: true,
          simulatedRobot: false,
          fieldConfigJson: field.toJson(),
        );
        r.recordTelemetry(const TelemetrySample(robotMillis: 0, tiltDeg: 1.0, isCharging: false));
        now = DateTime.utc(2026, 12, 20, 12, 0, 2);
        r.recordTelemetry(const TelemetrySample(robotMillis: 2000, tiltDeg: 2.0, isCharging: true));
        r.recordPose(
          const RobotPose(
            timestamp: Duration(seconds: 2),
            positionCm: Point(40, 50),
            headingDeg: 180,
          ),
        );
        now = DateTime.utc(2026, 12, 20, 12, 0, 5);
        r.recordTelemetry(const TelemetrySample(robotMillis: 5000, tiltDeg: 2.1, isCharging: true));
        r.finish(autoFinished: true);
        expect(evaluateMission(r).verdict, Verdict.fail);
      });
    });
  });
}
