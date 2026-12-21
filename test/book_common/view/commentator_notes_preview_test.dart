// הצצת "הערות" בתפריט המפרשים (#7926): אותה הדרגה כמו הצצת מפרש (#7203).
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/commentator_links_preview.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

import '../../test_helpers/stub_settings_bloc.dart';

void main() {
  testWidgets('מציג 3 הערות ו"הצג עוד" לשאר; לחיצה על הכותרת פותחת', (
    tester,
  ) async {
    final settings = StubSettingsBloc(SettingsState.initial());
    addTearDown(settings.close);
    var opened = 0;
    final notes = [for (var i = 1; i <= 5; i++) 'הערה מספר $i'];

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: CommentatorNotesPreview(
              notes: notes,
              onOpen: () => opened++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    List<String> shown() => tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .map((widget) => widget.text)
        .toList();
    expect(shown(), notes.take(kCommentatorPreviewInitialCount));
    await tester.tap(find.text('הצג עוד (2)'));
    await tester.pumpAndSettle();
    expect(shown(), notes);
    expect(find.textContaining('הצג עוד'), findsNothing);

    await tester.tap(find.text('הערות'));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });
}
