/// איך התבקש מצב המפתחים בהפעלה: דגל שורת פקודה או משתנה סביבה.
library;

/// How diagnostics were requested at launch.
enum DiagnosticsLaunchMode { off, panel, logOnly }

const String devDiagnosticsFlag = 'dev-diagnostics';
const String devDiagnosticsEnv = 'OTZARIA_DEV_DIAGNOSTICS';
const String devDiagnosticsOutEnv = 'OTZARIA_DEV_DIAGNOSTICS_OUT';

/// Reads `--dev-diagnostics[=log]` from [args], falling back to the
/// `OTZARIA_DEV_DIAGNOSTICS` environment variable (`1`, `panel` or `log`).
DiagnosticsLaunchMode parseDiagnosticsLaunchMode(
  List<String> args,
  Map<String, String> environment,
) {
  for (final raw in args) {
    final arg = raw
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^(--|/)'), '')
        .replaceAll('_', '-');
    if (arg == devDiagnosticsFlag) return DiagnosticsLaunchMode.panel;
    if (arg == '$devDiagnosticsFlag=log') return DiagnosticsLaunchMode.logOnly;
  }
  return switch (environment[devDiagnosticsEnv]?.trim().toLowerCase()) {
    '1' || 'true' || 'panel' => DiagnosticsLaunchMode.panel,
    'log' => DiagnosticsLaunchMode.logOnly,
    _ => DiagnosticsLaunchMode.off,
  };
}
