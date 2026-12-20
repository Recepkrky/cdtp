import 'dart:io';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

import 'aruco_engine.dart';
import 'field_config.dart';
import 'kinematics_analyzer.dart';
import 'robot_localizer.dart';

/// Arka kamera akışını açar, ArUco işaretleyicilerini işler, robotun konumunu
/// ve hareketini canlı olarak günceller; test sırasında video kaydını destekler.
class VisionSession extends ChangeNotifier {
  VisionSession({this.config = const FieldConfig()})
    : localizer = RobotLocalizer(config),
      _missingRefIds = config.referenceCorners.keys.toList()..sort();

  final FieldConfig config;
  final RobotLocalizer localizer;
  final KinematicsAnalyzer kinematics = KinematicsAnalyzer();

  final ArucoEngine _aruco = ArucoEngine();
  final Stopwatch _stopwatch = Stopwatch();

  CameraController? _controller;
  bool _processing = false;
  bool _disposed = false;
  String? _error;
  List<DetectedMarker> _markers = const [];
  List<int> _missingRefIds;
  final List<Point<double>> _trail = [];
  double _fps = 0.0;
  Duration? _lastFrameTime;

  CameraController? get controller => _controller;
  String? get error => _error;
  List<DetectedMarker> get markers => _markers;
  List<int> get missingRefIds => List.unmodifiable(_missingRefIds);
  List<Point<double>> get trail => List.unmodifiable(_trail);
  double get fps => _fps;
  Duration get now => _stopwatch.elapsed;
  bool get isRecording => _controller?.value.isRecordingVideo ?? false;

  Future<void> start() async {
    try {
      final cameras = await availableCameras();
      final rear = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => throw CameraException('NoRearCamera', 'Arka kamera bulunamadı'),
      );

      final ctrl = CameraController(
        rear,
        ResolutionPreset.high, // 1280×720: hız ve doğruluk dengesi
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await ctrl.initialize();
      if (_disposed) {
        await ctrl.dispose();
        return;
      }
      _controller = ctrl;
      _stopwatch.start();
      await ctrl.startImageStream(_onFrame);
    } on CameraException catch (e) {
      _error = e.code == 'CameraAccessDenied'
          ? 'Kamera izni verilmedi. Ayarlar → MediBot → Kamera'
          : 'Kamera açılamadı: ${e.description ?? e.code}';
    } catch (e) {
      _error = 'Kamera başlatma hatası: $e';
    }
    _emit();
  }

  /// Video kaydını başlatırken ArUco kare işleme akışını sürdürür.
  Future<void> startRecording() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) {
      throw StateError('Kamera hazır değil');
    }
    if (ctrl.value.isStreamingImages) {
      await ctrl.stopImageStream();
    }
    try {
      await ctrl.startVideoRecording(onAvailable: _onFrame);
    } catch (_) {
      if (!_disposed && !ctrl.value.isStreamingImages) {
        await ctrl.startImageStream(_onFrame);
      }
      rethrow;
    }
    _emit();
  }

  Future<File> stopRecording() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isRecordingVideo) {
      throw StateError('Aktif video kaydı yok');
    }
    final xfile = await ctrl.stopVideoRecording();
    if (!_disposed && !ctrl.value.isStreamingImages) {
      await ctrl.startImageStream(_onFrame);
    }
    _emit();
    return File(xfile.path);
  }

  /// Yerdeki 4 referans işaretleyicisiyle saha kalibrasyonu yapar.
  void calibrate() {
    try {
      _missingRefIds = localizer.calibrate(_markers);
      _error = null;
    } on ArgumentError {
      _error =
          'Referans işaretleyicileri doğrusal görünüyor; telefonu yeniden konumlandırın';
    }
    if (localizer.isCalibrated && _missingRefIds.isEmpty) {
      resetTrack();
    }
    _emit();
  }

  void resetTrack() {
    kinematics.reset();
    _trail.clear();
    _emit();
  }

  void _onFrame(CameraImage image) {
    if (_processing || _disposed) return;
    _processing = true;
    _processFrame(image).whenComplete(() => _processing = false);
  }

  Future<void> _processFrame(CameraImage image) async {
    final ts = _stopwatch.elapsed;
    final yPlane = image.planes.first;
    try {
      _markers = await _aruco.detectGrayscale(
        yPlane.bytes,
        width: image.width,
        height: image.height,
        bytesPerRow: yPlane.bytesPerRow,
      );
    } catch (e) {
      _error = 'ArUco algılama hatası: $e';
      _emit();
      return;
    }
    if (_disposed) return;

    if (localizer.isCalibrated) {
      final pose = localizer.localize(_markers, ts);
      if (pose != null) {
        kinematics.addPose(pose);
        _trail.add(pose.positionCm);
        if (_trail.length > 3000) {
          _trail.removeAt(0);
        }
      }
    }

    final prev = _lastFrameTime;
    if (prev != null) {
      final dt = (ts - prev).inMicroseconds / 1e6;
      if (dt > 0) {
        final instant = 1.0 / dt;
        _fps = _fps == 0 ? instant : _fps * 0.9 + instant * 0.1;
      }
    }
    _lastFrameTime = ts;
    _emit();
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final ctrl = _controller;
    _controller = null;
    () async {
      try {
        if (ctrl != null && ctrl.value.isRecordingVideo) {
          final partial = await ctrl.stopVideoRecording();
          final file = File(partial.path);
          if (file.existsSync()) await file.delete();
        } else if (ctrl != null && ctrl.value.isStreamingImages) {
          await ctrl.stopImageStream();
        }
        await ctrl?.dispose();
      } catch (_) {}

      while (_processing) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      _aruco.dispose();
    }();
    super.dispose();
  }
}
