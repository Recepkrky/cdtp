import 'dart:math';

/// Robota yapıştırılan ArUco işaretleyici düzeni.
enum MarkerMountMode {
  topFlat('Üst Tek İşaretleyici (Düz)'),
  fourSides('4 Yan Yüz (Dik)');

  const MarkerMountMode(this.label);
  final String label;

  static MarkerMountMode parse(Object? raw) {
    if (raw is String) {
      for (final m in values) {
        if (m.name == raw) return m;
      }
    }
    return MarkerMountMode.topFlat;
  }
}

/// Dikey yan işaretleyici yüz tanımı.
class SideFaceSpec {
  const SideFaceSpec({
    required this.id,
    required this.label,
    required this.angleDeg,
    required this.offsetCm,
  });

  final int id;
  final String label;

  /// Yüz normalinin robotun ileri yönüne göre açısı (saat yönü tersine +).
  final double angleDeg;

  /// Yüzün robot merkezine uzaklığı (cm).
  final double offsetCm;

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'angle_deg': angleDeg,
    'offset_cm': offsetCm,
  };
}

/// Test alanının fiziksel ölçüleri, kamera konumu ve robot işaretleyici ayarları.
///
/// Dünya koordinatları cm cinsindendir:
/// - Orijin: ID 0 referans işaretleyicisinin merkezi
/// - +x ekseni (ileri): ID 0 → ID 1
/// - +y ekseni (sol):   ID 0 → ID 3
/// - Yukarıdan bakınca 0 → 1 → 2 → 3 saat yönünün tersine sıralanır.
class FieldConfig {
  const FieldConfig({
    this.widthCm = 150.0,
    this.depthCm = 100.0,
    this.mountMode = MarkerMountMode.topFlat,
    this.robotMarkerSizeCm = 7.0,
    this.markerHeightCm = 0.0,
    this.topOffsetForwardCm = 0.0,
    this.topOffsetLeftCm = 0.0,
    this.headHalfLengthCm = 4.0,
    this.headHalfWidthCm = 5.0,
    this.cameraFloorCm,
    this.cameraHeightCm,
    this.stationOverrideCm,
  });

  static const int topMarkerId = 10;
  static const int flatTestMarkerId = 20;

  final double widthCm;
  final double depthCm;
  final MarkerMountMode mountMode;

  /// Robot üzerindeki işaretleyicinin kenar uzunluğu (cm, siyah çerçeve dahil).
  final double robotMarkerSizeCm;

  /// İşaretleyici merkezinin yerden yüksekliği (cm, robot dikken).
  final double markerHeightCm;

  /// Üst tek işaretleyici robot merkezinden kayık yapıştırıldıysa (cm).
  final double topOffsetForwardCm;
  final double topOffsetLeftCm;

  /// 4 yan yüz modunda kafa merkezinden ön/arka ve sol/sağ yüzlere uzaklık (cm).
  final double headHalfLengthCm;
  final double headHalfWidthCm;

  /// Kamera merceğinin yerdeki dik izdüşümü C(x, y) (cm).
  final Point<double>? cameraFloorCm;

  /// Kamera merceğinin yerden yüksekliği H (cm).
  final double? cameraHeightCm;

  /// Şarj istasyonuna yerleşmiş robotun merkez noktası (cm).
  final Point<double>? stationOverrideCm;

  /// Yerdeki 4 köşe referans işaretleyicisi (ID → dünya konumu cm).
  Map<int, Point<double>> get referenceCorners => {
    0: const Point(0.0, 0.0),
    1: Point(widthCm, 0.0),
    2: Point(widthCm, depthCm),
    3: Point(0.0, depthCm),
  };

  /// 4 yan yüz modunda kullanılan işaretleyici haritası (ID 10–13).
  Map<int, SideFaceSpec> get sideFaces => {
    10: SideFaceSpec(id: 10, label: 'ön', angleDeg: 0, offsetCm: headHalfLengthCm),
    11: SideFaceSpec(id: 11, label: 'sol', angleDeg: 90, offsetCm: headHalfWidthCm),
    12: SideFaceSpec(id: 12, label: 'arka', angleDeg: 180, offsetCm: headHalfLengthCm),
    13: SideFaceSpec(id: 13, label: 'sağ', angleDeg: -90, offsetCm: headHalfWidthCm),
  };

