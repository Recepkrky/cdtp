import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../ble/robot_connection.dart';
import '../ble/simulated_robot_connection.dart';
import '../ble/telemetry.dart';
import '../ble/wifi_robot_connection.dart';
import '../evaluation/report_ledger.dart';
import '../main.dart' show ConnectionMode;
import '../vision/config_repository.dart';
import 'camera_tracking_screen.dart';
import 'mission_select_screen.dart';
import 'report_history_screen.dart';
import 'setup_screen.dart';

/// Canlı bağlantı durumu ve 1 Hz robot telemetri paneli.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.connection,
    required this.connectionMode,
    required this.configRepository,
    required this.ledger,
    required this.onSelectMode,
    required this.onUpdateWifiHost,
    this.enableCamera = true,
  });

  final RobotConnection connection;
  final ConnectionMode connectionMode;
  final ConfigRepository configRepository;
  final ReportLedger ledger;
  final ValueChanged<ConnectionMode> onSelectMode;
  final ValueChanged<String> onUpdateWifiHost;
  final bool enableCamera;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  // Son paket süresini ve bayatlık durumunu paket gelmediğinde de canlı tut.
  late final Timer _uiTicker = Timer.periodic(
    const Duration(milliseconds: 250),
    (_) {
      if (mounted) setState(() {});
    },
  );

  @override
  void dispose() {
    _uiTicker.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final conn = widget.connection;

    return Scaffold(
      appBar: AppBar(
        title: const Text('MediBot'),
        actions: [
          IconButton(
            tooltip: 'Test Başlat',
            icon: const Icon(Icons.assignment_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => MissionSelectScreen(
                  connection: conn,
                  configRepository: widget.configRepository,
                  ledger: widget.ledger,
                  enableCamera: widget.enableCamera,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Kamera Takibi',
            icon: const Icon(Icons.videocam_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CameraTrackingScreen(
                  connection: conn,
                  config: widget.configRepository.config,
                  configRepository: widget.configRepository,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Geçmiş Raporlar',
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ReportHistoryScreen(ledger: widget.ledger),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Kurulum Ölçüleri',
            icon: const Icon(Icons.straighten),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SetupScreen(repository: widget.configRepository),
              ),
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: conn,
        builder: (context, _) {
          final sample = conn.latestTelemetry;
          final stale = conn.isStale;
          final sim = conn is SimulatedRobotConnection ? conn : null;

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              SegmentedButton<ConnectionMode>(
                segments: const [
                  ButtonSegment(
                    value: ConnectionMode.wifi,
                    label: Text('Wi-Fi'),
                    icon: Icon(Icons.wifi, size: 18),
                  ),
                  ButtonSegment(
                    value: ConnectionMode.ble,
                    label: Text('BLE'),
                    icon: Icon(Icons.bluetooth, size: 18),
                  ),
                  ButtonSegment(
                    value: ConnectionMode.simulation,
                    label: Text('Simülasyon'),
                    icon: Icon(Icons.science_outlined, size: 18),
                  ),
                ],
                selected: {widget.connectionMode},
                onSelectionChanged: (sel) => widget.onSelectMode(sel.first),
              ),
              const SizedBox(height: 12),
              _ConnectionBanner(
                connection: conn,
                onEditWifiHost: conn is WifiRobotConnection
                    ? () => _showWifiHostDialog(context, conn.host)
                    : null,
              ),
              if (stale) ...[
                const SizedBox(height: 12),
                const _StaleWarningCard(),
              ],
              const SizedBox(height: 12),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: stale ? 0.45 : 1.0,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(child: _BatteryCard(sample: sample)),
                        const SizedBox(width: 12),
                        Expanded(child: _TiltCard(sample: sample)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _RobotStatusCard(sample: sample),
                  ],
                ),
              ),
              if (sim != null) ...[
                const SizedBox(height: 12),
                _SimulationControlsCard(sim: sim),
              ],
              const SizedBox(height: 12),
              _EventLogCard(logs: conn.logs),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showWifiHostDialog(BuildContext context, String currentHost) async {
    final controller = TextEditingController(text: currentHost);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Robot Wi-Fi IP Adresi'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'IP veya adres',
            hintText: '192.168.5.1',
            helperText: 'Durum ucu: http://<IP>/s',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('İptal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('Bağlan'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result != null && result.trim().isNotEmpty) {
      widget.onUpdateWifiHost(result.trim());
    }
  }
}

class _ConnectionBanner extends StatelessWidget {
  const _ConnectionBanner({required this.connection, this.onEditWifiHost});

  final RobotConnection connection;
  final VoidCallback? onEditWifiHost;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final phase = connection.phase;
    final age = connection.timeSinceLastPacket;
    final isWifi = connection is WifiRobotConnection;

    final (Color bg, Color fg, IconData icon) = switch (phase) {
      ConnectionPhase.connected => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
        isWifi ? Icons.wifi : Icons.bluetooth_connected,
      ),
      ConnectionPhase.scanning ||
      ConnectionPhase.connecting ||
      ConnectionPhase.reconnecting => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
        isWifi ? Icons.wifi_find : Icons.bluetooth_searching,
      ),
      ConnectionPhase.bluetoothOff || ConnectionPhase.error => (
        scheme.errorContainer,
        scheme.onErrorContainer,
        isWifi ? Icons.wifi_off : Icons.bluetooth_disabled,
      ),
      ConnectionPhase.idle => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
        isWifi ? Icons.wifi : Icons.bluetooth,
      ),
    };

    final ageText = age == null
        ? 'Henüz paket yok'
        : 'Son veri: ${(age.inMilliseconds / 1000).toStringAsFixed(1)} sn önce';

    return Card(
      color: bg,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: fg),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        connection.deviceName ?? phase.label,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: fg,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${phase.label} · ${connection.packetCount} paket · $ageText',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: fg),
                      ),
                    ],
                  ),
                ),
                if (onEditWifiHost != null)
                  IconButton(
                    tooltip: 'IP Adresini Değiştir',
                    icon: Icon(Icons.edit_outlined, color: fg),
                    onPressed: onEditWifiHost,
                  ),
                FilledButton.tonalIcon(
                  onPressed: phase == ConnectionPhase.connected || isWifi
                      ? () => connection.sendPing()
                      : null,
                  icon: const Icon(Icons.network_ping, size: 18),
                  label: const Text('Ping'),
                ),
              ],
            ),
            if (isWifi && phase != ConnectionPhase.connected) ...[
              const SizedBox(height: 8),
              Text(
                'Telefon Wi-Fi ayarlarından "Denge-Enes" ağına bağlanın.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: fg),
              ),
            ],
            if (connection.lastOutageMs != null) ...[
              const SizedBox(height: 8),
              Text(
                'Son kesinti süresi: ${connection.lastOutageMs} ms',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: fg),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StaleWarningCard extends StatelessWidget {
  const _StaleWarningCard();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.errorContainer,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: scheme.onErrorContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Robottan 2,5 sn\'den uzun süredir telemetri gelmiyor!',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onErrorContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BatteryCard extends StatelessWidget {
  const _BatteryCard({required this.sample});

  final TelemetrySample? sample;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pct = sample?.batteryPercent;
    final volts = sample?.batteryVolts;
    final charging = sample?.isCharging;

    final progress = pct == null ? 0.0 : (pct.clamp(0, 100) / 100.0);
    final Color barColor;
    if (charging == true) {
      barColor = Colors.green;
    } else if (pct != null && pct <= 20) {
      barColor = scheme.error;
    } else {
      barColor = scheme.primary;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  charging == true ? Icons.battery_charging_full : Icons.battery_std,
                  color: barColor,
                ),
                const SizedBox(width: 6),
                Text('Pil', style: Theme.of(context).textTheme.titleSmall),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              pct == null ? '—' : '%$pct',
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: pct == null ? null : progress,
                minHeight: 8,
                color: barColor,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              [
                if (volts != null) '${volts.toStringAsFixed(1)} V',
                if (charging == true) 'Şarj oluyor',
                if (charging == false) 'Şarjda değil',
                if (volts == null && charging == null) 'Sensör bağlı değil',
              ].join(' · '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _TiltCard extends StatelessWidget {
  const _TiltCard({required this.sample});

  final TelemetrySample? sample;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tilt = sample?.tiltDeg;
    final isDanger = tilt != null && tilt.abs() >= 15.0;
    final angleColor = isDanger ? scheme.error : scheme.primary;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.screen_rotation_alt, color: angleColor),
                const SizedBox(width: 6),
                Text('Eğim', style: Theme.of(context).textTheme.titleSmall),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    tilt == null ? '—' : '${tilt.toStringAsFixed(1)}°',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: isDanger ? scheme.error : null,
                    ),
                  ),
                ),
                SizedBox(
                  width: 36,
                  height: 36,
                  child: CustomPaint(
                    painter: _TiltIndicatorPainter(
                      tiltDeg: tilt ?? 0,
                      color: angleColor,
                      trackColor: scheme.outlineVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              tilt == null
                  ? 'Veri bekleniyor'
                  : tilt.abs() < 0.5
                      ? 'Dik konumda'
                      : (tilt > 0 ? 'Öne eğik (+)' : 'Arkaya eğik (−)'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _TiltIndicatorPainter extends CustomPainter {
  const _TiltIndicatorPainter({
    required this.tiltDeg,
    required this.color,
    required this.trackColor,
  });

  final double tiltDeg;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = min(size.width, size.height) / 2 - 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawCircle(center, radius, trackPaint);

    // Robot gövdesini dik eksenden eğim açısı kadar döndürerek çiz.
    final clamped = tiltDeg.clamp(-45.0, 45.0) * pi / 180.0;
    final tip = Offset(
      center.dx + sin(clamped) * (radius - 3),
      center.dy - cos(clamped) * (radius - 3),
    );
    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(center, tip, linePaint);
    canvas.drawCircle(center, 3, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TiltIndicatorPainter oldDelegate) =>
      oldDelegate.tiltDeg != tiltDeg || oldDelegate.color != color;
}

class _RobotStatusCard extends StatelessWidget {
  const _RobotStatusCard({required this.sample});

  final TelemetrySample? sample;

  @override
  Widget build(BuildContext context) {
    final odo = sample?.odometerMeters;
    final tMs = sample?.robotMillis;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Robot Durumu', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 12),
            _KeyValueRow(label: 'Durum', value: sample?.mode?.label ?? 'Bilinmiyor'),
            const Divider(height: 16),
            _KeyValueRow(
              label: 'Eldiven Komutu',
              value: sample?.gloveCommand?.label ?? 'Bilinmiyor',
            ),
            const Divider(height: 16),
            _KeyValueRow(
              label: 'Encoder Yolu (odo)',
              value: odo == null ? '—' : '${odo.toStringAsFixed(2)} m',
            ),
            const Divider(height: 16),
            _KeyValueRow(
              label: 'Robot Saati (t)',
              value: tMs == null ? '—' : '${(tMs / 1000).toStringAsFixed(1)} sn',
            ),
          ],
        ),
      ),
    );
  }
}

class _KeyValueRow extends StatelessWidget {
  const _KeyValueRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodyMedium),
        Text(
          value,
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _SimulationControlsCard extends StatelessWidget {
  const _SimulationControlsCard({required this.sim});

  final SimulatedRobotConnection sim;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Simülasyon Araçları', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => sim.simulateDrop(),
                  icon: const Icon(Icons.link_off, size: 18),
                  label: const Text('3 sn Kopma'),
                ),
                ChoiceChip(
                  label: const Text('Otomatik'),
                  selected: sim.forcedMode == null,
                  onSelected: (_) => sim.setForcedMode(null),
                ),
                ChoiceChip(
                  label: const Text('Dengede'),
                  selected: sim.forcedMode == RobotMode.balance,
                  onSelected: (_) => sim.setForcedMode(RobotMode.balance),
                ),
                ChoiceChip(
                  label: const Text('Şarj'),
                  selected: sim.forcedMode == RobotMode.charging,
                  onSelected: (_) => sim.setForcedMode(RobotMode.charging),
                ),
                ChoiceChip(
                  label: const Text('Toparlanıyor'),
                  selected: sim.forcedMode == RobotMode.recovering,
                  onSelected: (_) => sim.setForcedMode(RobotMode.recovering),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EventLogCard extends StatelessWidget {
  const _EventLogCard({required this.logs});

  final List<LinkLogEntry> logs;

  @override
  Widget build(BuildContext context) {
    final recent = logs.reversed.take(12).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Bağlantı Olay Günlüğü', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            if (recent.isEmpty)
              const Text('Henüz olay yok')
            else
              for (final entry in recent)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '${_formatClock(entry.timestamp)}  ${entry.message}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  static String _formatClock(DateTime dt) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }
}
