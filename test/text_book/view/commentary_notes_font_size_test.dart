import 'package:flutter_test/flutter_test.dart';

import '../../support/issue6519_commentary_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadIssue6519Fonts);

  for (final source in Issue6519NoteSource.values) {
    for (final size in [18.0, 28.0]) {
      testWidgets(
        '${source.name} note body matches commentary glyphs at $size',
        (tester) async {
          await withIssue6519Host(
            tester,
            source: source,
            fontSize: size,
            family: size == 18 ? 'FrankRuhlCLM' : 'NotoRashiHebrew',
            scale: size == 18 ? 1 : 1.3,
            body: (host) async {
              host.expectBodyParity(tester);
              host.expectHeaderRole(tester);
            },
          );
        },
      );
    }
  }

  testWidgets('note and commentary glyphs resize in the same mounted pane', (
    tester,
  ) async {
    await withIssue6519Host(
      tester,
      source: Issue6519NoteSource.stored,
      scale: 1.3,
      body: (host) async {
        final state = host.panelKey.currentState;
        expect(state, isNotNull);
        final before = host.expectBodyParity(tester);
        host.fontSize.value = 28;
        await tester.pumpAndSettle();
        expect(host.panelKey.currentState, same(state));
        final after = host.expectBodyParity(tester);
        for (final section in ['note', 'commentary']) {
          final oldBox = before[section] as Map<String, Object>;
          final newBox = after[section] as Map<String, Object>;
          expect(
            newBox['width'] as double,
            greaterThan(oldBox['width'] as double),
          );
          expect(
            newBox['height'] as double,
            greaterThan(oldBox['height'] as double),
          );
        }
        host.expectHeaderRole(tester);
        expect(tester.takeException(), isNull);
      },
    );
  });

  testWidgets('notes and commentary keep the smaller bold header role', (
    tester,
  ) async {
    await withIssue6519Host(
      tester,
      source: Issue6519NoteSource.inline,
      fontSize: 28,
      scale: 1.3,
      body: (host) async {
        host.geometry(tester, host.noteBody);
        host.geometry(tester, host.regularBody);
        host.expectHeaderRole(tester);
      },
    );
  });
}
