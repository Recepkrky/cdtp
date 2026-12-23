import 'dart:math';

import 'package:dartcv4/dartcv.dart' as cv;

import 'field_config.dart';

/// Tek bir karede tespit edilen renk bölgesi (robot gövdesi + opsiyonel ön bant).
class ColorBlobDetection {
  const ColorBlobDetection({
    required this.bodyCenterPx,
    required this.bodyBoundsPx,
    required this.bodyAreaPx,
    this.frontCenterPx,
    this.frontBoundsPx,
  });

  final Point<double> bodyCenterPx;
  final Rectangle<double> bodyBoundsPx;
  final double bodyAreaPx;
  final Point<double>? frontCenterPx;
  final Rectangle<double>? frontBoundsPx;
}

/// OpenCV HSV renk maskesiyle ArUco'suz robot takibi motoru.
/// - Kalibre edilmiş 4 köşe varsa yalnızca test alanı içi (ROI) taranır.
/// - Kırmızı gibi Hue=0/180 sınırında sarılan renkleri doğal olarak destekler.
class ColorBlobEngine {
  ColorBlobEngine()
    : _kernel = cv.getStructuringElement(cv.MORPH_ELLIPSE, (5, 5));

  final cv.Mat _kernel;
  bool _disposed = false;

  /// BGR görüntüde ana hedef rengi (ör. mavi üst tabla) ve varsa ön bant rengini bulur.
  ColorBlobDetection? detectInBgr(
    cv.Mat bgr, {
    required HsvColorTarget primary,
    HsvColorTarget? frontTape,
    List<Point<double>>? arenaPolygonPx,
    double minBodyAreaPx = 220.0,
    double minFrontAreaPx = 40.0,
  }) {
    if (_disposed || bgr.isEmpty) return null;

    final hsv = cv.cvtColor(bgr, cv.COLOR_BGR2HSV);
    cv.Mat? roiMask;
    try {
      if (arenaPolygonPx != null && arenaPolygonPx.length == 4) {
        roiMask = _buildExpandedRoiMask(bgr.rows, bgr.cols, arenaPolygonPx);
      }

      final primaryMask = _thresholdHsv(hsv, primary, roiMask: roiMask);
      _BlobHit? bodyHit;
      try {
        bodyHit = _findBestBlob(primaryMask, minAreaPx: minBodyAreaPx);
      } finally {
        primaryMask.dispose();
      }
      if (bodyHit == null) return null;

      _BlobHit? frontHit;
      if (frontTape != null) {
        final bodyRadius = sqrt(bodyHit.area / pi).clamp(15.0, 250.0);
        final maxDist = bodyRadius * 2.8;
        final frontMask = _thresholdHsv(hsv, frontTape, roiMask: roiMask);
        try {
          frontHit = _findBestBlob(
            frontMask,
            minAreaPx: minFrontAreaPx,
            nearPoint: bodyHit.center,
            maxDistancePx: maxDist,
          );
        } finally {
          frontMask.dispose();
        }
      }

      return ColorBlobDetection(
        bodyCenterPx: bodyHit.center,
        bodyBoundsPx: bodyHit.bounds,
        bodyAreaPx: bodyHit.area,
        frontCenterPx: frontHit?.center,
        frontBoundsPx: frontHit?.bounds,
      );
    } finally {
      roiMask?.dispose();
      hsv.dispose();
    }
  }

