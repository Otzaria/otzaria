import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';

import '../../support/issue6516_notes_marker_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NotesMarkerProfile profile;
  setUpAll(() async {
    profile = await NotesMarkerProfile.create();
    await loadNotesMarkerFonts();
  });
  tearDownAll(() => profile.close());

  for (final kind in NotesMarkerReader.values) {
    testWidgets(
      'לחיצה ממשית על סימון שומרת סינון בחלונית פתוחה: ${kind.name}',
      (
        tester,
      ) async {
        await withNotesMarkerFixture(tester, profile, kind, (fixture) async {
          await fixture.pump(tester);
          if (kind == NotesMarkerReader.pageShape) {
            fixture.notes.add(const UpdateSearchQuery('יעד'));
            await NotesMarkerFixture.waitFor(
              tester,
              () => fixture.notes.state.searchQuery == 'יעד',
              'The query setup did not publish.',
            );
          }
          await fixture.clickMarker(tester);

          expect(
            fixture.notes.state.showOnlyVisible,
            isTrue,
            reason:
                'A visible note link must preserve the active viewport filter.',
          );
          expect(fixture.notes.state.searchQuery, isEmpty);
          expect(fixture.openedNotes, 1);
          expect(find.text('1/2'), findsOneWidget);
          expect(find.text(notesMarkerFarTitle), findsNothing);

          await tester.tap(find.text('הצג רק הערות לטקסט הנראה'));
          await tester.pumpAndSettle();
          expect(fixture.notes.state.showOnlyVisible, isFalse);
          await fixture.clickMarker(tester);
          expect(fixture.notes.state.showOnlyVisible, isFalse);
          expect(fixture.openedNotes, 2);
          expect(find.text('2/2'), findsOneWidget);
          expect(find.text(notesMarkerFarTitle), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      },
    );
  }
}
