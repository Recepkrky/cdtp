import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/vision/projective_transform.dart';

void main() {
  group('ProjectiveTransform', () {
    test('perspektif yamuktan dikdörtgene noktaları milimetrik doğrulukla eşler', () {
      const src = [
        Point(220.0, 620.0),
        Point(1060.0, 620.0),
        Point(920.0, 210.0),
        Point(360.0, 210.0),
      ];
      const dst = [
        Point(0.0, 0.0),
        Point(150.0, 0.0),
        Point(150.0, 100.0),
        Point(0.0, 100.0),
      ];

      final tf = ProjectiveTransform.fromQuad(src, dst);
      for (var i = 0; i < 4; i++) {
        final mapped = tf.map(src[i]);
        expect(mapped.x, closeTo(dst[i].x, 1e-6));
        expect(mapped.y, closeTo(dst[i].y, 1e-6));
      }
    });

    test('üç nokta aynı doğru üzerindeyse ArgumentError fırlatır', () {
      const collinear = [
        Point(0.0, 0.0),
        Point(50.0, 0.0),
        Point(100.0, 0.0),
        Point(0.0, 100.0),
      ];
      const dst = [
        Point(0.0, 0.0),
        Point(150.0, 0.0),
        Point(150.0, 100.0),
        Point(0.0, 100.0),
      ];

      expect(() => ProjectiveTransform.fromQuad(collinear, dst), throwsArgumentError);
    });
  });
}
