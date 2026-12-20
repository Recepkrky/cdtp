import 'dart:math';

/// İki düzlem arasında 3×3 izdüşümsel dönüşüm (homografi).
/// Kamera piksellerini (u, v) yer düzlemi koordinatlarına (x, y cm) dönüştürür.
class ProjectiveTransform {
  ProjectiveTransform._(this._h);

  final List<double> _h; // 9 eleman, satır öncelikli, _h[8] = 1

  /// 4 nokta eşleşmesinden homografi kurar.
  /// Herhangi 3 nokta doğrusal ise ArgumentError fırlatır.
  factory ProjectiveTransform.fromQuad(
    List<Point<double>> source,
    List<Point<double>> target,
  ) {
    if (source.length != 4 || target.length != 4) {
      throw ArgumentError('Tam olarak 4 nokta çifti gereklidir');
    }
    _ensureNonCollinear(source);
    _ensureNonCollinear(target);

    final a = List<List<double>>.generate(8, (_) => List<double>.filled(8, 0));
    final b = List<double>.filled(8, 0);

    for (var i = 0; i < 4; i++) {
      final sx = source[i].x;
      final sy = source[i].y;
      final tx = target[i].x;
      final ty = target[i].y;

      final r0 = 2 * i;
      a[r0][0] = sx;
      a[r0][1] = sy;
      a[r0][2] = 1;
      a[r0][6] = -tx * sx;
      a[r0][7] = -tx * sy;
      b[r0] = tx;

      final r1 = r0 + 1;
      a[r1][3] = sx;
      a[r1][4] = sy;
      a[r1][5] = 1;
      a[r1][6] = -ty * sx;
      a[r1][7] = -ty * sy;
      b[r1] = ty;
    }

    final sol = _solveLinearSystem(a, b);
    return ProjectiveTransform._([...sol, 1.0]);
  }

  Point<double> map(Point<double> p) {
    final w = _h[6] * p.x + _h[7] * p.y + _h[8];
    if (w.abs() < 1e-12) {
      throw StateError('Dejenere homografi projeksiyonu (w ≈ 0)');
    }
    return Point(
      (_h[0] * p.x + _h[1] * p.y + _h[2]) / w,
      (_h[3] * p.x + _h[4] * p.y + _h[5]) / w,
    );
  }

  static void _ensureNonCollinear(List<Point<double>> pts) {
    var diameter = 0.0;
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        diameter = max(diameter, pts[i].distanceTo(pts[j]));
      }
    }
    if (diameter <= 1e-9) {
      throw ArgumentError('Noktalar birbirine çok yakın; homografi kurulamaz');
    }
    final minArea = 1e-6 * diameter * diameter;
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        for (var k = j + 1; k < pts.length; k++) {
          final v1 = pts[j] - pts[i];
          final v2 = pts[k] - pts[i];
          final area = (v1.x * v2.y - v1.y * v2.x).abs();
          if (area <= minArea) {
            throw ArgumentError('Üç nokta aynı doğru üzerinde; homografi kurulamaz');
          }
        }
      }
    }
  }

  static List<double> _solveLinearSystem(List<List<double>> a, List<double> b) {
    final n = b.length;
    for (var col = 0; col < n; col++) {
      var pivot = col;
      for (var row = col + 1; row < n; row++) {
        if (a[row][col].abs() > a[pivot][col].abs()) {
          pivot = row;
        }
      }
      if (a[pivot][col].abs() < 1e-12) {
        throw ArgumentError('Tekil matris; homografi çözülemedi');
      }
      if (pivot != col) {
        final tmpRow = a[col];
        a[col] = a[pivot];
        a[pivot] = tmpRow;
        final tmpB = b[col];
        b[col] = b[pivot];
        b[pivot] = tmpB;
      }
      final diag = a[col][col];
      for (var row = col + 1; row < n; row++) {
        final factor = a[row][col] / diag;
        if (factor == 0) continue;
        for (var c = col; c < n; c++) {
          a[row][c] -= factor * a[col][c];
        }
        b[row] -= factor * b[col];
      }
    }

    final x = List<double>.filled(n, 0);
    for (var row = n - 1; row >= 0; row--) {
      var sum = b[row];
      for (var c = row + 1; c < n; c++) {
        sum -= a[row][c] * x[c];
      }
      x[row] = sum / a[row][row];
    }
    return x;
  }
}
