import 'dart:io';

import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/jsonl_results_log.dart';
import 'package:path/path.dart' as p;

/// תוצאת טיפול בבקשת `otzaria://plugin/install-local`.
enum PluginInstallOutcome {
  installed('installed'),
  updated('updated'),
  cancelled('cancelled'),
  failed('failed'),
  rejectedOlder('rejected_older'),
  rejectedIncompatible('rejected_incompatible');

  const PluginInstallOutcome(this.wireName);

  final String wireName;
}

/// יומן התוצאות שהמעדכן הלא-מקוון קורא כדי לדעת מה עלה בגורל תוסף שמסר
/// לאוצריא. שורת JSON לכל בקשה; הקורא מתאים לפי `path` ו-`at`.
class PluginInstallResultsLog {
  PluginInstallResultsLog({
    Future<String> Function()? resolveDataRoot,
    DateTime Function()? now,
  }) : _log = JsonlResultsLog(
         resolveFile: () => _file(resolveDataRoot ?? AppPaths.getDataRootPath),
       ),
       _now = now ?? DateTime.now;

  static Future<File> _file(Future<String> Function() dataRoot) async =>
      File(p.join(await dataRoot(), 'plugin_install_results.jsonl'));

  static final PluginInstallResultsLog instance = PluginInstallResultsLog();

  static const String resultsFileName = 'plugin_install_results.jsonl';

  /// הערך של `pluginInstallResults` ב-otzaria_capabilities.json.
  static const int formatVersion = 1;

  final JsonlResultsLog _log;
  final DateTime Function() _now;

  Future<void> append({
    required String path,
    required PluginInstallOutcome outcome,
    String? pluginId,
    String? version,
    String? message,
  }) => _log.append({
    'path': path,
    'pluginId': pluginId,
    'version': version,
    'outcome': outcome.wireName,
    'message': message,
    'at': _now().toUtc().toIso8601String(),
  });
}
