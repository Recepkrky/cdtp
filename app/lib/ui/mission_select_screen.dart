import 'package:material_ui/material_ui.dart';

import '../ble/robot_connection.dart';
import '../evaluation/mission_type.dart';
import '../evaluation/report_ledger.dart';
import '../evaluation/trial_tracker.dart';
import '../vision/config_repository.dart';
import 'mission_run_screen.dart';
import 'report_history_screen.dart';
import 'setup_screen.dart';

/// Test öncesi dört kabul görevinden birini seçme ekranı (M-04).
class MissionSelectScreen extends StatefulWidget {
  const MissionSelectScreen({
    super.key,
    required this.connection,
    required this.configRepository,
    required this.ledger,
    this.enableCamera = true,
  });

  final RobotConnection connection;
  final ConfigRepository configRepository;
  final ReportLedger ledger;
  final bool enableCamera;

  @override
  State<MissionSelectScreen> createState() => _MissionSelectScreenState();
}

class _MissionSelectScreenState extends State<MissionSelectScreen> {
  @override
  Widget build(BuildContext context) {
    final entries = widget.ledger.audit().reports;
    final nextIntegrated = TrialSeriesSummary.nextTrial(entries);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Görev Seçimi'),
        actions: [
          IconButton(
            tooltip: 'Kurulum Ölçüleri',
            icon: const Icon(Icons.straighten),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SetupScreen(repository: widget.configRepository),
                ),
              );
              if (mounted) setState(() {});
            },
          ),
          IconButton(
            tooltip: 'Geçmiş Raporlar',
            icon: const Icon(Icons.history),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ReportHistoryScreen(ledger: widget.ledger),
                ),
              );
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          for (final mission in MissionType.values)
            Card(
              child: ListTile(
                leading: CircleAvatar(child: Text(mission.moduleCode)),
                title: Text(mission.label),
                subtitle: Text(
                  mission == MissionType.integrated
                      ? '${mission.summary}\nSıradaki: ${nextIntegrated.displayLabel}'
                      : mission.summary,
                ),
                isThreeLine: mission == MissionType.integrated,
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MissionRunScreen(
                        mission: mission,
                        connection: widget.connection,
                        ledger: widget.ledger,
                        fieldConfig: widget.configRepository.config,
                        configRepository: widget.configRepository,
                        enableCamera: widget.enableCamera,
                      ),
                    ),
                  );
                  if (mounted) setState(() {});
                },
              ),
            ),
        ],
      ),
    );
  }
}
