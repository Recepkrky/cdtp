import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'field_config.dart';

/// Kurulum ölçülerini JSON dosyasında kalıcı olarak saklar.
class ConfigRepository extends ChangeNotifier {
  ConfigRepository(this.file) : _config = _readOrDefault(file);

  final File file;
  FieldConfig _config;

  FieldConfig get config => _config;

  void save(FieldConfig next) {
    _config = next;
    file.parent.createSync(recursive: true);
    const encoder = JsonEncoder.withIndent('  ');
    file.writeAsStringSync(encoder.convert(next.toJson()), flush: true);
    notifyListeners();
  }

  void resetToDefaults() {
    _config = const FieldConfig();
    if (file.existsSync()) {
      file.deleteSync();
    }
    notifyListeners();
  }

  static FieldConfig _readOrDefault(File file) {
    if (!file.existsSync()) return const FieldConfig();
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, Object?>) {
        return FieldConfig.fromJson(decoded);
      }
      if (decoded is Map) {
        return FieldConfig.fromJson(decoded.cast<String, Object?>());
      }
    } catch (_) {
      // Bozuk veya uyumsuz kurulum dosyası uygulamayı kilitlemesin.
    }
    return const FieldConfig();
  }
}
