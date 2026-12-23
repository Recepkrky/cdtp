import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';

import 'robot_connection.dart';
import 'telemetry.dart';

/// ESP32 yerel Wi-Fi AP üzerinden salt okunur 1 Hz HTTP telemetri bağlantısı.
///
/// Varsayılan adres Enes'in robotu içindir: `http://192.168.5.1/s` (AP: `Denge-Enes`).
/// Kabul testi şartı gereği yalnızca salt okunur `/s` uç noktasına istek atar;
/// robota asla hareket komutu (`/d`, `/c`) göndermez.
class WifiRobotConnection extends RobotConnection {
  WifiRobotConnection({
    this._host = defaultHost,
    this._port = defaultPort,
    this._statusPath = defaultStatusPath,
    this.pollInterval = const Duration(seconds: 1),
    this.requestTimeout = const Duration(milliseconds: 1200),
  });

  static const String defaultHost = '192.168.5.1';
  static const int defaultPort = 80;
  static const String defaultStatusPath = '/s';

  final Duration pollInterval;
  final Duration requestTimeout;

  String _host;
  int _port;
  String _statusPath;

  HttpClient? _client;
  Timer? _pollTimer;
  bool _active = false;
  bool _inFlight = false;
  DateTime? _lostAt;
  bool _hadFirstSuccess = false;

  @override
  bool get isSimulated => false;

  String get host => _host;
  int get port => _port;
  String get statusPath => _statusPath;

  Uri get statusUri => Uri(
    scheme: 'http',
    host: _host,
    port: _port,
    path: _statusPath.startsWith('/') ? _statusPath : '/$_statusPath',
  );

  void updateHost(String nextHost, {int? port, String? path}) {
    final trimmed = nextHost.trim();
    if (trimmed.isEmpty) return;
    _host = trimmed;
    if (port != null) _port = port;
    if (path != null) _statusPath = path;
    updateDeviceName('Wi-Fi ($statusUri)');
    addLog('Wi-Fi hedefi güncellendi: $statusUri');
    if (_active) {
      _pollOnce();
    }
  }

  @override
  Future<void> start() async {
    if (_active) return;
    _active = true;
    _hadFirstSuccess = false;
    _lostAt = null;
    _client = HttpClient()..connectionTimeout = requestTimeout;

    updateDeviceName('Wi-Fi ($statusUri)');
    addLog('Wi-Fi bağlantısı başlatıldı: $statusUri');
    updatePhase(ConnectionPhase.connecting);

    unawaited(_pollOnce());
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(pollInterval, (_) => _pollOnce());
  }

  @override
  Future<void> stop() async {
    if (!_active) return;
    _active = false;
    _pollTimer?.cancel();
    _pollTimer = null;
    _client?.close(force: true);
    _client = null;
    addLog('Wi-Fi bağlantısı durduruldu');
    updatePhase(ConnectionPhase.idle);
  }

  @override
  Future<bool> sendPing() async {
    if (!_active) return false;
    addLog('Wi-Fi ping (/s) gönderildi');
    return _pollOnce(force: true);
  }

  Future<bool> _pollOnce({bool force = false}) async {
    if (!_active) return false;
    if (_inFlight && !force) return false;
    final client = _client;
    if (client == null) return false;

    _inFlight = true;
    try {
      final req = await client.getUrl(statusUri).timeout(requestTimeout);
      req.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      final res = await req.close().timeout(requestTimeout);
      final body = await res.transform(utf8.decoder).join().timeout(requestTimeout);
      if (!_active) return false;

      if (res.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${res.statusCode}');
      }

      final sample = TelemetrySample.parseJson(body);
      if (phase != ConnectionPhase.connected) {
        final lostAt = _lostAt;
        if (lostAt != null) {
          final outageMs = clock.now().difference(lostAt).inMilliseconds;
          recordOutageMs(outageMs);
          addLog('Wi-Fi yeniden bağlandı (kesinti $outageMs ms)');
          _lostAt = null;
        } else {
          addLog('Wi-Fi bağlandı: $statusUri');
        }
        _hadFirstSuccess = true;
        updatePhase(ConnectionPhase.connected);
      }

      pushTelemetry(sample);
      return true;
    } catch (e) {
      if (!_active) return false;
      if (phase == ConnectionPhase.connected) {
        _lostAt = clock.now();
        addLog('Wi-Fi bağlantısı koptu ($e)');
        updatePhase(ConnectionPhase.reconnecting);
      } else if (!_hadFirstSuccess && phase != ConnectionPhase.connecting) {
        updatePhase(ConnectionPhase.connecting);
      }
      return false;
    } finally {
      _inFlight = false;
    }
  }
}
