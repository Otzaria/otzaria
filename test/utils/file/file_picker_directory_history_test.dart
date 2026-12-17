import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/utils/file/file_picker_dialog_options.dart';
import 'package:path/path.dart' as p;
import 'package:windows_file_picker/windows_file_picker.dart';

import '../../helpers/memory_settings_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory first;
  late Directory second;
  late MemorySettingsCache cache;
  late FilePickerPlatform previous;
  late _Picker picker;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('picker-directory-history-');
    first = Directory(p.join(root.path, 'first'))..createSync();
    second = Directory(p.join(root.path, 'second'))..createSync();
    cache = MemorySettingsCache();
    await Settings.init(cacheProvider: cache);
    previous = FilePickerPlatform.instance;
    picker = _Picker();
    FilePickerPlatform.instance = picker;
  });

  tearDown(() {
    FilePickerPlatform.instance = previous;
    root.deleteSync(recursive: true);
  });

  Future<String?> folder(String purpose, {String? fallback, String? title}) =>
      withFilePickerOwner(
        null,
        (delegate) => delegate.getDirectoryPath(
          dialogTitle: title,
          initialDirectory: fallback,
        ),
        directoryPurpose: purpose,
      );

  test('each action reopens its own folder after another action', () async {
    picker.folder = first.path;
    expect(await folder('plugins.install', title: 'Install'), first.path);
    picker.folder = second.path;
    expect(await folder('calendar.import'), second.path);
    picker.folder = null;
    await folder('plugins.install', title: 'התקנת תוסף');
    expect(picker.calls.last['initialDirectory'], first.path);
    await folder('calendar.import');
    expect(picker.calls.last['initialDirectory'], second.path);
  });

  test(
    'plugin IDs and operations have separate persistent directories',
    () async {
      final word = pluginFilePickerPurpose('word.converter', 'open-file');
      final wiki = pluginFilePickerPurpose('wiki.import', 'open-file');
      final wordSave = pluginFilePickerPurpose('word.converter', 'save-file');
      picker.folder = first.path;
      await folder(word);
      picker.folder = second.path;
      await folder(wiki);
      picker.folder = null;
      await folder(wordSave);
      expect(picker.calls.last['initialDirectory'], isNull);
      await Settings.init(cacheProvider: cache);
      await folder(word);
      expect(picker.calls.last['initialDirectory'], first.path);
      await folder(wiki);
      expect(picker.calls.last['initialDirectory'], second.path);
      expect(
        pluginFilePickerPurpose('a:open-file', 'save-file'),
        isNot(pluginFilePickerPurpose('a', 'open-file:save-file')),
      );
    },
  );

  test('a picked file remembers its parent, not its changing name', () async {
    picker.file = _PickedFile(Uri.file(p.join(first.path, 'one.txt')));
    final result = await withFilePickerOwner(
      null,
      (delegate) => delegate.pickFile(),
      directoryPurpose: 'reader.open',
    );
    expect(result, same(picker.file));
    picker.file = _PickedFile(Uri.file(p.join(first.path, 'two.txt')));
    await withFilePickerOwner(
      null,
      (delegate) => delegate.pickFile(dialogTitle: 'Different title'),
      directoryPurpose: 'reader.open',
    );
    expect(picker.calls.last['initialDirectory'], first.path);
  });

  test('multiple files use a selected local file parent', () async {
    picker.files = [
      _PickedFile(Uri.parse('content://provider/opaque')),
      _PickedFile(Uri.file(p.join(second.path, 'one.txt'))),
      _PickedFile(Uri.file(p.join(second.path, 'two.txt'))),
    ];
    final result = await withFilePickerOwner(
      null,
      (delegate) => delegate.pickFiles(),
      directoryPurpose: 'books.import',
    );
    expect(result, same(picker.files));
    expect(await FilePickerDirectoryHistory.read('books.import'), second.path);
  });

  test('directory URI remains a directory rather than its parent', () async {
    picker.directoryUri = Uri.directory(first.path);
    final result = await withFilePickerOwner(
      null,
      (delegate) => delegate.pickDirectory(),
      directoryPurpose: 'library.folder',
    );
    expect(result, same(picker.directoryUri));
    expect(
      await FilePickerDirectoryHistory.read('library.folder'),
      first.uri.toFilePath(),
    );
  });

  test('a valid remembered folder takes precedence over a fallback', () async {
    picker.folder = first.path;
    await folder('export', fallback: second.path);
    expect(picker.calls.single['initialDirectory'], second.path);
    picker.folder = null;
    await folder('export', fallback: second.path);
    expect(picker.calls.last['initialDirectory'], first.path);
  });

  test('a deleted folder falls back without erasing another action', () async {
    picker.folder = first.path;
    await folder('removed');
    picker.folder = second.path;
    await folder('retained');
    first.deleteSync();
    picker.folder = null;
    await folder('removed', fallback: root.path);
    expect(picker.calls.last['initialDirectory'], root.path);
    expect(await FilePickerDirectoryHistory.read('retained'), second.path);
  });

  test(
    'relative, empty and regular-file preferences are not passed to native',
    () async {
      await FilePickerDirectoryHistory.remember('invalid', first.path);
      final key = cache.getKeys().single as String;
      final file = File(p.join(root.path, 'file'))..writeAsStringSync('keep');
      for (final invalid in ['', 'relative/folder', file.path]) {
        await cache.setString(key, invalid);
        picker.folder = null;
        await folder('invalid');
        expect(picker.calls.last['initialDirectory'], isNull);
      }
    },
  );

  test(
    'cancelled file, files, directory and save keep the previous folder',
    () async {
      await FilePickerDirectoryHistory.remember('cancel', first.path);
      await withFilePickerOwner(
        null,
        (delegate) => delegate.pickFile(),
        directoryPurpose: 'cancel',
      );
      await withFilePickerOwner(
        null,
        (delegate) => delegate.pickFiles(),
        directoryPurpose: 'cancel',
      );
      await folder('cancel');
      await withFilePickerOwner(
        null,
        (delegate) => delegate.saveFile(
          fileName: 'test.txt',
          bytes: Uint8List(0),
          mimeType: 'text/plain',
        ),
        directoryPurpose: 'cancel',
      );
      expect(await FilePickerDirectoryHistory.read('cancel'), first.path);
    },
  );

  test(
    'native errors propagate unchanged and do not replace history',
    () async {
      await FilePickerDirectoryHistory.remember('failed', first.path);
      final failure = StateError('native failure');
      picker.failure = failure;
      await expectLater(folder('failed'), throwsA(same(failure)));
      picker.failure = null;
      expect(await FilePickerDirectoryHistory.read('failed'), first.path);
    },
  );

  test(
    'a later cancelled or failed selection step does not commit history',
    () async {
      await FilePickerDirectoryHistory.remember('two-step', first.path);
      picker.folder = second.path;
      final cancelled = await withFilePickerOwner<String>(
        null,
        (delegate) async {
          await delegate.getDirectoryPath();
          return null;
        },
        directoryPurpose: 'two-step',
      );
      expect(cancelled, isNull);
      final failure = StateError('later selection step');
      await expectLater(
        withFilePickerOwner<String>(
          null,
          (delegate) async {
            await delegate.getDirectoryPath();
            throw failure;
          },
          directoryPurpose: 'two-step',
        ),
        throwsA(same(failure)),
      );
      expect(await FilePickerDirectoryHistory.read('two-step'), first.path);
    },
  );

  test(
    'an outer approval can prefill without committing its selection',
    () async {
      await FilePickerDirectoryHistory.remember('deferred', first.path);
      picker.folder = second.path;
      final selected = await withFilePickerOwner(
        null,
        (delegate) => delegate.getDirectoryPath(),
        directoryPurpose: 'deferred',
        rememberDirectoryOnSuccess: false,
      );
      expect(selected, second.path);
      expect(picker.calls.last['initialDirectory'], first.path);
      expect(await FilePickerDirectoryHistory.read('deferred'), first.path);
      await FilePickerDirectoryHistory.remember('deferred', selected);
      expect(await FilePickerDirectoryHistory.read('deferred'), second.path);
    },
  );

  test(
    'non-file URI results remain unchanged without becoming directories',
    () async {
      await FilePickerDirectoryHistory.remember('uri', first.path);
      picker.directoryUri = Uri.parse('content://tree/document');
      picker.saveUri = Uri.parse('content://document/output');
      final directory = await withFilePickerOwner(
        null,
        (delegate) => delegate.pickDirectory(),
        directoryPurpose: 'uri',
      );
      final saved = await withFilePickerOwner(
        null,
        (delegate) => delegate.saveFile(
          fileName: 'file.txt',
          bytes: Uint8List(0),
          mimeType: 'text/plain',
        ),
        directoryPurpose: 'uri',
      );
      expect(directory, same(picker.directoryUri));
      expect(saved, same(picker.saveUri));
      expect(await FilePickerDirectoryHistory.read('uri'), first.path);
    },
  );

  test(
    'file filters, callbacks and owner options reach both native file APIs',
    () async {
      const windows = FilePickerWindowsOptions(
        lockParentWindow: true,
        parentWindowHandle: 701,
      );
      const linux = LinuxOptions(lockParentWindow: true);
      final extensions = ['txt', 'docx'];
      void loading(FilePickerStatus _) {}
      for (final multiple in [false, true]) {
        await withFilePickerOwner<Object>(
          null,
          (delegate) => multiple
              ? delegate.pickFiles(
                  dialogTitle: 'Documents',
                  type: FileType.custom,
                  allowedExtensions: extensions,
                  compressionQuality: 71,
                  onFileLoading: loading,
                  windowsOptions: windows,
                  linuxOptions: linux,
                )
              : delegate.pickFile(
                  dialogTitle: 'Documents',
                  type: FileType.custom,
                  allowedExtensions: extensions,
                  compressionQuality: 71,
                  onFileLoading: loading,
                  windowsOptions: windows,
                  linuxOptions: linux,
                ),
          directoryPurpose: 'files',
        );
        final call = picker.calls.last;
        expect(call['method'], multiple ? 'pickFiles' : 'pickFile');
        expect(call['dialogTitle'], 'Documents');
        expect(call['type'], FileType.custom);
        expect(call['allowedExtensions'], same(extensions));
        expect(call['compressionQuality'], 71);
        expect(call['onFileLoading'], same(loading));
        expect(call['windowsOptions'], same(windows));
        expect(call['linuxOptions'], same(linux));
      }
    },
  );

  test(
    'save forwards the original bytes, MIME type, callback and owner',
    () async {
      const windows = FilePickerWindowsOptions(
        lockParentWindow: true,
        parentWindowHandle: 702,
      );
      const linux = LinuxOptions(lockParentWindow: true);
      const darwin = DarwinOptions(saveExtensions: ['txt']);
      final extensions = ['txt'];
      final bytes = Uint8List.fromList([1, 2, 3]);
      void saving(FilePickerStatus _) {}
      picker.saveUri = Uri.file(p.join(second.path, 'saved.txt'));
      final result = await withFilePickerOwner(
        null,
        (delegate) => delegate.saveFile(
          fileName: 'saved.txt',
          bytes: bytes,
          mimeType: 'text/plain',
          allowedExtensions: extensions,
          onFileSaving: saving,
          darwinOptions: darwin,
          windowsOptions: windows,
          linuxOptions: linux,
        ),
        directoryPurpose: 'save',
      );
      expect(result, same(picker.saveUri));
      final call = picker.calls.single;
      expect(call['fileName'], 'saved.txt');
      expect(call['bytes'], same(bytes));
      expect(call['mimeType'], 'text/plain');
      expect(call['allowedExtensions'], same(extensions));
      expect(call['onFileSaving'], same(saving));
      expect(call['darwinOptions'], same(darwin));
      expect(call['windowsOptions'], same(windows));
      expect(call['linuxOptions'], same(linux));
      expect(await FilePickerDirectoryHistory.read('save'), second.path);
    },
  );

  test(
    'mixed selection and maintenance methods retain the native contract',
    () async {
      picker.mixedPaths = [first.path];
      final result = await withFilePickerOwner(
        null,
        (delegate) async {
          await delegate.clearTemporaryFiles();
          await delegate.skipEntitlementsChecks();
          return delegate.pickFileAndDirectoryPaths(
            dialogTitle: 'Files or folders',
            type: FileType.custom,
            allowedExtensions: ['txt'],
          );
        },
        directoryPurpose: 'mixed',
      );
      expect(result, same(picker.mixedPaths));
      expect(picker.calls.map((call) => call['method']), [
        'clearTemporaryFiles',
        'skipEntitlementsChecks',
        'pickFileAndDirectoryPaths',
      ]);
      expect(picker.calls.last['allowedExtensions'], ['txt']);
      expect(await FilePickerDirectoryHistory.read('mixed'), first.path);
    },
  );

  test('completed choices queue in order without a filesystem check', () async {
    const purpose = 'concurrent';
    const key = 'filePickerDirectory:concurrent';
    final missing = p.join(first.path, 'disconnected');
    final earlier = FilePickerDirectoryHistory.remember(purpose, missing);
    expect(cache.getValue<String>(key), missing);
    final later = FilePickerDirectoryHistory.remember(purpose, second.path);
    await Future.wait([earlier, later]);
    expect(await FilePickerDirectoryHistory.read(purpose), second.path);

    await FilePickerDirectoryHistory.remember(purpose, missing);
    picker.folder = null;
    await folder(purpose, fallback: root.path);
    expect(picker.calls.last['initialDirectory'], root.path);
  });

  test(
    'profile storage is read anew and never shares a cached directory',
    () async {
      await FilePickerDirectoryHistory.remember('profile', first.path);
      final otherCache = MemorySettingsCache();
      await Settings.init(cacheProvider: otherCache);
      expect(await FilePickerDirectoryHistory.read('profile'), isNull);
      await FilePickerDirectoryHistory.remember('profile', second.path);
      await Settings.init(cacheProvider: cache);
      expect(await FilePickerDirectoryHistory.read('profile'), first.path);
      await Settings.init(cacheProvider: otherCache);
      expect(await FilePickerDirectoryHistory.read('profile'), second.path);
    },
  );

  test(
    'preference read failure uses the fallback and still returns the selection',
    () async {
      final failing = _FailingCache();
      await Settings.init(cacheProvider: failing);
      await FilePickerDirectoryHistory.remember('read-failure', first.path);
      failing.failRead = true;
      picker.folder = second.path;
      expect(await folder('read-failure', fallback: root.path), second.path);
      expect(picker.calls.last['initialDirectory'], root.path);
    },
  );

  test(
    'preference write failure does not turn a successful save into an error',
    () async {
      final failing = _FailingCache();
      await Settings.init(cacheProvider: failing);
      await FilePickerDirectoryHistory.remember('write-failure', first.path);
      failing.failWrite = true;
      picker.saveUri = Uri.file(p.join(second.path, 'saved.txt'));
      final result = await withFilePickerOwner(
        null,
        (delegate) => delegate.saveFile(
          fileName: 'saved.txt',
          bytes: Uint8List(0),
          mimeType: 'text/plain',
        ),
        directoryPurpose: 'write-failure',
      );
      expect(result, same(picker.saveUri));
      expect(
        await FilePickerDirectoryHistory.read('write-failure'),
        first.path,
      );
    },
  );

  testWidgets(
    'an owner removed during directory validation never opens a picker',
    (
      tester,
    ) async {
      await tester.runAsync(
        () => FilePickerDirectoryHistory.remember('owner', first.path),
      );
      late BuildContext owner;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              owner = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      var opened = false;
      var done = false;
      final future = withFilePickerOwner(
        owner,
        (_) async {
          opened = true;
          return 'opened';
        },
        directoryPurpose: 'owner',
      )..then((_) => done = true);
      await tester.pumpWidget(const SizedBox.shrink());
      for (var i = 0; i < 100 && !done; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        await tester.pump();
      }
      expect(done, isTrue, reason: 'Directory validation did not complete.');
      expect(await future, isNull);
      expect(opened, isFalse);
    },
  );
}

