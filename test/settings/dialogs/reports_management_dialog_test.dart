import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';
import 'package:otzaria/settings/panels/reports_card.dart';
import 'package:otzaria/settings/search/settings_search_registry.dart';
import 'package:otzaria/settings/tabs/system_settings_tab.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/settings/dialogs/reports_management_dialog.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/panels/app_reports_panel.dart';
import 'package:otzaria/settings/panels/error_reports_panel.dart';
import 'package:otzaria/settings/panels/plugin_reports_panel.dart';
import 'package:otzaria/settings/panels/report_panel_widgets.dart';
import 'package:otzaria/plugins/services/plugin_report_service.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/text_book/view/text_correction_editor.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_header.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../../reports/reporting_test_pump.dart'
    show pumpUntilReport, reportIo, waitForAppReportForm;

class _FakeSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _FakeSettingsBloc() : super(SettingsState.initial());
}

class _DownloadsProvider extends PathProviderPlatform {
  @override
  Future<String?> getDownloadsPath() async => null;
}

class _ScriptFilePicker extends FilePickerPlatform {
  _ScriptFilePicker(this.file, {this.inUse = false});

  final File file;
  final bool inUse;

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
    if (inUse) {
      throw PathAccessException(file.path, const OSError('in use', 32));
    }
    file.writeAsBytesSync(bytes);
    return file.uri;
  }
}

class _MemoryCacheProvider extends CacheProvider {
  final Map<String, Object?> _values = {};

  @override
  Future<void> init() async {}

  @override
  Set getKeys() => _values.keys.toSet();

  @override
  bool containsKey(String key) => _values.containsKey(key);

  @override
  bool? getBool(String key, {bool? defaultValue}) =>
      _values[key] as bool? ?? defaultValue;

  @override
  double? getDouble(String key, {double? defaultValue}) =>
      _values[key] as double? ?? defaultValue;

  @override
  int? getInt(String key, {int? defaultValue}) =>
      _values[key] as int? ?? defaultValue;

  @override
  String? getString(String key, {String? defaultValue}) =>
      _values[key] as String? ?? defaultValue;

  @override
  T? getValue<T>(String key, {T? defaultValue}) =>
      _values[key] as T? ?? defaultValue;

  @override
  Future<void> remove(String key) async => _values.remove(key);

  @override
  Future<void> removeAll() async => _values.clear();

  @override
  Future<void> setBool(String key, bool? value) async => _values[key] = value;

  @override
  Future<void> setDouble(String key, double? value) async =>
      _values[key] = value;

  @override
  Future<void> setInt(String key, int? value) async => _values[key] = value;

  @override
  Future<void> setObject<T>(String key, T? value) async => _values[key] = value;

  @override
  Future<void> setString(String key, String? value) async =>
      _values[key] = value;
}

