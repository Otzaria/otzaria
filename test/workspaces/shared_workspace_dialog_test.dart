import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/shared_workspace_capture.dart';
import 'package:otzaria/workspaces/shared_workspace_catalog.dart';
import 'package:otzaria/workspaces/shared_workspace_link.dart';
import 'package:otzaria/workspaces/view/shared_workspace_dialog.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';

import '../helpers/memory_settings_cache.dart';
import '../support/golden_fonts.dart';

const _importKey = ValueKey('import-shared-workspace');
const _copyKey = ValueKey('copy-shared-workspace-link');
const _visualKey = ValueKey('shared-workspace-dialog-visual');
const _text = SharedWorkspaceBook(
  kind: SharedWorkspaceBookKind.text,
  id: 7,
  title: 'בראשית',
  position: 4,
);
const _pdf = SharedWorkspaceBook(
  kind: SharedWorkspaceBookKind.pdf,
  id: 8,
  title: 'דפוס',
  position: 3,
);

SharedWorkspaceLink _link() => SharedWorkspaceLink(
  name: 'מקורות ללימוד',
  books: const [_text, _pdf],
  activeIndex: 1,
);

class _Repository extends WorkspaceRepository {
  _Repository() {
    final existing = Workspace(
      name: 'שולחן פעיל',
      tabs: [TextBookTab(book: TextBook(id: 99, title: 'קיים'), index: 12)],
    );
    workspaces = [existing];
    activeId = existing.id;
  }

  late List<Workspace> workspaces;
  late final String activeId;
  final writeEntered = Completer<void>();
  final releaseWrite = Completer<void>();
  bool pauseWrite = false;
  bool failWrite = false;
  int writes = 0;

  @override
  Stream<void> get remoteChanges => const Stream.empty();

  @override
  Future<(List<Workspace>, String?)> loadWorkspaces() async =>
      (List.of(workspaces), activeId);

  @override
  Future<List<Workspace>> mutateWorkspaces(
    List<Workspace> Function(List<Workspace>) apply,
  ) async {
    if (!writeEntered.isCompleted) writeEntered.complete();
    if (pauseWrite) await releaseWrite.future;
    if (failWrite) throw StateError('controlled write failure');
    workspaces = apply(List.of(workspaces));
    writes++;
    return List.of(workspaces);
  }

  void disposeTabs() {
    final seen = Set<OpenedTab>.identity();
    for (final workspace in workspaces) {
      for (final tab in workspace.tabs) {
        if (seen.add(tab)) tab.dispose();
      }
    }
  }
}

Future<T> _finish<T>(WidgetTester tester, Future<T> pending) async {
  var done = false;
  T? value;
  Object? error;
  StackTrace? stack;
  pending.then(
    (result) {
      value = result;
      done = true;
    },
    onError: (Object caught, StackTrace trace) {
      error = caught;
      stack = trace;
      done = true;
    },
  );
  for (var i = 0; !done && i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump(Duration.zero);
  }
  if (!done) throw StateError('shared workspace operation did not complete');
  if (error != null) Error.throwWithStackTrace(error!, stack!);
  return value as T;
}

class _Harness {
  _Harness(this.tester, {this.language = SettingsLanguage.hebrew}) {
    catalog = SharedWorkspaceCatalog(
      identity: Object(),
      books: [TextBook(id: 7, title: 'בראשית')],
      isCurrent: () => true,
    );
    bloc = WorkspaceBloc(
      repository: repository,
      windowKeys: keys,
      onWorkspaceTabsChanged: (_, _, _) => switches++,
      sharedWorkspaceCatalogLoader: () async {
        loads++;
        if (pauseCatalog) await releaseCatalog.future;
        if (failCatalog) throw StateError('controlled catalog failure');
        return catalog;
      },
    );
  }

  final WidgetTester tester;
  final SettingsLanguage language;
  final keys = AppWindowKeys(id: const AppWindowId('shared-workspace-owner'));
  final previousKeys = AppWindowKeys.current;
  final repository = _Repository();
  late final WorkspaceBloc bloc;
  late SharedWorkspaceCatalog catalog;
  late BuildContext context;
  final releaseCatalog = Completer<void>();
  final routes = <Future<Object?>>[];
  bool pauseCatalog = false;
  bool failCatalog = false;
  int loads = 0;
  int switches = 0;

