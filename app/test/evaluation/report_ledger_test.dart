import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medibot/ble/telemetry.dart';
import 'package:medibot/evaluation/mission_type.dart';
import 'package:medibot/evaluation/report_ledger.dart';
import 'package:medibot/evaluation/test_recorder.dart';
import 'package:medibot/evaluation/video_artifact.dart';

TestRecorder _makeFinishedSession() {
  var now = DateTime.utc(2026, 12, 20, 14, 0, 0);
  return withClock(Clock(() => now), () {
    final r = TestRecorder(mission: MissionType.staticBalance);
    r.start(cameraCalibrated: false, simulatedRobot: false);
    for (var s = 0; s <= 30; s++) {
      now = DateTime.utc(2026, 12, 20, 14, 0, s);
      r.recordTelemetry(TelemetrySample(robotMillis: s * 1000, tiltDeg: 1.0));
    }
    r.finish(autoFinished: true);
    return r;
  });
}

void main() {
  group('ReportLedger', () {
    test('SHA-256 zinciri ve video özeti sağlam doğrulama yapar', () async {
      final dir = Directory.systemTemp.createTempSync('medibot_ledger_test_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final ledger = ReportLedger(Directory('${dir.path}/raporlar'));
      final rawVideo = File('${dir.path}/temp_rec.mp4')
        ..writeAsBytesSync([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
      final videoHash = await computeFileSha256(rawVideo);

      final r1 = ledger.commit(
        _makeFinishedSession(),
        video: VideoArtifact.recorded(
          file: rawVideo,
          sha256: videoHash,
          startDelayMs: 25,
          stopDelayMs: 12,
        ),
      );
      final r2 = ledger.commit(_makeFinishedSession());

      expect(r1.seq, 1);
      expect(r2.seq, 2);
      expect(r2.json['prev_sha256'], r1.sha256);

      final audit = ledger.audit();
      expect(audit.isIntact, isTrue);
      expect(audit.reports.length, 2);
      expect(await ledger.verifyVideoHash(r1), isTrue);
      expect(await ledger.verifyVideoHash(r2), isNull);
    });

    test('rapor veya video değiştirilirse zincir denetimi bunu yakalar', () async {
      final dir = Directory.systemTemp.createTempSync('medibot_tamper_test_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final ledger = ReportLedger(Directory('${dir.path}/raporlar'));
      final rawVideo = File('${dir.path}/clip.mp4')
        ..writeAsBytesSync(List<int>.generate(64, (i) => i));
      final hash = await computeFileSha256(rawVideo);

      final r1 = ledger.commit(
        _makeFinishedSession(),
        video: VideoArtifact.recorded(
          file: rawVideo,
          sha256: hash,
          startDelayMs: 10,
          stopDelayMs: 10,
        ),
      );
      ledger.commit(_makeFinishedSession());

      // 1) Video baytını değiştir (aynı boyutta bile olsa tam SHA-256 yakalar)
      final storedVideo = ledger.resolveVideoFile(r1)!;
      final tamperedBytes = storedVideo.readAsBytesSync();
      tamperedBytes[0] ^= 0xFF;
      storedVideo.writeAsBytesSync(tamperedBytes);
      expect(await ledger.verifyVideoHash(r1), isFalse);

      // 2) 1. raporu metin olarak düzenle (ör. bir boşluk ekle) -> 2. rapor zinciri kırılır
      r1.file.writeAsStringSync('${r1.file.readAsStringSync()} ');
      final audit = ledger.audit();
      expect(audit.isIntact, isFalse);
      expect(audit.issues, isNotEmpty);
    });
  });
}
