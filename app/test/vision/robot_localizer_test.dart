import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/vision/field_config.dart';
import 'package:medibot/vision/robot_localizer.dart';

/// 3B iğne deliği (pinhole) sanal kamera — gerçek perspektif ve paralaksı
/// fiziksel olarak üretir.
class _PinholeCamera {
  _PinholeCamera({
    required this.camX,
    required this.camY,
    required this.camZ,
    required double lookX,
    required double lookY,
    required double lookZ,
  }) {
    final fx = lookX - camX;
    final fy = lookY - camY;
    final fz = lookZ - camZ;
    final fLen = sqrt(fx * fx + fy * fy + fz * fz);
    _fwd = (fx / fLen, fy / fLen, fz / fLen);

    // right = normalize(fwd × worldUp(0, 0, 1))
    final rx = _fwd.$2;
    final ry = -_fwd.$1;
    final rLen = sqrt(rx * rx + ry * ry);
    _right = (rx / rLen, ry / rLen, 0.0);

    // down = fwd × right (görüntüde +v aşağı)
    _down = (
      _fwd.$2 * _right.$3 - _fwd.$3 * _right.$2,
      _fwd.$3 * _right.$1 - _fwd.$1 * _right.$3,
      _fwd.$1 * _right.$2 - _fwd.$2 * _right.$1,
    );
  }

  final double camX;
  final double camY;
  final double camZ;
  static const double focalPx = 900.0;
  static const double cx = 640.0;
  static const double cy = 360.0;

  late final (double, double, double) _fwd;
  late final (double, double, double) _right;
  late final (double, double, double) _down;

  Point<double> project(double x, double y, double z) {
    final dx = x - camX;
    final dy = y - camY;
    final dz = z - camZ;
    final depth = dx * _fwd.$1 + dy * _fwd.$2 + dz * _fwd.$3;
    final u = (dx * _right.$1 + dy * _right.$2 + dz * _right.$3) / depth * focalPx + cx;
    final v = (dx * _down.$1 + dy * _down.$2 + dz * _down.$3) / depth * focalPx + cy;
    return Point(u, v);
  }

  /// Yerde z=0 düzlemindeki 4 referans işaretleyicisini (ID 0–3) üretir.
  List<DetectedMarker> floorReferences(FieldConfig config, {double sizeCm = 15.0}) {
    final half = sizeCm / 2.0;
    return [
      for (final entry in config.referenceCorners.entries)
        DetectedMarker(entry.key, [
          project(entry.value.x - half, entry.value.y + half, 0),
          project(entry.value.x + half, entry.value.y + half, 0),
          project(entry.value.x + half, entry.value.y - half, 0),
          project(entry.value.x - half, entry.value.y - half, 0),
        ]),
    ];
  }

  /// Robotun üstünde yere paralel tek işaretleyici (ID 10).
  DetectedMarker topFlatMarker({
    required double robotX,
    required double robotY,
    required double headingDeg,
    required double heightCm,
    double sizeCm = 7.0,
    double offsetForwardCm = 0.0,
    double offsetLeftCm = 0.0,
  }) {
    final h = headingDeg * pi / 180.0;
    final fx = cos(h), fy = sin(h); // ileri (+x_local)
    final lx = -sin(h), ly = cos(h); // sol (+y_local)
    final mx = robotX + fx * offsetForwardCm + lx * offsetLeftCm;
    final my = robotY + fy * offsetForwardCm + ly * offsetLeftCm;
    final half = sizeCm / 2.0;

    // OpenCV sırası: sol-üst (+fwd, +left), sağ-üst (+fwd, -left),
    // sağ-alt (-fwd, -left), sol-alt (-fwd, +left).
    return DetectedMarker(FieldConfig.topMarkerId, [
      project(mx + fx * half + lx * half, my + fy * half + ly * half, heightCm),
      project(mx + fx * half - lx * half, my + fy * half - ly * half, heightCm),
      project(mx - fx * half - lx * half, my - fy * half - ly * half, heightCm),
      project(mx - fx * half + lx * half, my - fy * half + ly * half, heightCm),
    ]);
  }

  /// Robotun 4 dik yan yüzündeki işaretleyiciler (yalnızca kameraya bakan yüzler).
  List<DetectedMarker> visibleSideMarkers({
    required FieldConfig config,
    required double robotX,
    required double robotY,
    required double headingDeg,
  }) {
    final h = config.markerHeightCm;
    final half = config.robotMarkerSizeCm / 2.0;
    final out = <DetectedMarker>[];

    for (final face in config.sideFaces.values) {
      final normalRad = (headingDeg + face.angleDeg) * pi / 180.0;
      final nx = cos(normalRad), ny = sin(normalRad);
      final cxFace = robotX + nx * face.offsetCm;
      final cyFace = robotY + ny * face.offsetCm;

      // Yüz kameraya bakıyor mu? (normal · (cam - faceCenter) > 0)
      final toCamX = camX - cxFace;
      final toCamY = camY - cyFace;
      if (nx * toCamX + ny * toCamY <= 1e-3) continue;

      // Karşıdan bakana göre sağ yön: normal'in +90° (sola) dönüşü = (-ny, nx)
      final rx = -ny, ry = nx;

      // OpenCV sırası: sol-üst, sağ-üst, sağ-alt, sol-alt
      out.add(
        DetectedMarker(face.id, [
          project(cxFace - rx * half, cyFace - ry * half, h + half),
          project(cxFace + rx * half, cyFace + ry * half, h + half),
          project(cxFace + rx * half, cyFace + ry * half, h - half),
          project(cxFace - rx * half, cyFace - ry * half, h - half),
        ]),
      );
    }
    return out;
  }
}

