import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:otzaria/utils/file/tar_stream_extractor.dart';
import 'package:otzaria/utils/file/zstd_library.dart';
import 'package:otzaria/utils/file/zstd_stream_decoder.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

Future<void> extractToFile(
  String archivePath,
  String outputPath, {
  void Function(double progress)? onProgress,
  int? maxOutputBytes,
  bool Function()? isCancelled,
}) async {
  await _runWithProgress(
    onProgress: onProgress,
    isCancelled: isCancelled,
    cleanupCompleted: () => File(outputPath).delete(),
    runInIsolate: (port) =>
        _fileInIsolate(archivePath, outputPath, port, maxOutputBytes, false),
  );
}

Future<void> extractPartsToFile(
  List<String> archivePaths,
  String outputPath, {
  required int expectedSize,
  required String expectedSha256,
  void Function(double progress)? onProgress,
  int? maxOutputBytes,
  bool Function()? isCancelled,
}) async {
  await _runWithProgress(
    onProgress: onProgress,
    isCancelled: isCancelled,
    cleanupCompleted: () => File(outputPath).delete(),
    runInIsolate: (port) => Isolate.run(
      () => _workerOutcome(
        port,
        () => _decompressWithLib(
          archivePaths,
          outputPath,
          openZstandardLib(),
          progressPort: port,
          maxOutputBytes: maxOutputBytes,
          expectedSource: (size: expectedSize, sha256: expectedSha256),
        ),
      ),
    ),
  );
}

Future<FileExtractionResult> extractVerifiedToFile(
  String archivePath,
  String outputPath, {
  required int maxOutputBytes,
  int? maxWindowLog,
  bool Function()? isCancelled,
  void Function(int bytesWritten)? onProgress,
}) => _runWithProgress(
  onBytesWritten: onProgress,
  isCancelled: isCancelled,
  cleanupCompleted: () => File(outputPath).delete(),
  runInIsolate: (port) => _fileInIsolate(
    archivePath,
    outputPath,
    port,
    maxOutputBytes,
    true,
    maxWindowLog: maxWindowLog,
  ),
);

Future<SourceVerifiedExtraction> extractSourceVerifiedToFile(
  String archivePath,
  String outputPath, {
  required int maxOutputBytes,
  bool Function()? isCancelled,
  void Function(int bytesWritten)? onProgress,
}) => _runWithProgress(
  onBytesWritten: onProgress,
  isCancelled: isCancelled,
  cleanupCompleted: () => File(outputPath).delete(),
  runInIsolate: (port) =>
      _sourceVerifiedInIsolate(archivePath, outputPath, port, maxOutputBytes),
);

Future<_WorkerOutcome<SourceVerifiedExtraction>> _sourceVerifiedInIsolate(
  String archivePath,
  String outputPath,
  SendPort progress,
  int maxOutputBytes,
) => Isolate.run(
  () => _workerOutcome(
    progress,
    () async => await _decompressWithLib(
      [archivePath],
      outputPath,
      openZstandardLib(),
      progressPort: progress,
      maxOutputBytes: maxOutputBytes,
      hashOutput: true,
      hashSource: true,
    ) as SourceVerifiedExtraction,
  ),
);

// רק פרמטרים הניתנים להעברה נלכדים ב-closure של ה-isolate.
Future<_WorkerOutcome<FileExtractionResult>> _fileInIsolate(
  String archivePath,
  String outputPath,
  SendPort progress,
  int? maxOutputBytes,
  bool hashOutput, {
  int? maxWindowLog,
}) => Isolate.run(
  () => _workerOutcome(
    progress,
    () => _decompressWithLib(
      [archivePath],
      outputPath,
      openZstandardLib(),
      progressPort: progress,
      maxOutputBytes: maxOutputBytes,
      hashOutput: hashOutput,
      maxWindowLog: maxWindowLog,
    ),
  ),
);

Future<void> extractTarToDir(
  String archivePath,
  String outputDir, {
  void Function(double progress)? onProgress,
  int? maxOutputBytes,
  bool Function()? isCancelled,
}) => _runWithProgress(
  onProgress: onProgress,
  isCancelled: isCancelled,
  runInIsolate: (port) =>
      _tarInIsolate(archivePath, outputDir, port, maxOutputBytes),
);