  /// Kullanıcının ekranda dokunduğu piksel çevresindeki (2r+1 × 2r+1) yamadan
  /// ortam ışığına uyarlanmış HSV hedef rengini örnekler.
  HsvColorTarget sampleFromBgr(
    cv.Mat bgr,
    Point<double> centerPx, {
    int radiusPx = 5,
    int hueTolerance = 14,
  }) {
    final hsv = cv.cvtColor(bgr, cv.COLOR_BGR2HSV);
    try {
      final cx = centerPx.x.round().clamp(0, hsv.cols - 1);
      final cy = centerPx.y.round().clamp(0, hsv.rows - 1);
      final x0 = max(0, cx - radiusPx);
      final x1 = min(hsv.cols - 1, cx + radiusPx);
      final y0 = max(0, cy - radiusPx);
      final y1 = min(hsv.rows - 1, cy + radiusPx);

      var sinSum = 0.0;
      var cosSum = 0.0;
      var satSum = 0.0;
      var valSum = 0.0;
      var count = 0;

      final bytes = hsv.data;
      final cols = hsv.cols;
      for (var y = y0; y <= y1; y++) {
        final rowStart = y * cols * 3;
        for (var x = x0; x <= x1; x++) {
          final idx = rowStart + x * 3;
          final h = bytes[idx]; // 0..179
          final s = bytes[idx + 1];
          final v = bytes[idx + 2];
          final angle = h * 2.0 * pi / 180.0;
          sinSum += sin(angle);
          cosSum += cos(angle);
          satSum += s;
          valSum += v;
          count++;
        }
      }

      if (count == 0) return HsvColorTarget.defaultBluePlate;
      var meanAngle = atan2(sinSum / count, cosSum / count);
      if (meanAngle < 0) meanAngle += 2.0 * pi;
      final meanHue = (meanAngle * 180.0 / (2.0 * pi)).round() % 180;
      final meanSat = (satSum / count).round().clamp(0, 255);
      final meanVal = (valSum / count).round().clamp(0, 255);

      return HsvColorTarget(
        hue: meanHue,
        saturation: meanSat,
        value: meanVal,
        hueTolerance: hueTolerance,
        minSaturation: max(45, (meanSat * 0.45).round()),
        minValue: max(40, (meanVal * 0.40).round()),
      );
    } finally {
      hsv.dispose();
    }
  }

  cv.Mat _thresholdHsv(
    cv.Mat hsv,
    HsvColorTarget target, {
    cv.Mat? roiMask,
  }) {
    final lowH = target.hue - target.hueTolerance;
    final highH = target.hue + target.hueTolerance;

    cv.Mat rawMask;
    if (lowH >= 0 && highH <= 179) {
      rawMask = _inRangeMask(
        hsv,
        lowH.toDouble(),
        highH.toDouble(),
        target.minSaturation.toDouble(),
        target.minValue.toDouble(),
      );
    } else if (lowH < 0) {
      final a = _inRangeMask(
        hsv,
        0,
        highH.toDouble(),
        target.minSaturation.toDouble(),
        target.minValue.toDouble(),
      );
      final b = _inRangeMask(
        hsv,
        (180 + lowH).toDouble(),
        179,
        target.minSaturation.toDouble(),
        target.minValue.toDouble(),
      );
      rawMask = cv.bitwiseOR(a, b);
      a.dispose();
      b.dispose();
    } else {
      final a = _inRangeMask(
        hsv,
        lowH.toDouble(),
        179,
        target.minSaturation.toDouble(),
        target.minValue.toDouble(),
      );
      final b = _inRangeMask(
        hsv,
        0,
        (highH - 180).toDouble(),
        target.minSaturation.toDouble(),
        target.minValue.toDouble(),
      );
      rawMask = cv.bitwiseOR(a, b);
      a.dispose();
      b.dispose();
    }

    if (roiMask != null) {
      final clipped = cv.bitwiseAND(rawMask, roiMask);
      rawMask.dispose();
      rawMask = clipped;
    }

    // Parlama noktalarını sil (open) ve plaka üzerindeki vida deliklerini kapat (close).
    final opened = cv.morphologyEx(rawMask, cv.MORPH_OPEN, _kernel);
    rawMask.dispose();
    final cleaned = cv.morphologyEx(opened, cv.MORPH_CLOSE, _kernel);
    opened.dispose();
    return cleaned;
  }

