import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart' as mocks;
import 'package:otzaria/attached_libraries/bloc/attached_libraries_bloc.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_location_result.dart';
import 'package:otzaria/attached_libraries/models/attached_library_folder_location_result.dart';
import 'package:otzaria/attached_libraries/models/official_attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_library_update_service.dart';
import 'package:otzaria/attached_libraries/view/attached_libraries_panel.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

final _oldPath = p.join(Directory.systemTemp.path, 'previous');
final _newPath = p.join(Directory.systemTemp.path, 'selected');

// SettingsActionTile.path inserts LRM characters after separators for BiDi.
// Compare the complete path while retaining the LTR display contract.
Finder _displayedFolderPath(String path) => find.byWidgetPredicate(
  (widget) =>
      widget is Text &&
      widget.textDirection == TextDirection.ltr &&
      widget.data?.replaceAll('\u200e', '') == path,
);

AttachedLibrary _library({
  AttachedLibraryMode mode = AttachedLibraryMode.link,
  String slug = 'first',
  bool fingerprint = true,
}) => AttachedLibrary(
  slug: slug,
  displayName: 'מסד שנשמר',
  path: p.join(_oldPath, '$slug.db'),
  folderPath: _oldPath,
  mode: mode,
  status: AttachedLibraryStatus.unreachable,
  hidden: true,
  priority: 7,
  placement: AttachedLibraryPlacement.mergeIntoLibrary,
  bookCount: 12,
  addedAt: DateTime(2026, 1, 2),
  fingerprint: fingerprint
      ? const AttachedLibraryFingerprint(
          size: 12345,
          modifiedMs: 1767312000000,
          dbVersion: '7',
        )
      : null,
);

class _Repository extends AttachedLibrariesRepository {
  _Repository(List<AttachedLibrary> libraries)
    : items = List.of(libraries),
      super(copyByDefault: false);

  List<AttachedLibrary> items;
  List<String> folderPaths = [_oldPath];
  final selections =
      <({AttachedLibraryFolderSelection selection, String path})>[];
  Completer<void>? operation;
  AttachedLibraryLocationProblem? problem;
  Object? failure;

  @override
  List<AttachedLibrary> get libraries => items;

  @override
  List<String> get folders => folderPaths;

  @override
  Future<AttachedLibraryFolderLocationResult> selectNewFolderLocation(
    AttachedLibraryFolderSelection selection,
    String path,
  ) async {
    selections.add((selection: selection, path: path));
    await operation?.future;
    if (failure case final error?) throw error;
    if (problem case final value?) {
      return AttachedLibraryFolderLocationResult.failure(value);
    }
    items = [
      for (final library in selection.libraries)
        AttachedLibrary.fromJson(
          {
            ...library.toJson(),
            'path': p.join(path, '${library.slug}.db'),
            'origin': 'folder:$path',
            'status': AttachedLibraryStatus.ok.name,
          }..remove('problem'),
        ),
    ];
    folderPaths = [path];
    return AttachedLibraryFolderLocationResult.success(
      AttachedLibraryFolderSelection(path: path, libraries: items),
    );
  }
}

class _QuietUpdates extends AttachedLibraryUpdateService {
  _QuietUpdates(AttachedLibrariesRepository repository)
    : super(repository: repository);

  @override
  Future<void> restorePending() async {}

  @override
  Future<void> checkOfficialOffers() async {}
}

class _Picker extends FilePickerPlatform {
  final result = Completer<String?>();
  int calls = 0;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) {
    calls++;
    expect(initialDirectory, isNull);
    return result.future;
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
  }) => throw StateError('The folder action must select a directory');

  void select() => result.complete(_newPath);
}

class _UnusedWindow extends mocks.Fake
    implements AppWindowController, AppWindowGeometry {}

class _PanelFixture {
  _PanelFixture(
    this.repository,
    this.bloc,
    this.picker,
    this.window,
    this.language,
  );

  final _Repository repository;
  final AttachedLibrariesBloc bloc;
  final _Picker picker;
  final AppWindowKeys window;
  final SettingsLanguage language;

  String get optionLabel =>
      language == SettingsLanguage.english ? 'Options' : 'אפשרויות';

  String get actionLabel => language == SettingsLanguage.english
      ? 'Choose New Location'
      : 'בחר מיקום חדש';
}

