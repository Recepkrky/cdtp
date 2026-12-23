import 'dart:math';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../ble/robot_connection.dart';
import '../vision/color_blob_engine.dart';
import '../vision/config_repository.dart';
import '../vision/field_config.dart';
import '../vision/frame_converter.dart';
import '../vision/kinematics_analyzer.dart';
import '../vision/robot_localizer.dart';
import '../vision/vision_session.dart';

/// Sabit telefon kamerasıyla ArUco veya ArUco'suz (4 dokunuş + renk) canlı takip ekranı.
class CameraTrackingScreen extends StatefulWidget {
  const CameraTrackingScreen({
    super.key,
    required this.connection,
    required this.config,
    this.configRepository,
  });

  final RobotConnection connection;
  final FieldConfig config;
  final ConfigRepository? configRepository;

  @override
  State<CameraTrackingScreen> createState() => _CameraTrackingScreenState();
}

class _CameraTrackingScreenState extends State<CameraTrackingScreen> {
  late final VisionSession _session = VisionSession(
    config: widget.config,
    repository: widget.configRepository,
  )..start();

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
                InteractiveCameraPreview(session: _session)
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

/// Canlı kamera görüntüsü + dokunmatik 4 köşe/renk seçimi + canlı algılama çizimi.
class InteractiveCameraPreview extends StatelessWidget {
  const InteractiveCameraPreview({
    super.key,
    required this.session,
    this.interactive = true,
  });

  final VisionSession session;
  final bool interactive;

