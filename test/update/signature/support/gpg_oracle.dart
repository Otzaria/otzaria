// Test-only: asks a LIVE gpg for its verdict, when gpg is installed. Used as an oracle by the
// matrix test and the fuzz test. Never used by the app.
import 'dart:io';
import 'dart:typed_data';

/// True when a gpg runs here AND can use a fresh temporary home directory (a gpg that cannot,
/// e.g. because of agent socket path limits, counts as unavailable: the tests skip, they do not
/// fail on a broken tool installation).
final bool gpgAvailable = () {
  try {
    if (Process.runSync('gpg', ['--version']).exitCode != 0) return false;
    final probe = Directory.systemTemp.createTempSync('pgpprobe');
    try {
      return Process.runSync('gpg', [
            '--homedir',
            _homePath(probe),
            '--batch',
            '--no-tty',
            '--list-keys',
          ]).exitCode ==
          0;
    } finally {
      try {
        probe.deleteSync(recursive: true);
      } on FileSystemException {
        // ignore
      }
    }
  } on ProcessException {
    return false;
  }
}();

const String gpgSkipReason =
    'no usable gpg on this machine: the committed verdict table is still checked';

String _homePath(Directory d) {
  final p = d.path.replaceAll('\\', '/');
  if (!Platform.isWindows) return p;
  final m = RegExp(r'^([A-Za-z]):/(.*)$').firstMatch(p);
  if (m == null) return p;
  // Git-for-Windows gpg is an MSYS program and wants /c/... paths; gpg4win takes C:/...
  final probe = Process.runSync('gpg', [
    '--homedir',
    p,
    '--batch',
    '--list-keys',
  ]);
  return probe.exitCode == 0
      ? p
      : '/${m.group(1)!.toLowerCase()}/${m.group(2)}';
}

String fakeTime(int epoch) {
  final t = DateTime.fromMillisecondsSinceEpoch(epoch * 1000, isUtc: true);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}${two(t.month)}${two(t.day)}T${two(t.hour)}${two(t.minute)}${two(t.second)}';
}

class GpgVerdict {
  GpgVerdict(this.valid, this.statusTags);
  final bool valid;
  final String statusTags;
  @override
  String toString() => 'gpg ${valid ? 'valid' : 'invalid'} [$statusTags]';
}

/// Imports [keyFiles] into a fresh home and verifies [signatureFile] over [dataFile] with the
/// clock set to [verifyAtEpoch]. "Valid" means exit code 0, GOODSIG + VALIDSIG and no
/// EXPKEYSIG / EXPSIG / REVKEYSIG / BADSIG / ERRSIG.
GpgVerdict gpgVerify({
  required List<String> keyFiles,
  required String signatureFile,
  required String dataFile,
  required int verifyAtEpoch,
}) {
  final home = Directory.systemTemp.createTempSync('pgporacle');
  try {
    final h = _homePath(home);
    for (final k in keyFiles) {
      Process.runSync('gpg', [
        '--homedir',
        h,
        '--batch',
        '--no-tty',
        '--import',
        k,
      ]);
    }
    final r = Process.runSync('gpg', [
      '--homedir',
      h,
      '--batch',
      '--no-tty',
      '--faked-system-time',
      fakeTime(verifyAtEpoch),
      '--status-fd',
      '1',
      '--verify',
      signatureFile,
      dataFile,
    ]);
    final out = r.stdout as String;
    Process.runSync('gpgconf', ['--homedir', h, '--kill', 'all']);
    final tags = RegExp(
      r'^\[GNUPG:\] (\w+)',
      multiLine: true,
    ).allMatches(out).map((m) => m.group(1)!).toSet().join(' ');
    final valid =
        r.exitCode == 0 &&
        out.contains('GOODSIG') &&
        out.contains('VALIDSIG') &&
        !RegExp(r'(EXPKEYSIG|EXPSIG|REVKEYSIG|BADSIG|ERRSIG)').hasMatch(out);
    return GpgVerdict(valid, tags);
  } finally {
    try {
      home.deleteSync(recursive: true);
    } on FileSystemException {
      // a lingering agent socket on Windows; the OS temp cleanup removes it later
    }
  }
}

/// Writes [keyArmored], [signature] and [data] to a temp directory and asks gpg.
GpgVerdict gpgVerifyBytes({
  required String keyArmored,
  required Uint8List signature,
  required Uint8List data,
  required int verifyAtEpoch,
}) {
  final dir = Directory.systemTemp.createTempSync('pgpfiles');
  try {
    final base = dir.path.replaceAll('\\', '/');
    File('$base/key.asc').writeAsStringSync(keyArmored);
    File('$base/data.sig').writeAsBytesSync(signature);
    File('$base/data.bin').writeAsBytesSync(data);
    return gpgVerify(
      keyFiles: ['$base/key.asc'],
      signatureFile: '$base/data.sig',
      dataFile: '$base/data.bin',
      verifyAtEpoch: verifyAtEpoch,
    );
  } finally {
    dir.deleteSync(recursive: true);
  }
}
