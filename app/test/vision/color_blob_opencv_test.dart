import 'dart:io';
import 'dart:math';

import 'package:dartcv4/dartcv.dart' as cv;
import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/vision/color_blob_engine.dart';
import 'package:medibot/vision/config_repository.dart';
import 'package:medibot/vision/field_config.dart';
import 'package:medibot/vision/frame_converter.dart';
import 'package:medibot/vision/robot_localizer.dart';

void main() {
  group('ColorBlobEngine (gerçek OpenCV piksel testleri)', () {
    test('saha dışı büyük mavi engeli ROI maskesiyle yok sayıp robotu bulur', () {
      // 800x600 koyu gri zemin (BGR)
      final bgr = cv.Mat.fromScalar(
        600,
        800,
        cv.MatType.CV_8UC3,
        cv.Scalar(90, 90, 90, 0),
      );
      final engine = ColorBlobEngine();
      addTearDown(() {
        engine.dispose();
        bgr.dispose();
      });

      // Kalibre edilmiş test alanı (150x100 cm -> 150..750 x 100..500, 1 cm = 4 px)
      const arenaPx = [
        Point(150.0, 500.0), // ID 0
        Point(750.0, 500.0), // ID 1
        Point(750.0, 100.0), // ID 2
        Point(150.0, 100.0), // ID 3
      ];

      // Saha DIŞINDA dev parlak mavi çanta/engel (BGR: 245, 175, 20)
      cv.rectangle(
        bgr,
        cv.Rect(5, 5, 90, 260),
        cv.Scalar(245, 175, 20, 0),
        thickness: -1,
      );

      // Saha İÇİNDE mavi robot tablası (merkez = (430, 340) -> (70 cm, 40 cm))
      cv.rectangle(
        bgr,
        cv.Rect(400, 315, 60, 50),
        cv.Scalar(245, 175, 20, 0),
        thickness: -1,
      );

      // Ekrandan dokunarak rengi örnekle
      final sampledBlue = engine.sampleFromBgr(bgr, const Point(430, 340));
      expect(sampledBlue.hue, inInclusiveRange(90, 115));

      final hit = engine.detectInBgr(
        bgr,
        primary: sampledBlue,
        arenaPolygonPx: arenaPx,
      );
      expect(hit, isNotNull);
      expect(hit!.bodyCenterPx.x, closeTo(430.0, 1.5));
      expect(hit.bodyCenterPx.y, closeTo(340.0, 1.5));

      // 4 dokunuş kalibrasyonu + lokalizasyon
      const config = FieldConfig(
        widthCm: 150,
        depthCm: 100,
        trackingMethod: TrackingMethod.colorTouch,
      );
      final localizer = RobotLocalizer(config)..calibrateFromPoints(arenaPx);
      final pose = localizer.localizeFromColorBlob(
        bodyCenterPx: hit.bodyCenterPx,
        timestamp: Duration.zero,
      );
      expect(pose.positionCm.x, closeTo(70.0, 0.8));
      expect(pose.positionCm.y, closeTo(40.0, 0.8));
    });

    test('kırmızı ön bant (Hue 0/180 sarılması) ile 360° yön açısını tam bulur', () {
      const arenaPx = [
        Point(150.0, 500.0),
        Point(750.0, 500.0),
        Point(750.0, 100.0),
        Point(150.0, 100.0),
      ];
      const config = FieldConfig(
        widthCm: 150,
        depthCm: 100,
        trackingMethod: TrackingMethod.colorTouch,
      );
      final localizer = RobotLocalizer(config)..calibrateFromPoints(arenaPx);
      final engine = ColorBlobEngine();
      addTearDown(engine.dispose);

      // 4 ana yönde mavi gövde + kırmızı ön bant (BGR: 15, 20, 240 -> Hue ~ 0)
      final cases = [
        (0.0, const Point(36.0, 0.0)), // +x (sağa)
        (90.0, const Point(0.0, -36.0)), // +y (görüntüde yukarı)
        (180.0, const Point(-36.0, 0.0)), // -x (sola)
        (-90.0, const Point(0.0, 36.0)), // -y (görüntüde aşağı)
      ];

      for (final (expectedDeg, frontOffsetPx) in cases) {
        final bgr = cv.Mat.fromScalar(
          600,
          800,
          cv.MatType.CV_8UC3,
          cv.Scalar(80, 80, 80, 0),
        );
        try {
          const bx = 450, by = 300;
          cv.rectangle(
            bgr,
            cv.Rect(bx - 24, by - 24, 48, 48),
            cv.Scalar(245, 175, 20, 0),
            thickness: -1,
          );
          final fx = (bx + frontOffsetPx.x).round();
          final fy = (by + frontOffsetPx.y).round();
          cv.rectangle(
            bgr,
            cv.Rect(fx - 10, fy - 10, 20, 20),
            cv.Scalar(15, 20, 240, 0),
            thickness: -1,
          );

          final blueTarget = engine.sampleFromBgr(bgr, const Point(450, 300));
          final redTarget = engine.sampleFromBgr(
            bgr,
            Point(fx.toDouble(), fy.toDouble()),
          );

          final hit = engine.detectInBgr(
            bgr,
            primary: blueTarget,
            frontTape: redTarget,
            arenaPolygonPx: arenaPx,
          );
          expect(hit, isNotNull);
          expect(hit!.frontCenterPx, isNotNull);

          final pose = localizer.localizeFromColorBlob(
            bodyCenterPx: hit.bodyCenterPx,
            frontTapeCenterPx: hit.frontCenterPx,
            timestamp: Duration.zero,
          );
          final diff = ((pose.headingDeg - expectedDeg) % 360.0);
          final err = (diff > 180.0 ? diff - 360.0 : diff).abs();
          expect(err, lessThan(2.0));
        } finally {
          bgr.dispose();
        }
      }
    });

    test('PreviewCoordinateMapper iOS (dikey) ve Android (90° dönük) ters dönüşümleri tam eşler', () {
      const iosMapper = PreviewCoordinateMapper(
        imageWidth: 720,
        imageHeight: 1280,
        previewIsPortrait: true,
      );
      final iosPx = iosMapper.previewNormToImagePx(0.25, 0.75);
      final iosBack = iosMapper.imagePxToPreviewNorm(iosPx);
      expect(iosBack.x, closeTo(0.25, 1e-6));
      expect(iosBack.y, closeTo(0.75, 1e-6));

      const androidMapper = PreviewCoordinateMapper(
        imageWidth: 1280,
        imageHeight: 720,
        previewIsPortrait: true,
      );
      final andPx = androidMapper.previewNormToImagePx(0.3, 0.6);
      final andBack = androidMapper.imagePxToPreviewNorm(andPx);
      expect(andBack.x, closeTo(0.3, 1e-6));
      expect(andBack.y, closeTo(0.6, 1e-6));
    });

    test('ConfigRepository ArUco\'suz mod ve örneklenen renkleri kalıcı saklar', () {
      final dir = Directory.systemTemp.createTempSync('medibot_color_cfg_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/kurulum.json');

      final repo = ConfigRepository(file);
      repo.save(
        const FieldConfig(
          trackingMethod: TrackingMethod.colorTouch,
          primaryColor: HsvColorTarget(hue: 104, saturation: 210, value: 200),
          frontTapeColor: HsvColorTarget(hue: 3, saturation: 230, value: 220),
        ),
      );

      final reloaded = ConfigRepository(file);
      expect(reloaded.config.trackingMethod, TrackingMethod.colorTouch);
      expect(reloaded.config.primaryColor.hue, 104);
      expect(reloaded.config.frontTapeColor?.hue, 3);
    });
  });
}
