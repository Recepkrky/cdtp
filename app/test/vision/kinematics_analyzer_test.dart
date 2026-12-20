import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/vision/kinematics_analyzer.dart';
import 'package:medibot/vision/robot_localizer.dart';

void main() {
  group('KinematicsAnalyzer', () {
    test('ileri ve geri hareketi, yol uzunluğunu ve net mesafeyi doğru hesaplar', () {
      final k = KinematicsAnalyzer();
      // +x yönünde 20 cm/s ile 100 cm ileri
      for (var i = 0; i <= 50; i++) {
        k.addPose(
          RobotPose(
            timestamp: Duration(milliseconds: i * 100),
            positionCm: Point(i * 2.0, 50.0),
            headingDeg: 0,
          ),
        );
      }

      final snap = k.snapshot(const Duration(milliseconds: 5000));
      expect(snap.state, KinematicsState.moving);
      expect(snap.direction, TravelDirection.forward);
      expect(snap.speedCmPerSec, closeTo(20.0, 0.5));
      expect(k.netDistanceCm, closeTo(100.0, 0.1));
      expect(k.totalPathCm, closeTo(100.0, 0.1));
    });

    test('yerinde sola dönüşü ve ±180° geçişini sıçramasız yakalar', () {
      final k = KinematicsAnalyzer();
      k.addPose(
        const RobotPose(
          timestamp: Duration(milliseconds: 0),
          positionCm: Point(50, 50),
          headingDeg: 170,
        ),
      );
      k.addPose(
        const RobotPose(
          timestamp: Duration(milliseconds: 500),
          positionCm: Point(50, 50),
          headingDeg: -170, // +20° sola döndü -> +40°/s
        ),
      );

      final snap = k.snapshot(const Duration(milliseconds: 500));
      expect(snap.state, KinematicsState.turning);
      expect(snap.direction, TravelDirection.left);
      expect(snap.turnDegPerSec, closeTo(40.0, 0.1));
    });

    test('durağan robotta 3 cm altındaki titreşim sahte yol biriktirmez', () {
      final k = KinematicsAnalyzer();
      for (var i = 0; i < 40; i++) {
        k.addPose(
          RobotPose(
            timestamp: Duration(milliseconds: i * 100),
            positionCm: Point(50.0 + (i.isEven ? 0.8 : -0.8), 50.0),
            headingDeg: 0,
          ),
        );
      }
      expect(k.totalPathCm, lessThan(2.0));
      expect(k.snapshot(const Duration(milliseconds: 4000)).state, KinematicsState.staticBalance);
    });

    test('eğim 5° üzerindeyse Toparlanıyor, 1 sn veri gelmezse Bilinmiyor olur', () {
      final k = KinematicsAnalyzer();
      k.addPose(
        const RobotPose(
          timestamp: Duration.zero,
          positionCm: Point(50, 50),
          headingDeg: 0,
        ),
      );
      expect(
        k.snapshot(const Duration(milliseconds: 200), tiltDeg: -7.2).state,
        KinematicsState.recovering,
      );
      expect(
        k.snapshot(const Duration(milliseconds: 1500), tiltDeg: 0.5).state,
        KinematicsState.unknown,
      );
    });
  });
}
