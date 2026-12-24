import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/commentary_selection.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

void main() {
  test('מופעים זהים במפרשים נשמרים כשמיקום הבחירה אינו ידוע', () {
    const shown = 'גוף (65) אחר';
    final lines = [
      renderSelectionLineWithMarkers(
        rawText:
            'גוף <span class="stored-numbered-note-marker">(65)</span> אחר',
        settings: const RenderSettings(),
      ),
      renderSelectionLineWithMarkers(
        rawText: shown,
        settings: const RenderSettings(),
      ),
    ];
    final selected = restoreCommentarySelection(shown, lines);
    expect(selected.text, shown);
    expect(selected.source, isNull);
  });
}
