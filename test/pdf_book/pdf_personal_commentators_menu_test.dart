// issue #7150: ב-PDF בלי ספר טקסט מלווה (למשל PDF אישי) אין מפרשים בכלל,
// ולכן תת־התפריט "מפרשים" בתפריט ההקשר וכפתור "פתח כרטיסיית מפרשים" מושבתים.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/context_menu_description.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  final originalModulePath = Pdfrx.pdfiumModulePath;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('otzaria-pdf-7150-');
    final moduleName = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$moduleName',
    ).absolute.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);
  });

  tearDown(() {
    Pdfrx.pdfiumModulePath = originalModulePath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  testWidgets(
    'PDF בלי ספר טקסט מלווה: "מפרשים" ו"פתח כרטיסיית מפרשים" מושבתים',
    (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final file = File('${directory.path}/ספר אישי.pdf');
      await tester.runAsync(() async {
        await pdfrxFlutterInitialize();
        final pdf = pw.Document()
          ..addPage(pw.Page(build: (_) => pw.Text('personal page')));
        await file.writeAsBytes(await pdf.save());
      });
      final tab = PdfBookTab(
        book: PdfBook(title: 'ספר אישי', path: file.path),
        pageNumber: 1,
      );
      // ספרייה בלי ספר טקסט באותו שם, כמו PDF אישי.
      DataRepository.instance.library = Future.value(
        Library(categories: const []),
      );
      final tabsBloc = TabsBloc(repository: _TabsRepository());
      tabsBloc.emit(TabsState(tabs: [tab], currentTabIndex: 0));
      final settings = _SettingsBloc();
      final tour = TourCubit();
      addTearDown(tabsBloc.close);
      addTearDown(settings.close);
      addTearDown(tour.close);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            mui.DefaultMaterialLocalizations.delegate,
          ],
          home: MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<TabsBloc>.value(value: tabsBloc),
              BlocProvider<TourCubit>.value(value: tour),
            ],
            child: PdfBookScreen(tab: tab),
          ),
        ),
      );
      addTearDown(() async {
        final document = tab.pdfViewerController.isReady
            ? tab.pdfViewerController.document
            : null;
        await tester.pumpWidget(const SizedBox.shrink());
        if (document != null) await tester.runAsync(document.dispose);
      });
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tab.linksLoadingNotifier.value, isFalse);

      // תפריט ההקשר האמיתי של הצפיין, כמו בלחיצה ימנית.
      final region = find.byType(AppContextMenuRegion).first;
      final menu = tester
          .widget<AppContextMenuRegion>(region)
          .menuBuilder(tester.element(region), tester.getCenter(region));
      final lines = describeContextMenu(menu);
      expect(lines.where((line) => line.startsWith('מפרשים')), [
        'מפרשים (disabled)',
      ]);

      // כפתור הסרגל, גם כשהוא גלוי וגם כשהוא בתפריט "עוד".
      final openTab = [
        for (final bar in tester.widgetList<ResponsiveActionBar>(
          find.byType(ResponsiveActionBar),
        ))
          for (final action in bar.actions)
            if (action.tooltip == 'פתח כרטיסיית מפרשים') action,
      ];
      expect(openTab, hasLength(1));
      expect(openTab.single.onPressed, isNull);
    },
  );
}

class _TabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #loadTabs) return [];
    if (invocation.memberName == #loadCurrentTabIndex) return 0;
    return Future<void>.value();
  }
}

class _SettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _SettingsBloc() : super(SettingsState.initial()) {
    on<SettingsEvent>((event, _) => events.add(event));
  }

  final events = <SettingsEvent>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
