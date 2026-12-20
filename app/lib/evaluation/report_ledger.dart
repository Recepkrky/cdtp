import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'mission_evaluator.dart';
import 'test_recorder.dart';
import 'video_artifact.dart';

/// Sonradan değiştirilemeyen SHA-256 zincirli test rapor deposu (M-16, M-17).
///
/// Her rapor (`rapor-NNNN-<gorev>.json`), bir önceki raporun diske yazılan
/// ham baytlarının SHA-256 özetini (`prev_sha256`) ve kendi videosunun SHA-256
/// özetini içerir. Aradan bir dosya değiştirilir veya silinirse `audit()` bunu
/// kesin olarak tespit eder.
class ReportLedger {
  ReportLedger(this.directory);

  static const String formatVersion = 'medibot-report/1';
  static final RegExp _reportFilePattern = RegExp(r'^rapor-\d{4}-[a-zA-Z]+\.json$');

  final Directory directory;

  StoredReport commit(TestRecorder recorder, {VideoArtifact? video}) {
    if (recorder.phase != TestPhase.finished) {
      throw StateError('Test bitmeden rapor kaydedilemez');
    }
    directory.createSync(recursive: true);

    final priorAudit = audit();
    final prev = priorAudit.reports.isEmpty ? null : priorAudit.reports.last;
    final seq = (prev?.seq ?? 0) + 1;
    final missionKey = recorder.mission.name;

    final reportFile = File('${directory.path}/${reportFileName(seq, missionKey)}');
    if (reportFile.existsSync()) {
      throw StateError('${reportFile.path} zaten mevcut');
    }

    final videoSection = _attachVideo(video, seq, missionKey);
    final outcome = evaluateMission(recorder);
    final payload = <String, Object?>{
      'format': formatVersion,
      'seq': seq,
      'prev_sha256': prev?.sha256,
      'chain_audit_at_save': {
        'ok': priorAudit.isIntact,
        'issues': priorAudit.issues,
      },
      ..._extractSummary(recorder),
      'video': videoSection,
      'evaluation': outcome.toJson(),
      'events': [for (final e in recorder.events) e.toJson()],
    };

    final encoded = utf8.encode(const JsonEncoder.withIndent('  ').convert(payload));
    reportFile.writeAsBytesSync(encoded, flush: true);

    return StoredReport(
      file: reportFile,
      sha256: sha256.convert(encoded).toString(),
      json: payload,
    );
  }

  /// Tüm raporları sıra numarasıyla okuyup zincir bütünlüğünü denetler.
  LedgerAudit audit() {
    final reports = <StoredReport>[];
    final issues = <String>[];
    if (!directory.existsSync()) return LedgerAudit(reports, issues);

    final files = directory
        .listSync()
        .whereType<File>()
        .where((f) => _reportFilePattern.hasMatch(_basename(f)))
        .toList()
      ..sort((a, b) => _basename(a).compareTo(_basename(b)));

    StoredReport? prev;
    for (final file in files) {
      final name = _basename(file);
      final rawBytes = file.readAsBytesSync();
      final digest = sha256.convert(rawBytes).toString();

      Map<String, Object?> decoded;
      try {
        final rawJson = jsonDecode(utf8.decode(rawBytes));
        if (rawJson is! Map) throw const FormatException('JSON nesnesi değil');
        decoded = rawJson.cast<String, Object?>();
      } catch (_) {
        issues.add('$name okunamıyor (bozuk JSON)');
        final broken = StoredReport(
          file: file,
          sha256: digest,
          json: {'seq': _seqFromFileName(name), 'corrupt': true},
        );
        reports.add(broken);
        prev = broken;
        continue;
      }

      final entry = StoredReport(file: file, sha256: digest, json: decoded);
      final expectedSeq = (prev?.seq ?? 0) + 1;
      if (entry.seq != expectedSeq) {
        issues.add(
          '$name: sıra numarası ${entry.seq}, beklenen $expectedSeq (eksik veya yeniden adlandırılmış rapor)',
        );
      }
      if (decoded['prev_sha256'] != prev?.sha256) {
        issues.add(
          prev == null
              ? '$name: ilk rapor olması gerekirken önceki bir özet taşıyor (ilk rapor silinmiş)'
              : '$name: önceki rapor özeti uyuşmuyor (${_basename(prev.file)} değiştirilmiş veya silinmiş)',
        );
      }

      final videoIssue = _quickVideoCheck(entry);
      if (videoIssue != null) {
        issues.add('$name: $videoIssue');
      }

      reports.add(entry);
      prev = entry;
    }

    return LedgerAudit(reports, issues);
  }

