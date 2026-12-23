import 'dart:io';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

import 'aruco_engine.dart';
import 'color_blob_engine.dart';
import 'config_repository.dart';
import 'field_config.dart';
import 'frame_converter.dart';
import 'kinematics_analyzer.dart';
import 'robot_localizer.dart';

/// Ekrana dokunarak hangi hedefin kalibre edildiğini belirtir.
enum PreviewTapAction {
  none,
  pickFloorCorners,
  pickPrimaryColor,
  pickFrontTapeColor,
}

/// Arka kamera akışını yönetir; hem ArUco hem ArUco'suz (4 dokunuş + HSV renk)
/// takibini ve eşzamanlı MP4 video kaydını destekler.
class VisionSession extends ChangeNotifier {
  VisionSession({FieldConfig config = const FieldConfig(), this.repository})
    : _config = config,
      localizer = RobotLocalizer(config),
      _missingRefIds = config.referenceCorners.keys.toList()..sort();

  final ConfigRepository? repository;
  FieldConfig _config;
  RobotLocalizer localizer;
  final KinematicsAnalyzer kinematics = KinematicsAnalyzer();

  final ArucoEngine _aruco = ArucoEngine();
  final ColorBlobEngine _colorEngine = ColorBlobEngine();
  final CameraFrameConverter _converter = CameraFrameConverter();
  final Stopwatch _stopwatch = Stopwatch();

  CameraController? _controller;
  bool _processing = false;
  bool _disposed = false;
  String? _error;

  List<DetectedMarker> _markers = const [];
  ColorBlobDetection? _colorDetection;
  List<int> _missingRefIds;
  final List<Point<double>> _tappedCornersPx = [];
  final List<Point<double>> _trail = [];

  int _lastImageWidth = 0;
  int _lastImageHeight = 0;
  double _fps = 0.0;
  Duration? _lastFrameTime;

  PreviewTapAction _tapAction = PreviewTapAction.none;
  (PreviewTapAction action, Point<double> pixel)? _pendingColorSample;

  FieldConfig get config => _config;
  CameraController? get controller => _controller;
  String? get error => _error;
  List<DetectedMarker> get markers => _markers;
  ColorBlobDetection? get colorDetection => _colorDetection;
  List<int> get missingRefIds => List.unmodifiable(_missingRefIds);
  List<Point<double>> get tappedCornersPx => List.unmodifiable(_tappedCornersPx);
  List<Point<double>> get trail => List.unmodifiable(_trail);
  int get lastImageWidth => _lastImageWidth;
  int get lastImageHeight => _lastImageHeight;
  double get fps => _fps;
  Duration get now => _stopwatch.elapsed;
  bool get isRecording => _controller?.value.isRecordingVideo ?? false;
  PreviewTapAction get tapAction => _tapAction;

