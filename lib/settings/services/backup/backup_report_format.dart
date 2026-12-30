import 'package:otzaria_report_contract/otzaria_report_contract.dart';

const appReportsBackupPendingV2 = 'pendingV2';
const linkTargetsBackupPending = 'pendingLinkTargets';

/// דיווחי תוסף עם תמונות, בשדה נפרד שגיבוי ישן אינו מכניס לתור הרגיל.
const pluginReportsBackupPendingV2 = 'pendingV2';

/// האם דיווח תוסף שמור נושא תמונות, ולכן שייך לתור המוגן.
bool pluginReportHasImages(Map report) {
  final images = report['images'];
  return images is List && images.isNotEmpty;
}

/// Keep current report payloads out of fields an older backup reader queues.
/// Separate fields also survive older archive writers that reset version.
void setReportAwareBackupVersion(Map<String, dynamic> manifest) {
  manifest['version'] = '2.0';
  final rawQueues = manifest['reportQueues'];
  if (rawQueues is! Map) return;
  final queues = Map<String, dynamic>.from(rawQueues);
  var hasProtectedReports = false;
  for (final section in [
    'app_reports_queue',
    'error_reports_queue',
    'plugin_reports_queue',
  ]) {
    final queue = queues[section];
    if (queue is! Map) continue;
    final isApp = section == 'app_reports_queue';
    final isPlugin = section == 'plugin_reports_queue';
    final protectedKey = isApp
        ? appReportsBackupPendingV2
        : isPlugin
        ? pluginReportsBackupPendingV2
        : linkTargetsBackupPending;
    final protectedReports = queue[protectedKey];
    final current = protectedReports is List
        ? List<Object?>.of(protectedReports)
        : <Object?>[];
    final legacy = <Object?>[];
    final reports = queue['pending'];
    if (reports is List) {
      for (final report in reports) {
        final protected =
            report is Map &&
            (isApp
                ? (report['schema'] ?? 1) != 1
                : isPlugin
                ? pluginReportHasImages(report)
                : needsProtectedDirectReportQueue(report));
        (protected ? current : legacy).add(report);
      }
    }
    if (current.isEmpty) continue;
    hasProtectedReports = true;
    queues[section] = {
      ...Map<String, dynamic>.from(queue),
      'pending': legacy,
      protectedKey: current,
    };
  }
  if (hasProtectedReports) {
    manifest['version'] = '3.0';
    manifest['reportQueues'] = queues;
  }
}
