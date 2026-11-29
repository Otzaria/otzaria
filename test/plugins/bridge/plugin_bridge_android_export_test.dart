import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_android_file_export.dart';
import 'package:otzaria/plugins/services/plugin_file_server.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/file/mobile_pdf_export_models.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';

import '../../helpers/memory_settings_cache.dart';

class _History extends Mock implements HistoryBloc {}

class _Tabs extends Mock implements TabsBloc {}

class _Navigation extends Mock implements NavigationBloc {}

class _Calendar extends Mock implements CalendarCubit {}

class _Workspace extends Mock implements WorkspaceBloc {}

class _Search extends Mock implements SearchRepository {}

class _Notes extends Mock implements PersonalNotesRepository {}

class _BookOpen extends Mock implements BookOpenCoordinator {}

class _Registry extends Mock implements PluginRegistryRepository {}

class _RealHttpOverrides extends HttpOverrides {}

class _Settings extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _AndroidExport extends PluginAndroidFileExport {
  final started = Completer<void>();
  _ExportOperation? operation;
  late File upload;
  late String name;

  @override
  bool get isSupported => true;

  @override
  MobilePdfExportOperation start({
    required String writeToken,
    required File upload,
    required String fileName,
  }) {
    this.upload = upload;
    name = fileName;
    operation = _ExportOperation(writeToken);
    started.complete();
    return operation!;
  }
}

class _ExportOperation implements MobilePdfExportOperation {
  _ExportOperation(this.id);
  @override
  final String id;
  final terminal = Completer<MobilePdfExportResult>();
  @override
  bool isCancellationRequested = false;
  @override
  Future<MobilePdfExportResult> get result => terminal.future;
  @override
  Future<void> cancel() async {
    isCancellationRequested = true;
  }

  void finish(MobilePdfExportStatus status) => terminal.complete(
    MobilePdfExportResult(
      operationId: id,
      status: status,
      documentUri: status == MobilePdfExportStatus.saved
          ? 'content://provider/document/42'
          : null,
      displayName: status == MobilePdfExportStatus.saved
          ? 'חידושים (2).docx'
          : null,
      errorCode: status == MobilePdfExportStatus.failed ? 'write_failed' : null,
    ),
  );
}

