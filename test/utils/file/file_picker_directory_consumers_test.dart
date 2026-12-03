import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/app_report/services/app_report_image_sources.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/file/file_picker_directory_history.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:path/path.dart' as p;

import '../../helpers/memory_settings_cache.dart';

// These cases use only pre-existing public consumer APIs. The same fixture can
// run against the previous product source and observe the missing native hint.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
  late Directory root;
  late Directory images;
  late Directory word;
  late Directory wiki;
  late _Picker picker;
  late FilePickerPlatform previousPicker;
  int? previousOwner;
  final adapters = <PluginBridgeAdapter>[];

  setUp(() async {
    root = Directory.systemTemp.createTempSync('picker-consumers-');
    images = Directory(p.join(root.path, 'report-images'))..createSync();
    word = Directory(p.join(root.path, 'word-input'))..createSync();
    wiki = Directory(p.join(root.path, 'wiki-input'))..createSync();
    await Settings.init(cacheProvider: MemorySettingsCache());
    previousPicker = FilePickerPlatform.instance;
    picker = _Picker();
    FilePickerPlatform.instance = picker;
    previousOwner = DialogOwner.hwnd();
    DialogOwner.mainWindowHwnd = 101;
    if (Platform.isMacOS) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method != 'dir') {
              throw StateError('Unexpected native picker');
            }
            picker.folderCalls.add(
              Map<String, Object?>.from(call.arguments as Map),
            );
            return picker.folder;
          });
    }
  });

  tearDown(() {
    for (final adapter in adapters) {
      adapter.dispose();
    }
    adapters.clear();
    FilePickerPlatform.instance = previousPicker;
    DialogOwner.mainWindowHwnd = previousOwner;
    if (Platform.isMacOS) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    }
    root.deleteSync(recursive: true);
  });

  Future<BuildContext> build(WidgetTester tester) async {
    final settings = _SettingsBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        protectedModeEnabled: false,
      ),
    );
    late BuildContext owner;
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: _SettingsRepository(),
        child: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                owner = context;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        ),
      ),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(settings.close);
    });
    return owner;
  }

  PluginBridgeAdapter adapter(
    BuildContext owner,
    String id,
    String instance, {
    bool approveFolder = true,
  }) {
    final plugin = InstalledPlugin(
      pluginId: id,
      name: id,
      version: '1.0.0',
      installPath: p.join(root.path, id),
      entrypointPath: 'index.html',
      enabled: true,
      pinned: false,
      installedAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      manifest: PluginManifest.fromJson({
        'schemaVersion': 1,
        'id': id,
        'name': id,
        'version': '1.0.0',
        'entrypoint': 'index.html',
      }),
    );
    final value = PluginBridgeAdapter(
      plugin,
      instanceId: instance,
      dependencies: PluginBridgeDependencies(
        windowContext: owner,
        historyBloc: _History(),
        tabsBloc: _Tabs(),
        navigationBloc: _Navigation(),
        calendarCubit: _Calendar(),
        workspaceBloc: _Workspace(),
        searchRepository: _Search(),
        personalNotesRepository: _Notes(),
        bookOpenCoordinator: _BookOpen(),
        themePayloadBuilder: () => <String, dynamic>{},
        showConfirmDialog: ({required title, required content}) async => true,
        showWarningDialog: ({
          required title,
          required content,
          required subtitle,
        }) async => approveFolder,
      ),
      pluginRepository: _Registry(),
    );
    adapters.add(value);
    return value;
  }

  testWidgets('report image picker reopens its own folder after plugin use', (
    tester,
  ) async {
    final owner = await build(tester);
    const reports = AppReportImageSources();
    picker.files = [_ImageFile(Uri.file(p.join(images.path, 'one.png')))];
    final selected = await tester.runAsync(reports.pickFiles);
    expect(selected, hasLength(1));
    expect(selected!.single.fileName, 'one.png');
    picker.folder = word.path;
    final plugin = adapter(owner, 'word.converter', 'word-first');
    expect(
      await tester.runAsync(
        () => plugin.execute('ui', 'pickFolder', {'title': 'Word'}),
      ),
      {'path': word.path},
    );
    picker.files = [];
    expect(await tester.runAsync(reports.pickFiles), isEmpty);
    expect(
      picker.fileCalls.last['initialDirectory'],
      images.path,
      reason: 'Report image selection must retain its own last directory.',
    );
    expect(picker.fileCalls.last['type'], FileType.custom);
    expect(picker.fileCalls.last['allowedExtensions'], contains('png'));
  });

  testWidgets(
    'plugin folder memory follows plugin ID across instances and titles',
    (tester) async {
      final owner = await build(tester);
      final firstWord = adapter(owner, 'word.converter', 'word-first');
      final firstWiki = adapter(owner, 'wiki.import', 'wiki-first');
      picker.folder = word.path;
      expect(
        await tester.runAsync(
          () => firstWord.execute('ui', 'pickFolder', {'title': 'Word input'}),
        ),
        {'path': word.path},
      );
      picker.folder = wiki.path;
      expect(
        await tester.runAsync(
          () => firstWiki.execute('ui', 'pickFolder', {'title': 'Wiki input'}),
        ),
        {'path': wiki.path},
      );
      picker.folder = null;
      final nextWord = adapter(owner, 'word.converter', 'word-second');
      expect(
        await tester.runAsync(
          () =>
              nextWord.execute('ui', 'pickFolder', {'title': 'תיקיית מסמכים'}),
        ),
        {'path': null},
      );
      expect(
        picker.folderCalls.last['initialDirectory'],
        word.path,
        reason: 'A plugin must reopen its own directory after another plugin.',
      );
      await tester.runAsync(() => firstWiki.execute('ui', 'pickFolder', {}));
      expect(picker.folderCalls.last['initialDirectory'], wiki.path);
    },
  );

  testWidgets('declining permanent access keeps the last approved folder', (
    tester,
  ) async {
    final owner = await build(tester);
    final plugin = adapter(
      owner,
      'word.converter',
      'word',
      approveFolder: false,
    );
    picker.folder = word.path;
    await tester.runAsync(() => plugin.execute('ui', 'pickFolder', {}));
    picker.folder = wiki.path;
    expect(
      await tester.runAsync(() => plugin.execute('fs', 'pickUserFolder', {})),
      {'cancelled': true},
    );
    picker.folder = null;
    await tester.runAsync(() => plugin.execute('ui', 'pickFolder', {}));
    expect(picker.folderCalls.last['initialDirectory'], word.path);
  });

  testWidgets(
    'a plugin request revoked during directory validation opens no picker',
    (
      tester,
    ) async {
      final owner = await build(tester);
      final plugin = adapter(owner, 'word.converter', 'word');
      final cache = _ReadCache(plugin.releaseRuntime);
      await Settings.init(cacheProvider: cache);
      await tester.runAsync(
        () => FilePickerDirectoryHistory.remember(
          pluginFilePickerPurpose('word.converter', 'open-folder'),
          word.path,
        ),
      );
      await tester.runAsync(
        () => expectLater(
          plugin.execute('ui', 'pickFolder', {}),
          throwsA(
            predicate(
              (error) => error.toString().contains('file access revoked'),
            ),
          ),
        ),
      );
      expect(owner.mounted, isTrue);
      expect(picker.folderCalls, isEmpty);
    },
  );

  testWidgets(
    'cancelled plugin folder selection returns null without disposing its owner',
    (tester) async {
      final owner = await build(tester);
      final plugin = adapter(owner, 'word.converter', 'word-cancel');
      picker.folder = null;
      expect(
        await tester.runAsync(() => plugin.execute('ui', 'pickFolder', {})),
        {'path': null},
      );
      expect(owner.mounted, isTrue);
      expect(picker.folderCalls, hasLength(1));
      expect(picker.folderCalls.single['initialDirectory'], isNull);
      if (Platform.isMacOS) {
        expect(picker.folderCalls.single['viewId'], tester.view.viewId);
      }
    },
  );
}