Future<void> _withPanel(
  WidgetTester tester, {
  List<AttachedLibrary>? libraries,
  String appearance = 'light',
  double width = 720,
  bool supportsLinking = true,
  SettingsLanguage language = SettingsLanguage.hebrew,
  required Future<void> Function(_PanelFixture) body,
}) async {
  final previousRepository = AttachedLibrariesRepository.instance;
  final previousPicker = FilePickerPlatform.instance;
  final previousWindow = AppWindowKeys.current;
  final previousCatalog = OfficialAttachedLibraries.catalog;
  final repository = _Repository(
    libraries ?? [_library(), _library(slug: 'second')],
  );
  final updates = _QuietUpdates(repository);
  final bloc = AttachedLibrariesBloc(
    addLibraryEvent: (_) {},
    repository: repository,
    updates: updates,
  );
  final picker = _Picker();
  final window = AppWindowKeys();
  final fixture = _PanelFixture(repository, bloc, picker, window, language);
  var cleaned = false;

  Future<void> cleanup() async {
    if (cleaned) return;
    cleaned = true;
    try {
      UiSnack.hide(window: window);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      if (!picker.result.isCompleted) picker.result.complete(null);
      final operation = repository.operation;
      if (operation != null && !operation.isCompleted) operation.complete();
      try {
        await tester.pump(Duration.zero);
      } finally {
        try {
          if (!bloc.isClosed) await _finishClose(tester, bloc.close());
        } finally {
          try {
            await _finishClose(tester, repository.dispose());
            repository.loadingPaths.dispose();
          } finally {
            AttachedLibrariesRepository.instance = previousRepository;
            FilePickerPlatform.instance = previousPicker;
            OfficialAttachedLibraries.catalogForTesting = previousCatalog;
            AppWindowKeys.activate(previousWindow);
            await tester.binding.setSurfaceSize(null);
          }
        }
      }
    }
  }

  addTearDown(cleanup);
  try {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AttachedLibrariesRepository.instance = repository;
    FilePickerPlatform.instance = picker;
    OfficialAttachedLibraries.catalogForTesting = const [];
    AppWindowKeys.activate(window);
    await tester.binding.setSurfaceSize(Size(width, 760));
    final seed = appearance == 'white'
        ? AppSeedColors.white
        : AppSeedColors.defaultLight;
    final brightness = appearance == 'dark'
        ? Brightness.dark
        : Brightness.light;
    final controller = _UnusedWindow();
    await tester.pumpWidget(
      AppWindowScope(
        controller: controller,
        geometry: controller,
        keys: window,
        child: MaterialApp(
          navigatorKey: window.navigator,
          theme: AppThemeData.light(
            AppThemeData.createColorScheme(seed, brightness),
            compactMenuMode: false,
            variant: AppThemeVariant.ofSeed(seed),
          ),
          locale: language == SettingsLanguage.english
              ? const Locale('en')
              : const Locale('he'),
          supportedLocales: const [Locale('he'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.3),
            ),
            child: child!,
          ),
          home: SettingsTextScope(
            language: language,
            child: Directionality(
              textDirection: language.textDirection,
              child: Scaffold(
                body: BlocProvider<AttachedLibrariesBloc>.value(
                  value: bloc,
                  child: SingleChildScrollView(
                    child: AttachedLibrariesPanel(
                      supportsLinking: supportsLinking,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await body(fixture);
  } finally {
    await cleanup();
  }
}

Future<void> _menu(
  WidgetTester tester,
  _PanelFixture fixture, {
  bool settle = true,
}) async {
  final more = find.byTooltip(fixture.optionLabel).first;
  await tester.ensureVisible(more);
  await tester.tap(more);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // מחוון העבודה עדיין מונפש; משלימים רק את מעבר התפריט.
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _finishClose(
  WidgetTester tester,
  Future<void> closing,
) async {
  var completed = false;
  Object? failure;
  StackTrace? failureStack;
  unawaited(
    closing.then<void>(
      (_) => completed = true,
      onError: (Object error, StackTrace stack) {
        failure = error;
        failureStack = stack;
        completed = true;
      },
    ),
  );
  // מניעים גם callbacks של זרמים בשעון הווידג'ט וגם השלמות ב-event loop.
  // isClosed לבדו אינו מוכיח שהמשאב סיים לסגור את כל הזרמים.
  final deadline = Stopwatch()..start();
  while (!completed && deadline.elapsed < const Duration(seconds: 5)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
  expect(completed, isTrue, reason: 'Fixture streams must finish closing');
}

Future<void> _choose(
  WidgetTester tester,
  _PanelFixture fixture, {
  bool keyboard = false,
}) async {
  await _menu(tester, fixture);
  final choice = find.text(fixture.actionLabel);
  expect(choice, findsOneWidget);
  if (keyboard) {
    Focus.of(tester.element(choice)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  } else {
    await tester.tap(choice);
  }
  await tester.pumpAndSettle();
  expect(fixture.picker.calls, 1);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final appearance in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1200.0]) {
      testWidgets('מיקום תיקייה: $appearance, רוחב $width, RTL וטקסט1.3', (
        tester,
      ) async {
        await _withPanel(
          tester,
          appearance: appearance,
          width: width,
          body: (fixture) async {
            await _menu(tester, fixture);
            final label = find.text('בחר מיקום חדש');
            expect(label, findsOneWidget);
            expect(label.hitTestable(), findsOneWidget);
            final rect = tester.getRect(label);
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(width));
            expect(rect.top, greaterThanOrEqualTo(0));
            expect(rect.bottom, lessThanOrEqualTo(760));
            expect(tester.takeException(), isNull);
          },
        );
      });
    }
  }

  final nativePickerUnavailable = Platform.isWindows || Platform.isMacOS;

  testWidgets('תיקייה באנגלית מעבירה את כל הקבוצה ומעדכנת בלי סיכום ייבוא', (
    tester,
  ) async {
    final originals = [_library(), _library(slug: 'second')];
    await _withPanel(
      tester,
      libraries: originals,
      language: SettingsLanguage.english,
      body: (fixture) async {
        fixture.repository.operation = Completer<void>();
        await _choose(tester, fixture);
        expect(fixture.repository.selections, isEmpty);
        fixture.picker.select();
        await tester.pump();
        final selected = fixture.repository.selections.single;
        expect(selected.selection.path, _oldPath);
        expect(selected.selection.libraries, originals);
        expect(selected.selection.libraries.first, same(originals.first));
        expect(selected.selection.libraries.last, same(originals.last));
        expect(selected.path, _newPath);
        expect(fixture.bloc.state.isBusy, isTrue);
        expect(_displayedFolderPath(_oldPath), findsOneWidget);
        expect(_displayedFolderPath(_newPath), findsNothing);
        fixture.repository.operation!.complete();
        await tester.pumpAndSettle();
        expect(fixture.bloc.state.isBusy, isFalse);
        expect(fixture.bloc.state.notice!.isError, isFalse);
        expect(fixture.bloc.state.notice!.attached, isNull);
        expect(find.text('Database folder location updated'), findsOneWidget);
        expect(_displayedFolderPath(_newPath), findsOneWidget);
        expect(_displayedFolderPath(_oldPath), findsNothing);
        expect(fixture.repository.items, hasLength(2));
        for (var index = 0; index < originals.length; index++) {
          final updated = fixture.repository.items[index];
          expect(updated.slug, originals[index].slug);
          expect(updated.hidden, originals[index].hidden);
          expect(updated.priority, originals[index].priority);
          expect(updated.addedAt, originals[index].addedAt);
          expect(updated.folderPath, _newPath);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }, skip: nativePickerUnavailable);

  testWidgets('Enter מפעיל את בורר התיקייה מתוך התפריט', (tester) async {
    await _withPanel(
      tester,
      body: (fixture) async {
        await _choose(tester, fixture, keyboard: true);
        fixture.picker.select();
        await tester.pumpAndSettle();
        expect(fixture.repository.selections.single.path, _newPath);
        expect(find.text('מיקום תיקיית המסדים עודכן'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }, skip: nativePickerUnavailable);

  testWidgets('ביטול בורר התיקייה אינו שולח פעולה או משנה רשומות', (
    tester,
  ) async {
    await _withPanel(
      tester,
      body: (fixture) async {
        final originals = [...fixture.repository.items];
        await _choose(tester, fixture);
        fixture.picker.result.complete(null);
        await tester.pumpAndSettle();
        expect(fixture.repository.selections, isEmpty);
        expect(fixture.repository.items, originals);
        expect(fixture.repository.folderPaths, [_oldPath]);
        expect(fixture.bloc.state.notice, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }, skip: nativePickerUnavailable);

  for (final closeBloc in [false, true]) {
    testWidgets('תוצאת תיקייה מאוחרת נעצרת: bloc נסגר=$closeBloc', (
      tester,
    ) async {
      await _withPanel(
        tester,
        body: (fixture) async {
          await _choose(tester, fixture);
          if (closeBloc) {
            await _finishClose(tester, fixture.bloc.close());
          } else {
            await tester.pumpWidget(const SizedBox.shrink());
          }
          fixture.picker.select();
          await tester.pumpAndSettle();
          expect(fixture.repository.selections, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }, skip: nativePickerUnavailable);
  }

  testWidgets('אי התאמת תיקייה מוצגת בחלון המקור אחרי החלפת חלון פעיל', (
    tester,
  ) async {
    await _withPanel(
      tester,
      language: SettingsLanguage.english,
      body: (fixture) async {
        fixture.repository.problem =
            AttachedLibraryLocationProblem.identityMismatch;
        await _choose(tester, fixture);
        AppWindowKeys.activate(AppWindowKeys());
        fixture.picker.select();
        await tester.pumpAndSettle();
        expect(fixture.bloc.state.notice!.isError, isTrue);
        expect(
          find.text(
            'The selected folder does not contain the same linked databases',
          ),
          findsOneWidget,
        );
        expect(fixture.repository.folderPaths, [_oldPath]);
        expect(_displayedFolderPath(_oldPath), findsOneWidget);
        expect(_displayedFolderPath(_newPath), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }, skip: nativePickerUnavailable);

  testWidgets('חריגת העברת תיקייה מוצגת בלי לחשוף נתיב או פרטי חריגה', (
    tester,
  ) async {
    await _withPanel(
      tester,
      language: SettingsLanguage.english,
      body: (fixture) async {
        fixture.repository.failure = StateError('/private/cache/error');
        await _choose(tester, fixture);
        fixture.picker.select();
        await tester.pumpAndSettle();
        expect(fixture.bloc.state.isBusy, isFalse);
        expect(fixture.bloc.state.notice!.isError, isTrue);
        expect(
          find.text(
            'The database folder location could not be updated. Try again',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('/private/cache/error'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }, skip: nativePickerUnavailable);

  for (final mode in ['copy', 'empty', 'missing fingerprint', 'mobile']) {
    testWidgets('אין בחירת תיקייה לקבוצה שאינה נתמכת: $mode', (tester) async {
      await _withPanel(
        tester,
        libraries: mode == 'empty'
            ? []
            : [
                _library(
                  mode: mode == 'copy'
                      ? AttachedLibraryMode.copy
                      : AttachedLibraryMode.link,
                  fingerprint: mode != 'missing fingerprint',
                ),
                _library(slug: 'second'),
              ],
        supportsLinking: mode != 'mobile',
        body: (fixture) async {
          await _menu(tester, fixture);
          expect(find.text('בחר מיקום חדש'), findsNothing);
          expect(fixture.picker.calls, 0);
          expect(fixture.repository.selections, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    });
  }

  for (final changeWhile in ['menu', 'picker']) {
    testWidgets('צילום הקבוצה נשמר כשהרשימה השתנתה בזמן $changeWhile', (
      tester,
    ) async {
      final originals = [_library(), _library(slug: 'second')];
      await _withPanel(
        tester,
        libraries: originals,
        body: (fixture) async {
          fixture.repository.problem =
              AttachedLibraryLocationProblem.selectionChanged;
          if (changeWhile == 'menu') {
            await _menu(tester, fixture);
          } else {
            await _choose(tester, fixture);
          }
          final replacement = [_library(slug: 'replacement')];
          fixture.repository.items = replacement;
          fixture.bloc.add(const LoadAttachedLibraries());
          await tester.pumpAndSettle();
          if (changeWhile == 'menu') {
            await tester.tap(find.text(fixture.actionLabel));
            await tester.pumpAndSettle();
          }
          fixture.picker.select();
          await tester.pumpAndSettle();
          final selected = fixture.repository.selections.single.selection;
          expect(selected.path, _oldPath);
          expect(selected.libraries, originals);
          expect(selected.libraries.first, same(originals.first));
          expect(fixture.repository.items, replacement);
          expect(fixture.bloc.state.notice!.isError, isTrue);
          expect(fixture.bloc.state.notice!.attached, isNull);
          expect(tester.takeException(), isNull);
        },
      );
    }, skip: nativePickerUnavailable);
  }

  testWidgets('פעולה נוספת אינה פותחת בורר בזמן שינוי תיקייה פעיל', (
    tester,
  ) async {
    await _withPanel(
      tester,
      body: (fixture) async {
        fixture.repository.operation = Completer<void>();
        await _choose(tester, fixture);
        fixture.picker.select();
        await tester.pump();
        expect(fixture.bloc.state.isBusy, isTrue);
        await _menu(tester, fixture, settle: false);
        await tester.tap(find.text(fixture.actionLabel));
        await tester.pump();
        expect(fixture.picker.calls, 1);
        expect(fixture.repository.selections, hasLength(1));
        fixture.repository.operation!.complete();
        await tester.pumpAndSettle();
        expect(fixture.bloc.state.isBusy, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }, skip: nativePickerUnavailable);
}
