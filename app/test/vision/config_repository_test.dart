import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/vision/config_repository.dart';
import 'package:medibot/vision/field_config.dart';

void main() {
  group('ConfigRepository', () {
    test('ölçüleri JSON dosyasına kaydedip yeniden okur', () {
      final dir = Directory.systemTemp.createTempSync('medibot_cfg_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/kurulum.json');

      final repo1 = ConfigRepository(file);
      expect(repo1.config.mountMode, MarkerMountMode.topFlat);
      expect(repo1.config.chargingStationCm, const Point(0.0, 50.0));

      repo1.save(
        const FieldConfig(
          widthCm: 180,
          depthCm: 120,
          mountMode: MarkerMountMode.fourSides,
          robotMarkerSizeCm: 6.5,
          markerHeightCm: 19,
          headHalfLengthCm: 4.5,
          headHalfWidthCm: 5.5,
          cameraFloorCm: Point(90, -110),
          cameraHeightCm: 145,
          stationOverrideCm: Point(10, 60),
        ),
      );

      final repo2 = ConfigRepository(file);
      expect(repo2.config.widthCm, 180);
      expect(repo2.config.depthCm, 120);
      expect(repo2.config.mountMode, MarkerMountMode.fourSides);
      expect(repo2.config.isParallaxEnabled, isTrue);
      expect(repo2.config.chargingStationCm, const Point(10.0, 60.0));
    });
  });
}