  Future<void> mount({
    Size size = const Size(1100, 850),
    double scale = 1,
    String theme = 'light',
  }) async {
    AppWindowKeys.activate(keys);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    final loaded = bloc.stream.firstWhere((state) => !state.isLoading);
    bloc.add(LoadWorkspaces());
    await _finish(tester, loaded);
    final seed = theme == 'white'
        ? AppSeedColors.white
        : AppSeedColors.defaultLight;
    final brightness = theme == 'dark' ? Brightness.dark : Brightness.light;
    await tester.pumpWidget(
      BlocProvider<WorkspaceBloc>.value(
        value: bloc,
        child: SettingsTextScope(
          language: language,
          child: RepaintBoundary(
            key: _visualKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              navigatorKey: keys.navigator,
              theme: AppThemeData.light(
                AppThemeData.createColorScheme(seed, brightness),
                compactMenuMode: false,
                variant: AppThemeVariant.ofSeed(seed),
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (value) {
                    context = value;
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> openImport() async {
    routes.add(showSharedWorkspaceImport(context, _link()));
    await tester.pump();
    if (!pauseCatalog) await tester.pumpAndSettle();
  }

  Future<void> openExport(SharedWorkspaceCapture? capture) async {
    routes.add(showSharedWorkspaceExport(context, capture: capture));
    await tester.pumpAndSettle();
  }

  Future<void> captureVisual(String scene) async {
    final output = Platform.environment['SHARED_WORKSPACE_QA_OUTPUT_DIR'];
    if (output == null) return;
    await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_visualKey),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        expect(data, isNotNull);
        final bytes = data!.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        expect(bytes.length, lessThanOrEqualTo(384 * 1024));
        await Directory(output).create(recursive: true);
        await File('$output/$scene.png').writeAsBytes(bytes);
        await File('$output/$scene.json').writeAsString(
          jsonEncode({
            'renderer': 'Flutter widget test',
            'commit': Platform.environment['SHARED_WORKSPACE_QA_COMMIT'],
            'scene': scene,
            'width': image.width,
            'height': image.height,
            'pixelRatio': 1,
            'nativeManualRun': false,
            'description':
                'New workspace export and import flows on the same commit',
          }),
        );
      } finally {
        image.dispose();
      }
    });
    expect(tester.takeException(), isNull);
  }

  Future<void> close() async {
    if (!releaseCatalog.isCompleted) releaseCatalog.complete();
    if (!repository.releaseWrite.isCompleted) {
      repository.releaseWrite.complete();
    }
    try {
      UiSnack.hide(window: keys);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      try {
        await _finish(tester, bloc.close());
        for (final route in routes) {
          await _finish(tester, route);
        }
      } finally {
        repository.disposeTabs();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
        AppWindowKeys.activate(previousKeys);
        tester.view.reset();
      }
    }
  }
}

Future<_Harness> _mount(
  WidgetTester tester, {
  SettingsLanguage language = SettingsLanguage.hebrew,
  Size size = const Size(1100, 850),
  double scale = 1,
  String theme = 'light',
}) async {
  final harness = _Harness(tester, language: language);
  addTearDown(harness.close);
  await harness.mount(size: size, scale: scale, theme: theme);
  return harness;
}

ActionButton _action(WidgetTester tester, Key key) =>
    tester.widget(find.byKey(key));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadGoldenFonts();
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  });
  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  testWidgets(
    'preview shows unavailable books and only explicit import adds a workspace',
    (tester) async {
      final harness = await _mount(tester);
      try {
        final original = harness.repository.workspaces.single;
        await harness.openImport();
        expect(find.text('בראשית'), findsOneWidget);
        expect(find.text('דפוס'), findsOneWidget);
        expect(find.text('שורת מקור 5'), findsOneWidget);
        expect(find.text('עמוד 3'), findsOneWidget);
        expect(find.text('לא נמצא בספרייה המותקנת'), findsOneWidget);
        expect(harness.repository.writes, 0);
        await harness.captureVisual('shared-workspace-he-import-wide');
        await tester.tap(find.byKey(_importKey));
        await tester.pumpAndSettle();
        expect(find.byType(SharedWorkspaceImportDialog), findsNothing);
        expect(harness.repository.writes, 1);
        expect(harness.repository.workspaces.first, same(original));
        expect(harness.repository.workspaces.last.tabs, hasLength(1));
        expect(
          (harness.repository.workspaces.last.tabs.single as TextBookTab).index,
          4,
        );
        expect(harness.bloc.state.activeWorkspaceId, original.id);
        expect(harness.switches, 0);
        expect(tester.takeException(), isNull);
      } finally {
        UiSnack.hide(window: harness.keys);
      }
    },
  );

