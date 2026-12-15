import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/view/full_text_settings_widgets.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

import '../support/search_engine_test_init.dart';

class _StubSearchBloc extends SearchBloc {
  _StubSearchBloc(SearchState initialState) {
    emit(initialState);
  }

  void emitState(SearchState s) => emit(s);
}

Future<void> main() async {
  // הווידג'טים הנבדקים קוראים ל-sanitizeQuery/splitQueryWords שמאצילים למנוע
  // ה-Rust; הטסטים המסומנים מדולגים כשאין build נייטיבי זמין.
  final engineReady = await tryInitSearchEngine();

  TestWidgetsFlutterBinding.ensureInitialized();

  group('TextPainter.textDirection - רגרסיה', () {
    // רגרסיה: TextPainter בלי textDirection זורק StateError בסביבת RTL
    // תוקן: הוספת textDirection: TextDirection.rtl לכל TextPainter שמשמש
    // למדידת רוחב/שורות בתוך full_text_settings_widgets.dart ו-full_text_facet_filtering.dart

    group('SearchTermsDisplay', () {
      late _StubSearchBloc searchBloc;
      late SearchingTab tab;

      setUp(() {
        tab = SearchingTab('חיפוש', null);
        searchBloc = _StubSearchBloc(
          const SearchState(searchQuery: 'מכשילן לעתיד'),
        );
      });

      tearDown(() async {
        tab.dispose();
        await searchBloc.close();
      });

      testWidgets('מרנדר ללא חריגה עם טקסט ארוך שעולה על הרוחב', (
        tester,
      ) async {
        searchBloc.emitState(
          const SearchState(
            searchQuery: 'מכשילן לעתיד ומחייבן לדורות ומה שכתב',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BlocProvider<SearchBloc>.value(
                value: searchBloc,
                child: SizedBox(
                  width: 200,
                  child: SearchTermsDisplay(tab: tab),
                ),
              ),
            ),
          ),
        );

        await tester.pump();
        expect(tester.takeException(), isNull);
      });

      testWidgets('שאילתה ארוכה מאוד מוצגת מקוצרת', (tester) async {
        final words = List.generate(5000, (i) => 'מילה$i');
        searchBloc.emitState(SearchState(searchQuery: words.join(' ')));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BlocProvider<SearchBloc>.value(
                value: searchBloc,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SearchTermsDisplay(tab: tab),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final shown = tester
            .widget<RichText>(
              find.descendant(
                of: find.byType(SearchTermsDisplay),
                matching: find.byType(RichText),
              ),
            )
            .text
            .toPlainText();
        expect(shown, contains('מילה59'));
        expect(shown, isNot(contains('מילה60')));
        expect(shown, endsWith('…'));
      });
    }, skip: engineReady ? false : searchEngineSkipReason);
  });
}