  cv.Mat _inRangeMask(
    cv.Mat hsv,
    double hMin,
    double hMax,
    double sMin,
    double vMin,
  ) {
    return cv.inRangebyScalar(
      hsv,
      cv.Scalar(hMin, sMin, vMin, 0),
      cv.Scalar(hMax, 255, 255, 0),
    );
  }

  /// Kalibre edilmiş saha dörtgenini %18 genişleterek ROI maskesi üretir
  /// (robotun yüksekliğinden gelen paralaks payını kapsarken salondaki kişileri dışlar).
  cv.Mat _buildExpandedRoiMask(
    int rows,
    int cols,
    List<Point<double>> corners,
  ) {
    final cx = corners.fold(0.0, (s, p) => s + p.x) / corners.length;
    final cy = corners.fold(0.0, (s, p) => s + p.y) / corners.length;
    const expand = 1.18;

    final polyPts = [
      for (final p in corners)
        cv.Point(
          (cx + (p.x - cx) * expand).round().clamp(0, cols - 1),
          (cy + (p.y - cy) * expand).round().clamp(0, rows - 1),
        ),
    ];
    final polys = cv.VecVecPoint.fromList([polyPts]);
    final mask = cv.Mat.zeros(rows, cols, cv.MatType.CV_8UC1);
    cv.fillPoly(mask, polys, cv.Scalar.all(255));
    polys.dispose();
    return mask;
  }

  _BlobHit? _findBestBlob(
    cv.Mat mask, {
    required double minAreaPx,
    Point<double>? nearPoint,
    double? maxDistancePx,
  }) {
    final (contours, hierarchy) = cv.findContours(
      mask,
      cv.RETR_EXTERNAL,
      cv.CHAIN_APPROX_SIMPLE,
    );
    _BlobHit? best;
    try {
      for (var i = 0; i < contours.length; i++) {
        final contour = contours[i];
        final area = cv.contourArea(contour);
        if (area < minAreaPx) continue;

        final center = _polygonCentroid(contour);
        if (center == null) continue;

        if (nearPoint != null &&
            maxDistancePx != null &&
            center.distanceTo(nearPoint) > maxDistancePx) {
          continue;
        }

        if (best == null || area > best.area) {
          final rect = cv.boundingRect(contour);
          best = _BlobHit(
            center: center,
            bounds: Rectangle(
              rect.x.toDouble(),
              rect.y.toDouble(),
              rect.width.toDouble(),
              rect.height.toDouble(),
            ),
            area: area,
          );
        }
      }
      return best;
    } finally {
      contours.dispose();
      hierarchy.dispose();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _kernel.dispose();
  }

  static Point<double>? _polygonCentroid(cv.VecPoint pts) {
    final n = pts.length;
    if (n == 0) return null;
    if (n < 3) {
      var sx = 0.0, sy = 0.0;
      for (var i = 0; i < n; i++) {
        sx += pts[i].x;
        sy += pts[i].y;
      }
      return Point(sx / n, sy / n);
    }

    var area2 = 0.0;
    var cxSum = 0.0;
    var cySum = 0.0;
    for (var i = 0; i < n; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % n];
      final cross = a.x.toDouble() * b.y.toDouble() -
          b.x.toDouble() * a.y.toDouble();
      area2 += cross;
      cxSum += (a.x + b.x) * cross;
      cySum += (a.y + b.y) * cross;
    }
    if (area2.abs() < 1e-6) {
      var sx = 0.0, sy = 0.0;
      for (var i = 0; i < n; i++) {
        sx += pts[i].x;
        sy += pts[i].y;
      }
      return Point(sx / n, sy / n);
    }
    return Point(cxSum / (3.0 * area2), cySum / (3.0 * area2));
  }
}

class _BlobHit {
  const _BlobHit({
    required this.center,
    required this.bounds,
    required this.area,
  });

  final Point<double> center;
  final Rectangle<double> bounds;
  final double area;
}
