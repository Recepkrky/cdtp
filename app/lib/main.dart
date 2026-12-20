import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'ble/ble_robot_connection.dart';
import 'ble/robot_connection.dart';
import 'ble/simulated_robot_connection.dart';
import 'evaluation/report_ledger.dart';
import 'ui/dashboard_screen.dart';
import 'vision/config_repository.dart';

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
  late RobotConnection _connection =
      widget.initialConnection ?? (BleRobotConnection()..start());

  void _toggleSimulation() {
    final previous = _connection;
    final next = previous.isSimulated
        ? BleRobotConnection()
        : SimulatedRobotConnection();
    setState(() {
      _connection = next;
    });
    next.start();
    previous.dispose();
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
        configRepository: widget.configRepository,
        ledger: widget.ledger,
        onToggleSimulation: _toggleSimulation,
        enableCamera: widget.enableCamera,
      ),
    );
  }
}
