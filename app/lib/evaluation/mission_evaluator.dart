import 'dart:math';

import '../vision/kinematics_analyzer.dart';
import 'mission_type.dart';
import 'test_recorder.dart';

/// Kural sürümü her rapora yazılır; eşikler sahada güncellenirse artırılır.
const String evaluationRulesVersion = 'medibot-rules-v1';

// Eşikler — saha testlerinden sonra tek yerden kolayca ayarlanır.
const Duration staticBalanceTarget = Duration(seconds: 30);
const double fallTiltThresholdDeg = 45.0;
const Duration maxAllowedTelemetryGap = Duration(seconds: 3);

const double minGuidanceDistanceCm = 80.0;
const double maxGuidanceDistanceCm = 120.0;
const double minDirectionDisplacementCm = 10.0;
const Duration guidanceStopHold = Duration(seconds: 3);

const Duration dockSettleDuration = Duration(seconds: 3);
const double dockMaxTiltDriftDeg = 2.0;
const double dockMaxStationDistanceCm = 15.0;

enum Verdict {
  pass('GEÇTİ'),
  fail('KALDI'),
  inconclusive('DEĞERLENDİRİLMEDİ');

  const Verdict(this.label);
  final String label;
}

class CriterionResult {
  const CriterionResult({
    required this.name,
    required this.passed,
    required this.measured,
    required this.expected,
  });

  final String name;
  final bool passed;
  final String measured;
  final String expected;

  Map<String, Object?> toJson() => {
    'name': name,
    'passed': passed,
    'measured': measured,
    'expected': expected,
  };
}

class EvaluationOutcome {
  const EvaluationOutcome({
    required this.verdict,
    this.checks = const [],
    this.missingData = const [],
    this.notes = const [],
  });

  final Verdict verdict;
  final List<CriterionResult> checks;
  final List<String> missingData;
  final List<String> notes;

  Map<String, Object?> toJson() => {
    'verdict': verdict.name,
    'preliminary': true,
    'rules_version': evaluationRulesVersion,
    'checks': [for (final c in checks) c.toJson()],
    'missing': missingData,
    'notes': notes,
  };
}

/// Görev tamamlanma koşulunu canlı izler (M-08).
class AutoFinishMonitor {
  AutoFinishMonitor(this.mission);

  final MissionType mission;
  Duration? _stationarySince;

  bool shouldFinish(
    TestRecorder recorder, {
    double? netDistanceCm,
    KinematicsState? kinematicsState,
  }) {
    if (recorder.phase != TestPhase.running) return false;
    final now = recorder.elapsed;

    switch (mission) {
      case MissionType.staticBalance:
        return now >= staticBalanceTarget;
      case MissionType.guidance:
        final ready = netDistanceCm != null &&
            netDistanceCm >= minGuidanceDistanceCm &&
            kinematicsState == KinematicsState.staticBalance;
        if (!ready) {
          _stationarySince = null;
          return false;
        }
        _stationarySince ??= now;
        return now - _stationarySince! >= guidanceStopHold;
      case MissionType.charging:
      case MissionType.integrated:
        final started = findChargingStartOffset(recorder);
        return started != null && now - started >= dockSettleDuration;
    }
  }
}

/// Test sırasında `chg` önce false, sonra true olduysa ilk true anını döner.
Duration? findChargingStartOffset(TestRecorder recorder) {
  var sawFalse = false;
  for (final event in recorder.events) {
    if (event.kind != RecordedEventKind.telemetry) continue;
    final chg = event.payload['chg'];
    if (chg == false) sawFalse = true;
    if (chg == true && sawFalse) return event.offset;
  }
  return null;
}

/// Başlangıç–bitiş noktalarından alan eksenlerine göre net yönü bulur.
/// +x = ileri, −x = geri, +y = sol, −y = sağ.
TravelDirection displacementDirection(
  Map<String, Object?> startPose,
  Map<String, Object?> endPose,
) {
  double val(Map<String, Object?> m, String key) => (m[key] as num).toDouble();
  final dx = val(endPose, 'x_cm') - val(startPose, 'x_cm');
  final dy = val(endPose, 'y_cm') - val(startPose, 'y_cm');
  if (sqrt(dx * dx + dy * dy) < minDirectionDisplacementCm) {
    return TravelDirection.none;
  }
  if (dx.abs() >= dy.abs()) {
    return dx > 0 ? TravelDirection.forward : TravelDirection.backward;
  }
  return dy > 0 ? TravelDirection.left : TravelDirection.right;
}

/// Bitmiş bir testi yalnızca kaydedilen olaylardan deterministik olarak değerlendirir.
EvaluationOutcome evaluateMission(TestRecorder recorder) {
  if (recorder.phase != TestPhase.finished) {
    return const EvaluationOutcome(
      verdict: Verdict.inconclusive,
      missingData: ['Test henüz bitmedi'],
    );
  }
  try {
    return switch (recorder.mission) {
      MissionType.staticBalance => _evalStaticBalance(recorder),
      MissionType.guidance => _evalGuidance(recorder),
      MissionType.charging => _evalCharging(recorder),
      MissionType.integrated => _evalIntegrated(recorder),
    };
  } catch (e) {
    return EvaluationOutcome(
      verdict: Verdict.inconclusive,
      missingData: ['Değerlendirme hatası: $e'],
    );
  }
}

