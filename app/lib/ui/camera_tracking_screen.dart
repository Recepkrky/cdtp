import 'dart:math';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../ble/robot_connection.dart';
import '../vision/field_config.dart';
import '../vision/kinematics_analyzer.dart';
import '../vision/robot_localizer.dart';
import '../vision/vision_session.dart';

/// Sabit telefon kamerasıyla ArUco tabanlı canlı robot takibi ekranı.
class CameraTrackingScreen extends StatefulWidget {
  const CameraTrackingScreen({
    super.key,
    required this.connection,
    required this.config,
  });

  final RobotConnection connection;
  final FieldConfig config;

  @override
  State<CameraTrackingScreen> createState() => _CameraTrackingScreenState();
}

class _CameraTrackingScreenState extends State<CameraTrackingScreen> {
  late final VisionSession _session = VisionSession(config: widget.config)..start();

  @override
  void initState() {
    super.initState();
    _setWakelock(true);
  }

  Future<void> _setWakelock(bool enabled) async {
    try {
      if (enabled) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _setWakelock(false);
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Kamera Takibi')),
      body: ListenableBuilder(
        listenable: Listenable.merge([_session, widget.connection]),
        builder: (context, _) {
          final ctrl = _session.controller;
          final conn = widget.connection;
          final tilt = conn.isStale ? null : conn.latestTelemetry?.tiltDeg;
          final snap = _session.kinematics.snapshot(_session.now, tiltDeg: tilt);

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (_session.error != null)
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      _session.error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ),
              if (ctrl != null && ctrl.value.isInitialized)
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: CameraPreview(ctrl),
                )
              else if (_session.error == null)
                const SizedBox(
                  height: 210,
                  child: Center(child: CircularProgressIndicator()),
                ),
              const SizedBox(height: 12),
              CalibrationCard(session: _session),
              const SizedBox(height: 12),
              KinematicsCard(
                session: _session,
                snapshot: snap,
                hasLiveTilt: tilt != null,
              ),
              const SizedBox(height: 12),
              FieldMapCard(session: _session),
            ],
          );
        },
      ),
    );
  }
}

/// İşaretleyici listesi, paralaks uyarısı ve kalibrasyon kontrolleri.
class CalibrationCard extends StatelessWidget {
  const CalibrationCard({
    super.key,
    required this.session,
    this.allowCalibrate = true,
  });

  final VisionSession session;
  final bool allowCalibrate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final config = session.config;
    final ids = session.markers.map((m) => m.id).toList()..sort();

    final refIds = <int>[];
    final robotLabels = <String>[];
    for (final id in ids) {
      final robotLabel = config.robotMarkerLabel(id);
      if (robotLabel != null) {
        robotLabels.add('$robotLabel (#$id)');
      } else {
        refIds.add(id);
      }
    }

