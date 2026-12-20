import 'dart:math';
import 'dart:typed_data';

import 'package:dartcv4/dartcv.dart' as cv;
import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/vision/aruco_engine.dart';
import 'package:medibot/vision/field_config.dart';
import 'package:medibot/vision/robot_localizer.dart';

/// Gerçek OpenCV (dartcv4) ile üretilmiş ArUco pikselleri üzerinde uçtan uca
/// algılama + homografi kalibrasyonu + robot konum/yön doğrulaması.
void main() {
  test('ArucoEngine + RobotLocalizer gerçek OpenCV piksel görüntüsünde tam konum bulur', () async {
    const imgW = 900;
    const imgH = 600;
    const stride = 928; // iOS YUV420 satır dolgusu (padding) testi

    // Beyaz arka planlı gri görüntü (stride dahil)
    final buffer = Uint8List(stride * imgH)..fillRange(0, stride * imgH, 245);
    final dict = cv.ArucoDictionary.predefined(cv.PredefinedDictionaryType.DICT_4X4_50);

    // 1 cm = 4 piksel ölçeği, alan orijini görüntüde (150, 500) -> +x sağa, +y yukarı.
    Point<int> worldToPixel(double xCm, double yCm) =>
        Point((150 + xCm * 4).round(), (500 - yCm * 4).round());

    void stampMarker(int id, double centerXCm, double centerYCm, int sizePx) {
      final mat = dict.generateImageMarker(id, sizePx);
      final pixels = mat.data;
      final c = worldToPixel(centerXCm, centerYCm);
      final startX = c.x - sizePx ~/ 2;
      final startY = c.y - sizePx ~/ 2;
      for (var r = 0; r < sizePx; r++) {
        for (var col = 0; col < sizePx; col++) {
          buffer[(startY + r) * stride + (startX + col)] = pixels[r * sizePx + col];
        }
      }
      mat.dispose();
    }

    const config = FieldConfig(
      widthCm: 150,
      depthCm: 100,
      mountMode: MarkerMountMode.topFlat,
    );

    // 4 referans işaretleyicisi (ID 0–3)
    for (final entry in config.referenceCorners.entries) {
      stampMarker(entry.key, entry.value.x, entry.value.y, 72);
    }

    // Robot (ID 10) alanın ortasında (85 cm, 40 cm), "üst" kenarı +y yönünde (+90°)
    stampMarker(FieldConfig.topMarkerId, 85, 40, 64);

    final engine = ArucoEngine();
    addTearDown(() {
      engine.dispose();
      dict.dispose();
    });

    final detected = await engine.detectGrayscale(
      buffer,
      width: imgW,
      height: imgH,
      bytesPerRow: stride,
    );
    expect(detected.map((m) => m.id).toSet(), {0, 1, 2, 3, 10});

    final localizer = RobotLocalizer(config);
    expect(localizer.calibrate(detected), isEmpty);

    final pose = localizer.localize(detected, Duration.zero);
    expect(pose, isNotNull);
    expect(pose!.positionCm.x, closeTo(85.0, 0.5));
    expect(pose.positionCm.y, closeTo(40.0, 0.5));
    expect(pose.headingDeg, closeTo(90.0, 1.5));
  });
}