Future<_WorkerOutcome<void>> _tarInIsolate(
  String archivePath,
  String outputDir,
  SendPort progress,
  int? maxOutputBytes,
) => Isolate.run(
  () => _workerOutcome(
    progress,
    () => _extractTarWithLib(
      archivePath,
      outputDir,
      openZstandardLib(),
      progressPort: progress,
      maxOutputBytes: maxOutputBytes,
    ),
  ),
);

const _progressComplete = 'zstd.progress.complete';

class _WorkerOutcome<T> {
  const _WorkerOutcome({this.result, this.error, this.stack});
  final T? result;
  final Object? error;
  final StackTrace? stack;
}

Future<_WorkerOutcome<T>> _workerOutcome<T>(
  SendPort progress,
  Future<T> Function() action,
) async {
  try {
    return _WorkerOutcome(result: await action());
  } catch (error, stack) {
    return _WorkerOutcome(error: error, stack: stack);
  } finally {
    // ה-sentinel נשלח באותו ערוץ, ולכן מגיע אחרי כל עדכוני ההתקדמות.
    progress.send(_progressComplete);
  }
}

Future<T> _runWithProgress<T>({
  void Function(double)? onProgress,
  void Function(int)? onBytesWritten,
  bool Function()? isCancelled,
  required Future<_WorkerOutcome<T>> Function(SendPort) runInIsolate,
  Future<void> Function()? cleanupCompleted,
}) async {
  _throwIfCancelled(isCancelled);
  final progressPort = ReceivePort();
  final progressDrained = Completer<void>();
  SendPort? cancelPort;
  var cancelled = false;
  Object? callbackError;
  StackTrace? callbackStack;

  void checkCancellation() {
    try {
      cancelled = cancelled || (isCancelled?.call() ?? false);
    } catch (error, stack) {
      callbackError ??= error;
      callbackStack ??= stack;
      cancelled = true;
    }
    if (cancelled) cancelPort?.send(null);
  }

  final sub = progressPort.listen((message) {
    if (message == _progressComplete) {
      progressDrained.complete();
    } else if (message is SendPort) {
      cancelPort = message;
    } else if (callbackError == null && !cancelled) {
      try {
        if (message is double) onProgress?.call(message);
        if (message is int) onBytesWritten?.call(message);
      } catch (error, stack) {
        callbackError = error;
        callbackStack = stack;
        cancelled = true;
      }
    }
    checkCancellation();
  });
  final timer = isCancelled == null
      ? null
      : Timer.periodic(
          const Duration(milliseconds: 20),
          (_) => checkCancellation(),
        );
  var completed = false;
  try {
    final outcome = await runInIsolate(progressPort.sendPort);
    completed = outcome.error == null;
    // כשל spawn/העברת outcome נזרק לפני ההמתנה, בלי sentinel שלא יגיע.
    await progressDrained.future;
    if (callbackError != null) {
      Error.throwWithStackTrace(callbackError!, callbackStack!);
    }
    if (outcome.error != null) {
      Error.throwWithStackTrace(outcome.error!, outcome.stack!);
    }
    if (cancelled) throw const PatchDownloadCancelled();
    _throwIfCancelled(isCancelled);
    return outcome.result as T;
  } catch (_) {
    if (completed && cleanupCompleted != null) {
      try {
        await cleanupCompleted();
      } on FileSystemException {
        // משמרים את הכשל המקורי אם גם הניקוי נכשל.
      }
    }
    if (callbackError != null) {
      Error.throwWithStackTrace(callbackError!, callbackStack!);
    }
    rethrow;
  } finally {
    timer?.cancel();
    await sub.cancel();
    progressPort.close();
  }
}

Future<FileExtractionResult> decompressForTest(
  String archivePath,
  String outputPath,
  DynamicLibrary lib, {
  int? maxOutputBytes,
  bool Function()? isCancelled,
  void Function(int)? onBytesWritten,
  bool hashOutput = false,
  int? maxWindowLog,
}) => _decompressWithLib(
  [archivePath],
  outputPath,
  lib,
  maxOutputBytes: maxOutputBytes,
  isCancelled: isCancelled,
  onBytesWritten: onBytesWritten,
  hashOutput: hashOutput,
  maxWindowLog: maxWindowLog,
);

Future<FileExtractionResult> decompressPartsForTest(
  List<String> archivePaths,
  String outputPath,
  DynamicLibrary lib, {
  required int expectedSize,
  required String expectedSha256,
  int? maxOutputBytes,
  bool Function()? isCancelled,
}) => _decompressWithLib(
  archivePaths,
  outputPath,
  lib,
  maxOutputBytes: maxOutputBytes,
  isCancelled: isCancelled,
  expectedSource: (size: expectedSize, sha256: expectedSha256),
);