  /// Girilmemişse ID 0 – ID 3 kenarının ortası varsayılan şarj istasyonudur.
  Point<double> get chargingStationCm =>
      stationOverrideCm ?? Point(0.0, depthCm / 2.0);

  /// Paralaks düzeltmesinin güvenle uygulanabilmesi için gereken en yüksek köşe.
  double get _highestCornerCm => mountMode == MarkerMountMode.fourSides
      ? markerHeightCm + robotMarkerSizeCm / 2.0
      : markerHeightCm;

  bool get isParallaxEnabled =>
      cameraFloorCm != null &&
      cameraHeightCm != null &&
      markerHeightCm > 0 &&
      cameraHeightCm! > _highestCornerCm;

  String? robotMarkerLabel(int id) {
    if (id == flatTestMarkerId) return 'test (düz)';
    if (mountMode == MarkerMountMode.topFlat) {
      return id == topMarkerId ? 'üst' : null;
    }
    return sideFaces[id]?.label;
  }

  Map<String, Object?> toJson() => {
    'width_cm': widthCm,
    'depth_cm': depthCm,
    'mount_mode': mountMode.name,
    'robot_marker_size_cm': robotMarkerSizeCm,
    'marker_height_cm': markerHeightCm,
    'top_offset_forward_cm': topOffsetForwardCm,
    'top_offset_left_cm': topOffsetLeftCm,
    'head_half_length_cm': headHalfLengthCm,
    'head_half_width_cm': headHalfWidthCm,
    'camera_x_cm': cameraFloorCm?.x,
    'camera_y_cm': cameraFloorCm?.y,
    'camera_height_cm': cameraHeightCm,
    'parallax_enabled': isParallaxEnabled,
    'station_x_cm': chargingStationCm.x,
    'station_y_cm': chargingStationCm.y,
    'station_default': stationOverrideCm == null,
  };

  factory FieldConfig.fromJson(Map<String, Object?> json) {
    double? numOf(String key) => (json[key] as num?)?.toDouble();

    final width = numOf('width_cm') ?? 150.0;
    final depth = numOf('depth_cm') ?? 100.0;
    final size = numOf('robot_marker_size_cm') ?? 7.0;
    if (!(width > 0) || !(depth > 0) || !(size > 0)) {
      throw const FormatException('Alan ve işaretleyici ölçüleri pozitif olmalı');
    }

    final cx = numOf('camera_x_cm');
    final cy = numOf('camera_y_cm');
    final sx = numOf('station_x_cm');
    final sy = numOf('station_y_cm');
    final stationDefault = json['station_default'] == true;

    return FieldConfig(
      widthCm: width,
      depthCm: depth,
      mountMode: MarkerMountMode.parse(json['mount_mode']),
      robotMarkerSizeCm: size,
      markerHeightCm: numOf('marker_height_cm') ?? 0.0,
      topOffsetForwardCm: numOf('top_offset_forward_cm') ?? 0.0,
      topOffsetLeftCm: numOf('top_offset_left_cm') ?? 0.0,
      headHalfLengthCm: numOf('head_half_length_cm') ?? 4.0,
      headHalfWidthCm: numOf('head_half_width_cm') ?? 5.0,
      cameraFloorCm: cx != null && cy != null ? Point(cx, cy) : null,
      cameraHeightCm: numOf('camera_height_cm'),
      stationOverrideCm:
          !stationDefault && sx != null && sy != null ? Point(sx, sy) : null,
    );
  }
}

/// Bir kamera karesinde tespit edilen tek ArUco işaretleyicisi.
/// Köşeler OpenCV sırasındadır: [sol-üst, sağ-üst, sağ-alt, sol-alt].
class DetectedMarker {
  DetectedMarker(this.id, this.corners) {
    if (corners.length != 4) {
      throw ArgumentError('ArUco işaretleyicisinde tam 4 köşe olmalıdır');
    }
  }

  final int id;
  final List<Point<double>> corners;

  /// Perspektif altında gerçek kare merkezine denk gelen köşegen kesişimi.
  Point<double> get center {
    final p = corners[0];
    final r = corners[2] - corners[0];
    final q = corners[1];
    final u = corners[3] - corners[1];
    final denom = r.x * u.y - r.y * u.x;
    if (denom.abs() < 1e-9) {
      return (corners[0] + corners[1] + corners[2] + corners[3]) * 0.25;
    }
    final d = q - p;
    final t = (d.x * u.y - d.y * u.x) / denom;
    return p + r * t;
  }
}