class _ReadCache extends MemorySettingsCache {
  _ReadCache(this.onRead);

  final void Function() onRead;

  @override
  T? getValue<T>(String key, {T? defaultValue}) {
    if (key.startsWith('filePickerDirectory:')) onRead();
    return super.getValue<T>(key, defaultValue: defaultValue);
  }
}

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _SettingsRepository extends Mock implements SettingsRepository {}

class _History extends Mock implements HistoryBloc {}

class _Tabs extends Mock implements TabsBloc {}

class _Navigation extends Mock implements NavigationBloc {}

class _Calendar extends Mock implements CalendarCubit {}

class _Workspace extends Mock implements WorkspaceBloc {}

class _Search extends Mock implements SearchRepository {}

class _Notes extends Mock implements PersonalNotesRepository {}

class _BookOpen extends Mock implements BookOpenCoordinator {}

class _Registry extends Mock implements PluginRegistryRepository {
  @override
  Future<String?> getKV(String pluginId, String namespace, String key) async =>
      null;
}

final class _ImageFile extends PlatformFile {
  _ImageFile(this.uri);
  @override
  final Uri uri;
  @override
  String get name => uri.pathSegments.last;
  @override
  Never get xFile => throw UnimplementedError();
  @override
  int lengthSync() => 4;
  @override
  Future<int> length() async => 4;
  @override
  Future<Uint8List> readAsBytes() async =>
      Uint8List.fromList([137, 80, 78, 71]);
  @override
  Stream<Uint8List> readAsByteStream() =>
      Stream.value(Uint8List.fromList([137, 80, 78, 71]));
}

class _Picker extends FilePickerPlatform {
  List<PlatformFile> files = [];
  String? folder;
  final fileCalls = <Map<String, Object?>>[];
  final folderCalls = <Map<String, Object?>>[];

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
    fileCalls.add({
      'initialDirectory': initialDirectory,
      'type': type,
      'allowedExtensions': allowedExtensions,
    });
    return files;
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
    folderCalls.add({
      'initialDirectory': initialDirectory,
      'dialogTitle': dialogTitle,
    });
    return folder;
  }
}
