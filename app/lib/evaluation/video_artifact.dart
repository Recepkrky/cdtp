import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

/// Test sırasında kaydedilen MP4 videosunun meta verisi ve SHA-256 özeti.
class VideoArtifact {
  const VideoArtifact.recorded({
    required File this.file,
    required String this.sha256,
    required int this.startDelayMs,
    required int this.stopDelayMs,
  }) : error = null;

  const VideoArtifact.unavailable(String this.error)
    : file = null,
      sha256 = null,
      startDelayMs = null,
      stopDelayMs = null;

  final File? file;
  final String? sha256;
  final int? startDelayMs;
  final int? stopDelayMs;
  final String? error;
}

/// Büyük video dosyalarını arayüzü dondurmadan ayrı Isolate'te parça parça
/// okuyarak SHA-256 özetini hesaplar.
Future<String> computeFileSha256(File file) {
  final path = file.path;
  return Isolate.run(() async {
    final digest = await sha256.bind(File(path).openRead()).first;
    return digest.toString();
  });
}
