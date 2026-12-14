import 'dart:io';

import 'package:otzaria/update/library_metadata_store.dart';
import 'package:otzaria/update/signature/library_metadata.dart';

Future<void> main(List<String> args) async {
  final file = File(args[1]);
  if (args.first == 'hold') {
    await file.parent.create(recursive: true);
    final handle = await File('${file.path}.lock').open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.blockingExclusive, 0, 1);
      stdout.writeln('locked');
      await stdout.flush();
      await stdin.first;
    } finally {
      await handle.close();
    }
    return;
  }
  final sequence = int.parse(args[3]);
  await LibraryMetadataStateStore(file).write(
    args[2],
    LibraryMetadataState(
      sequence: sequence,
      documentDigest: 'a' * 64,
      contentDigest: 'b' * 64,
      notAfter: '2026-12-22T12:00:00Z',
      highWaterIssuedAt: '2026-12-08T12:00:00Z',
    ),
    libraryTag: args.length > 4 ? args[4] : 'L',
  );
}
