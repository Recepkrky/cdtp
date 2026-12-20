import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../evaluation/report_ledger.dart';
import '../evaluation/trial_tracker.dart';
import 'video_player_screen.dart';

String formatClockDuration(Duration d) {
  final mins = d.inMinutes.toString().padLeft(2, '0');
  final secs = (d.inSeconds % 60).toString().padLeft(2, '0');
  final tenths = (d.inMilliseconds % 1000) ~/ 100;
  return '$mins:$secs.$tenths';
}

/// Salt okunur geçmiş test raporları ve SHA-256 zincir denetim ekranı.
class ReportHistoryScreen extends StatefulWidget {
  const ReportHistoryScreen({super.key, required this.ledger});

  final ReportLedger ledger;

  @override
  State<ReportHistoryScreen> createState() => _ReportHistoryScreenState();
}

class _ReportHistoryScreenState extends State<ReportHistoryScreen> {
  late LedgerAudit _audit = widget.ledger.audit();

  void _refresh() {
    setState(() => _audit = widget.ledger.audit());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reports = _audit.reports.reversed.toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Geçmiş Raporlar'),
        actions: [
          IconButton(
            tooltip: 'Zinciri Yeniden Denetle',
            icon: const Icon(Icons.verified_user_outlined),
            onPressed: _refresh,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Card(
            color: _audit.isIntact
                ? scheme.primaryContainer
                : scheme.errorContainer,
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _audit.isIntact
                            ? Icons.verified_outlined
                            : Icons.gpp_bad_outlined,
                        color: _audit.isIntact
                            ? scheme.onPrimaryContainer
                            : scheme.onErrorContainer,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _audit.isIntact
                            ? 'SHA-256 Zinciri Sağlam (${_audit.reports.length} rapor)'
                            : 'Zincir Bütünlüğü Bozulmuş!',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: _audit.isIntact
                              ? scheme.onPrimaryContainer
                              : scheme.onErrorContainer,
                        ),
                      ),
                    ],
                  ),
                  for (final issue in _audit.issues)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '• $issue',
                        style: TextStyle(color: scheme.onErrorContainer),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    'Raporlar yalnızca okunur; son raporun kısa özeti jüri tutanağıyla karşılaştırılır.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: _audit.isIntact
                          ? scheme.onPrimaryContainer
                          : scheme.onErrorContainer,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (reports.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('Henüz kaydedilmiş test raporu yok')),
            )
          else
            for (final report in reports) _buildReportTile(context, report),
        ],
      ),
    );
  }

  Widget _buildReportTile(BuildContext context, StoredReport report) {
    final j = report.json;
    final duration = Duration(milliseconds: j['duration_ms'] as int? ?? 0);
    final verdict = report.verdict;
    final trialLabel = TrialSeriesSummary.labelOf(report);

    return Card(
      child: ListTile(
        leading: CircleAvatar(child: Text('${report.seq ?? '?'}')),
        title: Text(
          report.isCorrupt
              ? '${report.fileName} (Bozuk)'
              : '${j['mission_label'] ?? j['mission']}',
        ),
        subtitle: Text(
          [
            if (!report.isCorrupt && trialLabel != null) trialLabel,
            if (!report.isCorrupt && verdict != null) verdict.label,
            if (!report.isCorrupt) formatClockDuration(duration),
            report.shortFingerprint,
          ].join(' · '),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _openDetailDialog(context, report),
      ),
    );
  }

  void _openDetailDialog(BuildContext context, StoredReport report) {
    final j = report.json;
    final evalMap = report.evaluation;
    final checks = (evalMap?['checks'] as List?)?.cast<Map>() ?? const [];
    final missing = (evalMap?['missing'] as List?)?.cast<String>() ?? const [];
    final videoFile = widget.ledger.resolveVideoFile(report);
    final videoMap = report.video;

    String? videoVerifyMessage;
    bool verifying = false;

    showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: Text(report.fileName),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (report.isCorrupt)
                    const Text('Bu rapor dosyası bozuk JSON içeriyor.')
                  else ...[
                    Text('Görev: ${j['mission_label']}'),
                    if (TrialSeriesSummary.labelOf(report) != null)
                      Text('${TrialSeriesSummary.labelOf(report)}'),
                    Text('Ön Karar: ${report.verdict?.label ?? 'Yok'}'),
                    Text(
                      'Süre: ${formatClockDuration(Duration(milliseconds: j['duration_ms'] as int? ?? 0))} (${j['finished_by'] == 'auto' ? 'otomatik' : 'operatör'})',
                    ),
                    Text('Başlangıç: ${j['started_at']}'),
                    Text('Net Mesafe: ${j['net_cm'] ?? 'ölçülmedi'} cm'),
                    Text('Toplam Yol: ${j['path_cm'] ?? 'ölçülmedi'} cm'),
                    Text(
                      'Simülasyon: ${j['simulated_robot'] == true ? 'EVET' : 'Hayır'}',
                    ),
                    const Divider(height: 20),
                    if (checks.isNotEmpty) ...[
                      const Text(
                        'Ölçütler:',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      for (final c in checks)
                        Text(
                          '${c['passed'] == true ? '✓' : '✗'} ${c['name']}: ${c['measured']} (beklenen ${c['expected']})',
                        ),
                    ],
                    if (missing.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      const Text(
                        'Eksik Veriler:',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      for (final m in missing) Text('• $m'),
                    ],
                    const Divider(height: 20),
                    SelectableText(
                      'SHA-256:\n${report.sha256}',
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                    ),
                    if (videoMap != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        videoMap['file'] != null
                            ? 'Video: ${videoMap['file']} (${((videoMap['bytes'] as int? ?? 0) / (1024 * 1024)).toStringAsFixed(2)} MB)'
                            : 'Video kaydedilemedi: ${videoMap['error'] ?? 'bilinmiyor'}',
                      ),
                    ],
                    if (videoVerifyMessage != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        videoVerifyMessage!,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ],
                ],
              ),
            ),
            actions: [
              TextButton.icon(
                onPressed: () {
                  final files = <XFile>[
                    XFile(report.file.path),
                    if (videoFile != null) XFile(videoFile.path),
                  ];
                  SharePlus.instance.share(
                    ShareParams(
                      files: files,
                      subject: 'MediBot Rapor: ${report.fileName}',
                    ),
                  );
                },
                icon: const Icon(Icons.share_outlined),
                label: const Text('Paylaş'),
              ),
              if (videoFile != null)
                TextButton.icon(
                  onPressed: () {
                    Navigator.of(dialogCtx).pop();
                    Navigator.of(this.context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => VideoPlayerScreen(
                          videoFile: videoFile,
                          title: report.video?['file'] as String? ?? 'Test Videosu',
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.play_circle_outline),
                  label: const Text('Videoyu İzle'),
                ),
              if (videoMap?['file'] != null)
                TextButton.icon(
                  onPressed: verifying
                      ? null
                      : () async {
                          setDialogState(() {
                            verifying = true;
                            videoVerifyMessage = 'SHA-256 hesaplanıyor...';
                          });
                          final ok = await widget.ledger.verifyVideoHash(report);
                          setDialogState(() {
                            verifying = false;
                            videoVerifyMessage = ok == true
                                ? '✓ Video SHA-256 doğrulandı (değiştirilmemiş)'
                                : '✗ Video özeti uyuşmuyor veya dosya eksik!';
                          });
                        },
                  icon: const Icon(Icons.verified_outlined),
                  label: const Text('Videoyu Doğrula'),
                ),
              TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(),
                child: const Text('Kapat'),
              ),
            ],
          );
        },
      ),
    );
  }
}
