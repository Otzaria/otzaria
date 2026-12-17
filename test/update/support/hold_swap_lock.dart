// Child process for the concurrency tests: takes the same OS lock the updater takes on its
// work directory, reports it on stdout, and holds it until its stdin closes.
import 'dart:io';

Future<void> main(List<String> args) async {
  final handle = File(args.single).openSync(mode: FileMode.append);
  handle.lockSync(FileLock.exclusive);
  stdout.writeln('LOCKED');
  await stdout.flush();
  await stdin.drain<void>();
  handle.closeSync();
}