InstalledPlugin _plugin() => InstalledPlugin(
  pluginId: 'android-export-test',
  name: 'Test',
  version: '1.0.0',
  installPath: '/',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
  manifest: PluginManifest(
    schemaVersion: 1,
    id: 'android-export-test',
    name: 'Test',
    version: '1.0.0',
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '0.9.97',
    sdkVersion: '1.x',
    permissions: const ['fs.user_files.write'],
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: 'Test',
    toolTabOrder: 1,
    defaultPinned: false,
    publishedDataTypes: const [],
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PluginBridgeAdapter adapter;
  late PluginFileServer server;
  late _AndroidExport exporter;
  late _Settings settings;
  HttpClient? client;

  Future<void> open(WidgetTester tester) async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    settings = _Settings();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
    late BuildContext context;
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: SettingsRepository(),
        child: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: MaterialApp(
            home: Builder(
              builder: (value) {
                context = value;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    server = PluginFileServer();
    exporter = _AndroidExport();
    client = null;
    adapter = PluginBridgeAdapter(
      _plugin(),
      fileServer: server,
      androidFileExport: exporter,
      pluginRepository: _Registry(),
      dependencies: PluginBridgeDependencies(
        windowContext: context,
        historyBloc: _History(),
        tabsBloc: _Tabs(),
        navigationBloc: _Navigation(),
        calendarCubit: _Calendar(),
        workspaceBloc: _Workspace(),
        searchRepository: _Search(),
        personalNotesRepository: _Notes(),
        bookOpenCoordinator: _BookOpen(),
        themePayloadBuilder: () => {},
        showConfirmDialog: ({required title, required content}) async => true,
        showWarningDialog: ({
          required title,
          required content,
          required subtitle,
        }) async => true,
        pickSaveLocation:
            ({required suggestedName, allowedExtensions, title}) async =>
                throw StateError(
                  'Android must not use the desktop path picker',
                ),
      ),
    );
  }

  Future<void> withExport(
    WidgetTester tester,
    Future<void> Function() body,
  ) async {
    await open(tester);
    try {
      await body();
    } finally {
      adapter.dispose();
      final operation = exporter.operation;
      if (operation != null && !operation.terminal.isCompleted) {
        operation.finish(MobilePdfExportStatus.cancelled);
      }
      client?.close(force: true);
      await _settle(tester, server.close());
      await settings.close();
    }
  }

  Future<Map> upload() async {
    final uploadClient = _RealHttpOverrides().createHttpClient(null);
    client = uploadClient;
    final ticket = await adapter.execute('fs', 'beginBinaryWrite', {}) as Map;
    expectSync(ticket['saveAsMode'], 'document-copy');
    final bytes = utf8.encode('שלום עולם');
    final request = await uploadClient.putUrl(
      Uri.parse(ticket['uploadUrl'] as String),
    );
    request.contentLength = bytes.length;
    request.add(bytes);
    final response = await request.close();
    expectSync(response.statusCode, 204);
    await response.drain<void>();
    return ticket;
  }

  Future<dynamic> commit(Map ticket, {String extension = 'docx'}) =>
      adapter.execute('fs', 'commitUserFileWrite', {
        'writeToken': ticket['writeToken'],
        'suggestedName': 'חידושים',
        'extension': extension,
      });

  testWidgets(
    'Android שומר בייטים עבריים דרך המארח ומחזיר שם סופי בלי token מדומה',
    (tester) => withExport(tester, () async {
      final pending = commit(await _settle(tester, upload()));
      await _settle(tester, exporter.started.future);
      expect(exporter.upload.readAsStringSync(), 'שלום עולם');
      expect(exporter.name, 'חידושים.docx');
      expect(server.activeUploadsFor('android-export-test'), 1);
      exporter.operation!.finish(MobilePdfExportStatus.saved);
      expect(await _settle(tester, pending), {
        'cancelled': false,
        'name': 'חידושים (2).docx',
        'size': utf8.encode('שלום עולם').length,
      });
      expect(server.activeUploadsFor('android-export-test'), 0);
      expect(exporter.upload.existsSync(), isFalse);
    }),
  );

  for (final revoke in [false, true]) {
    testWidgets(
      revoke
          ? 'שלילת הרשאה מבטלת שמירה וממתינה לניקוי הנייטיבי'
          : 'סגירת מופע מבטלת שמירה וממתינה לניקוי הנייטיבי',
      (tester) => withExport(tester, () async {
        final pending = commit(await _settle(tester, upload()));
        await _settle(tester, exporter.started.future);
        if (revoke) {
          PluginRegistryRepository.revokePendingFileAccess(
            'android-export-test',
          );
        } else {
          adapter.releaseRuntime();
        }
        expect(exporter.operation!.isCancellationRequested, isTrue);
        expect(server.activeUploadsFor('android-export-test'), 1);
        expect(exporter.upload.existsSync(), isTrue);
        exporter.operation!.finish(MobilePdfExportStatus.cancelled);
        expect(await _settle(tester, pending), {'cancelled': true});
        expect(server.activeUploadsFor('android-export-test'), 0);
        expect(exporter.upload.existsSync(), isFalse);
      }),
    );
  }

  testWidgets(
    'כשל ספק מסמכים נכשל ומנקה את ההעלאה',
    (tester) => withExport(tester, () async {
      final pending = commit(await _settle(tester, upload()));
      final check = expectLater(
        pending,
        throwsA(predicate((e) => e.toString().contains('error.internal'))),
      );
      await _settle(tester, exporter.started.future);
      exporter.operation!.finish(MobilePdfExportStatus.failed);
      await _settle(tester, check);
      expect(server.activeUploadsFor('android-export-test'), 0);
      expect(exporter.upload.existsSync(), isFalse);
    }),
  );

  testWidgets(
    'סיומת הרצה נחסמת לפני הפעלת בורר Android',
    (tester) => withExport(tester, () async {
      final ticket = await _settle(tester, upload());
      await _settle(
        tester,
        expectLater(
          commit(ticket, extension: 'exe'),
          throwsA(predicate((e) => e.toString().contains('error.forbidden'))),
        ),
      );
      expect(exporter.operation, isNull);
      expect(server.activeUploadsFor('android-export-test'), 0);
    }),
  );
}

Future<T> _settle<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  future.then<void>(
    (_) => done = true,
    onError: (Object _, StackTrace _) => done = true,
  );
  for (var i = 0; i < 600 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(done, isTrue, reason: 'The Android file export did not settle.');
  return future;
}