// Panel reads can enqueue real database writes even in an otherwise read-only
// test. Drain them in the same FakeAsync zone that created them, before the
// following test changes the database path. addTearDown runs too late for this.
void _reportWidgets(
  String description,
  WidgetTesterCallback body, {
  Timeout? timeout,
}) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await reportIo(tester, UserStateDatabase.instance.flushWrites);
    }
  }, timeout: timeout ?? const Timeout(Duration(minutes: 1)));
}

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: _MemoryCacheProvider());
  });

  setUp(() {
    final tmp = Directory.systemTemp.createTempSync('otzaria_reports_dialog_');
    final previousWriteInline = UserStateDatabase.debugWriteInline;
    // פעולות ה-UI נוצרות ב-FakeAsync; תשובות isolate אינן מתנקזות ב-pump.
    UserStateDatabase.debugWriteInline = true;
    UserStateDatabase.instance.overridePath('${tmp.path}/state.db');
    addTearDown(() {
      UserStateDatabase.instance.close();
      UserStateDatabase.debugWriteInline = previousWriteInline;
      tmp.deleteSync(recursive: true);
    });
  });

  Future<void> settleReports(WidgetTester tester) async {
    await tester.pumpAndSettle();
  }

  Future<void> addReport(
    WidgetTester tester,
    ReportsTab tab, {
    bool sent = false,
    Map<String, dynamic> extra = const {},
  }) async {
    final (kind, payload) = switch (tab) {
      ReportsTab.books => (
        sent
            ? DirectErrorReportService.sentKind
            : DirectErrorReportService.pendingKind,
        DirectErrorReport.fromJson({
          'id': 'book-1',
          'subject': 'בדיקה',
          'senderEmail': 'test@example.com',
          'bookTitle': 'ספר בדיקה',
          'currentRef': 'פרק א',
          'lineNumber': 1,
          'createdAt': '2026-03-16T10:15:00Z',
          'errorDetails': 'טעות לבדיקה',
        }).toJson(),
      ),
      ReportsTab.app => (
        sent ? AppReportService.sentKind : AppReportService.pendingKind,
        AppReport(
          reportId: 'app-1',
          type: AppReportType.bug,
          trigger: AppReportTrigger.manual,
          title: 'תקלה לבדיקה',
          appVersion: '1.0',
          platform: 'macos',
          createdAt: DateTime.utc(2026),
        ).toJson(),
      ),
      ReportsTab.plugins => (
        sent ? PluginReportService.sentKind : PluginReportService.pendingKind,
        PluginReportRecord(
          reportId: 'plugin-1',
          pluginUid: 'plugin-test',
          pluginName: 'תוסף בדיקה',
          pluginVersion: '1.0',
          reportType: 'bug',
          details: 'תקלה לבדיקה',
          platform: 'macos',
          createdAt: DateTime.utc(2026),
        ).toJson(),
      ),
    };
    await reportIo(
      tester,
      () => PendingReportStore.instance.add(kind, {...payload, ...extra}),
    );
  }

  Future<void> tapVisible(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(text).last);
    await settleReports(tester);
  }

  Future<void> pumpDialog(
    WidgetTester tester,
    ReportsTab tab, {
    SettingsLanguage language = SettingsLanguage.hebrew,
    bool showNotifications = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final bloc = _FakeSettingsBloc();
    addTearDown(bloc.close);
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: bloc,
        child: MaterialApp(
          locale: const Locale('he', 'IL'),
          navigatorKey: showNotifications ? navigatorKey : null,
          home: SettingsTextScope(
            language: language,
            child: Directionality(
              textDirection: language.textDirection,
              child: Scaffold(body: ReportsManagementDialog(initialTab: tab)),
            ),
          ),
        ),
      ),
    );
    await settleReports(tester);
  }

  _reportWidgets('opens on the requested tab, with one panel per tab', (
    tester,
  ) async {
    await pumpDialog(tester, ReportsTab.app);
    expect(find.text('הדיווחים שלך'), findsOneWidget);
    expect(find.byType(AppReportsPanel), findsOneWidget);
    expect(find.byType(ErrorReportsPanel), findsNothing);

    await tester.tap(find.text('תוספים'));
    await tester.pumpAndSettle();
    expect(find.byType(PluginReportsPanel), findsOneWidget);

    await tester.tap(find.text('טעויות בספרים'));
    await tester.pumpAndSettle();
    expect(find.byType(ErrorReportsPanel), findsOneWidget);
  });

  for (final (withOtherReports, inUse) in [
    (false, false),
    (true, false),
    if (!Platform.isMacOS) (true, true),
  ]) {
    _reportWidgets(
      'export with an unreadable queue (other types: $withOtherReports, '
      'target in use: $inUse)',
      (
        tester,
      ) async {
        final directory = Directory.systemTemp.createTempSync(
          'offline-export-',
        );
        final file = File('${directory.path}/otzaria_send_reports.bat');
        final picker = FilePickerPlatform.instance;
        final pathProvider = PathProviderPlatform.instance;
        const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        FilePickerPlatform.instance = _ScriptFilePicker(file, inUse: inUse);
        PathProviderPlatform.instance = _DownloadsProvider();
        DialogOwner.mainWindowHwnd = 1;
        if (Platform.isMacOS) {
          messenger.setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'save');
            final bytes = (call.arguments as Map)['bytes'] as Uint8List?;
            if (bytes != null) file.writeAsBytesSync(bytes);
            return file.path;
          });
        }
        addTearDown(() {
          FilePickerPlatform.instance = picker;
          PathProviderPlatform.instance = pathProvider;
          DialogOwner.resetForTest();
          messenger.setMockMethodCallHandler(channel, null);
          directory.deleteSync(recursive: true);
        });

        await addReport(tester, ReportsTab.app, extra: {'errorLog': 7});
        if (withOtherReports) {
          await addReport(tester, ReportsTab.books);
          await addReport(tester, ReportsTab.plugins);
        }
        await pumpDialog(tester, ReportsTab.books, showNotifications: true);
        try {
          final export = find.text('הורד לשליחה במחשב מחובר').last;
          await tester.ensureVisible(export);
          await tester.pumpAndSettle();
          await tester.tap(export);
          if (withOtherReports) {
            if (!Platform.isWindows) {
              await pumpUntilReport(
                tester,
                () => find.text('Windows').evaluate().isNotEmpty,
                reason: 'The target must be chosen after the queues are read.',
              );
              await tester.pump(const Duration(milliseconds: 350));
              expect(
                find.text(
                  UiSnack.normalizeFinalPeriod(
                    ReportMessages.partialOfflineScriptExport,
                  ),
                ),
                findsOneWidget,
              );
              await tester.tap(find.text('Windows').last);
            }
            final warning = find.text(
              UiSnack.normalizeFinalPeriod(
                inUse
                    ? ReportMessages.scriptTargetInUse
                    : ReportMessages.partialOfflineScriptSaved(
                        ReportMessages.scriptSavedWindows,
                      ),
              ),
            );
            await pumpUntilReport(
              tester,
              () => warning.evaluate().isNotEmpty,
              reason: 'The exporter must report the outcome of the save.',
            );
            if (inUse) {
              expect(file.existsSync(), isFalse);
            } else {
              final script = file.readAsStringSync();
              expect(script, contains('"report_id":"book-1"'));
              expect(script, contains('"reportId":"plugin-1"'));
              expect(script, isNot(contains('/api/app-reports')));
            }
          } else {
            final failure = find.text(
              UiSnack.normalizeFinalPeriod(
                ReportMessages.reportQueueReadFailed,
              ),
            );
            await pumpUntilReport(
              tester,
              () => failure.evaluate().isNotEmpty,
              reason: 'The exporter must report an unreadable queue.',
            );
            expect(find.text('מערכת ההפעלה של המחשב המחובר'), findsNothing);
            expect(file.existsSync(), isFalse);
          }
          // ניקוי התיקייה הזמנית הוא I/O אמיתי, ש-pumpAndSettle אינו מקדם.
          await pumpUntilReport(
            tester,
            () => find
                .byWidgetPredicate((w) => w is ActionButton && w.isLoading)
                .evaluate()
                .isEmpty,
            reason: 'The export button must stop loading after cleanup.',
          );
          expect(
            await reportIo(tester, AppReportService().getPendingReportsCount),
            1,
          );
        } finally {
          UiSnack.hide();
          await tester.pumpAndSettle();
        }
      },
    );
  }

  _reportWidgets('pending plugin report: image count in the details, and a '
      'warning when it left the queue before editing', (tester) async {
    await addReport(
      tester,
      ReportsTab.plugins,
      extra: {
        'images': [
          for (final name in ['a.png', 'b.png'])
            AppReportImage(
              bytes: Uint8List.fromList([1, 2, 3]),
              fileName: name,
              mimeType: 'image/png',
            ).toJson(),
        ],
      },
    );
    await pumpDialog(tester, ReportsTab.plugins, showNotifications: true);
    await tapVisible(tester, 'ניהול דיווחים שמורים');
    await tapVisible(tester, 'צפה');
    expect(find.text('תמונות מצורפות'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    await tapVisible(tester, 'סגור');

    try {
      await reportIo(tester, PluginReportService().clearPendingReports);
      await tapVisible(tester, 'ערוך');
      expect(
        find.text(
          UiSnack.normalizeFinalPeriod(
            ReportMessages.pluginReportNoLongerQueued,
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('תוסף בדיקה'), findsNothing);
    } finally {
      UiSnack.hide();
      await tester.pumpAndSettle();
    }
  });

  _reportWidgets(
    'free book editing keeps English scope and scrolls in a low window',
    (
      tester,
    ) async {
      final selected = 'מקור ארוך בשורה נפרדת\n' * 10;
      await addReport(
        tester,
        ReportsTab.books,
        extra: {
          'selectedText': selected,
          'errorDetails': 'פרטי הטעות בשורה נפרדת\n' * 10,
          'contextText': 'הקשר בשורה נפרדת\n' * 10,
        },
      );
      await pumpDialog(
        tester,
        ReportsTab.books,
        language: SettingsLanguage.english,
      );
      await tapVisible(tester, 'Manage saved reports');
      await tapVisible(tester, 'Edit');
      await tester.binding.setSurfaceSize(const Size(1100, 360));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Edit a Saved Report'), findsOneWidget);
      expect(find.text('The Selected Text'), findsOneWidget);
      expect(find.text('What needs to be corrected?'), findsOneWidget);
      expect(find.text('Context'), findsOneWidget);
      final scroll = find.byKey(const ValueKey('book-report-edit-scroll'));
      expect(scroll, findsOneWidget);
      final state = tester.state<ScrollableState>(
        find.descendant(of: scroll, matching: find.byType(Scrollable)).first,
      );
      expect(state.position.maxScrollExtent, greaterThan(0));
      final contextField = find.byKey(
        const ValueKey('book-report-edit-context'),
      );
      await tester.ensureVisible(contextField);
      await tester.enterText(contextField, 'הקשר המעודכן נשמר במדויק');
      await tester.pump();
      final save = find.text('Save');
      expect(save.hitTestable(), findsOneWidget);
      await tester.tap(save);
      await settleReports(tester);
      final reports = await reportIo(
        tester,
        () => DirectErrorReportService().getPendingReports(),
      );
      expect(reports.single.selectedText, selected.trim());
      expect(reports.single.contextText, 'הקשר המעודכן נשמר במדויק');
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  _reportWidgets(
    'editing a saved correction never points to a free report (issue #7003)',
    (tester) async {
      await addReport(
        tester,
        ReportsTab.books,
        extra: {
          'reportKind': 'text_correction',
          'correction': {
            'originalLine': 'בראשית ברא אלהים',
            'originalSelection': 'ברא',
            'selectionStart': 7,
            'selectionEnd': 10,
            'proposedText': 'בָּרָא',
          },
        },
      );
      await pumpDialog(tester, ReportsTab.books);
      await tapVisible(tester, 'ניהול דיווחים שמורים');
      await tapVisible(tester, 'ערוך');

      // אין בפאנל דיווח חופשי: החזרת ההצעה למקור לא מפנה אליו.
      final editor = find.descendant(
        of: find.byType(TextCorrectionEditor),
        matching: find.byType(EditableText),
      );
      await tester.enterText(editor.first, 'ברא');
      await tester.pumpAndSettle();

      expect(
        find.text(ReportMessages.proposalIdentical),
        findsOneWidget,
      );
      expect(find.textContaining('דיווח חופשי'), findsNothing);

      // גם ההודעה שבשמירה (snackbar) לא מפנה אליו.
      await tester.tap(find.text('שמור').last);
      await tester.pump();
      expect(find.textContaining('דיווח חופשי'), findsNothing);
    },
  );

  for (final tab in ReportsTab.values) {
    final label = switch (tab) {
      ReportsTab.books => 'טעויות בספרים',
      ReportsTab.app => 'התוכנה',
      ReportsTab.plugins => 'תוספים',
    };
    for (final action in [
      'delete',
      'clear',
      if (tab != ReportsTab.plugins) 'mark',
    ]) {
      _reportWidgets(
        '$action ${tab.name} updates the tab badge without switching tabs',
        (tester) async {
          await addReport(tester, tab);
          await pumpDialog(tester, tab);
          expect(find.text('$label (1)'), findsOneWidget);
          final tabView = tester.widget<TabBarView>(find.byType(TabBarView));
          await tapVisible(tester, 'ניהול דיווחים שמורים');
          switch (action) {
            case 'delete':
              await tapVisible(tester, 'מחק');
            case 'clear':
              await tapVisible(tester, 'נקה דיווחים');
              await tapVisible(tester, 'מחק');
            case 'mark':
              await tapVisible(tester, 'סמן כנשלח');
              await tapVisible(tester, 'סמן כנשלח');
          }
          final counts = await reportIo(tester, ReportCounts.load);
          expect(counts.pendingOf(tab), 0);
          expect(counts.sent, action == 'mark' ? 1 : 0);
          expect(find.text('$label (1)'), findsNothing);
          expect(find.text(label), findsOneWidget);
          expect(
            tester.widget<TabBarView>(find.byType(TabBarView)),
            same(tabView),
          );
          expect(
            tester.widget<TabBar>(find.byType(TabBar)).controller!.index,
            tab.index,
          );
        },
      );
    }
  }

  // issue #7022: הטופס לא מחזיר תוצאה ב-pop; השליחה עצמה קובעת את התוצאה,
  // ולכן הבדיקה עוברת במסלול האמיתי של "שמור בתור".
  _reportWidgets('returning from the app report form refreshes its tab badge', (
    tester,
  ) async {
    await pumpDialog(tester, ReportsTab.app);
    expect(find.text('התוכנה (1)'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('app-reports-open-dialog')));
    await waitForAppReportForm(tester);
    await tester.enterText(
      find.byKey(const ValueKey('app-report-title')),
      'כותרת',
    );
    await tester.enterText(
      find.byKey(const ValueKey('app-report-description')),
      'תיאור',
    );
    await tester.enterText(
      find.byKey(const ValueKey('app-report-email')),
      'me@x.com',
    );
    await tester.pump();
    final queue = find.byKey(const ValueKey('app-report-queue'));
    await tester.ensureVisible(queue);
    await tester.tap(queue);
    await pumpUntilReport(
      tester,
      () => find.byType(AppReportDialog).evaluate().isEmpty,
      reason: 'The queued report must close the form.',
    );
    await settleReports(tester);
    expect(find.text('התוכנה (1)'), findsOneWidget);
    expect(find.text('יש כרגע 1 דיווחים שמורים בתור'), findsOneWidget);
  });

  _reportWidgets(
    'cancelling the app report form leaves the tab counters alone',
    (
      tester,
    ) async {
      await pumpDialog(tester, ReportsTab.app);
      final tabBar = tester.widget<TabBar>(find.byType(TabBar));
      await tester.tap(find.byKey(const ValueKey('app-reports-open-dialog')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      Navigator.of(tester.element(find.byType(AppReportDialog))).pop();
      await settleReports(tester);
      expect(tester.widget<TabBar>(find.byType(TabBar)), same(tabBar));
    },
  );

  _reportWidgets('closing the reports while the app form is open is safe', (
    tester,
  ) async {
    await pumpDialog(tester, ReportsTab.app);
    await tester.tap(find.byKey(const ValueKey('app-reports-open-dialog')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(const SizedBox());
    await settleReports(tester);
    expect(tester.takeException(), isNull);
  });

  _reportWidgets('the card counts a book report sent while it stays open', (
    tester,
  ) async {
    // The settings page is kept alive; a book report is queued and then sent
    // from the book, not from the card (issue #8421).
    final bloc = _FakeSettingsBloc();
    addTearDown(bloc.close);
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: bloc,
        child: MaterialApp(
          locale: const Locale('he', 'IL'),
          home: const Scaffold(
            body: SingleChildScrollView(child: ReportsCard()),
          ),
        ),
      ),
    );
    await settleReports(tester);
    expect(find.textContaining('אין דיווחים שמורים בתור · 0 נשלחו'), findsOne);

    final service = DirectErrorReportService();
    final report = DirectErrorReport.fromJson({
      'id': 'book-8421',
      'subject': 'בדיקה',
      'senderEmail': 'test@example.com',
      'bookTitle': 'ספר בדיקה',
      'currentRef': 'פרק א',
      'lineNumber': 1,
      'createdAt': '2026-12-29T10:15:00Z',
      'errorDetails': 'טעות לבדיקה',
    });
    await reportIo(tester, () => service.queueReport(report));
    await settleReports(tester);
    expect(find.textContaining('1 שמורים בתור · 0 נשלחו'), findsOne);

    await reportIo(tester, () => service.markPendingReportAsSent(report));
    await settleReports(tester);
    expect(find.textContaining('אין דיווחים שמורים בתור · 1 נשלחו'), findsOne);
  });

  _reportWidgets('the card coalesces changes during a count load', (
    tester,
  ) async {
    final bloc = _FakeSettingsBloc();
    addTearDown(bloc.close);
    final loads = <Completer<ReportCounts>>[];
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: bloc,
        child: MaterialApp(
          locale: const Locale('he', 'IL'),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ReportsCard(
                loadCounts: () {
                  final load = Completer<ReportCounts>();
                  loads.add(load);
                  return load.future;
                },
              ),
            ),
          ),
        ),
      ),
    );
    expect(loads, hasLength(1));
    await addReport(tester, ReportsTab.books);
    await addReport(tester, ReportsTab.plugins);
    await tester.pump();
    expect(loads, hasLength(1));

    loads.first.complete(const ReportCounts());
    await tester.pump();
    expect(loads, hasLength(2));
    expect(find.textContaining('אין דיווחים שמורים בתור'), findsNothing);
    loads.last.complete(const ReportCounts(books: 1, plugins: 1));
    await settleReports(tester);
    expect(find.textContaining('2 שמורים בתור'), findsOneWidget);
    expect(loads, hasLength(2));
  });

  _reportWidgets('sent book search opens books despite a pending app report', (
    tester,
  ) async {
    await addReport(tester, ReportsTab.books, sent: true);
    await addReport(tester, ReportsTab.app);
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final bloc = _FakeSettingsBloc();
    addTearDown(bloc.close);
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: bloc,
        child: MaterialApp(
          locale: const Locale('he', 'IL'),
          home: const Scaffold(
            body: SingleChildScrollView(child: ReportsCard()),
          ),
        ),
      ),
    );
    await settleReports(tester);
    final entry = SystemSettingsTab.searchEntries.singleWhere(
      (entry) => entry.id == 'system.reports.sent',
    );
    await reportIo(
      tester,
      () => SettingsSearchRegistry.instance.scrollAndHighlight(
        entry.cardId!,
        section: entry.expandSection,
      ),
    );
    await settleReports(tester);
    expect(
      tester.widget<TabBar>(find.byType(TabBar)).controller!.index,
      ReportsTab.books.index,
    );
    expect(find.byType(ErrorReportsPanel), findsOneWidget);
    await tapVisible(tester, 'דיווחים שנשלחו');
    expect(find.text('ספר בדיקה'), findsOneWidget);
  });

  for (final tab in ReportsTab.values) {
    _reportWidgets('${tab.name}: a report carried by Otzaria Updates says so', (
      tester,
    ) async {
      await addReport(
        tester,
        tab,
        sent: true,
        extra: const {
          'carriedBy': 'offline-update',
          'carriedAt': '2026-10-12T10:00:00Z',
        },
      );
      await pumpDialog(tester, tab);
      await tapVisible(tester, 'דיווחים שנשלחו');
      final local = DateTime.utc(2026, 10, 12, 10).toLocal();
      expect(
        find.textContaining(
          'הועבר לשליחה דרך עדכוני אוצריא · '
          '${local.day}.${local.month}.${local.year}',
        ),
        findsOneWidget,
      );
      expect(find.byIcon(carriedReportIcon), findsOneWidget);
      expect(find.byIcon(FluentIcons.checkmark_24_regular), findsNothing);
      if (tab == ReportsTab.app) {
        // created 1.1.2026; only the carried date is shown.
        expect(find.textContaining('1.1.2026'), findsNothing);
      }

      await tapVisible(tester, 'צפה');
      expect(find.text('הועבר לשליחה דרך עדכוני אוצריא'), findsOneWidget);
      expect(find.text('פרטי דיווח שנשלח'), findsNothing);
    });

    _reportWidgets('${tab.name}: a report Otzaria sent has no carried status', (
      tester,
    ) async {
      await addReport(tester, tab, sent: true);
      await pumpDialog(tester, tab);
      await tapVisible(tester, 'דיווחים שנשלחו');
      expect(find.textContaining('עדכוני אוצריא'), findsNothing);
      expect(find.byIcon(carriedReportIcon), findsNothing);

      await tapVisible(tester, 'צפה');
      expect(find.text('פרטי דיווח שנשלח'), findsOneWidget);
    });
  }

  test('ReportCounts.load sums saved reports per kind', () async {
    final tmp = Directory.systemTemp.createTempSync('otzaria_report_counts_');
    final db = UserStateDatabase.openAt(
      '${tmp.path}${Platform.pathSeparator}user_state.db',
    );
    addTearDown(() {
      db.close();
      tmp.deleteSync(recursive: true);
    });
    final store = PendingReportStore(database: db);
    await store.add(DirectErrorReportService.pendingKind, const {});
    await store.add(DirectErrorReportService.pendingKind, const {});
    await store.add(PluginReportService.pendingKind, const {});
    await store.add(AppReportService.sentKind, const {});
    await store.add(DirectErrorReportService.sentKind, const {});

    final counts = await ReportCounts.load(reportStore: store);
    expect(counts.books, 2);
    expect(counts.app, 0);
    expect(counts.plugins, 1);
    expect(counts.sent, 2);
  });

  // issue #7873: כפתור הורדה אחד בכותרת החלון, בכל שלוש הלשוניות, במקום כפתור
  // נפרד בכל לשונית.
  _reportWidgets('one offline-send download button in the dialog header', (
    tester,
  ) async {
    const label = 'הורד לשליחה במחשב מחובר';
    Finder headerButton() => find.descendant(
      of: find.byType(AppDialogHeader),
      matching: find.text(label),
    );
    await pumpDialog(tester, ReportsTab.books);
    expect(headerButton(), findsOneWidget);
    expect(
      tester
          .widget<ActionButton>(
            find.ancestor(
              of: headerButton(),
              matching: find.byType(ActionButton),
            ),
          )
          .onPressed,
      isNull,
      reason: 'אין דיווחים שמורים',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    for (final tab in ReportsTab.values) {
      await addReport(tester, tab);
    }
    await pumpDialog(tester, ReportsTab.books);
    for (final (tab, title) in [
      (ReportsTab.books, 'טעויות בספרים (1)'),
      (ReportsTab.app, 'התוכנה (1)'),
      (ReportsTab.plugins, 'תוספים (1)'),
    ]) {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      await tapVisible(tester, 'ניהול דיווחים שמורים');
      expect(headerButton(), findsOneWidget, reason: tab.name);
      expect(find.text(label), findsOneWidget, reason: tab.name);
      expect(
        tester
            .widget<ActionButton>(
              find.ancestor(
                of: headerButton(),
                matching: find.byType(ActionButton),
              ),
            )
            .onPressed,
        isNotNull,
        reason: tab.name,
      );
    }
  });
}
