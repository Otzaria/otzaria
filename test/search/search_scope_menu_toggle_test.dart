import 'package:bloc_test/bloc_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;

import '../support/search_engine_test_init.dart';

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  const outsideField = ValueKey('scope-menu-outside');

  Future<void> pumpDialog(WidgetTester tester) async {
    final category = Category(
      title: 'תורה',
      description: '',
      shortDescription: '',
      order: 0,
      subCategories: [],
      books: [TextBook(title: 'בראשית', categoryPath: '/תורה')],
      parent: null,
    );
    final library = Library(categories: [category]);
    category.parent = library;
    final libraryBloc = _MockLibraryBloc();
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: library),
    );
    addTearDown(libraryBloc.close);

    await tester.pumpWidget(
      BlocProvider<LibraryBloc>.value(
        value: libraryBloc,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => Dialog(
                    child: Directionality(
                      textDirection: TextDirection.rtl,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 100,
                            height: 32,
                            child: ColoredBox(
                              key: outsideField,
                              color: Colors.transparent,
                            ),
                          ),
                          SearchScopeMenuButton(
                            selected: const {'/'},
                            onChanged: (_) {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                child: const Text('פתח'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('פתח'));
    await tester.pumpAndSettle();
  }

  final panel = find.byType(SuperListView);

  testWidgets(
    'לחיצות רצופות על שדה ריק פותחות, סוגרות ופותחות שוב (#7265)',
    (tester) async {
      await pumpDialog(tester);
      final field = find.byType(TextField);
      const betweenTaps = Duration(milliseconds: 75);

      await tester.tap(field);
      await tester.pump(betweenTaps);
      expect(panel, findsOneWidget);

      await tester.tap(field);
      await tester.pump(betweenTaps);
      expect(panel, findsNothing);
      expect(find.byType(SearchScopeMenuButton), findsOneWidget);

      await tester.tap(field);
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
    skip: !engineReady,
  );

  testWidgets(
    'לחיצה על החץ ▾ סוגרת את התפריט הפתוח (#7265)',
    (tester) async {
      await pumpDialog(tester);

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);

      await tester.tap(find.byIcon(FluentIcons.chevron_down_16_regular));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
    },
    skip: !engineReady,
  );

  testWidgets(
    'הקלדה בשדה כשהתפריט פתוח לא סוגרת אותו (#7265)',
    (tester) async {
      await pumpDialog(tester);

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'רש');
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);

      // לחיצה למיקום הסמן בתוך טקסט מוקלד לא סוגרת את התפריט.
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
    },
    skip: !engineReady,
  );

  testWidgets(
    'בעכבר: לחיצה ראשונה פותחת ונשארת פתוחה, שנייה סוגרת (#7265)',
    (tester) async {
      await pumpDialog(tester);

      await tester.tap(find.byType(TextField), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget, reason: 'הלחיצה הראשונה לא סוגרת מיד');

      await tester.pump(kDoubleTapTimeout * 2);
      await tester.tap(find.byType(TextField), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
    },
    // ב-Windows/Linux השדה מקבל פוקוס כבר בלחיצת הכפתור, לפני onTap.
    variant: TargetPlatformVariant(const {
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.android,
    }),
    skip: !engineReady,
  );

  testWidgets(
    'הקלדה אחרי סגירה בלחיצה פותחת שוב את התפריט (#7265)',
    (tester) async {
      await pumpDialog(tester);

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasPrimaryFocus, isTrue);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'ראש',
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('בראשית'), findsOneWidget);
    },
    skip: !engineReady,
  );

  testWidgets(
    'מגע משני שבוטל לא סוגר את התפריט בזמן הלחיצה הראשונה',
    (tester) async {
      await pumpDialog(tester);
      final center = tester.getCenter(find.byType(TextField));
      final mouse = await tester.startGesture(
        center,
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await tester.pump(const Duration(milliseconds: 180));
      expect(panel, findsOneWidget);

      final touch = await tester.startGesture(center + const Offset(20, 0));
      await touch.cancel();
      await mouse.up();
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
    skip: !engineReady,
  );

  testWidgets(
    'מגע מחוץ לשדה מסיר פוקוס אחרי סגירת תפריט בלחיצה',
    (tester) async {
      await pumpDialog(tester);
      final field = find.byType(TextField);
      final focus = tester.widget<TextField>(field).focusNode!;
      await tester.tap(field, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 75));
      await tester.tap(field, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(focus.hasPrimaryFocus, isTrue);
      expect(find.text('הדבק'), findsNothing);

      await tester.tap(find.byKey(outsideField));
      await tester.pumpAndSettle();
      expect(focus.hasPrimaryFocus, isFalse);
      expect(find.byType(SearchScopeMenuButton), findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
    skip: !engineReady,
  );
}
