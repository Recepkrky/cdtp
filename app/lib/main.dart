import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'ble/ble_robot_connection.dart';
import 'ble/robot_connection.dart';
import 'ble/simulated_robot_connection.dart';
import 'ble/wifi_robot_connection.dart';
import 'evaluation/report_ledger.dart';
import 'ui/dashboard_screen.dart';
import 'vision/config_repository.dart';

enum ConnectionMode {
  wifi('Wi-Fi'),
  ble('BLE'),
  simulation('Simülasyon');

  const ConnectionMode(this.label);
  final String label;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final docsDir = await getApplicationDocumentsDirectory();
  final configRepository = ConfigRepository(File('${docsDir.path}/kurulum.json'));
  final ledger = ReportLedger(Directory('${docsDir.path}/raporlar'));
  runApp(MediBotApp(configRepository: configRepository, ledger: ledger));
}

class MediBotApp extends StatefulWidget {
  const MediBotApp({
    super.key,
    required this.configRepository,
    required this.ledger,
    this.initialConnection,
    this.enableCamera = true,
  });

  final ConfigRepository configRepository;
  final ReportLedger ledger;
  final RobotConnection? initialConnection;
  final bool enableCamera;

  @override
  State<MediBotApp> createState() => _MediBotAppState();
}

class _MediBotAppState extends State<MediBotApp> {
  String _wifiHost = WifiRobotConnection.defaultHost;

  late ConnectionMode _mode = _inferMode(widget.initialConnection);
  late RobotConnection _connection =
      widget.initialConnection ?? (_buildConnection(_mode)..start());

  static ConnectionMode _inferMode(RobotConnection? injected) {
    if (injected == null) return ConnectionMode.wifi;
    if (injected.isSimulated) return ConnectionMode.simulation;
    if (injected is WifiRobotConnection) return ConnectionMode.wifi;
    return ConnectionMode.ble;
  }

  RobotConnection _buildConnection(ConnectionMode mode) => switch (mode) {
    ConnectionMode.wifi => WifiRobotConnection(host: _wifiHost),
    ConnectionMode.ble => BleRobotConnection(),
    ConnectionMode.simulation => SimulatedRobotConnection(),
  };

  void _selectMode(ConnectionMode nextMode) {
    if (nextMode == _mode) return;
    final previous = _connection;
    final next = _buildConnection(nextMode);
    setState(() {
      _mode = nextMode;
      _connection = next;
    });
    next.start();
    previous.dispose();
  }

  void _updateWifiHost(String host) {
    final trimmed = host.trim();
    if (trimmed.isEmpty) return;
    _wifiHost = trimmed;
    final conn = _connection;
    if (conn is WifiRobotConnection) {
      conn.updateHost(trimmed);
    }
  }

  @override
  void dispose() {
    _connection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MediBot',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.teal,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.teal,
        brightness: Brightness.dark,
      ),
      home: DashboardScreen(
        key: ObjectKey(_connection),
        connection: _connection,
        connectionMode: _mode,
        configRepository: widget.configRepository,
        ledger: widget.ledger,
        onSelectMode: _selectMode,
        onUpdateWifiHost: _updateWifiHost,
        enableCamera: widget.enableCamera,
      ),
    );
  }
}
