import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/stub_settings_bloc.dart';

/// האם המיקוד הראשי נמצא בצומת שהווידג'ט שלו בתוך [finder].
bool focusedInside(Finder finder) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  final target = finder.evaluate().single;
  var inside = false;
  context.visitAncestorElements((element) {
    inside = identical(element, target);
    return !inside;
  });
  return inside;
}

void main() {
  testWidgets(
    'PDF שהקובץ שלו חסר: מעבר לכרטיסייה ממקד את התוכן ו-Ctrl+W מגיע (issue #7029)',
    (tester) async {
      await Settings.init(cacheProvider: MemorySettingsCache());
      await Settings.setValue(
        SettingsRepository.keyEnablePerBookSettings,
        false,
      );
      final directory = Directory.systemTemp.createTempSync('pdf-missing-');
      addTearDown(() => directory.deleteSync(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      // ספר אישי שהקובץ שלו נמחק.
      final tab = PdfBookTab(
        book: PdfBook(
          title: 'ספר אישי שנמחק',
          path: '${directory.path}/deleted.pdf',
        ),
        pageNumber: 1,
      );
      final tabs = TabsBloc(repository: _TabsRepository());
      // ignore: invalid_use_of_visible_for_testing_member
      tabs.emit(TabsState(tabs: [tab], currentTabIndex: 0));
      final settings = StubSettingsBloc(SettingsState.initial());
      final tour = TourCubit();
      addTearDown(tabs.close);
      addTearDown(settings.close);
      addTearDown(tour.close);

      // תוכן של כרטיסייה אחרת (WebView של תוסף) שמחזיק את המיקוד.
      final pluginNode = FocusNode(debugLabel: 'plugin tab content');
      addTearDown(pluginNode.dispose);
      final showPlugin = ValueNotifier(true);
      addTearDown(showPlugin.dispose);
      var closeRequests = 0;

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            mui.DefaultMaterialLocalizations.delegate,
          ],
          home: MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<TabsBloc>.value(value: tabs),
              BlocProvider<TourCubit>.value(value: tour),
            ],
            // כמו הקיצורים הגלובליים: מאזין מעל תוכן הכרטיסייה.
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(
                  LogicalKeyboardKey.keyW,
                  control: true,
                ): () =>
                    closeRequests++,
              },
              child: Scaffold(
                body: Column(
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: showPlugin,
                      builder: (_, show, _) => show
                          ? Focus(
                              focusNode: pluginNode,
                              child: const SizedBox(height: 10),
                            )
                          : const SizedBox.shrink(),
                    ),
                    Expanded(child: PdfBookScreen(tab: tab)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      final screen = find.byType(PdfBookScreen);
      final bloc = tester
          .element(
            find.descendant(of: screen, matching: find.byType(Stack)).first,
          )
          .read<PdfBookBloc>();
      for (var i = 0; i < 100 && bloc.state is! PdfBookError; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(bloc.state, isA<PdfBookError>());

      pluginNode.requestFocus();
      await tester.pump();
      expect(pluginNode.hasPrimaryFocus, isTrue);

      // הסתרת התוסף מנתקת את הצומת הממוקד. Flutter מעביר את המיקוד ל-scope
      // שמעליו (כאן של ה-route; בדוח root). שם הוא מעל מאזין הקיצורים.
      showPlugin.value = false;
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
      expect(focusedInside(screen), isFalse);

      // מה ש-reading_screen עושה במעבר לכרטיסייה.
      FocusRepository.of(tester.element(screen)).requestTabContentFocus(tab);
      await tester.pump();

      expect(
        focusedInside(screen),
        isTrue,
        reason:
            'המיקוד צריך להיות בתוך תוכן הכרטיסייה, '
            'קיבלנו ${FocusManager.instance.primaryFocus}',
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(closeRequests, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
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
