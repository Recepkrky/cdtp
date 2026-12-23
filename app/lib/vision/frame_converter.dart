import 'dart:math';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:dartcv4/dartcv.dart' as cv;

/// Önizleme widget'ı (normalize 0..1) ile ham kamera karesi (piksel) arasındaki
/// koordinat dönüşümü. iOS (portrait hizalı) ve Android (90° döndürülmüş sensör)
/// farkını otomatik yönetir.
class PreviewCoordinateMapper {
  const PreviewCoordinateMapper({
    required this.imageWidth,
    required this.imageHeight,
    required this.previewIsPortrait,
  });

  final int imageWidth;
  final int imageHeight;
  final bool previewIsPortrait;

  bool get _isRotated90 => (imageWidth > imageHeight) && previewIsPortrait;

  /// Önizleme üzerinde (0..1, 0..1) dokunuşu ham görüntü piksel koordinatına çevirir.
  Point<double> previewNormToImagePx(double nx, double ny) {
    final cx = nx.clamp(0.0, 1.0);
    final cy = ny.clamp(0.0, 1.0);
    if (_isRotated90) {
      // Android arka kamera sensörü 90° saat yönünde dönüktür.
      return Point(cy * imageWidth, (1.0 - cx) * imageHeight);
    }
    return Point(cx * imageWidth, cy * imageHeight);
  }

  /// Ham görüntü piksel koordinatını önizleme normalize (0..1, 0..1) koordinatına çevirir.
  Point<double> imagePxToPreviewNorm(Point<double> px) {
    if (imageWidth <= 0 || imageHeight <= 0) return const Point(0, 0);
    if (_isRotated90) {
      return Point(
        (1.0 - px.y / imageHeight).clamp(0.0, 1.0),
        (px.x / imageWidth).clamp(0.0, 1.0),
      );
    }
    return Point(
      (px.x / imageWidth).clamp(0.0, 1.0),
      (px.y / imageHeight).clamp(0.0, 1.0),
    );
  }
}

/// CameraImage (iOS BGRA8888 veya Android YUV420) verisini OpenCV BGR Mat veya
/// gri piksel tamponuna dönüştürür.
class CameraFrameConverter {
  CameraFrameConverter();

  cv.Mat? _bgraScratch;

  /// iOS BGRA8888 veya Android YUV420 karesinden `CV_8UC3` BGR Mat üretir.
  /// Çağıran, dönen Mat'ı `dispose()` etmelidir.
  cv.Mat toBgrMat(CameraImage image) {
    final w = image.width;
    final h = image.height;

    if (image.format.group == ImageFormatGroup.bgra8888) {
      final plane = image.planes.first;
      final strideBytes = plane.bytesPerRow;
      final strideCols = strideBytes ~/ 4;

      var scratch = _bgraScratch;
      if (scratch == null || scratch.rows != h || scratch.cols != strideCols) {
        scratch?.dispose();
        scratch = cv.Mat.create(
          rows: h,
          cols: strideCols,
          type: cv.MatType.CV_8UC4,
        );
        _bgraScratch = scratch;
      }
      scratch.data.setRange(0, strideBytes * h, plane.bytes);
      final view = strideCols == w
          ? scratch
          : scratch.region(cv.Rect(0, 0, w, h));
      final bgr = cv.cvtColor(view, cv.COLOR_BGRA2BGR);
      if (!identical(view, scratch)) view.dispose();
      return bgr;
    }

    // Android YUV420 (3 düzlem) -> sıkıştırılmış BGR dönüşümü.
    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];
    final yStride = yPlane.bytesPerRow;
    final uvStride = uPlane.bytesPerRow;
    final uvPixelStride = uPlane.bytesPerPixel ?? 1;

    final bgrBytes = Uint8List(w * h * 3);
    var outIdx = 0;
    for (var row = 0; row < h; row++) {
      final yRowOffset = row * yStride;
      final uvRowOffset = (row >> 1) * uvStride;
      for (var col = 0; col < w; col++) {
        final yVal = yPlane.bytes[yRowOffset + col];
        final uvOffset = uvRowOffset + (col >> 1) * uvPixelStride;
        final uVal = uPlane.bytes[uvOffset] - 128;
        final vVal = vPlane.bytes[uvOffset] - 128;

        final r = (yVal + (1.370705 * vVal)).round().clamp(0, 255);
        final g = (yVal - (0.337633 * uVal) - (0.698001 * vVal))
            .round()
            .clamp(0, 255);
        final b = (yVal + (1.732446 * uVal)).round().clamp(0, 255);

        bgrBytes[outIdx++] = b;
        bgrBytes[outIdx++] = g;
        bgrBytes[outIdx++] = r;
      }
    }

    final mat = cv.Mat.create(rows: h, cols: w, type: cv.MatType.CV_8UC3);
    mat.data.setRange(0, bgrBytes.length, bgrBytes);
    return mat;
  }

  /// ArUco dedektörü için gri tonlu byte dizisi + stride çıkarır.
  (Uint8List bytes, int bytesPerRow) toGrayscale(CameraImage image) {
    if (image.format.group == ImageFormatGroup.bgra8888) {
      final bgr = toBgrMat(image);
      final gray = cv.cvtColor(bgr, cv.COLOR_BGR2GRAY);
      final copy = Uint8List.fromList(gray.data);
      gray.dispose();
      bgr.dispose();
      return (copy, image.width);
    }
    final yPlane = image.planes.first;
    return (yPlane.bytes, yPlane.bytesPerRow);
  }

  void dispose() {
    _bgraScratch?.dispose();
    _bgraScratch = null;
  }
}