    final calibrated = session.localizer.isCalibrated;
    final missing = session.missingRefIds;
    final String calText;
    if (calibrated && missing.isEmpty) {
      calText = 'Kalibre edildi';
    } else if (calibrated && missing.isNotEmpty) {
      calText = 'Önceki kalibrasyon geçerli; görünmeyen ref: ${missing.join(', ')}';
    } else {
      calText = 'Yapılmadı (4 referans ID 0, 1, 2, 3 görünürken Kalibre Et)';
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Algılama ve Kalibrasyon',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  '${session.fps.toStringAsFixed(1)} FPS',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('Mod: ${config.mountMode.label}'),
            Text('Kalibrasyon: $calText'),
            Text('Referanslar: ${refIds.isEmpty ? 'yok' : refIds.join(', ')}'),
            Text('Robot: ${robotLabels.isEmpty ? 'görülmüyor' : robotLabels.join(', ')}'),
            if (!config.isParallaxEnabled) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Paralaks ölçüleri (C, H, h) girilmedi: mesafe olduğundan uzun ölçülür.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
            ],
            if (allowCalibrate) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: session.calibrate,
                    icon: const Icon(Icons.center_focus_strong, size: 18),
                    label: const Text('Kalibre Et'),
                  ),
                  OutlinedButton.icon(
                    onPressed: calibrated ? session.resetTrack : null,
                    icon: const Icon(Icons.restart_alt, size: 18),
                    label: const Text('Mesafeyi Sıfırla'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Canlı konum, yön, hız, net mesafe ve yol uzunluğu kartı.
class KinematicsCard extends StatelessWidget {
  const KinematicsCard({
    super.key,
    required this.session,
    required this.snapshot,
    required this.hasLiveTilt,
  });

  final VisionSession session;
  final KinematicsSnapshot snapshot;
  final bool hasLiveTilt;

  @override
  Widget build(BuildContext context) {
    final pose = session.kinematics.latestPose;
    final posText = pose == null
        ? '—'
        : '(${pose.positionCm.x.toStringAsFixed(1)}, ${pose.positionCm.y.toStringAsFixed(1)}) cm';
    final headingText =
        pose == null ? '—' : '${pose.headingDeg.toStringAsFixed(1)}°';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Hareket Analizi', style: Theme.of(context).textTheme.titleSmall),
                Chip(
                  label: Text('${snapshot.state.label} · ${snapshot.direction.label}'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 8),
            _RowItem('Konum', posText),
            _RowItem('Yön Açısı', headingText),
            _RowItem('Net Mesafe', '${session.kinematics.netDistanceCm.toStringAsFixed(1)} cm'),
            _RowItem('Yol Uzunluğu', '${session.kinematics.totalPathCm.toStringAsFixed(1)} cm'),
            _RowItem(
              'Hız / Dönüş',
              '${snapshot.speedCmPerSec.toStringAsFixed(1)} cm/s · ${snapshot.turnDegPerSec.toStringAsFixed(0)}°/s',
            ),
            if (!hasLiveTilt)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Not: Robottan canlı eğim gelmediği için "Toparlanıyor" durumu algılanmaz.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RowItem extends StatelessWidget {
  const _RowItem(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
          Text(
            value,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Kuş bakışı 2B test alanı haritası (iz, robot yönü ve 15 cm istasyon bölgesi).
class FieldMapCard extends StatelessWidget {
  const FieldMapCard({super.key, required this.session, this.dockRadiusCm = 15.0});

  final VisionSession session;
  final double dockRadiusCm;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Saha Haritası (Kuş Bakışı)', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 10),
            AspectRatio(
              aspectRatio: 1.5,
              child: CustomPaint(
                painter: _FieldMapPainter(
                  config: session.config,
                  trail: session.trail,
                  pose: session.kinematics.latestPose,
                  dockRadiusCm: dockRadiusCm,
                  primaryColor: scheme.primary,
                  outlineColor: scheme.outline,
                  textColor: scheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FieldMapPainter extends CustomPainter {
  const _FieldMapPainter({
    required this.config,
    required this.trail,
    required this.pose,
    required this.dockRadiusCm,
    required this.primaryColor,
    required this.outlineColor,
    required this.textColor,
  });

  final FieldConfig config;
  final List<Point<double>> trail;
  final RobotPose? pose;
  final double dockRadiusCm;
  final Color primaryColor;
  final Color outlineColor;
  final Color textColor;

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 24.0;
    final drawW = size.width - pad * 2;
    final drawH = size.height - pad * 2;
    final scale = min(drawW / config.widthCm, drawH / config.depthCm);
    final offsetX = (size.width - config.widthCm * scale) / 2;
    final offsetY = (size.height - config.depthCm * scale) / 2;

    Offset toCanvas(Point<double> p) => Offset(
      offsetX + p.x * scale,
      offsetY + (config.depthCm - p.y) * scale, // +y yukarı
    );

    // Alan çerçevesi
    final rect = Rect.fromPoints(
      toCanvas(Point(0, config.depthCm)),
      toCanvas(Point(config.widthCm, 0)),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..color = outlineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Şarj istasyonu 15 cm hedef çemberi
    final stationPt = toCanvas(config.chargingStationCm);
    canvas.drawCircle(
      stationPt,
      dockRadiusCm * scale,
      Paint()
        ..color = Colors.amber.withValues(alpha: 0.22)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      stationPt,
      dockRadiusCm * scale,
      Paint()
        ..color = Colors.amber.shade700
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Referans köşeleri (ID 0–3)
    for (final entry in config.referenceCorners.entries) {
      final c = toCanvas(entry.value);
      canvas.drawCircle(c, 4, Paint()..color = outlineColor);
      final tp = TextPainter(
        text: TextSpan(
          text: '${entry.key}',
          style: TextStyle(color: textColor, fontSize: 11, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, c + const Offset(5, -6));
    }

    // Robot izi
    if (trail.length >= 2) {
      final path = Path();
      final first = toCanvas(trail.first);
      path.moveTo(first.dx, first.dy);
      for (var i = 1; i < trail.length; i++) {
        final pt = toCanvas(trail[i]);
        path.lineTo(pt.dx, pt.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = primaryColor.withValues(alpha: 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
      );
    }

    // Güncel robot konumu ve yön oku
    final currentPose = pose;
    if (currentPose != null) {
      final center = toCanvas(currentPose.positionCm);
      final rad = currentPose.headingDeg * pi / 180.0;
      // Canvas'ta y aşağı olduğu için sin işareti ters.
      final tip = Offset(center.dx + cos(rad) * 16, center.dy - sin(rad) * 16);
      canvas.drawCircle(center, 6, Paint()..color = primaryColor);
      canvas.drawLine(
        center,
        tip,
        Paint()
          ..color = primaryColor
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_FieldMapPainter oldDelegate) => true;
}