  testWidgets(
    'catalog replacement refreshes the preview and needs a second explicit click',
    (tester) async {
      final harness = await _mount(tester);
      try {
        await harness.openImport();
        harness.catalog = SharedWorkspaceCatalog(
          identity: Object(),
          books: [PdfBook(id: 8, title: 'דפוס', path: '/recipient/volume.pdf')],
          isCurrent: () => true,
        );
        await tester.tap(find.byKey(_importKey));
        await tester.pumpAndSettle();
        expect(harness.repository.writes, 0);
        expect(
          find.text('הספרייה השתנתה. בדוק שוב את הספרים לפני ההוספה.'),
          findsOneWidget,
        );
        expect(find.byType(SharedWorkspaceImportDialog), findsOneWidget);
        await tester.tap(find.byKey(_importKey));
        await tester.pumpAndSettle();
        expect(harness.repository.writes, 1);
        expect(harness.repository.workspaces.last.tabs.single.title, 'דפוס');
        expect(harness.switches, 0);
        expect(tester.takeException(), isNull);
      } finally {
        UiSnack.hide(window: harness.keys);
      }
    },
  );

  testWidgets('catalog errors can be retried without importing automatically', (
    tester,
  ) async {
    final harness = await _mount(tester);
    harness.failCatalog = true;
    await harness.openImport();
    expect(_action(tester, _importKey).onPressed, isNull);
    expect(find.text('נסה שוב'), findsOneWidget);
    harness.failCatalog = false;
    await tester.tap(find.text('נסה שוב'));
    await tester.pumpAndSettle();
    expect(_action(tester, _importKey).onPressed, isNotNull);
    expect(harness.repository.writes, 0);
    expect(harness.loads, 2);
  });

