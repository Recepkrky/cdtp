import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../ble/robot_connection.dart';
import '../evaluation/mission_evaluator.dart';
import '../evaluation/mission_type.dart';
import '../evaluation/report_ledger.dart';
import '../evaluation/test_recorder.dart';
import '../evaluation/trial_tracker.dart';
import '../evaluation/video_artifact.dart';
import '../vision/config_repository.dart';
import '../vision/field_config.dart';
import '../vision/kinematics_analyzer.dart';
import '../vision/robot_localizer.dart';
import '../vision/vision_session.dart';
import 'camera_tracking_screen.dart';
import 'report_history_screen.dart';
import 'video_player_screen.dart';

/// Tek bir görevin hazırlık, canlı test (video + telemetri + kamera),
/// otomatik bitiş ve rapor özeti ekranı.
class MissionRunScreen extends StatefulWidget {
  const MissionRunScreen({
    super.key,
    required this.mission,
    required this.connection,
    required this.ledger,
    required this.fieldConfig,
    this.configRepository,
    this.enableCamera = true,
  });

  final MissionType mission;
  final RobotConnection connection;
  final ReportLedger ledger;
  final FieldConfig fieldConfig;
  final ConfigRepository? configRepository;

  /// Widget testlerinde fiziksel kamera olmadığı için kapatılır.
  final bool enableCamera;

  @override
  State<MissionRunScreen> createState() => _MissionRunScreenState();
}

class _MissionRunScreenState extends State<MissionRunScreen> {
  late TestRecorder _recorder = TestRecorder(mission: widget.mission);
  late AutoFinishMonitor _autoFinish = AutoFinishMonitor(widget.mission);

  VisionSession? _vision;
  Timer? _tickTimer;
  bool _saving = false;
  bool _confirmDialogOpen = false;

  TravelDirection? _expectedDirection;
  TrialBadge? _trialBadge;
  TrialSeriesSummary? _seriesSummary;

  StoredReport? _savedReport;
  EvaluationOutcome? _outcome;
  String? _saveError;

  // Video kayıt senkronizasyonu
  Future<void>? _recordingStartFuture;
  DateTime? _recordingStartedAt;
  String? _recordingError;

  // Test başlamadan önceki olayları dışarıda bırakmak için sayaçlar
  int _seenPacketCount = 0;
  int _seenLogCount = 0;
  RobotPose? _lastRecordedPose;

  @override
  void initState() {
    super.initState();
    if (widget.enableCamera) {
      _setWakelock(true);
      _vision = VisionSession(
        config: widget.fieldConfig,
        repository: widget.configRepository,
      )
        ..addListener(_onVisionUpdate)
        ..start();
    }
    widget.connection.addListener(_onConnectionUpdate);
    _seenPacketCount = widget.connection.packetCount;
    _seenLogCount = widget.connection.logs.length;
    _refreshTrialState();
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
    if (widget.enableCamera) {
      _setWakelock(false);
    }
    _tickTimer?.cancel();
    widget.connection.removeListener(_onConnectionUpdate);
    _vision?.removeListener(_onVisionUpdate);
    _vision?.dispose();
    super.dispose();
  }

  void _refreshTrialState({bool forceNewSeries = false}) {
    if (widget.mission != MissionType.integrated) return;
    final entries = widget.ledger.audit().reports;
    _trialBadge = TrialSeriesSummary.nextTrial(
      entries,
      forceNewSeries: forceNewSeries,
    );
    _seriesSummary = TrialSeriesSummary.extractAll(entries)
        .where((s) => s.seriesNumber == _trialBadge!.series)
        .firstOrNull;
  }

  void _onConnectionUpdate() {
    final conn = widget.connection;
    if (_recorder.phase == TestPhase.running) {
      if (conn.packetCount > _seenPacketCount && conn.latestTelemetry != null) {
        _recorder.recordTelemetry(conn.latestTelemetry!);
      }
      for (var i = _seenLogCount; i < conn.logs.length; i++) {
        _recorder.recordLinkNote(conn.logs[i].message);
      }
    }
    _seenPacketCount = conn.packetCount;
    _seenLogCount = conn.logs.length;
    if (mounted) setState(() {});
  }

  void _onVisionUpdate() {
    final vision = _vision;
    if (vision == null) return;
    if (_recorder.phase == TestPhase.running && vision.localizer.isCalibrated) {
      final latestPose = vision.kinematics.latestPose;
      if (latestPose != null && !identical(latestPose, _lastRecordedPose)) {
        _lastRecordedPose = latestPose;
        _recorder.recordPose(latestPose);
      }
      final tilt = widget.connection.isStale
          ? null
          : widget.connection.latestTelemetry?.tiltDeg;
      final snap = vision.kinematics.snapshot(vision.now, tiltDeg: tilt);
      _recorder.recordKinematics(snap);
    }
    if (mounted) setState(() {});
  }

