import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/diagnostics/native_incident_context.dart';

void main() {
  test('הקידוד תואם לרשומת התקיעה בלי כותרת חלון או ספר', () {
    final word = NativeIncidentContext.encode({
      'screen': 'reading',
      'currentTab': 'PdfBookTab',
      'currentTitle': 'כותרת פרטית',
      'tabs': 4,
    }, true);
    expect(word, 3 | (2 << 4) | (1 << 8) | (4 << 9));
  });

  test('שמות לא מוכרים ומספר טאבים חריג אינם נכתבים כלשונם', () {
    final word = NativeIncidentContext.encode({
      'screen': 'search',
      'currentTab': 'private custom tab',
      'tabs': 10000000,
    }, false);
    expect(word, 4 | (8 << 4) | (0xffff << 9));
    expect(NativeIncidentContext.encode({}, false), 0);
  });

  test('כלי מובנה מזוהה; תוסף מסומן בלי המזהה שלו', () {
    int toolOf(Object? tool) =>
        NativeIncidentContext.encode({
          'screen': 'reading',
          'currentTab': 'ToolTab',
          'tabs': 1,
          'currentTool': tool,
        }, false) >>
        25;
    expect(toolOf(null), 0);
    expect(toolOf('builtin.acronyms_dictionary'), 8);
    expect(toolOf('plugin'), 15);
    expect(toolOf('builtin.future_tool'), 14);
  });

  test('פעולות ברקע חופפות נשארות דלוקות עד שהאחרונה מסתיימת', () async {
    const indexing = 1 << 30;
    final first = Completer<void>();
    final second = Completer<void>();
    final a = NativeIncidentContext.track(
      IncidentActivity.indexing,
      () => first.future,
    );
    final b = NativeIncidentContext.track(
      IncidentActivity.indexing,
      () => second.future,
    );
    expect(NativeIncidentContext.word, indexing);
    first.complete();
    await a;
    expect(NativeIncidentContext.word, indexing);
    await expectLater(
      NativeIncidentContext.track(
        IncidentActivity.pluginInstall,
        () async {
          expect(NativeIncidentContext.word, indexing | (1 << 31));
          throw StateError('x');
        },
      ),
      throwsStateError,
    );
    expect(NativeIncidentContext.word, indexing);
    second.complete();
    await b;
    expect(NativeIncidentContext.word, 0);
  });
}
