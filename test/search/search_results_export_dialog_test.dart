import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';
import 'package:otzaria/search/bloc/search_results_export_cubit.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/view/search_results_export.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import 'search_results_export_test_support.dart';

void main() {
  SearchResultsExportCubit create(
    ExportTestRepository repository, {
    int total = 2,
    bool truncated = false,
    Future<String?> Function(SearchResult)? format,
  }) {
    final export = SearchResultsExportCubit(
      query: 'שלום עולם',
      total: total,
      request: const SearchEngineRequest(
        query: 'שלום עולם',
        facets: ['/'],
        expectedSnapshot: 'one',
      ),
      repository: repository,
      pageSize: 2,
      truncated: truncated,
      formatResult:
          format ?? (r) async => '${r.title}, ${r.reference}\n${r.text}',
    );
    addTearDown(export.close);
    return export;
  }

  Future<void> open(
    WidgetTester tester,
    SearchResultsExportCubit export, {
    double width = 800,
    double textScale = 1,
    SettingsLanguage language = SettingsLanguage.hebrew,
    ThemeData? theme,
    bool start = true,
    bool Function()? isOwnerActive,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 700);
    addTearDown(tester.view.reset);
    final settings = _SettingsBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
    addTearDown(settings.close);
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: _SettingsRepository(),
        child: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: SettingsTextScope(
                language: language,
                child: Directionality(
                  textDirection: language.textDirection,
                  child: child!,
                ),
              ),
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialogUntilTornDown<void>(
                    context: context,
                    builder: (_) => SearchResultsExportDialog(
                      export: export,
                      isOwnerActive: isOwnerActive ?? () => true,
                    ),
                  ),
                  child: const Text('פתח'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('פתח'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    if (start) {
      await tester.tap(
        find.text(
          language == SettingsLanguage.english
              ? 'Collect results'
              : 'אסוף תוצאות',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  testWidgets('לפני האיסוף מוצגות שתי המגבלות ואין שליפה ברקע', (tester) async {
    final repository = ExportTestRepository(
      (_) async => [exportResult(1), exportResult(2)],
    );
    await open(tester, create(repository), start: false);
    expect(find.textContaining('50,000 תוצאות'), findsOneWidget);
    expect(find.textContaining('5,242,880 תווים'), findsOneWidget);
    expect(
      find.textContaining('תוצאות מספרים המוגבלים לייצוא יושמטו'),
      findsOneWidget,
    );
    expect(find.text('אסוף תוצאות'), findsOneWidget);
    expect(find.text('העתק תוצאות'), findsNothing);
    expect(repository.pages, isEmpty);
    await tester.tap(find.text('אסוף תוצאות'));
    await tester.pumpAndSettle();
    expect(repository.pages, hasLength(1));
    expect(find.text('העתק תוצאות'), findsOneWidget);
  });

  testWidgets('הגבלת ספר מוצגת בפלט החלקי ובמסמך בלי טקסט שהושמט', (
    tester,
  ) async {
    final repository = ExportTestRepository(
      (_) async => [exportResult(1), exportResult(2)],
    );
    final export = create(
      repository,
      format: (r) async => r.segment == BigInt.one ? null : r.text,
    );
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await open(tester, export);
    expect(find.text('נאספו 1 מתוך 2 תוצאות'), findsOneWidget);
    expect(
      find.text('תוצאות מספרים המוגבלים לייצוא הושמטו מהפלט.'),
      findsOneWidget,
    );
    await tester.tap(find.text('העתק פלט חלקי'));
    await tester.pumpAndSettle();
    expect(copied, contains('פלט חלקי'));
    expect(copied, contains('תוצאות מספרים המוגבלים לייצוא הושמטו מהפלט.'));
    expect(copied, contains('תוכן 2'));
    expect(copied, isNot(contains('תוכן 1')));
  });

  testWidgets('כשכל התוצאות מוגנות אין אפשרות להעתיק או לשמור מסמך ריק', (
    tester,
  ) async {
    final export = create(
      ExportTestRepository((_) async => [exportResult(1), exportResult(2)]),
      format: (_) async => null,
    );
    await open(tester, export);
    expect(find.text('נאספו 0 מתוך 2 תוצאות'), findsOneWidget);
    expect(
      find.text('תוצאות מספרים המוגבלים לייצוא הושמטו מהפלט.'),
      findsOneWidget,
    );
    for (final label in ['שמור TXT', 'העתק פלט חלקי']) {
      final button = tester.widget<ActionButton>(
        find.widgetWithText(ActionButton, label),
      );
      expect(button.onPressed, isNull);
    }
    expect(export.state.text, isEmpty);
  });

  testWidgets('אחרי עצירה כפתור ההעתקה והמסמך מציינים פלט חלקי', (
    tester,
  ) async {
    final pending = Completer<List<SearchResult>>();
    final repository = ExportTestRepository(
      (r) async =>
          r.offset == 0 ? [exportResult(1), exportResult(2)] : pending.future,
    );
    final export = create(repository, total: 3);
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await open(tester, export);
    expect(find.text('נאספו 2 מתוך 3 תוצאות'), findsOneWidget);
    expect(find.text('העתק תוצאות'), findsNothing);
    await tester.tap(find.text('עצור איסוף'));
    await tester.pumpAndSettle();
    expect(find.text('פלט חלקי'), findsOneWidget);
    await tester.tap(find.text('העתק פלט חלקי'));
    await tester.pumpAndSettle();
    expect(
      copied,
      contains('נאספו 2 מתוך 3 תוצאות\nפלט חלקי\nהאיסוף הופסק לבקשתך.'),
    );
    expect(copied, contains('ספר 1, סימן 1\nתוכן 1\n\nספר 2, סימן 2\nתוכן 2'));
    pending.complete([exportResult(3)]);
    await export.load();
    expect(copied, isNot(contains('סימן 3')));
  });

  testWidgets('Escape בזמן איסוף מבטל את הבקשה גם בלי לחיצה על עצור', (
    tester,
  ) async {
    final pending = Completer<List<SearchResult>>();
    final repository = ExportTestRepository((_) => pending.future);
    final export = create(repository);
    await open(tester, export);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(SearchResultsExportDialog), findsNothing);
    expect(repository.cancelled, hasLength(1));
    pending.complete([exportResult(1)]);
    await export.load();
    expect(export.state.collected, 0);
  });

  testWidgets('Enter על סגור סוגר בלי להעתיק', (tester) async {
    final repository = ExportTestRepository(
      (_) async => [exportResult(1), exportResult(2)],
    );
    await open(tester, create(repository));
    Focus.of(tester.element(find.text('סגור'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(SearchResultsExportDialog), findsNothing);
  });

  testWidgets('שמירה מוסרת לבורר TXT בקידוד UTF-8 עם עברית ומקורות', (
    tester,
  ) async {
    final previousPicker = FilePickerPlatform.instance;
    final previousOwner = DialogOwner.hwnd();
    final picker = _Picker();
    var ownerActive = true;
    FilePickerPlatform.instance = picker;
    DialogOwner.mainWindowHwnd = 1;
    const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
    final messenger = tester.binding.defaultBinaryMessenger;
    if (Platform.isMacOS) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'save');
        final args = call.arguments as Map;
        picker.name = args['fileName'] as String;
        picker.bytes = Uint8List.fromList((args['bytes'] as List).cast<int>());
        return null;
      });
    }
    addTearDown(() {
      FilePickerPlatform.instance = previousPicker;
      DialogOwner.mainWindowHwnd = previousOwner;
      messenger.setMockMethodCallHandler(channel, null);
    });
    await open(
      tester,
      create(
        ExportTestRepository((_) async => [exportResult(1), exportResult(2)]),
      ),
      isOwnerActive: () => ownerActive,
    );
    final save = tester.widget<ActionButton>(
      find.widgetWithText(ActionButton, 'שמור TXT'),
    );
    await tester.runAsync(() async {
      await (Function.apply(save.onPressed!, []) as Future<void>).timeout(
        const Duration(seconds: 5),
      );
    });
    await tester.pumpAndSettle();
    // #7667: אותו תאריך עברי כמו בשאר הייצואים (#7253).
    expect(
      picker.name,
      matches(RegExp(r'^תוצאות חיפוש [\u05D0-\u05EA\u05F3\u05F4 ]+\.txt$')),
    );
    final document = utf8.decode(picker.bytes!);
    expect(
      document,
      startsWith(
        'תוצאות חיפוש באוצריא\nשאילתה: שלום עולם\nנאספו 2 מתוך 2 תוצאות\n',
      ),
    );
    expect(document, contains('ספר 1, סימן 1\nתוכן 1'));
    expect(document, contains('ספר 2, סימן 2\nתוכן 2'));
    expect(document, isNot(contains('פלט חלקי')));

    picker.name = null;
    await tester.runAsync(() async {
      final writing = Function.apply(save.onPressed!, []) as Future<void>;
      ownerActive = false;
      await writing.timeout(const Duration(seconds: 5));
    });
    expect(picker.name, isNull);
  });

  testWidgets('אנגלית מתרגמת את הפקדים ושומרת על תוכן השאילתה', (tester) async {
    await open(
      tester,
      create(
        ExportTestRepository((_) async => [exportResult(1), exportResult(2)]),
      ),
      language: SettingsLanguage.english,
    );
    expect(find.text('Export Otzaria results'), findsOneWidget);
    expect(find.text('Copy results'), findsOneWidget);
    expect(find.text('Collected 2 of 2 results'), findsOneWidget);
    expect(find.text('שלום עולם'), findsOneWidget);
  });

  for (final mode in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1000.0]) {
      testWidgets('אין overflow ב־$mode ברוחב $width ובטקסט ×1.3', (
        tester,
      ) async {
        final brightness = mode == 'dark' ? Brightness.dark : Brightness.light;
        final scheme = AppThemeData.createColorScheme(
          mode == 'white' ? AppSeedColors.white : AppSeedColors.defaultLight,
          brightness,
        );
        final theme = mode == 'dark'
            ? AppThemeData.dark(scheme, compactMenuMode: false)
            : AppThemeData.light(
                scheme,
                compactMenuMode: false,
                variant: mode == 'white'
                    ? AppThemeVariant.white
                    : AppThemeVariant.standard,
              );
        await open(
          tester,
          create(
            ExportTestRepository(
              (_) async => [exportResult(1), exportResult(2)],
            ),
            truncated: true,
          ),
          width: width,
          textScale: 1.3,
          theme: theme,
        );
        expect(find.text('העתק פלט חלקי').hitTestable(), findsOneWidget);
        expect(find.text('שמור TXT').hitTestable(), findsOneWidget);
        expect(
          Directionality.of(tester.element(find.text('פלט חלקי'))),
          TextDirection.rtl,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
}

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _SettingsRepository extends Fake implements SettingsRepository {}

class _Picker extends FilePickerPlatform {
  String? name;
  Uint8List? bytes;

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
    name = fileName;
    this.bytes = bytes;
    return null;
  }
}