  testWidgets(
    'write failure keeps the dialog and retry does not switch the active workspace',
    (tester) async {
      final harness = await _mount(tester);
      try {
        harness.repository.failWrite = true;
        await harness.openImport();
        await tester.tap(find.byKey(_importKey));
        await tester.pumpAndSettle();
        expect(find.byType(SharedWorkspaceImportDialog), findsOneWidget);
        expect(harness.repository.writes, 0);
        expect(_action(tester, _importKey).onPressed, isNull);
        harness.repository.failWrite = false;
        await tester.tap(find.text('נסה שוב'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(_importKey));
        await tester.pumpAndSettle();
        expect(harness.repository.writes, 1);
        expect(
          harness.bloc.state.activeWorkspaceId,
          harness.repository.activeId,
        );
        expect(harness.switches, 0);
      } finally {
        UiSnack.hide(window: harness.keys);
      }
    },
  );

  testWidgets(
    'late catalog completion after dismissal does not update or import',
    (tester) async {
      final harness = await _mount(tester);
      harness.pauseCatalog = true;
      await harness.openImport();
      harness.keys.navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.byType(SharedWorkspaceImportDialog), findsNothing);
      harness.releaseCatalog.complete();
      await tester.pumpAndSettle();
      expect(harness.repository.writes, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saving prevents duplicate confirmation, escape and barrier dismissal',
    (tester) async {
      final harness = await _mount(tester);
      try {
        harness.repository.pauseWrite = true;
        await harness.openImport();
        await tester.tap(find.byKey(_importKey));
        await _finish(tester, harness.repository.writeEntered.future);
        expect(_action(tester, _importKey).onPressed, isNull);
        expect(
          tester
              .widget<AppDialogFrame>(find.byType(AppDialogFrame))
              .closeEnabled,
          isFalse,
        );
        await tester.tap(find.byKey(_importKey));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.tapAt(const Offset(2, 2));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(SharedWorkspaceImportDialog), findsOneWidget);
        expect(harness.repository.writes, 0);
        harness.repository.releaseWrite.complete();
        await tester.pumpAndSettle();
        expect(harness.repository.writes, 1);
        expect(find.byType(SharedWorkspaceImportDialog), findsNothing);
      } finally {
        UiSnack.hide(window: harness.keys);
      }
    },
  );

  testWidgets('copy uses the captured values after the source tab changes', (
    tester,
  ) async {
    final harness = await _mount(tester);
    try {
      final source = TextBookTab(
        book: TextBook(id: 7, title: 'בראשית'),
        index: 4,
      );
      addTearDown(source.dispose);
      final replacement = TextBookTab(
        book: TextBook(id: 42, title: 'שם אחר'),
        index: 30,
      );
      addTearDown(replacement.dispose);
      final sourceTabs = <OpenedTab>[source];
      final capture = captureSharedWorkspace(
        name: 'לימוד',
        tabs: sourceTabs,
        activeTabIndex: 0,
      );
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      await harness.openExport(capture);
      await harness.captureVisual('shared-workspace-he-export-wide');
      await source.lines.jumpToLine(18);
      sourceTabs[0] = replacement;
      expect(source.index, 18);
      await tester.tap(find.byKey(_copyKey));
      await tester.pumpAndSettle();
      expect(copied, [capture.link!.toUri().toString()]);
      expect(capture.link!.books.single.title, 'בראשית');
      expect(capture.link!.books.single.position, 4);
      expect(find.byType(SharedWorkspaceExportDialog), findsNothing);
    } finally {
      UiSnack.hide(window: harness.keys);
    }
  });

  testWidgets(
    'unsupported content cannot be copied and the exclusion count is visible',
    (tester) async {
      final harness = await _mount(tester);
      await harness.openExport(
        const SharedWorkspaceCapture(link: null, excludedCount: 2),
      );
      expect(_action(tester, _copyKey).onPressed, isNull);
      expect(
        find.textContaining('אין בשולחן ספרים שניתן לשתף'),
        findsOneWidget,
      );
      expect(
        find.textContaining('כרטיסיות שאינן נכללות בקישור: 2'),
        findsOneWidget,
      );
    },
  );

  testWidgets('oversized encoded links keep copy disabled', (tester) async {
    final harness = await _mount(tester);
    final title = List.filled(140, 'אב').join();
    final link = SharedWorkspaceLink(
      name: 'גדול',
      activeIndex: 0,
      books: [
        for (var i = 0; i < 32; i++)
          SharedWorkspaceBook(
            kind: SharedWorkspaceBookKind.text,
            id: i + 1,
            title: title,
            position: i,
          ),
      ],
    );
    await harness.openExport(
      SharedWorkspaceCapture(link: link, excludedCount: 0),
    );
    await tester.ensureVisible(find.byKey(_copyKey));
    expect(_action(tester, _copyKey).onPressed, isNull);
    expect(find.textContaining('שולחן העבודה גדול מדי לקישור'), findsOneWidget);
  });

  testWidgets('copy errors stay in the captured window and remain retryable', (
    tester,
  ) async {
    final harness = await _mount(tester);
    try {
      var fail = true;
      var attempts = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            attempts++;
            if (fail) throw PlatformException(code: 'clipboard-unavailable');
          }
          return null;
        },
      );
      await harness.openExport(
        SharedWorkspaceCapture(link: _link(), excludedCount: 0),
      );
      AppWindowKeys.activate(
        AppWindowKeys(id: const AppWindowId('other-window')),
      );
      await tester.tap(find.byKey(_copyKey));
      await tester.pumpAndSettle();
      expect(find.byType(SharedWorkspaceExportDialog), findsOneWidget);
      expect(find.text(CommonMessages.clipboardCopyError), findsOneWidget);
      expect(_action(tester, _copyKey).onPressed, isNotNull);
      fail = false;
      await tester.tap(find.byKey(_copyKey));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.byType(SharedWorkspaceExportDialog), findsNothing);
      expect(find.text(CommonMessages.linkCopied), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      UiSnack.hide(window: harness.keys);
    }
  });

  for (final language in SettingsLanguage.values) {
    for (final theme in ['light', 'dark', 'white']) {
      testWidgets(
        'share dialogs fit 360px at 1.3 scale: ${language.code}/$theme',
        (tester) async {
          final harness = await _mount(
            tester,
            language: language,
            size: const Size(360, 800),
            scale: 1.3,
            theme: theme,
          );
          await harness.openExport(
            SharedWorkspaceCapture(link: _link(), excludedCount: 1),
          );
          final copy = find.byKey(_copyKey);
          expect(copy.hitTestable(), findsOneWidget);
          final copyRect = tester.getRect(copy);
          expect(copyRect.left, greaterThanOrEqualTo(0));
          expect(copyRect.right, lessThanOrEqualTo(360));
          expect(copyRect.top, greaterThanOrEqualTo(0));
          expect(copyRect.bottom, lessThanOrEqualTo(800));
          expect(
            find.text(
              language == SettingsLanguage.hebrew ? 'העתק קישור' : 'Copy link',
            ),
            findsOneWidget,
          );
          if (theme == 'light') {
            await harness.captureVisual(
              'shared-workspace-${language.code}-export-compact',
            );
          }
          harness.keys.navigator.currentState!.pop();
          await tester.pumpAndSettle();
          await harness.openImport();
          final action = find.byKey(_importKey);
          expect(action.hitTestable(), findsOneWidget);
          final importRect = tester.getRect(action);
          expect(importRect.left, greaterThanOrEqualTo(0));
          expect(importRect.right, lessThanOrEqualTo(360));
          expect(importRect.top, greaterThanOrEqualTo(0));
          expect(importRect.bottom, lessThanOrEqualTo(800));
          expect(
            find.text(
              language == SettingsLanguage.hebrew
                  ? 'הוסף לשולחנות העבודה'
                  : 'Add to workspaces',
            ),
            findsOneWidget,
          );
          expect(harness.repository.writes, 0);
          if (theme == 'light') {
            await harness.captureVisual(
              'shared-workspace-${language.code}-import-compact',
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
