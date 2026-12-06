import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/reports/repository/report_draft_store.dart';
import 'package:otzaria/reports/view/report_drafts_section.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../app_report/app_report_test_fakes.dart';
import '../support/golden_fonts.dart';
import '../test_helpers/memory_cache_provider.dart';
import 'reporting_test_pump.dart';

class _DelayedDraftStore extends ReportDraftStore {
  _DelayedDraftStore({required super.database});

  Completer<List<ReportDraftRecord>>? nextRead;

  @override
  Future<List<ReportDraftRecord>> list({String? kind}) {
    final pending = nextRead;
    nextRead = null;
    return pending?.future ?? super.list(kind: kind);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const screenshot = String.fromEnvironment('ISSUE6264_SCREENSHOT');
  late Directory directory;
  late UserStateDatabase database;
  late ReportDraftStore store;
  late GlobalKey<NavigatorState> navigator;
  late GlobalKey surface;
  late bool previousWriteInline;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    if (screenshot.isNotEmpty) await loadGoldenFonts();
  });

  setUp(() {
    directory = Directory.systemTemp.createTempSync('report_drafts_section_');
    database = UserStateDatabase.openAt('${directory.path}/state.db');
    store = ReportDraftStore.forDatabase(database);
    navigator = GlobalKey<NavigatorState>();
    surface = GlobalKey();
    previousWriteInline = UserStateDatabase.debugWriteInline;
    UserStateDatabase.debugWriteInline = true;
  });

  tearDown(() {
    database.close();
    UserStateDatabase.debugWriteInline = previousWriteInline;
    directory.deleteSync(recursive: true);
  });

  Future<void> pumpList(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await reportIo(tester, () => database.database);
    final theme = AppThemeData.light(
      AppThemeData.createColorScheme(Colors.brown, Brightness.light),
      compactMenuMode: false,
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: surface,
        child: MaterialApp(
          navigatorKey: navigator,
          theme: screenshot.isEmpty
              ? theme
              : theme.copyWith(
                  textTheme: theme.textTheme.apply(
                    fontFamily: goldenUiFontFamily,
                  ),
                ),
          locale: const Locale('he'),
          supportedLocales: const [Locale('he')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: SettingsTextScope(
            language: SettingsLanguage.hebrew,
            child: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('הדיווחים שלך'),
                    ReportDraftsSection(store: store),
                    const Text(
                      'אפשרויות דיווח נוספות',
                      key: ValueKey('following-section'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void coverList(WidgetTester tester) {
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(ReportDraftsSection)),
        builder: (_) => const AppDialogFrame(
          title: 'כתיבת דיווח',
          icon: FluentIcons.bug_24_regular,
          child: Text('הדיווח נמצא בעריכה'),
        ),
      ),
    );
  }

  Future<void> save(
    WidgetTester tester,
    String id, {
    int revision = 0,
    String title = 'טיוטה',
  }) async {
    await reportIo(
      tester,
      () => store.write(
        id: id,
        kind: ReportDraftStore.appKind,
        title: title,
        payload: {'description': 'תיאור: $title'},
        revision: revision,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> disposeList(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await reportIo(tester, database.flushWrites);
  }

  testWidgets('autosave stays on disk without moving the covered list', (
    tester,
  ) async {
    await pumpList(tester);
    final initialPosition = tester.getTopLeft(
      find.byKey(const ValueKey('following-section')),
    );
    final service = AppReportService(
      reportStore: PendingReportStore(database: database),
    );
    late AppReportBloc bloc;
    unawaited(
      showAppReportDialog(
        tester.element(find.byType(ReportDraftsSection)),
        createBloc: () => bloc = AppReportBloc(
          trigger: AppReportTrigger.manual,
          service: service,
          collector: FakeAppReportCollector(),
          redactor: AppReportRedactor(environment: const {}),
          appVersion: 'test',
        ),
      ),
    );
    try {
      await waitForAppReportForm(tester);
      await tester.enterText(
        find.byKey(const ValueKey('app-report-title')),
        'דיווח חדש במהלך הכתיבה',
      );
      await tester.enterText(
        find.byKey(const ValueKey('app-report-description')),
        'הטקסט נשמר אוטומטית בלי להזיז את המסך שמאחורי הטופס.',
      );
      await tester.pump(const Duration(milliseconds: 700));
      await reportIo(tester, database.flushWrites);
      await tester.pumpAndSettle();
      final draft = (await reportIo(tester, () => store.list())).single;
      expect(draft.title, 'דיווח חדש במהלך הכתיבה');
      expect(draft.payload['description'], contains('נשמר אוטומטית'));
      if (screenshot.isNotEmpty) {
        await tester.runAsync(() async {
          final boundary =
              surface.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(screenshot).parent.create(recursive: true);
          await File(screenshot).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      expect(find.byKey(ValueKey('report-draft-${draft.id}')), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('following-section'))),
        initialPosition,
      );
      await tester.tap(find.byKey(const ValueKey('app-report-save-draft')));
      await reportIo(tester, database.flushWrites);
      await tester.pumpAndSettle();
      expect(find.byType(AppReportDialog), findsNothing);
      expect(find.byKey(ValueKey('report-draft-${draft.id}')), findsOneWidget);
      expect(find.text(draft.title), findsOneWidget);
    } finally {
      UiSnack.hide();
      await disposeList(tester);
      if (!bloc.isClosed) await reportIo(tester, bloc.close);
      await tester.pump(const Duration(seconds: 5));
    }
  });

  testWidgets('editing and deleting drafts remain invisible until return', (
    tester,
  ) async {
    await save(tester, 'existing', title: 'הכותרת המקורית');
    await pumpList(tester);
    coverList(tester);
    await tester.pumpAndSettle();
    await save(tester, 'existing', revision: 1, title: 'כותרת מעודכנת');
    await save(tester, 'new', title: 'טיוטה חדשה');
    expect(find.text('הכותרת המקורית'), findsOneWidget);
    expect(find.text('כותרת מעודכנת'), findsNothing);
    expect(find.byKey(const ValueKey('report-draft-new')), findsNothing);
    coverList(tester);
    await tester.pumpAndSettle();
    await reportIo(tester, () => store.delete('existing'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-draft-existing')), findsOneWidget);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-draft-existing')), findsOneWidget);
    expect(find.byKey(const ValueKey('report-draft-new')), findsNothing);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-draft-existing')), findsNothing);
    expect(find.byKey(const ValueKey('report-draft-new')), findsOneWidget);
    await disposeList(tester);
  });

  testWidgets('a load started before the dialog cannot update its background', (
    tester,
  ) async {
    final delayed = _DelayedDraftStore(database: database);
    store = delayed;
    await pumpList(tester);
    final pending = Completer<List<ReportDraftRecord>>();
    delayed.nextRead = pending;
    await save(tester, 'one');
    final drafts = await reportIo(tester, () => store.list());
    coverList(tester);
    pending.complete(drafts);
    await tester.idle();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-draft-one')), findsNothing);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-draft-one')), findsOneWidget);
    await disposeList(tester);
  });

  testWidgets('the visible list still refreshes immediately', (tester) async {
    await pumpList(tester);
    await save(tester, 'one');
    expect(find.byKey(const ValueKey('report-draft-one')), findsOneWidget);
    await reportIo(tester, () => store.delete('one'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-draft-one')), findsNothing);
    await disposeList(tester);
  });
}
