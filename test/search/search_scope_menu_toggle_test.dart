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
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;

import '../support/search_engine_test_init.dart';

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  Future<void> pumpDialog(WidgetTester tester) async {
    final libraryBloc = _MockLibraryBloc();
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: Library(categories: [])),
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
                    child: SearchScopeMenuButton(
                      selected: const {'/'},
                      onChanged: (_) {},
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
    'לחיצה חוזרת על שדה ההיקף סוגרת את התפריט ולחיצה נוספת פותחת (#7265)',
    (tester) async {
      await pumpDialog(tester);

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(panel, findsNothing, reason: 'לחיצה שנייה סוגרת');
      expect(find.byType(SearchScopeMenuButton), findsOneWidget);

      // מעבר לחלון הלחיצה הכפולה, כמו לחיצה נפרדת של משתמש.
      await tester.pump(kDoubleTapTimeout * 2);
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget, reason: 'לחיצה שלישית פותחת שוב');
    },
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

      await tester.enterText(find.byType(TextField), 'רש');
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_ScopeMenuPanel',
        ),
        findsOneWidget,
        reason: 'תוצאות הסינון גלויות',
      );
    },
    skip: !engineReady,
  );
}
