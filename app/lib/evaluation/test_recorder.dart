import 'package:clock/clock.dart';

import '../ble/telemetry.dart';
import '../vision/kinematics_analyzer.dart';
import '../vision/robot_localizer.dart';
import 'mission_type.dart';

enum TestPhase { ready, running, finished }

enum RecordedEventKind { start, telemetry, link, pose, kinematics, end }

class RecordedEvent {
  const RecordedEvent({
    required this.offset,
    required this.kind,
    required this.payload,
  });

  final Duration offset;
  final RecordedEventKind kind;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => {
    't_ms': offset.inMilliseconds,
    'kind': kind.name,
    ...payload,
  };
}

/// Bir test oturumunun zaman damgalı olay günlüğü (M-04…M-08).
/// Yalnızca test sürerken gelen verileri kaydeder.
class TestRecorder {
  TestRecorder({required this.mission});

  /// Kamera pozları en fazla 10 Hz kaydedilir ki rapor gereksiz şişmesin.
  static const Duration poseLogInterval = Duration(milliseconds: 100);

  final MissionType mission;
  final List<RecordedEvent> _events = [];

  DateTime? _startedAt;
  DateTime? _endedAt;
  Duration? _lastPoseOffset;
  KinematicsState? _lastState;
  TravelDirection? _lastDirection;

  DateTime? get startedAt => _startedAt;
  DateTime? get endedAt => _endedAt;
  List<RecordedEvent> get events => List.unmodifiable(_events);

  TestPhase get phase {
    if (_startedAt == null) return TestPhase.ready;
    if (_endedAt == null) return TestPhase.running;
    return TestPhase.finished;
  }

  Duration get elapsed {
    final start = _startedAt;
    if (start == null) return Duration.zero;
    final end = _endedAt ?? clock.now();
    final diff = end.difference(start);
    return diff.isNegative ? Duration.zero : diff;
  }

  int eventCount(RecordedEventKind kind) =>
      _events.where((e) => e.kind == kind).length;

  void start({
    required bool cameraCalibrated,
    required bool simulatedRobot,
    Map<String, Object?>? fieldConfigJson,
    TravelDirection? expectedDirection,
    Map<String, Object?>? trialJson,
  }) {
    if (phase != TestPhase.ready) {
      throw StateError('Test zaten başlatıldı');
    }
    _startedAt = clock.now();
    _append(RecordedEventKind.start, {
      'mission': mission.name,
      'started_at': _startedAt!.toIso8601String(),
      'camera_calibrated': cameraCalibrated,
      'simulated_robot': simulatedRobot,
      'field': ?fieldConfigJson,
      'expected_direction': ?expectedDirection?.name,
      'trial': ?trialJson,
    });
  }

  void finish({
    double? totalPathCm,
    double? netDistanceCm,
    RobotPose? lastPose,
    bool autoFinished = false,
  }) {
    if (phase != TestPhase.running) {
      throw StateError('Test aktif değil');
    }
    _endedAt = clock.now();
    _append(RecordedEventKind.end, {
      'ended_at': _endedAt!.toIso8601String(),
      'duration_ms': elapsed.inMilliseconds,
      'finished_by': autoFinished ? 'auto' : 'operator',
      if (totalPathCm != null) 'path_cm': _round1(totalPathCm),
      if (netDistanceCm != null) 'net_cm': _round1(netDistanceCm),
      if (lastPose != null) 'last_pose': _encodePose(lastPose),
    });
  }

  void recordTelemetry(TelemetrySample sample) {
    _append(RecordedEventKind.telemetry, sample.toJson());
  }

  void recordLinkNote(String message) {
    _append(RecordedEventKind.link, {'message': message});
  }

  void recordPose(RobotPose pose) {
    if (phase != TestPhase.running) return;
    final nowOffset = elapsed;
    final prev = _lastPoseOffset;
    if (prev != null && nowOffset - prev < poseLogInterval) return;
    _lastPoseOffset = nowOffset;
    _append(RecordedEventKind.pose, _encodePose(pose));
  }

  void recordKinematics(KinematicsSnapshot snap) {
    if (phase != TestPhase.running) return;
    if (snap.state == _lastState && snap.direction == _lastDirection) return;
    _lastState = snap.state;
    _lastDirection = snap.direction;
    _append(RecordedEventKind.kinematics, {
      'state': snap.state.name,
      'direction': snap.direction.name,
    });
  }

  void _append(RecordedEventKind kind, Map<String, Object?> payload) {
    if (phase == TestPhase.ready) return;
    if (phase == TestPhase.finished && kind != RecordedEventKind.end) return;
    _events.add(
      RecordedEvent(offset: elapsed, kind: kind, payload: payload),
    );
  }

  static Map<String, Object?> _encodePose(RobotPose pose) => {
    'x_cm': _round1(pose.positionCm.x),
    'y_cm': _round1(pose.positionCm.y),
    'heading_deg': _round1(pose.headingDeg),
  };

  static double _round1(double v) => (v * 10.0).round() / 10.0;
}