double _angleErr(double a, double b) {
  final d = (a - b) % 360.0;
  final signed = d > 180.0 ? d - 360.0 : d;
  return signed.abs();
}

void main() {
  final cam = _PinholeCamera(
    camX: 75,
    camY: -120,
    camZ: 150,
    lookX: 75,
    lookY: 50,
    lookZ: 0,
  );

  group('RobotLocalizer — Üst Tek İşaretleyici (mavi tabla modu)', () {
    const config = FieldConfig(
      widthCm: 150,
      depthCm: 100,
      mountMode: MarkerMountMode.topFlat,
      markerHeightCm: 20,
      topOffsetForwardCm: 3,
      topOffsetLeftCm: -2,
      cameraFloorCm: Point(75, -120),
      cameraHeightCm: 150,
    );

    test('tüm açılarda ve ofsetli yapıştırmada konum ve yönü tam bulur', () {
      final loc = RobotLocalizer(config);
      expect(loc.calibrate(cam.floorReferences(config)), isEmpty);

      for (final angle in [0.0, 45.0, 90.0, 135.0, 180.0, -90.0, -45.0]) {
        final marker = cam.topFlatMarker(
          robotX: 80,
          robotY: 55,
          headingDeg: angle,
          heightCm: config.markerHeightCm,
          offsetForwardCm: config.topOffsetForwardCm,
          offsetLeftCm: config.topOffsetLeftCm,
        );
        final pose = loc.localize([marker], Duration.zero);
        expect(pose, isNotNull);
        expect(pose!.positionCm.x, closeTo(80.0, 0.05));
        expect(pose.positionCm.y, closeTo(55.0, 0.05));
        expect(_angleErr(pose.headingDeg, angle), lessThan(0.1));
      }
    });

    test('paralaks düzeltmesiyle 100 cm hareket tam 100 cm ölçülür (düzeltmesiz ~115 cm)', () {
      final locWithParallax = RobotLocalizer(config);
      locWithParallax.calibrate(cam.floorReferences(config));

      final p1 = locWithParallax.localize([
        cam.topFlatMarker(
          robotX: 25,
          robotY: 50,
          headingDeg: 0,
          heightCm: 20,
          offsetForwardCm: 3,
          offsetLeftCm: -2,
        ),
      ], Duration.zero)!;
      final p2 = locWithParallax.localize([
        cam.topFlatMarker(
          robotX: 125,
          robotY: 50,
          headingDeg: 0,
          heightCm: 20,
          offsetForwardCm: 3,
          offsetLeftCm: -2,
        ),
      ], const Duration(seconds: 4))!;
      expect(p1.positionCm.distanceTo(p2.positionCm), closeTo(100.0, 0.05));

      // Paralaks kapalıyken mesafe belirgin biçimde şişer (150/(150-20) = 1.154x)
      const noParallaxCfg = FieldConfig(
        widthCm: 150,
        depthCm: 100,
        mountMode: MarkerMountMode.topFlat,
      );
      final locRaw = RobotLocalizer(noParallaxCfg);
      locRaw.calibrate(cam.floorReferences(noParallaxCfg));
      final r1 = locRaw.localize([
        cam.topFlatMarker(robotX: 25, robotY: 50, headingDeg: 0, heightCm: 20),
      ], Duration.zero)!;
      final r2 = locRaw.localize([
        cam.topFlatMarker(robotX: 125, robotY: 50, headingDeg: 0, heightCm: 20),
      ], const Duration(seconds: 4))!;
      expect(r1.positionCm.distanceTo(r2.positionCm), greaterThan(114.0));
    });
  });

  group('RobotLocalizer — 4 Yan Yüz (dik işaretleyici modu)', () {
    const config = FieldConfig(
      widthCm: 150,
      depthCm: 100,
      mountMode: MarkerMountMode.fourSides,
      robotMarkerSizeCm: 7,
      markerHeightCm: 18,
      headHalfLengthCm: 4,
      headHalfWidthCm: 5,
      cameraFloorCm: Point(75, -120),
      cameraHeightCm: 150,
    );

    test('360° tam dönüşte görünen tek veya çift yüzlerden hatasız konum ve yön bulur', () {
      final loc = RobotLocalizer(config);
      expect(loc.calibrate(cam.floorReferences(config)), isEmpty);

      for (var deg = -180.0; deg < 180.0; deg += 15.0) {
        final visible = cam.visibleSideMarkers(
          config: config,
          robotX: 70,
          robotY: 45,
          headingDeg: deg,
        );
        expect(visible, isNotEmpty);

        final pose = loc.localize(visible, Duration.zero);
        expect(pose, isNotNull);
        expect(pose!.positionCm.x, closeTo(70.0, 0.05));
        expect(pose.positionCm.y, closeTo(45.0, 0.05));
        expect(_angleErr(pose.headingDeg, deg), lessThan(0.1));
      }
    });

    test('eksik referans varsa kalibrasyon eksik ID listesini döner', () {
      final loc = RobotLocalizer(config);
      final refs = cam.floorReferences(config)..removeWhere((m) => m.id == 2);
      expect(loc.calibrate(refs), [2]);
      expect(loc.isCalibrated, isFalse);
    });
  });
}
