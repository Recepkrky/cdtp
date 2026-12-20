import 'dart:math';

import 'robot_localizer.dart';

enum KinematicsState {
  moving('Hareket Ediyor'),
  turning('Dönüyor'),
  staticBalance('Statik Denge'),
  recovering('Toparlanıyor'),
  unknown('Bilinmiyor');

  const KinematicsState(this.label);
  final String label;
}

enum TravelDirection {
  forward('İleri'),
  backward('Geri'),
  left('Sol'),
  right('Sağ'),
  none('—');

  const TravelDirection(this.label);
  final String label;
}

class KinematicsSnapshot {
  const KinematicsSnapshot({
    required this.state,
    required this.direction,
    required this.speedCmPerSec,
    required this.turnDegPerSec,
  });

  final KinematicsState state;
  final TravelDirection direction;
  final double speedCmPerSec;
  final double turnDegPerSec;
}

/// Poz akışından hız, dönüş hızı, hareket durumu, yön, yol uzunluğu ve net
/// yer değiştirmeyi hesaplar.
class KinematicsAnalyzer {
  KinematicsAnalyzer({
    this.velocityWindow = const Duration(milliseconds: 500),
    this.movingSpeedThresholdCmPerS = 5.0,
    this.turningRateThresholdDegPerS = 15.0,
    this.recoveringTiltThresholdDeg = 5.0,
    this.pathJitterDeadbandCm = 3.0,
    this.poseTimeout = const Duration(seconds: 1),
  });

  final Duration velocityWindow;
  final double movingSpeedThresholdCmPerS;
  final double turningRateThresholdDegPerS;
  final double recoveringTiltThresholdDeg;
  final double pathJitterDeadbandCm;
  final Duration poseTimeout;

  final List<RobotPose> _window = [];
  RobotPose? _firstPose;
  RobotPose? _lastPathAnchor;
  double _accumulatedPathCm = 0.0;

  RobotPose? get firstPose => _firstPose;
  RobotPose? get latestPose => _window.isEmpty ? null : _window.last;

  double get totalPathCm {
    final anchor = _lastPathAnchor;
    final latest = latestPose;
    if (anchor == null || latest == null) return 0.0;
    return _accumulatedPathCm + anchor.positionCm.distanceTo(latest.positionCm);
  }

  double get netDistanceCm {
    final first = _firstPose;
    final latest = latestPose;
    if (first == null || latest == null) return 0.0;
    return first.positionCm.distanceTo(latest.positionCm);
  }

  void reset() {
    _window.clear();
    _firstPose = null;
    _lastPathAnchor = null;
    _accumulatedPathCm = 0.0;
  }

  void addPose(RobotPose pose) {
    _firstPose ??= pose;
    _window.add(pose);
    _window.removeWhere((p) => pose.timestamp - p.timestamp > velocityWindow);

    final anchor = _lastPathAnchor;
    if (anchor == null) {
      _lastPathAnchor = pose;
    } else {
      final step = anchor.positionCm.distanceTo(pose.positionCm);
      if (step >= pathJitterDeadbandCm) {
        _accumulatedPathCm += step;
        _lastPathAnchor = pose;
      }
    }
  }

  KinematicsSnapshot snapshot(Duration now, {double? tiltDeg}) {
    final latest = latestPose;
    if (latest == null || now - latest.timestamp > poseTimeout) {
      return const KinematicsSnapshot(
        state: KinematicsState.unknown,
        direction: TravelDirection.none,
        speedCmPerSec: 0,
        turnDegPerSec: 0,
      );
    }

    var speed = 0.0;
    var turnRate = 0.0;
    var direction = TravelDirection.none;

    final oldest = _window.first;
    final dtSec = (latest.timestamp - oldest.timestamp).inMicroseconds / 1e6;
    if (dtSec > 0) {
      final delta = latest.positionCm - oldest.positionCm;
      speed = delta.magnitude / dtSec;
      turnRate = shortestAngleDiffDeg(oldest.headingDeg, latest.headingDeg) / dtSec;

      if (speed > movingSpeedThresholdCmPerS) {
        final headingRad = latest.headingDeg * pi / 180.0;
        final forwardDot = delta.x * cos(headingRad) + delta.y * sin(headingRad);
        direction = forwardDot >= 0
            ? TravelDirection.forward
            : TravelDirection.backward;
      } else if (turnRate.abs() > turningRateThresholdDegPerS) {
        direction = turnRate > 0 ? TravelDirection.left : TravelDirection.right;
      }
    }

    final KinematicsState state;
    if (tiltDeg != null && tiltDeg.abs() > recoveringTiltThresholdDeg) {
      state = KinematicsState.recovering;
    } else if (direction == TravelDirection.forward ||
        direction == TravelDirection.backward) {
      state = KinematicsState.moving;
    } else if (direction == TravelDirection.left ||
        direction == TravelDirection.right) {
      state = KinematicsState.turning;
    } else {
      state = KinematicsState.staticBalance;
    }

    return KinematicsSnapshot(
      state: state,
      direction: direction,
      speedCmPerSec: speed,
      turnDegPerSec: turnRate,
    );
  }
}

/// fromDeg'den toDeg'e en kısa açı farkı, (-180, 180].
double shortestAngleDiffDeg(double fromDeg, double toDeg) {
  final raw = (toDeg - fromDeg) % 360.0;
  return raw > 180.0 ? raw - 360.0 : raw;
}
