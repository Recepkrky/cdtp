import 'dart:math';
import 'dart:typed_data';

import 'package:dartcv4/dartcv.dart' as cv;

import 'field_config.dart';

/// Gri tonlamalı kamera karelerinde DICT_4X4_50 ArUco işaretleyicilerini bulur.
/// YUV420 karesinin ilk düzlemi (Y / parlaklık) doğrudan gri görüntüdür.
class ArucoEngine {
  ArucoEngine()
    : _detector = cv.ArucoDetector.create(
        cv.ArucoDictionary.predefined(cv.PredefinedDictionaryType.DICT_4X4_50),
        cv.ArucoDetectorParameters.empty(),
      );

  final cv.ArucoDetector _detector;
  cv.Mat? _scratch;
  bool _disposed = false;

  Future<List<DetectedMarker>> detectGrayscale(
    Uint8List bytes, {
    required int width,
    required int height,
    int? bytesPerRow,
  }) async {
    if (_disposed) return const [];
    final stride = bytesPerRow ?? width;
    if (stride < width || bytes.length < stride * height) {
      throw ArgumentError('Görüntü tamponu beklenen boyuttan küçük');
    }

    var scratch = _scratch;
    if (scratch == null || scratch.rows != height || scratch.cols != stride) {
      scratch?.dispose();
      scratch = cv.Mat.create(
        rows: height,
        cols: stride,
        type: cv.MatType.CV_8UC1,
      );
      _scratch = scratch;
    }
    scratch.data.setRange(0, stride * height, bytes);

    final view = stride == width
        ? scratch
        : scratch.region(cv.Rect(0, 0, width, height));

    final (corners, ids, rejected) = await _detector.detectMarkersAsync(view);
    final markers = <DetectedMarker>[];
    for (var i = 0; i < ids.length; i++) {
      final pts = corners[i];
      markers.add(
        DetectedMarker(ids[i], [
          for (var j = 0; j < 4; j++)
            Point(pts[j].x.toDouble(), pts[j].y.toDouble()),
        ]),
      );
    }

    if (!identical(view, scratch)) view.dispose();
    corners.dispose();
    ids.dispose();
    rejected.dispose();
    return markers;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _scratch?.dispose();
    _scratch = null;
    _detector.dispose();
  }
}