  void _startTest() {
    final vision = _vision;
    final calibrated = vision?.localizer.isCalibrated ?? false;
    vision?.resetTrack();
    _lastRecordedPose = null;
    _recordingStartedAt = null;
    _recordingError = null;
    _seenPacketCount = widget.connection.packetCount;
    _seenLogCount = widget.connection.logs.length;

    _recorder.start(
      cameraCalibrated: calibrated,
      simulatedRobot: widget.connection.isSimulated,
      fieldConfigJson: (_vision?.config ?? widget.fieldConfig).toJson(),
      expectedDirection: _expectedDirection,
      trialJson: _trialBadge?.toJson(),
    );

    if (vision != null && vision.controller?.value.isInitialized == true) {
      _recordingStartFuture = _beginVideoRecording(vision);
    } else if (widget.enableCamera) {
      _recordingError = 'Kamera hazır değildi';
    }

    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _onTick(),
    );
    setState(() {});
  }

  Future<void> _beginVideoRecording(VisionSession vision) async {
    try {
      await vision.startRecording();
      _recordingStartedAt = clock.now();
    } catch (e) {
      _recordingError = 'Video başlatılamadı: $e';
    }
    if (mounted) setState(() {});
  }

  void _onTick() {
    if (_recorder.phase != TestPhase.running || _saving) return;

    final vision = _vision;
    final calibrated = vision?.localizer.isCalibrated ?? false;
    final tilt = widget.connection.isStale
        ? null
        : widget.connection.latestTelemetry?.tiltDeg;
    final netCm = calibrated ? vision!.kinematics.netDistanceCm : null;
    final kinState = calibrated
        ? vision!.kinematics.snapshot(vision.now, tiltDeg: tilt).state
        : null;

    if (_autoFinish.shouldFinish(
      _recorder,
      netDistanceCm: netCm,
      kinematicsState: kinState,
    )) {
      if (_confirmDialogOpen && mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      _finishTest(autoFinished: true);
      return;
    }

    if (mounted) setState(() {});
  }

  Future<void> _confirmManualFinish() async {
    _confirmDialogOpen = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Testi Bitir?'),
        content: const Text(
          'Test sonlandırılıp değiştirilemez rapor hemen kaydedilecek.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Bitir ve Kaydet'),
          ),
        ],
      ),
    );
    _confirmDialogOpen = false;
    if (confirmed == true && _recorder.phase == TestPhase.running) {
      await _finishTest(autoFinished: false);
    }
  }

  Future<void> _finishTest({required bool autoFinished}) async {
    if (_recorder.phase != TestPhase.running || _saving) return;
    _tickTimer?.cancel();
    setState(() => _saving = true);

    final vision = _vision;
    final calibrated = vision?.localizer.isCalibrated ?? false;
    _recorder.finish(
      totalPathCm: calibrated ? vision!.kinematics.totalPathCm : null,
      netDistanceCm: calibrated ? vision!.kinematics.netDistanceCm : null,
      lastPose: calibrated ? vision!.kinematics.latestPose : null,
      autoFinished: autoFinished,
    );

    final video = await _finalizeVideo();
    try {
      final saved = widget.ledger.commit(_recorder, video: video);
      final outcome = evaluateMission(_recorder);
      if (widget.mission == MissionType.integrated && _trialBadge != null) {
        final entries = widget.ledger.audit().reports;
        _seriesSummary = TrialSeriesSummary.extractAll(entries)
            .where((s) => s.seriesNumber == _trialBadge!.series)
            .firstOrNull;
      }
      if (mounted) {
        setState(() {
          _savedReport = saved;
          _outcome = outcome;
          _saveError = null;
          _saving = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saveError = 'Rapor kaydedilemedi: $e';
          _saving = false;
        });
      }
    }
  }

  Future<VideoArtifact?> _finalizeVideo() async {
    if (!widget.enableCamera) return null;
    if (_recordingStartFuture != null) {
      await _recordingStartFuture;
    }
    final vision = _vision;
    if (vision == null || !vision.isRecording) {
      return VideoArtifact.unavailable(_recordingError ?? 'Video kaydedilmedi');
    }
    try {
      final file = await vision.stopRecording();
      final stoppedAt = clock.now();
      final hash = await computeFileSha256(file);
      final startDelay = (_recordingStartedAt ?? _recorder.startedAt!)
          .difference(_recorder.startedAt!)
          .inMilliseconds;
      final stopDelay = stoppedAt
          .difference(_recorder.endedAt!)
          .inMilliseconds;
      return VideoArtifact.recorded(
        file: file,
        sha256: hash,
        startDelayMs: startDelay,
        stopDelayMs: stopDelay,
      );
    } catch (e) {
      return VideoArtifact.unavailable('Video kaydedilemedi: $e');
    }
  }

  void _resetForNextTrial({bool forceNewSeries = false}) {
    setState(() {
      _recorder = TestRecorder(mission: widget.mission);
      _autoFinish = AutoFinishMonitor(widget.mission);
      _savedReport = null;
      _outcome = null;
      _saveError = null;
      _recordingStartFuture = null;
      _recordingStartedAt = null;
      _recordingError = null;
      _lastRecordedPose = null;
      _vision?.resetTrack();
      _refreshTrialState(forceNewSeries: forceNewSeries);
    });
  }

  @override
  Widget build(BuildContext context) {
    final phase = _recorder.phase;
    final canLeave = !_saving && phase != TestPhase.running;

    return PopScope(
      canPop: canLeave,
      child: Scaffold(
        appBar: AppBar(title: Text(widget.mission.label)),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            if (widget.connection.isSimulated) ...[
              const _SimulationWarningBanner(),
              const SizedBox(height: 12),
            ],
            _HeaderTimerCard(
              mission: widget.mission,
              phase: phase,
              elapsed: _recorder.elapsed,
              isRecording: _vision?.isRecording ?? false,
              saving: _saving,
              trialBadge: _trialBadge,
              onNewSeries: phase == TestPhase.ready &&
                      widget.mission == MissionType.integrated &&
                      (_trialBadge?.attempt ?? 1) > 1
                  ? () => setState(() => _refreshTrialState(forceNewSeries: true))
                  : null,
            ),
            const SizedBox(height: 12),
            if (phase == TestPhase.ready &&
                widget.mission.requiresExpectedDirection) ...[
              _ExpectedDirectionCard(
                selected: _expectedDirection,
                onChanged: (d) => setState(() => _expectedDirection = d),
              ),
              const SizedBox(height: 12),
            ],
            if (phase == TestPhase.ready)
              FilledButton.icon(
                onPressed: _startTest,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Testi Başlat'),
              )
            else if (phase == TestPhase.running)
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
                onPressed: _saving ? null : _confirmManualFinish,
                icon: const Icon(Icons.stop),
                label: const Text('Testi Bitir'),
              ),
            if (phase == TestPhase.finished) ...[
              const SizedBox(height: 12),
              _VerdictSummaryCard(
                outcome: _outcome,
                savedReport: _savedReport,
                saveError: _saveError,
                seriesSummary: _seriesSummary,
                ledger: widget.ledger,
                onNextTrial: () => _resetForNextTrial(),
              ),
            ],
            const SizedBox(height: 12),
            _LiveTelemetryStrip(connection: widget.connection),
            if (_vision != null) ...[
              const SizedBox(height: 12),
              if (_vision!.controller != null &&
                  _vision!.controller!.value.isInitialized)
                InteractiveCameraPreview(
                  session: _vision!,
                  interactive: phase == TestPhase.ready,
                ),
              const SizedBox(height: 12),
              CalibrationCard(
                session: _vision!,
                allowCalibrate: phase == TestPhase.ready,
              ),
              const SizedBox(height: 12),
              KinematicsCard(
                session: _vision!,
                snapshot: _vision!.kinematics.snapshot(
                  _vision!.now,
                  tiltDeg: widget.connection.isStale
                      ? null
                      : widget.connection.latestTelemetry?.tiltDeg,
                ),
                hasLiveTilt: !widget.connection.isStale &&
                    widget.connection.latestTelemetry?.tiltDeg != null,
              ),
              const SizedBox(height: 12),
              FieldMapCard(session: _vision!),
            ],
          ],
        ),
      ),
    );
  }
}