const _clockNote =
    'Süre cihaz saatinden ölçülür; jüri kronometresiyle küçük farklar oluşabilir.';

const _dockNotes = [
  'Şarj üç kaynaktan doğrulanır: chg sinyali (false → true), istasyona kamera uzaklığı (≤ 15 cm) ve şarj sonrası eğim sabitliği (≤ 2°).',
  'İstasyon noktası kurulumda girilmezse ID 0 – ID 3 kenarının ortası varsayılır.',
];

Verdict _aggregateVerdict(List<CriterionResult> checks, List<String> missing) {
  if (checks.any((c) => !c.passed)) return Verdict.fail;
  if (missing.isNotEmpty || checks.isEmpty) return Verdict.inconclusive;
  return Verdict.pass;
}

Map<String, Object?> _startPayload(TestRecorder r) =>
    r.events.firstWhere((e) => e.kind == RecordedEventKind.start).payload;

Map<String, Object?> _endPayload(TestRecorder r) =>
    r.events.lastWhere((e) => e.kind == RecordedEventKind.end).payload;

Duration _totalDuration(TestRecorder r) =>
    Duration(milliseconds: _endPayload(r)['duration_ms'] as int);

String _fmtSec(Duration d) => '${(d.inMilliseconds / 1000.0).toStringAsFixed(1)} sn';

void _checkFallAndGap(
  TestRecorder r,
  List<CriterionResult> checks,
  List<String> missing,
) {
  final tiltSamples = [
    for (final e in r.events)
      if (e.kind == RecordedEventKind.telemetry && e.payload['tilt'] is num)
        (e.offset, (e.payload['tilt'] as num).toDouble()),
  ];
  if (tiltSamples.isEmpty) {
    missing.add('Robottan eğim verisi alınmadı; düşme kontrol edilemedi');
    return;
  }

  final peakTilt = tiltSamples.map((s) => s.$2.abs()).reduce(max);
  checks.add(
    CriterionResult(
      name: 'Düşmedi (en büyük eğim)',
      passed: peakTilt < fallTiltThresholdDeg,
      measured: '${peakTilt.toStringAsFixed(1)}°',
      expected: '< ${fallTiltThresholdDeg.toStringAsFixed(0)}°',
    ),
  );

  final stamps = [
    Duration.zero,
    for (final s in tiltSamples) s.$1,
    _totalDuration(r),
  ];
  var maxGap = Duration.zero;
  for (var i = 1; i < stamps.length; i++) {
    final g = stamps[i] - stamps[i - 1];
    if (g > maxGap) maxGap = g;
  }
  if (maxGap > maxAllowedTelemetryGap) {
    missing.add(
      'Eğim akışında ${_fmtSec(maxGap)} boşluk oluştu (sınır ${_fmtSec(maxAllowedTelemetryGap)}); düşme kaçırılmış olabilir',
    );
  }
}

void _checkChargingSignal(
  TestRecorder r,
  List<CriterionResult> checks,
  List<String> missing,
) {
  final chgValues = [
    for (final e in r.events)
      if (e.kind == RecordedEventKind.telemetry && e.payload['chg'] is bool)
        e.payload['chg'] as bool,
  ];
  if (chgValues.isEmpty) {
    missing.add('Robottan şarj sinyali (chg) alınmadı');
    return;
  }
  final started = findChargingStartOffset(r);
  if (started == null && chgValues.every((v) => v)) {
    missing.add('Robot test başından beri şarjdaydı; şarj başlangıcı görülmedi');
    return;
  }
  checks.add(
    CriterionResult(
      name: 'Şarj başladı',
      passed: started != null,
      measured: started == null ? 'görülmedi' : '${_fmtSec(started)} anında',
      expected: 'test içinde chg false → true',
    ),
  );
}