class _FailingCache extends MemorySettingsCache {
  bool failRead = false;
  bool failWrite = false;

  @override
  T? getValue<T>(String key, {T? defaultValue}) {
    if (failRead) throw StateError('preference read unavailable');
    return super.getValue<T>(key, defaultValue: defaultValue);
  }

  @override
  Future<void> setObject<T>(String key, T? value) {
    if (failWrite) throw StateError('preference write unavailable');
    return super.setObject<T>(key, value);
  }
}

final class _PickedFile extends PlatformFile {
  _PickedFile(this.uri);
  @override
  final Uri uri;
  @override
  String get name => uri.pathSegments.last;
  @override
  Never get xFile => throw UnimplementedError();
  @override
  int lengthSync() => 0;
  @override
  Future<int> length() async => 0;
  @override
  Future<Uint8List> readAsBytes() async => Uint8List(0);
  @override
  Stream<Uint8List> readAsByteStream() => const Stream.empty();
}

class _Picker extends FilePickerPlatform {
  final calls = <Map<String, Object?>>[];
  PlatformFile? file;
  List<PlatformFile> files = [];
  String? folder;
  Uri? directoryUri;
  Uri? saveUri;
  List<String> mixedPaths = [];
  Object? failure;

  void record(String method, Map<String, Object?> args) {
    calls.add({'method': method, ...args});
    if (failure != null) throw failure!;
  }

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    record('pickFile', {
      'dialogTitle': dialogTitle,
      'initialDirectory': initialDirectory,
      'type': type,
      'allowedExtensions': allowedExtensions,
      'onFileLoading': onFileLoading,
      'compressionQuality': compressionQuality,
      'windowsOptions': windowsOptions,
      'linuxOptions': linuxOptions,
    });
    return file;
  }

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    record('pickFiles', {
      'dialogTitle': dialogTitle,
      'initialDirectory': initialDirectory,
      'type': type,
      'allowedExtensions': allowedExtensions,
      'onFileLoading': onFileLoading,
      'compressionQuality': compressionQuality,
      'windowsOptions': windowsOptions,
      'linuxOptions': linuxOptions,
    });
    return files;
  }

  @override
  Future<List<String>> pickFileAndDirectoryPaths({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
  }) async {
    record('pickFileAndDirectoryPaths', {
      'dialogTitle': dialogTitle,
      'initialDirectory': initialDirectory,
      'type': type,
      'allowedExtensions': allowedExtensions,
    });
    return mixedPaths;
  }

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    record('getDirectoryPath', {
      'dialogTitle': dialogTitle,
      'initialDirectory': initialDirectory,
      'windowsOptions': windowsOptions,
      'linuxOptions': linuxOptions,
    });
    return folder;
  }

  @override
  Future<Uri?> pickDirectory({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    record('pickDirectory', {'initialDirectory': initialDirectory});
    return directoryUri;
  }

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    record('saveFile', {
      'fileName': fileName,
      'bytes': bytes,
      'mimeType': mimeType,
      'dialogTitle': dialogTitle,
      'initialDirectory': initialDirectory,
      'allowedExtensions': allowedExtensions,
      'onFileSaving': onFileSaving,
      'darwinOptions': darwinOptions,
      'windowsOptions': windowsOptions,
      'linuxOptions': linuxOptions,
    });
    return saveUri;
  }

  @override
  Future<void> clearTemporaryFiles() async => record('clearTemporaryFiles', {});

  @override
  Future<void> skipEntitlementsChecks() async =>
      record('skipEntitlementsChecks', {});
}
