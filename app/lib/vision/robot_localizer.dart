import 'dart:math';

import 'field_config.dart';
import 'projective_transform.dart';

/// Robotun tek bir andaki konum ve yön bilgisi.
class RobotPose {
  const RobotPose({
    required this.timestamp,
    required this.positionCm,
    required this.headingDeg,
    this.usedMarkerIds = const [],
  });

  final Duration timestamp;
  final Point<double> positionCm;

  /// +x (ileri) ekseninden saat yönünün tersine derece, (-180, 180].
  final double headingDeg;

  /// Bu pozun hesaplandığı ArUco işaretleyici ID'leri.
  final List<int> usedMarkerIds;
}

/// Referans kalibrasyonu ve paralaks düzeltmeli robot konum/yön hesaplayıcı.
/// Hem üst tek işaretleyici (düz) hem 4 yan işaretleyici (dik) modlarını destekler.
class RobotLocalizer {
  RobotLocalizer(this.config);

  final FieldConfig config;
  ProjectiveTransform? _floorTransform;

  bool get isCalibrated => _floorTransform != null;

  /// Yerdeki 4 referans işaretleyicisi (ID 0–3) ile homografiyi kurar.
  /// Eksik referans ID'lerinin listesini döner; liste boşsa kalibrasyon tamamdır.
  List<int> calibrate(List<DetectedMarker> detections) {
    final byId = {for (final d in detections) d.id: d};
    final refMap = config.referenceCorners;
    final ids = refMap.keys.toList()..sort();
    final missing = [
      for (final id in ids)
        if (!byId.containsKey(id)) id,
    ];
    if (missing.isNotEmpty) return missing;

    _floorTransform = ProjectiveTransform.fromQuad(
      [for (final id in ids) byId[id]!.center],
      [for (final id in ids) refMap[id]!],
    );
    return const [];
  }

  /// Algılanan işaretleyicilerden robotun konumunu ve yönünü hesaplar.
  /// Karede robot işaretleyicisi yoksa null döner.
  RobotPose? localize(List<DetectedMarker> detections, Duration timestamp) {
    final floor = _floorTransform;
    if (floor == null) {
      throw StateError('Önce calibrate() çağrılmalıdır');
    }

    var posSum = const Point<double>(0.0, 0.0);
    var headingVecSum = const Point<double>(0.0, 0.0);
    final usedIds = <int>[];

    for (final marker in detections) {
      final (Point<double>, double)? sample;
      if (marker.id == FieldConfig.flatTestMarkerId) {
        sample = _estimateFlatMarker(
          floor,
          marker,
          heightCm: config.markerHeightCm,
          offsetForwardCm: 0,
          offsetLeftCm: 0,
        );
      } else if (config.mountMode == MarkerMountMode.topFlat) {
        if (marker.id != FieldConfig.topMarkerId) continue;
        sample = _estimateFlatMarker(
          floor,
          marker,
          heightCm: config.markerHeightCm,
          offsetForwardCm: config.topOffsetForwardCm,
          offsetLeftCm: config.topOffsetLeftCm,
        );
      } else {
        final face = config.sideFaces[marker.id];
        if (face == null) continue;
        sample = _estimateVerticalFace(floor, marker, face);
      }

      if (sample == null) continue;
      final (pos, headingRad) = sample;
      posSum += pos;
      headingVecSum += Point(cos(headingRad), sin(headingRad));
      usedIds.add(marker.id);
    }

    if (usedIds.isEmpty) return null;
    final count = usedIds.length;
    return RobotPose(
      timestamp: timestamp,
      positionCm: posSum * (1.0 / count),
      headingDeg: atan2(headingVecSum.y, headingVecSum.x) * 180.0 / pi,
      usedMarkerIds: usedIds,
    );
  }

  /// Yere paralel üst işaretleyici (ID 10 veya düz ekran testi ID 20).
  (Point<double>, double)? _estimateFlatMarker(
    ProjectiveTransform floor,
    DetectedMarker marker, {
    required double heightCm,
    required double offsetForwardCm,
    required double offsetLeftCm,
  }) {
    final corners = [
      for (final c in marker.corners) _undoParallax(floor.map(c), heightCm),
    ];
    final center = (corners[0] + corners[1] + corners[2] + corners[3]) * 0.25;
    final topMid = (corners[0] + corners[1]) * 0.5;
    final bottomMid = (corners[3] + corners[2]) * 0.5;
    final forward = topMid - bottomMid;
    final fwdLen = forward.magnitude;
    if (fwdLen < 1e-6) return null;

    final headingRad = atan2(forward.y, forward.x);
    if (offsetForwardCm == 0 && offsetLeftCm == 0) {
      return (center, headingRad);
    }

    final fwdUnit = Point(cos(headingRad), sin(headingRad));
    final leftUnit = Point(-fwdUnit.y, fwdUnit.x);
    final robotCenter =
        center - fwdUnit * offsetForwardCm - leftUnit * offsetLeftCm;
    return (robotCenter, headingRad);
  }

  /// Robotun dik yan yüzündeki işaretleyici (ID 10–13).
  /// Üst köşeler h + s/2, alt köşeler h − s/2 yüksekliğiyle düzeltilir.
  (Point<double>, double)? _estimateVerticalFace(
    ProjectiveTransform floor,
    DetectedMarker marker,
    SideFaceSpec face,
  ) {
    final h = config.markerHeightCm;
    final half = config.robotMarkerSizeCm / 2.0;
    final cornerHeights = [h + half, h + half, h - half, h - half];
    final corners = [
      for (var i = 0; i < 4; i++)
        _undoParallax(floor.map(marker.corners[i]), cornerHeights[i]),
    ];

    final leftEdge = (corners[0] + corners[3]) * 0.5;
    final rightEdge = (corners[1] + corners[2]) * 0.5;
    final across = rightEdge - leftEdge;
    // Karşıdan bakana göre soldan sağa vektörü −90° döndürünce dış normal çıkar.
    final outward = Point(across.y, -across.x);
    final len = outward.magnitude;
    if (len < 1e-6) return null;

    final faceCenter = (leftEdge + rightEdge) * 0.5;
    final robotCenter = faceCenter - outward * (face.offsetCm / len);
    final headingRad = atan2(outward.y, outward.x) - face.angleDeg * pi / 180.0;
    return (robotCenter, headingRad);
  }

  /// Yer düzlemine izdüşürülen noktanın z yüksekliğinden kaynaklı paralaksını geri çeker.
  Point<double> _undoParallax(Point<double> floorPoint, double zCm) {
    if (!config.isParallaxEnabled) return floorPoint;
    final camGround = config.cameraFloorCm!;
    final camHeight = config.cameraHeightCm!;
    return camGround + (floorPoint - camGround) * ((camHeight - zCm) / camHeight);
  }
}