Future<SourceVerifiedExtraction> decompressSourceVerifiedForTest(
  String archivePath,
  String outputPath,
  DynamicLibrary lib, {
  int? maxOutputBytes,
  bool Function()? isCancelled,
  void Function(int)? onBytesWritten,
}) async => await _decompressWithLib(
  [archivePath],
  outputPath,
  lib,
  maxOutputBytes: maxOutputBytes,
  isCancelled: isCancelled,
  onBytesWritten: onBytesWritten,
  hashOutput: true,
  hashSource: true,
) as SourceVerifiedExtraction;

Future<void> extractTarForTest(
  String archivePath,
  String outputDir,
  DynamicLibrary lib, {
  int? maxOutputBytes,
  bool Function()? isCancelled,
}) => _extractTarWithLib(
  archivePath,
  outputDir,
  lib,
  maxOutputBytes: maxOutputBytes,
  isCancelled: isCancelled,
);

/// [archivePaths] נקראים לפי הסדר כזרם דחוס אחד (חלקי ארכיון מפוצל).
/// [expectedSource] — גודל ו-sha256 של הזרם כולו, שנבדקים על הבתים שנקראו
/// באותה קריאה; אי-התאמה מוחקת את הפלט וזורקת [PatchDownloadException].
Future<FileExtractionResult> _decompressWithLib(
  List<String> archivePaths,
  String outputPath,
  DynamicLibrary dylib, {
  SendPort? progressPort,
  int? maxOutputBytes,
  bool Function()? isCancelled,
  void Function(int)? onBytesWritten,
  bool hashOutput = false,
  int? maxWindowLog,
  bool hashSource = false,
  ({int size, String sha256})? expectedSource,
}) async {
  if (maxOutputBytes != null && maxOutputBytes < 0) {
    throw ArgumentError.value(maxOutputBytes, 'maxOutputBytes');
  }
  _throwIfCancelled(isCancelled);
  final outFile = File(outputPath);
  for (final archivePath in archivePaths) {
    if (p.equals(p.absolute(archivePath), p.absolute(outputPath)) ||
        (await outFile.exists() &&
            await FileSystemEntity.identical(
              await File(archivePath).resolveSymbolicLinks(),
              await outFile.resolveSymbolicLinks(),
            ))) {
      throw ArgumentError('מקור החילוץ ויעד החילוץ חייבים להיות קבצים שונים');
    }
  }
  final cancellation = _WorkerCancellation(progressPort, isCancelled);
  Sha256Stream? hasher;
  Sha256Stream? sourceHasher;
  var ownsOutput = false;
  try {
    hasher = hashOutput ? Sha256Stream() : null;
    sourceHasher = hashSource || expectedSource != null ? Sha256Stream() : null;
    cancellation.check();
    final outputRaf = await outFile.open(mode: FileMode.writeOnly);
    ownsOutput = true;
    var totalWritten = 0;
    try {
      progressPort?.send(0);
      onBytesWritten?.call(0);
      final sourceBytes = await _decodeFile(
        archivePaths,
        dylib,
        progressPort,
        (output) async {
          cancellation.check();
          if (maxOutputBytes != null &&
              output.length > maxOutputBytes - totalWritten) {
            throw ZstdOutputLimitExceeded(maxOutputBytes);
          }
          await outputRaf.writeFrom(output);
          hasher?.add(output);
          totalWritten += output.length;
          progressPort?.send(totalWritten);
          onBytesWritten?.call(totalWritten);
          cancellation.check();
        },
        checkCancelled: cancellation.check,
        maxWindowLog: maxWindowLog,
        sourceHasher: sourceHasher,
      );
      await outputRaf.flush();
      cancellation.check();
      final outputSha256 = hasher?.close() ?? '';
      final source = sourceHasher;
      if (expectedSource != null) {
        final messages = LibraryUpdaterMessages.current;
        if (sourceBytes != expectedSource.size) {
          throw PatchDownloadException(
            messages.joinedArchiveSizeMismatch(
              sourceBytes,
              expectedSource.size,
            ),
          );
        }
        if (source!.close() != expectedSource.sha256.toLowerCase()) {
          throw PatchDownloadException(messages.joinedArchiveHashMismatch);
        }
      }
      if (source == null || !hashSource) {
        return FileExtractionResult(
          bytesWritten: totalWritten,
          sha256: outputSha256,
        );
      }
      return SourceVerifiedExtraction(
        bytesWritten: totalWritten,
        sha256: outputSha256,
        sourceBytes: sourceBytes,
        sourceSha256: source.close(),
      );
    } finally {
      await outputRaf.close();
    }
  } catch (_) {
    if (ownsOutput) {
      try {
        await outFile.delete();
      } on FileSystemException {
        // שגיאת החילוץ המקורית נשמרת גם אם מערכת הקבצים מסרבת לניקוי.
      }
    }
    rethrow;
  } finally {
    hasher?.dispose();
    sourceHasher?.dispose();
    cancellation.close();
  }
}

