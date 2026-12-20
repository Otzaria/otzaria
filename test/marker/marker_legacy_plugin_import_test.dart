import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/marker/legacy/legacy_marker_plugin.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/services/marker_transfer.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/marker/view/marker_file_actions.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';

import '../helpers/memory_settings_cache.dart';
import 'marker_test_helpers.dart';

class _FakeSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _FakeSettingsBloc() : super(SettingsState.initial()) {
    on<SettingsEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubLibraryBloc extends Cubit<LibraryState> implements LibraryBloc {
  _StubLibraryBloc() : super(const LibraryState());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// אוסף את האירועים במקום להריץ אותם, כדי לבדוק מה נשלח למערכת התוספים.
class _RecordingPlugins extends Cubit<PluginSystemState>
    implements PluginSystemBloc {
  _RecordingPlugins(super.initialState);

  final events = <PluginSystemEvent>[];

  @override
  void add(PluginSystemEvent event) => events.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// מה שהתוסף הישן שמר מגיע מוכן, והכתיבה יכולה להיכשל.
class _FakeTransfer extends MarkerTransfer {
  _FakeTransfer(this.preview, {required super.repository, this.fail = false});

  final MarkerImportPreview preview;
  final bool fail;

  @override
  Future<MarkerImportPreview?> previewLegacyPlugin({
    MarkerBookIndex? books,
    PluginRegistryRepository? registry,
  }) async => preview;

  @override
  Future<String?> writeSafetyBackup(MarkerPalette palette) async => null;

  @override
  Future<MarkerImportSummary> apply(MarkerImportPreview preview) {
    if (fail) throw StateError('disk full');
    return super.apply(preview);
  }
}

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';

InstalledPlugin _legacy({bool enabled = true}) {
  final now = DateTime.utc(2026, 1, 1);
  return InstalledPlugin(
    pluginId: kLegacyMarkerPluginId,
    name: 'מרקר',
    version: '1.0.0',
    installPath: '/plugins/marker',
    entrypointPath: 'index.html',
    enabled: enabled,
    pinned: false,
    manifest: PluginManifest.fromJson(const {
      'id': kLegacyMarkerPluginId,
      'name': 'מרקר',
      'version': '1.0.0',
      'entrypoint': 'index.html',
    }),
    installedAt: now,
    updatedAt: now,
  );
}

void main() {
  late MarkerDatabase db;
  late MarkerRepository repository;
  late _FakeSettingsBloc settingsBloc;
  late _StubLibraryBloc libraryBloc;
  late _RecordingPlugins plugins;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    MarkerSettings.instance.reload();
    final store = openTestMarkerStore();
    db = store.db;
    repository = store.repository;
    settingsBloc = _FakeSettingsBloc();
    libraryBloc = _StubLibraryBloc();
    plugins = _RecordingPlugins(PluginSystemLoaded([_legacy()]));
  });

  tearDown(() async {
    UiSnack.hide();
    await settingsBloc.close();
    await libraryBloc.close();
    await plugins.close();
    db.close();
  });

  MarkerImportPreview previewOf(int count) => MarkerImportPreview(
    highlights: [
      for (var i = 0; i < count; i++)
        highlightFor('legacy-$i', [
          segmentFor(0, _line, 'אלהים', legacyId: 'legacy-$i'),
        ]),
    ],
  );

  Future<void> runImport(WidgetTester tester, MarkerTransfer transfer) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
            BlocProvider<PluginSystemBloc>.value(value: plugins),
          ],
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      importMarkerFromLegacyPlugin(context, transfer: transfer),
                  child: const Text('ייבוא'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ייבוא'));
    await tester.pumpAndSettle();
  }

  Future<void> confirmImport(WidgetTester tester) async {
    await tester.tap(find.text('ייבא'));
    // הכתיבה למסד אינה חלק מזמן הבדיקה המדומה.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a successful import disables the old plugin and offers to remove it',
    (tester) async {
      await runImport(
        tester,
        _FakeTransfer(previewOf(2), repository: repository),
      );
      await confirmImport(tester);

      expect(plugins.events, [
        const DisablePluginRequested(kLegacyMarkerPluginId),
      ]);
      expect(find.text('להסיר את תוסף המרקר הישן?'), findsOneWidget);

      await tester.tap(find.text('הסר'));
      await tester.pumpAndSettle();
      expect(plugins.events.last, isA<UninstallPluginRequested>());
      final uninstall = plugins.events.last as UninstallPluginRequested;
      expect(uninstall.pluginId, kLegacyMarkerPluginId);
      expect(uninstall.deleteCorrectionDrafts, isTrue);
      expect(await repository.countAll(), 2);
    },
  );

  testWidgets('keeping the old plugin leaves it disabled and installed', (
    tester,
  ) async {
    await runImport(
      tester,
      _FakeTransfer(previewOf(1), repository: repository),
    );
    await confirmImport(tester);

    await tester.tap(find.text('השאר'));
    await tester.pumpAndSettle();
    expect(plugins.events, [
      const DisablePluginRequested(kLegacyMarkerPluginId),
    ]);
  });

  testWidgets('a disabled old plugin is only offered for removal', (
    tester,
  ) async {
    plugins.emit(PluginSystemLoaded([_legacy(enabled: false)]));
    await runImport(
      tester,
      _FakeTransfer(previewOf(1), repository: repository),
    );
    await confirmImport(tester);

    expect(plugins.events, isEmpty);
    expect(find.text('להסיר את תוסף המרקר הישן?'), findsOneWidget);
  });

  testWidgets('a failed import keeps the old plugin enabled', (tester) async {
    await runImport(
      tester,
      _FakeTransfer(previewOf(2), repository: repository, fail: true),
    );
    await confirmImport(tester);

    expect(plugins.events, isEmpty);
    expect(find.text('להסיר את תוסף המרקר הישן?'), findsNothing);
    expect(await repository.countAll(), 0);
  });

  testWidgets('an import that adds nothing keeps the old plugin enabled', (
    tester,
  ) async {
    await repository.importHighlights(previewOf(1).highlights);
    final preview = previewOf(1);
    await runImport(
      tester,
      _FakeTransfer(
        MarkerImportPreview(highlights: preview.highlights, existing: 1),
        repository: repository,
      ),
    );
    // אין מה להוסיף: הודעה עם כפתור סגירה בלבד.
    await tester.tap(find.text('סגור'));
    await tester.pumpAndSettle();

    expect(plugins.events, isEmpty);
    expect(find.text('להסיר את תוסף המרקר הישן?'), findsNothing);
  });

  testWidgets('cancelling the import keeps the old plugin enabled', (
    tester,
  ) async {
    await runImport(
      tester,
      _FakeTransfer(previewOf(1), repository: repository),
    );
    await tester.tap(find.text('ביטול'));
    await tester.pumpAndSettle();

    expect(plugins.events, isEmpty);
    expect(await repository.countAll(), 0);
  });
}