  Future<void> start() async {
    try {
      final cameras = await availableCameras();
      final rear = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => throw CameraException('NoRearCamera', 'Arka kamera bulunamadı'),
      );

      final ctrl = CameraController(
        rear,
        ResolutionPreset.high, // 1280×720
        enableAudio: false,
        imageFormatGroup:
            Platform.isIOS ? ImageFormatGroup.bgra8888 : ImageFormatGroup.yuv420,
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

  /// ArUco ve ArUco'suz (Renk) modları arasında anında geçiş yapar.
  void setTrackingMethod(TrackingMethod method) {
    if (_config.trackingMethod == method) return;
    final prevCorners = localizer.calibratedCornersPx;
    _config = _config.copyWith(trackingMethod: method);
    repository?.save(_config);

    // Zaten kalibre edilmiş 4 köşe varsa yeni modda da koru.
    localizer = RobotLocalizer(_config);
    if (prevCorners != null) {
      try {
        localizer.calibrateFromPoints(prevCorners);
        _missingRefIds = const [];
      } catch (_) {}
    }
    _tapAction = PreviewTapAction.none;
    _colorDetection = null;
    resetTrack();
  }

  void setTapAction(PreviewTapAction action) {
    _tapAction = action;
    if (action == PreviewTapAction.pickFloorCorners &&
        _tappedCornersPx.length >= 4) {
      _tappedCornersPx.clear();
    }
    _emit();
  }

  /// Canlı kamera önizlemesine dokunulduğunda (normalize 0..1) çağrılır.
  void handlePreviewTap(
    double normX,
    double normY, {
    required bool previewIsPortrait,
  }) {
    if (_lastImageWidth <= 0 || _lastImageHeight <= 0) return;
    if (_tapAction == PreviewTapAction.none) return;

    final mapper = PreviewCoordinateMapper(
      imageWidth: _lastImageWidth,
      imageHeight: _lastImageHeight,
      previewIsPortrait: previewIsPortrait,
    );
    final px = mapper.previewNormToImagePx(normX, normY);

    switch (_tapAction) {
      case PreviewTapAction.pickFloorCorners:
        _addFloorCornerPx(px);
      case PreviewTapAction.pickPrimaryColor:
      case PreviewTapAction.pickFrontTapeColor:
        _pendingColorSample = (_tapAction, px);
        _tapAction = PreviewTapAction.none;
        _emit();
      case PreviewTapAction.none:
        break;
    }
  }

  void _addFloorCornerPx(Point<double> px) {
    if (_tappedCornersPx.length >= 4) {
      _tappedCornersPx.clear();
    }
    _tappedCornersPx.add(px);
    if (_tappedCornersPx.length == 4) {
      try {
        localizer.calibrateFromPoints(_tappedCornersPx);
        _missingRefIds = const [];
        _error = null;
        _tapAction = PreviewTapAction.none;
        resetTrack();
      } on ArgumentError {
        _error = 'Seçilen 4 köşe doğrusal/geçersiz; köşeleri saat yönü tersine tekrar seçin';
        _tappedCornersPx.clear();
      }
    }
    _emit();
  }

  void undoFloorCorner() {
    if (_tappedCornersPx.isEmpty) return;
    _tappedCornersPx.removeLast();
    _emit();
  }

  void clearFloorCorners() {
    _tappedCornersPx.clear();
    localizer.clearCalibration();
    _missingRefIds = _config.referenceCorners.keys.toList()..sort();
    _trail.clear();
    kinematics.reset();
    _emit();
  }

  void clearFrontTapeColor() {
    _config = _config.copyWith(clearFrontTapeColor: true);
    repository?.save(_config);
    _emit();
  }

  /// Video kaydını başlatırken kare işleme akışını sürdürür.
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

  /// ArUco modunda yerdeki 4 referans işaretleyicisiyle saha kalibrasyonu yapar.
  void calibrate() {
    try {
      _missingRefIds = localizer.calibrate(_markers);
      _error = null;
      if (localizer.isCalibrated && _missingRefIds.isEmpty) {
        _tappedCornersPx
          ..clear()
          ..addAll(localizer.calibratedCornersPx ?? const []);
        resetTrack();
      }
    } on ArgumentError {
      _error =
          'Referans işaretleyicileri doğrusal görünüyor; telefonu yeniden konumlandırın';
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
    _lastImageWidth = image.width;
    _lastImageHeight = image.height;

    try {
      if (_config.trackingMethod == TrackingMethod.aruco) {
        final (grayBytes, stride) = _converter.toGrayscale(image);
        _markers = await _aruco.detectGrayscale(
          grayBytes,
          width: image.width,
          height: image.height,
          bytesPerRow: stride,
        );
        _colorDetection = null;
        if (_disposed) return;

        if (localizer.isCalibrated) {
          final pose = localizer.localize(_markers, ts);
          if (pose != null) _recordPose(pose);
        }
      } else {
        final bgr = _converter.toBgrMat(image);
        try {
          // Bekleyen renk örnekleme isteği varsa tam o noktadan HSV öğren.
          final sampleReq = _pendingColorSample;
          if (sampleReq != null) {
            _pendingColorSample = null;
            final sampled = _colorEngine.sampleFromBgr(bgr, sampleReq.$2);
            if (sampleReq.$1 == PreviewTapAction.pickPrimaryColor) {
              _config = _config.copyWith(primaryColor: sampled);
            } else if (sampleReq.$1 == PreviewTapAction.pickFrontTapeColor) {
              _config = _config.copyWith(frontTapeColor: sampled);
            }
            repository?.save(_config);
          }

          _markers = const [];
          final blob = _colorEngine.detectInBgr(
            bgr,
            primary: _config.primaryColor,
            frontTape: _config.frontTapeColor,
            arenaPolygonPx: localizer.calibratedCornersPx,
          );
          _colorDetection = blob;

          if (!_disposed && localizer.isCalibrated && blob != null) {
            final pose = localizer.localizeFromColorBlob(
              bodyCenterPx: blob.bodyCenterPx,
              frontTapeCenterPx: blob.frontCenterPx,
              timestamp: ts,
            );
            _recordPose(pose);
          }
        } finally {
          bgr.dispose();
        }
      }
    } catch (e) {
      _error = 'Görüntü işleme hatası: $e';
      _emit();
      return;
    }
    if (_disposed) return;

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

  void _recordPose(RobotPose pose) {
    kinematics.addPose(pose);
    _trail.add(pose.positionCm);
    if (_trail.length > 3000) {
      _trail.removeAt(0);
    }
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
      _colorEngine.dispose();
      _converter.dispose();
    }();
    super.dispose();
  }
}
