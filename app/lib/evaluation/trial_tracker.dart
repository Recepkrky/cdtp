import 'mission_evaluator.dart';
import 'mission_type.dart';
import 'report_ledger.dart';

const int integratedTrialsPerSeries = 4;
const int integratedPointsPerPass = 5;

class TrialBadge {
  const TrialBadge({required this.series, required this.attempt});

  final int series;
  final int attempt;

  Map<String, Object?> toJson() => {
    'series': series,
    'attempt': attempt,
    'total': integratedTrialsPerSeries,
  };

  String get displayLabel =>
      'Deneme $attempt/$integratedTrialsPerSeries · Seri $series';

  static TrialBadge? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final s = raw['series'];
    final a = raw['attempt'];
    if (s is! int || a is! int) return null;
    return TrialBadge(series: s, attempt: a);
  }
}

class TrialSeriesSummary {
  const TrialSeriesSummary(this.seriesNumber, this.reports);

  final int seriesNumber;
  final List<StoredReport> reports;

  bool get isComplete => reports.length >= integratedTrialsPerSeries;

  static int get maxPreliminaryPoints =>
      integratedTrialsPerSeries * integratedPointsPerPass;

  static int? pointsFor(StoredReport report) => switch (report.verdict) {
    Verdict.pass => integratedPointsPerPass,
    Verdict.fail => 0,
    Verdict.inconclusive || null => null,
  };

  int get preliminaryPoints =>
      reports.map(pointsFor).whereType<int>().fold(0, (a, b) => a + b);

  int get unscoredCount => reports.where((r) => pointsFor(r) == null).length;

  /// Rapor defterindeki tüm Bütünleşik Görev serilerini numara sırasıyla çıkarır.
  static List<TrialSeriesSummary> extractAll(List<StoredReport> reports) {
    final grouped = <int, List<StoredReport>>{};
    for (final r in reports) {
      if (r.isCorrupt || r.json['mission'] != MissionType.integrated.name) {
        continue;
      }
      final badge = TrialBadge.fromJson(r.json['trial']);
      if (badge == null) continue;
      grouped.putIfAbsent(badge.series, () => []).add(r);
    }
    final keys = grouped.keys.toList()..sort();
    return [for (final k in keys) TrialSeriesSummary(k, grouped[k]!)];
  }

  static TrialBadge nextTrial(
    List<StoredReport> reports, {
    bool forceNewSeries = false,
  }) {
    final all = extractAll(reports);
    if (all.isEmpty) return const TrialBadge(series: 1, attempt: 1);
    final last = all.last;
    if (forceNewSeries || last.isComplete) {
      return TrialBadge(series: last.seriesNumber + 1, attempt: 1);
    }
    return TrialBadge(series: last.seriesNumber, attempt: last.reports.length + 1);
  }

  static String? labelOf(StoredReport report) =>
      TrialBadge.fromJson(report.json['trial'])?.displayLabel;
}