Future<void> _extractTarWithLib(
  String archivePath,
  String outputDir,
  DynamicLibrary dylib, {
  SendPort? progressPort,
  int? maxOutputBytes,
  bool Function()? isCancelled,
}) async {
  if (maxOutputBytes != null && maxOutputBytes <= 0) {
    throw ArgumentError.value(maxOutputBytes, 'maxOutputBytes');
  }
  final cancellation = _WorkerCancellation(progressPort, isCancelled);
  final tar = TarStreamExtractor(
    outputDir,
    rootFolder: null,
    maxOutputBytes: maxOutputBytes ?? kDefaultMaxExtractedBytes,
    checkCancelled: cancellation.check,
  );
  var totalWritten = 0;
  try {
    await _decodeFile([archivePath], dylib, progressPort, (output) async {
      cancellation.check();
      if (maxOutputBytes != null &&
          output.length > maxOutputBytes - totalWritten) {
        throw ZstdOutputLimitExceeded(maxOutputBytes);
      }
      totalWritten += output.length;
      await tar.add(output);
      cancellation.check();
    }, checkCancelled: cancellation.check);
    tar.close();
  } finally {
    tar.abort();
    cancellation.close();
  }
}

class _WorkerCancellation {
  _WorkerCancellation(SendPort? progress, this.isCancelled) {
    if (progress != null) {
      final port = _port = ReceivePort();
      port.listen((_) => _cancelled = true);
      progress.send(port.sendPort);
    }
  }

  final bool Function()? isCancelled;
  ReceivePort? _port;
  bool _cancelled = false;

  void check() {
    if (_cancelled) throw const PatchDownloadCancelled();
    _throwIfCancelled(isCancelled);
  }

  void close() => _port?.close();
}

void _throwIfCancelled(bool Function()? isCancelled) {
  if (isCancelled?.call() ?? false) throw const PatchDownloadCancelled();
}

/// מחזיר את מספר בתי הקלט שנקראו; [sourceHasher] מקבל אותם בדיוק.
Future<int> _decodeFile(
  List<String> archivePaths,
  DynamicLibrary dylib,
  SendPort? progressPort,
  Future<void> Function(Uint8List output) onOutput, {
  required void Function() checkCancelled,
  int? maxWindowLog,
  Sha256Stream? sourceHasher,
}) async {
  checkCancelled();
  final decoder = ZstdStreamDecoder(dylib, maxWindowLog: maxWindowLog);
  RandomAccessFile? inputRaf;
  try {
    var totalBytes = 0;
    for (final archivePath in archivePaths) {
      totalBytes += await File(archivePath).length();
    }
    final buffer = Uint8List(zstdInputChunkBytes);
    var totalRead = 0;
    var lastReported = 0.0;
    for (final archivePath in archivePaths) {
      checkCancelled();
      inputRaf = await File(archivePath).open();
      while (true) {
        checkCancelled();
        final bytesRead = await inputRaf.readInto(buffer);
        checkCancelled();
        if (bytesRead == 0) break;
        totalRead += bytesRead;
        sourceHasher?.addSlice(buffer, 0, bytesRead);
        await decoder.add(
          Uint8List.sublistView(buffer, 0, bytesRead),
          onOutput,
        );
        if (progressPort != null && totalBytes > 0) {
          final progress = totalRead / totalBytes;
          if (progress - lastReported >= 0.01) {
            lastReported = progress;
            progressPort.send(progress);
          }
        }
      }
      // סגירה לפני פתיחת החלק הבא: ב-Windows אין למחוק קובץ שעדיין פתוח.
      final done = inputRaf;
      inputRaf = null;
      await done.close();
    }
    decoder.close();
    checkCancelled();
    return totalRead;
  } finally {
    decoder.dispose();
    await inputRaf?.close();
  }
}
