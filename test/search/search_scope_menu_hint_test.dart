import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

import '../design_system/contracts/contract_harness.dart';
import '../test_helpers/memory_cache_provider.dart';

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

const _hint = 'חפש ספר או מחבר...';

void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<void> pump(WidgetTester tester, Brightness brightness) async {
    final bloc = _LibraryBloc();
    whenListen(
      bloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: Library(categories: [])),
    );
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(brightness),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: BlocProvider<LibraryBloc>.value(
            value: bloc,
            child: Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    width: 480,
                    child: SearchScopeMenuButton(
                      selected: const {},
                      onChanged: (_) {},
                    ),
                  ),
                  // כמו שדה החיפוש הראשי ושדה האיתור: רמז בסגנון ברירת המחדל
                  // של ערכת הנושא.
                  const SizedBox(
                    width: 480,
                    child: RtlTextField(
                      decoration: InputDecoration(
                        filled: true,
                        hintText: 'רמז לדוגמה',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'issue #7116 שדה הסינון: "$_hint" קבוע, בצבע הרמז של שאר השדות ($brightness)',
      (tester) async {
        await pump(tester, brightness);

        expect(find.text(_hint), findsOneWidget);
        expect(find.text('סינון לפי ספר או מחבר'), findsNothing);

        final hintColor = tester.widget<Text>(find.text(_hint)).style?.color;
        final referenceColor = tester
            .widget<Text>(find.text('רמז לדוגמה'))
            .style
            ?.color;
        expect(hintColor, isNotNull);
        expect(hintColor, referenceColor);

        // הכיתוב לא מתחלף בפוקוס.
        await tester.tap(find.text(_hint));
        await tester.pump();
        expect(find.text(_hint), findsOneWidget);
      },
    );
  }
}
