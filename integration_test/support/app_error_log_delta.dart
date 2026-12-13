final _slowStartupRecord = RegExp(
  r'^=== Slow startup (\S+) ===\r?\n'
  r'Version: [^\r\n]*\r?\n'
  r'Window shown after: \d+ms\r?\n'
  r'Measured from Dart main\(\); native/engine startup before it is not '
  r'included\. A gap between one phase end and the next start is time '
  r'spent outside the measured phases\.\r?\n'
  r'Phases \(start → duration\):\r?\n'
  r'(?:  [^\r\n]+: @\d+ms \d+ms\r?\n)*'
  r'(?:Marks:\r?\n(?:  [^\r\n]+: @\d+ms\r?\n)+)?\r?\n',
  multiLine: true,
);

/// Keeps unexpected changes and every new error, excluding complete slow
/// startup diagnostics emitted by StartupTimeline.
String appErrorsAddedDuringProbe(String before, String after) {
  if (!after.startsWith(before)) return 'Error log was rewritten:\n$after';

  final added = after.substring(before.length);
  return added.replaceAllMapped(_slowStartupRecord, (match) {
    return DateTime.tryParse(match.group(1)!) != null ? '' : match.group(0)!;
  }).trim();
}
