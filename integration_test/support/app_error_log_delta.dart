/// The records the app appended to errors.txt during a probe, without
/// `=== Slow startup` diagnostics: a slow debug launch on a loaded CI host is
/// not an app error, while every other record still fails the probe.
String appErrorsAddedDuringProbe(String before, String after) {
  final added = after.startsWith(before)
      ? after.substring(before.length)
      : after;
  final kept = StringBuffer();
  var skipping = false;
  for (final line in added.split('\n')) {
    if (line.startsWith('=== ')) {
      skipping = line.startsWith('=== Slow startup ');
    }
    if (!skipping) kept.writeln(line);
  }
  return kept.toString().trim();
}