class _SimulationWarningBanner extends StatelessWidget {
  const _SimulationWarningBanner();

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.amber.shade100,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.amber.shade900),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'DİKKAT: Simülasyon modu açık! Gerçek jüri testi için ana ekrandan kapatın.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.amber.shade900,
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

class _HeaderTimerCard extends StatelessWidget {
  const _HeaderTimerCard({
    required this.mission,
    required this.phase,
    required this.elapsed,
    required this.isRecording,
    required this.saving,
    required this.trialBadge,
    required this.onNewSeries,
  });

  final MissionType mission;
  final TestPhase phase;
  final Duration elapsed;
  final bool isRecording;
  final bool saving;
  final TrialBadge? trialBadge;
  final VoidCallback? onNewSeries;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final statusText = saving
        ? 'Rapor ve video kaydediliyor...'
        : switch (phase) {
            TestPhase.ready => 'Hazır',
            TestPhase.running => 'Test Sürüyor',
            TestPhase.finished => 'Tamamlandı',
          };

    return Card(
      color: phase == TestPhase.running ? scheme.primaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  statusText,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (isRecording)
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.fiber_manual_record, color: Colors.red, size: 16),
                      SizedBox(width: 4),
                      Text('Video kaydediliyor'),
                    ],
                  ),
              ],
            ),
            if (trialBadge != null) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    trialBadge!.displayLabel,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  if (onNewSeries != null)
                    TextButton(
                      onPressed: onNewSeries,
                      child: const Text('Yeni Seri Başlat'),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Center(
              child: Text(
                formatClockDuration(elapsed),
                style: Theme.of(context).textTheme.displaySmall?.copyWith(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              mission.autoFinishHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _ExpectedDirectionCard extends StatelessWidget {
  const _ExpectedDirectionCard({
    required this.selected,
    required this.onChanged,
  });

  final TravelDirection? selected;
  final ValueChanged<TravelDirection> onChanged;

  @override
  Widget build(BuildContext context) {
    const dirs = [
      TravelDirection.forward,
      TravelDirection.backward,
      TravelDirection.left,
      TravelDirection.right,
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Beklenen Yön (alan eksenlerine göre)',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final d in dirs)
                  ChoiceChip(
                    label: Text(d.label),
                    selected: selected == d,
                    onSelected: (_) => onChanged(d),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveTelemetryStrip extends StatelessWidget {
  const _LiveTelemetryStrip({required this.connection});

  final RobotConnection connection;

  @override
  Widget build(BuildContext context) {
    final t = connection.latestTelemetry;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _MetricMini(
              label: 'Pil',
              value: t?.batteryPercent == null ? '—' : '%${t!.batteryPercent}',
            ),
            _MetricMini(
              label: 'Eğim',
              value: t?.tiltDeg == null ? '—' : '${t!.tiltDeg!.toStringAsFixed(1)}°',
            ),
            _MetricMini(
              label: 'Şarj',
              value: t?.isCharging == null
                  ? '—'
                  : (t!.isCharging! ? 'Aktif' : 'Yok'),
            ),
            _MetricMini(
              label: 'Bağlantı',
              value: connection.isStale ? 'Bayat!' : connection.phase.label,
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricMini extends StatelessWidget {
  const _MetricMini({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 2),
        Text(
          value,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _VerdictSummaryCard extends StatelessWidget {
  const _VerdictSummaryCard({
    required this.outcome,
    required this.savedReport,
    required this.saveError,
    required this.seriesSummary,
    required this.ledger,
    required this.onNextTrial,
  });

  final EvaluationOutcome? outcome;
  final StoredReport? savedReport;
  final String? saveError;
  final TrialSeriesSummary? seriesSummary;
  final ReportLedger ledger;
  final VoidCallback onNextTrial;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final verdict = outcome?.verdict;
    final Color cardColor = switch (verdict) {
      Verdict.pass => scheme.primaryContainer,
      Verdict.fail => scheme.errorContainer,
      Verdict.inconclusive || null => scheme.surfaceContainerHighest,
    };

    final videoFile = savedReport == null
        ? null
        : ledger.resolveVideoFile(savedReport!);

    return Card(
      color: cardColor,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Ön Değerlendirme: ${verdict?.label ?? '—'}',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            if (saveError != null) ...[
              const SizedBox(height: 6),
              Text(saveError!, style: TextStyle(color: scheme.error)),
            ],
            if (outcome != null) ...[
              const SizedBox(height: 10),
              for (final c in outcome!.checks)
                Text(
                  '${c.passed ? '✓' : '✗'} ${c.name}: ${c.measured} (beklenen ${c.expected})',
                ),
              for (final m in outcome!.missingData)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('• $m'),
                ),
            ],
            if (savedReport != null) ...[
              const Divider(height: 20),
              Text('Rapor: ${savedReport!.fileName}'),
              SelectableText(
                'SHA-256 Özeti: ${savedReport!.shortFingerprint}',
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (seriesSummary != null) ...[
              const Divider(height: 20),
              Text(
                'Seri ${seriesSummary!.seriesNumber}: ${seriesSummary!.reports.length}/$integratedTrialsPerSeries deneme · Ön puan: ${seriesSummary!.preliminaryPoints}/${TrialSeriesSummary.maxPreliminaryPoints}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: onNextTrial,
                  icon: const Icon(Icons.replay),
                  label: const Text('Yeni Deneme'),
                ),
                if (savedReport != null)
                  OutlinedButton.icon(
                    onPressed: () {
                      final files = <XFile>[
                        XFile(savedReport!.file.path),
                        if (videoFile != null) XFile(videoFile.path),
                      ];
                      SharePlus.instance.share(
                        ShareParams(
                          files: files,
                          subject: 'MediBot Test Raporu: ${savedReport!.fileName}',
                        ),
                      );
                    },
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('Paylaş'),
                  ),
                if (videoFile != null)
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => VideoPlayerScreen(
                          videoFile: videoFile,
                          title: savedReport!.video?['file'] as String? ??
                              'Test Videosu',
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Videoyu İzle'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