  /// Raporun videosunu tam SHA-256 hesaplayarak doğrular.
  /// null → raporda video yok, true → birebir sağlam, false → eksik/değiştirilmiş.
  Future<bool?> verifyVideoHash(StoredReport report) async {
    final v = report.video;
    final fileName = v?['file'];
    if (fileName is! String) return null;
    final file = File('${directory.path}/$fileName');
    if (!file.existsSync()) return false;
    final actual = await computeFileSha256(file);
    return actual == v!['sha256'];
  }

  File? resolveVideoFile(StoredReport report) {
    final fileName = report.video?['file'];
    if (fileName is! String) return null;
    final file = File('${directory.path}/$fileName');
    return file.existsSync() ? file : null;
  }

  static String reportFileName(int seq, String mission) =>
      'rapor-${seq.toString().padLeft(4, '0')}-$mission.json';

  static String videoFileName(int seq, String mission, String ext) =>
      'video-${seq.toString().padLeft(4, '0')}-$mission$ext';

  Map<String, Object?>? _attachVideo(VideoArtifact? video, int seq, String mission) {
    if (video == null) return null;
    final source = video.file;
    if (source == null) {
      return {'file': null, 'error': video.error};
    }
    final name = videoFileName(seq, mission, _fileExtension(source.path));
    final dest = File('${directory.path}/$name');
    if (dest.existsSync()) {
      throw StateError('${dest.path} zaten mevcut');
    }
    try {
      source.renameSync(dest.path);
    } on FileSystemException {
      source.copySync(dest.path);
      source.deleteSync();
    }
    return {
      'file': name,
      'sha256': video.sha256,
      'bytes': dest.lengthSync(),
      'start_delay_ms': video.startDelayMs,
      'stop_delay_ms': video.stopDelayMs,
    };
  }

  String? _quickVideoCheck(StoredReport report) {
    final v = report.video;
    final fileName = v?['file'];
    if (fileName is! String) return null;
    final file = File('${directory.path}/$fileName');
    if (!file.existsSync()) {
      return 'video dosyası ($fileName) bulunamadı (silinmiş veya taşınmış)';
    }
    if (file.lengthSync() != v!['bytes']) {
      return 'video dosyasının ($fileName) boyutu uyuşmuyor (değiştirilmiş)';
    }
    return null;
  }

  static String _fileExtension(String path) {
    final base = path.split('/').last;
    final dot = base.lastIndexOf('.');
    return dot <= 0 ? '.mp4' : base.substring(dot).toLowerCase();
  }

  static String _basename(File f) => f.uri.pathSegments.last;

  static int _seqFromFileName(String name) => int.parse(name.substring(6, 10));

  static Map<String, Object?> _extractSummary(TestRecorder r) {
    final start = r.events.first.payload;
    final end = r.events.last.payload;
    return {
      'mission': r.mission.name,
      'mission_label': r.mission.label,
      'summary': r.mission.summary,
      'started_at': start['started_at'],
      'ended_at': end['ended_at'],
      'duration_ms': end['duration_ms'],
      'finished_by': end['finished_by'],
      'expected_direction': start['expected_direction'],
      'trial': start['trial'],
      'camera_calibrated': start['camera_calibrated'],
      'simulated_robot': start['simulated_robot'],
      'field': start['field'],
      'path_cm': end['path_cm'],
      'net_cm': end['net_cm'],
      'last_pose': end['last_pose'],
    };
  }
}

class StoredReport {
  const StoredReport({
    required this.file,
    required this.sha256,
    required this.json,
  });

  final File file;
  final String sha256;
  final Map<String, Object?> json;

  int? get seq => json['seq'] as int?;
  bool get isCorrupt => json['corrupt'] == true;
  String get fileName => file.uri.pathSegments.last;

  Map<String, Object?>? get video =>
      json['video'] is Map ? (json['video'] as Map).cast<String, Object?>() : null;

  Map<String, Object?>? get evaluation => json['evaluation'] is Map
      ? (json['evaluation'] as Map).cast<String, Object?>()
      : null;

  Verdict? get verdict {
    final raw = evaluation?['verdict'];
    if (raw is! String) return null;
    return Verdict.values.where((v) => v.name == raw).firstOrNull;
  }

  /// Jürinin tutanağa not etmesi için ilk 16 hane, dörderli gruplu.
  String get shortFingerprint =>
      [for (var i = 0; i < 16; i += 4) sha256.substring(i, i + 4)].join(' ');
}

class LedgerAudit {
  const LedgerAudit(this.reports, this.issues);

  final List<StoredReport> reports;
  final List<String> issues;

  bool get isIntact => issues.isEmpty;
}