void _checkDockSettlement(
  TestRecorder r,
  List<CriterionResult> checks,
  List<String> missing,
) {
  final started = findChargingStartOffset(r);
  if (started == null) return;

  final tiltsAfter = [
    for (final e in r.events)
      if (e.kind == RecordedEventKind.telemetry &&
          e.offset >= started &&
          e.payload['tilt'] is num)
        (e.payload['tilt'] as num).toDouble(),
  ];
  if (tiltsAfter.length < 2) {
    missing.add('Şarj başladıktan sonra yeterli eğim örneği yok');
  } else {
    final drift = tiltsAfter.reduce(max) - tiltsAfter.reduce(min);
    checks.add(
      CriterionResult(
        name: 'Yerleşti (eğim sabitliği)',
        passed: drift <= dockMaxTiltDriftDeg,
        measured: '${drift.toStringAsFixed(1)}° değişim',
        expected: '≤ ${dockMaxTiltDriftDeg.toStringAsFixed(0)}°',
      ),
    );
  }

  final start = _startPayload(r);
  final field = start['field'] as Map<String, Object?>?;
  final sx = (field?['station_x_cm'] as num?)?.toDouble();
  final sy = (field?['station_y_cm'] as num?)?.toDouble();
  final posesNearCharge = [
    for (final e in r.events)
      if (e.kind == RecordedEventKind.pose &&
          e.offset >= started - const Duration(seconds: 1))
        e.payload,
  ];

  if (sx == null || sy == null) {
    missing.add('Kurulumda şarj istasyonu koordinatı yok');
  } else if (posesNearCharge.isEmpty) {
    missing.add(
      start['camera_calibrated'] == true
          ? 'Şarj başlangıcında robot kamerada görülmedi'
          : 'Kamera kalibre edilmediği için istasyon konumu doğrulanamadı',
    );
  } else {
    final last = posesNearCharge.last;
    final dist = Point(
      (last['x_cm'] as num).toDouble(),
      (last['y_cm'] as num).toDouble(),
    ).distanceTo(Point(sx, sy));
    checks.add(
      CriterionResult(
        name: 'İstasyonda (kamera)',
        passed: dist <= dockMaxStationDistanceCm,
        measured: '${dist.toStringAsFixed(1)} cm',
        expected: '≤ ${dockMaxStationDistanceCm.toStringAsFixed(0)} cm',
      ),
    );
  }
}

EvaluationOutcome _evalStaticBalance(TestRecorder r) {
  final duration = _totalDuration(r);
  final checks = <CriterionResult>[
    CriterionResult(
      name: 'Süre',
      passed: duration >= staticBalanceTarget,
      measured: _fmtSec(duration),
      expected: '≥ ${_fmtSec(staticBalanceTarget)}',
    ),
  ];
  final missing = <String>[];
  _checkFallAndGap(r, checks, missing);

  return EvaluationOutcome(
    verdict: _aggregateVerdict(checks, missing),
    checks: checks,
    missingData: missing,
    notes: const [
      'Test 30 sn dolunca otomatik biter; erken durdurulursa süre ölçütü kalır.',
      _clockNote,
    ],
  );
}

EvaluationOutcome _evalGuidance(TestRecorder r) {
  final start = _startPayload(r);
  final end = _endPayload(r);
  final checks = <CriterionResult>[];
  final missing = <String>[];

  final netCm = (end['net_cm'] as num?)?.toDouble();
  if (netCm == null) {
    missing.add('Mesafe ölçülmedi (kamera kalibre edilmemiş)');
  } else {
    checks.add(
      CriterionResult(
        name: 'Net mesafe',
        passed: netCm >= minGuidanceDistanceCm && netCm <= maxGuidanceDistanceCm,
        measured: '${netCm.toStringAsFixed(1)} cm',
        expected:
            '${minGuidanceDistanceCm.toStringAsFixed(0)}–${maxGuidanceDistanceCm.toStringAsFixed(0)} cm',
      ),
    );
  }

  final expectedName = start['expected_direction'] as String?;
  final expected = TravelDirection.values
      .where((d) => d.name == expectedName)
      .firstOrNull;
  final firstPose = r.events
      .where((e) => e.kind == RecordedEventKind.pose)
      .firstOrNull
      ?.payload;
  final lastPose = end['last_pose'] as Map<String, Object?>?;

  if (expected == null) {
    missing.add('Test öncesi beklenen yön seçilmedi');
  } else if (firstPose == null || lastPose == null) {
    missing.add('Yön belirlenemedi (kamera pozu kaydedilmedi)');
  } else {
    final actual = displacementDirection(firstPose, lastPose);
    checks.add(
      CriterionResult(
        name: 'Hareket yönü',
        passed: actual == expected,
        measured: actual.label,
        expected: expected.label,
      ),
    );
  }

  return EvaluationOutcome(
    verdict: _aggregateVerdict(checks, missing),
    checks: checks,
    missingData: missing,
    notes: const [
      'Mesafe başlangıç–bitiş arası net uzaklıktır; toplam yol raporda ayrıca yer alır.',
      'Yön alan eksenlerine göredir: +x ileri, −x geri, +y sol, −y sağ.',
      _clockNote,
    ],
  );
}

EvaluationOutcome _evalCharging(TestRecorder r) {
  final checks = <CriterionResult>[];
  final missing = <String>[];
  _checkChargingSignal(r, checks, missing);
  _checkDockSettlement(r, checks, missing);

  return EvaluationOutcome(
    verdict: _aggregateVerdict(checks, missing),
    checks: checks,
    missingData: missing,
    notes: const [..._dockNotes, _clockNote],
  );
}

EvaluationOutcome _evalIntegrated(TestRecorder r) {
  final checks = <CriterionResult>[];
  final missing = <String>[];
  _checkFallAndGap(r, checks, missing);
  _checkChargingSignal(r, checks, missing);
  _checkDockSettlement(r, checks, missing);

  return EvaluationOutcome(
    verdict: _aggregateVerdict(checks, missing),
    checks: checks,
    missingData: missing,
    notes: const [
      'İlaç kutusunun düşüp düşmediği kamera tarafından ölçülmez; jüri gözlemine tabidir.',
      ..._dockNotes,
      _clockNote,
    ],
  );
}