  String? _promptText() {
    return switch (session.tapAction) {
      PreviewTapAction.pickFloorCorners => switch (session.tappedCornersPx.length) {
        0 => 'Köşe 1/4: Sol Alt (0, 0 — Orijin) noktasına dokunun',
        1 => 'Köşe 2/4: Sağ Alt (+x İleri) noktasına dokunun',
        2 => 'Köşe 3/4: Sağ Üst (+x, +y) noktasına dokunun',
        _ => 'Köşe 4/4: Sol Üst (+y Sol) noktasına dokunun',
      },
      PreviewTapAction.pickPrimaryColor =>
        'Ekranda robotun mavi tablasına (veya takip edilecek renge) dokunun',
      PreviewTapAction.pickFrontTapeColor =>
        'Ekranda robotun ön kenarındaki renk bandına dokunun',
      PreviewTapAction.none => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = session.controller;
    if (ctrl == null || !ctrl.value.isInitialized) {
      return const SizedBox.shrink();
    }
    final prompt = interactive ? _promptText() : null;

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: !interactive || session.tapAction == PreviewTapAction.none
                ? null
                : (details) {
                    final box = context.findRenderObject() as RenderBox?;
                    if (box == null || !box.hasSize) return;
                    final size = box.size;
                    if (size.width <= 0 || size.height <= 0) return;
                    final nx = details.localPosition.dx / size.width;
                    final ny = details.localPosition.dy / size.height;
                    session.handlePreviewTap(
                      nx,
                      ny,
                      previewIsPortrait: size.height >= size.width,
                    );
                  },
            child: Stack(
              children: [
                CameraPreview(ctrl),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _CameraOverlayPainter(
                        imageWidth: session.lastImageWidth,
                        imageHeight: session.lastImageHeight,
                        floorCornersPx: session.tappedCornersPx.isNotEmpty
                            ? session.tappedCornersPx
                            : (session.localizer.calibratedCornersPx ?? const []),
                        markers: session.markers,
                        blob: session.colorDetection,
                      ),
                    ),
                  ),
                ),
                if (prompt != null)
                  Positioned(
                    left: 10,
                    right: 10,
                    top: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        prompt,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CameraOverlayPainter extends CustomPainter {
  const _CameraOverlayPainter({
    required this.imageWidth,
    required this.imageHeight,
    required this.floorCornersPx,
    required this.markers,
    required this.blob,
  });

  final int imageWidth;
  final int imageHeight;
  final List<Point<double>> floorCornersPx;
  final List<DetectedMarker> markers;
  final ColorBlobDetection? blob;

  @override
  void paint(Canvas canvas, Size size) {
    if (imageWidth <= 0 || imageHeight <= 0) return;
    final mapper = PreviewCoordinateMapper(
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      previewIsPortrait: size.height >= size.width,
    );

    Offset toView(Point<double> px) {
      final n = mapper.imagePxToPreviewNorm(px);
      return Offset(n.x * size.width, n.y * size.height);
    }

    // 1. Saha 4 köşe çokgeni ve numaraları
    if (floorCornersPx.isNotEmpty) {
      final viewPts = [for (final p in floorCornersPx) toView(p)];
      if (viewPts.length >= 2) {
        final path = Path()..moveTo(viewPts.first.dx, viewPts.first.dy);
        for (var i = 1; i < viewPts.length; i++) {
          path.lineTo(viewPts[i].dx, viewPts[i].dy);
        }
        if (viewPts.length == 4) path.close();
        canvas.drawPath(
          path,
          Paint()
            ..color = Colors.tealAccent.withValues(alpha: 0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
      }
      for (var i = 0; i < viewPts.length; i++) {
        final c = viewPts[i];
        canvas.drawCircle(c, 8, Paint()..color = Colors.teal);
        final tp = TextPainter(
          text: TextSpan(
            text: '$i',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
      }
    }

    // 2. ArUco çerçeveleri
    for (final m in markers) {
      final pts = [for (final c in m.corners) toView(c)];
      final path = Path()
        ..moveTo(pts[0].dx, pts[0].dy)
        ..lineTo(pts[1].dx, pts[1].dy)
        ..lineTo(pts[2].dx, pts[2].dy)
        ..lineTo(pts[3].dx, pts[3].dy)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..color = Colors.lightGreenAccent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
      );
      final center = toView(m.center);
      final tp = TextPainter(
        text: TextSpan(
          text: '#${m.id}',
          style: const TextStyle(
            color: Colors.lightGreenAccent,
            backgroundColor: Colors.black54,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
    }

    // 3. ArUco'suz renk takip hedefi
    final det = blob;
    if (det != null) {
      final tl = toView(Point(det.bodyBoundsPx.left, det.bodyBoundsPx.top));
      final br = toView(Point(det.bodyBoundsPx.right, det.bodyBoundsPx.bottom));
      final rect = Rect.fromPoints(tl, br);
      canvas.drawRect(
        rect,
        Paint()
          ..color = Colors.lightGreenAccent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4,
      );
      final center = toView(det.bodyCenterPx);
      canvas.drawCircle(center, 5, Paint()..color = Colors.lightGreenAccent);

      if (det.frontCenterPx != null) {
        final front = toView(det.frontCenterPx!);
        canvas.drawLine(
          center,
          front,
          Paint()
            ..color = Colors.orangeAccent
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(front, 5, Paint()..color = Colors.orangeAccent);
      }
    }
  }

  @override
  bool shouldRepaint(_CameraOverlayPainter oldDelegate) => true;
}

Color _hsvTargetToColor(HsvColorTarget t) => HSVColor.fromAHSV(
  1.0,
  (t.hue * 2.0).clamp(0.0, 360.0),
  (t.saturation / 255.0).clamp(0.0, 1.0),
  (t.value / 255.0).clamp(0.0, 1.0),
).toColor();

/// Algılama durumu, ArUco / ArUco'suz mod seçimi ve kalibrasyon kontrolleri.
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
    final isColorMode = config.trackingMethod == TrackingMethod.colorTouch;
    final calibrated = session.localizer.isCalibrated;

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
            if (allowCalibrate) ...[
              const SizedBox(height: 10),
              SegmentedButton<TrackingMethod>(
                segments: const [
                  ButtonSegment(
                    value: TrackingMethod.aruco,
                    label: Text('ArUco'),
                    icon: Icon(Icons.qr_code_2, size: 18),
                  ),
                  ButtonSegment(
                    value: TrackingMethod.colorTouch,
                    label: Text('ArUco\'suz (Renk)'),
                    icon: Icon(Icons.touch_app, size: 18),
                  ),
                ],
                selected: {config.trackingMethod},
                onSelectionChanged: (sel) => session.setTrackingMethod(sel.first),
              ),
            ],
            const SizedBox(height: 10),
            if (!isColorMode) ..._buildArucoStatus(config, calibrated) else ..._buildColorStatus(config, calibrated),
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
              if (!isColorMode)
                _buildArucoButtons(calibrated)
              else
                _buildColorButtons(config, calibrated),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildArucoStatus(FieldConfig config, bool calibrated) {
    final ids = session.markers.map((m) => m.id).toList()..sort();
    final refIds = <int>[];
    final robotLabels = <String>[];
    for (final id in ids) {
      final label = config.robotMarkerLabel(id);
      if (label != null) {
        robotLabels.add('$label (#$id)');
      } else {
        refIds.add(id);
      }
    }
    final missing = session.missingRefIds;
    final String calText;
    if (calibrated && missing.isEmpty) {
      calText = 'Kalibre edildi';
    } else if (calibrated && missing.isNotEmpty) {
      calText = 'Önceki kalibrasyon geçerli; görünmeyen ref: ${missing.join(', ')}';
    } else {
      calText = 'Yapılmadı (4 referans ID 0–3 görünürken Kalibre Et)';
    }

    return [
      Text('Düzen: ${config.mountMode.label}'),
      Text('Kalibrasyon: $calText'),
      Text('Referanslar: ${refIds.isEmpty ? 'yok' : refIds.join(', ')}'),
      Text('Robot: ${robotLabels.isEmpty ? 'görülmüyor' : robotLabels.join(', ')}'),
    ];
  }

  List<Widget> _buildColorStatus(FieldConfig config, bool calibrated) {
    final det = session.colorDetection;
    final bodySwatch = _hsvTargetToColor(config.primaryColor);
    final frontSwatch = config.frontTapeColor == null
        ? null
        : _hsvTargetToColor(config.frontTapeColor!);

    return [
      Text(
        calibrated
            ? 'Kalibrasyon: Tamam (4 köşe kilitli, saha dışı maskeli)'
            : 'Kalibrasyon: ${session.tappedCornersPx.length}/4 köşe seçildi',
      ),
      const SizedBox(height: 4),
      Row(
        children: [
          const Text('Robot Rengi: '),
          _ColorDot(color: bodySwatch),
          const SizedBox(width: 6),
          Text(
            det == null
                ? 'aranıyor'
                : 'bulundu (${det.bodyAreaPx.toStringAsFixed(0)} px²)',
          ),
        ],
      ),
      if (frontSwatch != null) ...[
        const SizedBox(height: 4),
        Row(
          children: [
            const Text('Ön Bant (360°): '),
            _ColorDot(color: frontSwatch),
            const SizedBox(width: 6),
            Text(det?.frontCenterPx != null ? 'bulundu' : 'aranıyor'),
          ],
        ),
      ],
    ];
  }

  Widget _buildArucoButtons(bool calibrated) {
    return Wrap(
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
    );
  }

  Widget _buildColorButtons(FieldConfig config, bool calibrated) {
    final pickingCorners = session.tapAction == PreviewTapAction.pickFloorCorners;
    final pickingBody = session.tapAction == PreviewTapAction.pickPrimaryColor;
    final pickingFront = session.tapAction == PreviewTapAction.pickFrontTapeColor;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          onPressed: () => session.setTapAction(
            pickingCorners
                ? PreviewTapAction.none
                : PreviewTapAction.pickFloorCorners,
          ),
          icon: Icon(pickingCorners ? Icons.close : Icons.crop_free, size: 18),
          label: Text(
            pickingCorners
                ? 'Köşe Seçimini Durdur'
                : '4 Köşe Seç (${session.tappedCornersPx.length}/4)',
          ),
        ),
        if (session.tappedCornersPx.isNotEmpty)
          OutlinedButton.icon(
            onPressed: session.clearFloorCorners,
            icon: const Icon(Icons.layers_clear, size: 18),
            label: const Text('Köşeleri Temizle'),
          ),
        FilledButton.tonalIcon(
          onPressed: () => session.setTapAction(
            pickingBody
                ? PreviewTapAction.none
                : PreviewTapAction.pickPrimaryColor,
          ),
          icon: const Icon(Icons.colorize, size: 18),
          label: Text(pickingBody ? 'Ekrana Dokunun...' : 'Robot Rengi Seç'),
        ),
        OutlinedButton.icon(
          onPressed: () => session.setTapAction(
            pickingFront
                ? PreviewTapAction.none
                : PreviewTapAction.pickFrontTapeColor,
          ),
          icon: const Icon(Icons.explore_outlined, size: 18),
          label: Text(pickingFront ? 'Banta Dokunun...' : 'Ön Bant (Ops.)'),
        ),
        if (config.frontTapeColor != null)
          ActionChip(
            avatar: const Icon(Icons.close, size: 16),
            label: const Text('Ön Bandı Kaldır'),
            onPressed: session.clearFrontTapeColor,
          ),
        OutlinedButton.icon(
          onPressed: calibrated ? session.resetTrack : null,
          icon: const Icon(Icons.restart_alt, size: 18),
          label: const Text('Mesafeyi Sıfırla'),
        ),
      ],
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.black45, width: 1),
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
      offsetY + (config.depthCm - p.y) * scale,
    );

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

    final currentPose = pose;
    if (currentPose != null) {
      final center = toCanvas(currentPose.positionCm);
      final rad = currentPose.headingDeg * pi / 180.0;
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
