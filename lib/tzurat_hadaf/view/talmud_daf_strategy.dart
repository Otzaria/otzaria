import 'package:flutter/material.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/view/strategies/text_book_view_strategy.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_index_map.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_locator.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';

/// מצב תצוגה של ספר טקסט: מסכת בבלי בצורת הדף.
///
/// אינו רשום במנגנון האסטרטגיות; החיבור (הגדרה, מסך הספר, נתיב המסד) נעשה
/// בשלב השילוב.
class TalmudDafStrategyImpl extends TextBookViewStrategy {
  TalmudDafStrategyImpl({required this.dbPath});

  final String dbPath;

  @override
  Widget buildView(BuildContext context, TextBookViewConfig config) {
    return TalmudDafBookView(
      key: ValueKey((dbPath, config.tab.book)),
      dbPath: dbPath,
      book: config.tab.book,
      textIndex: config.tab.index,
      lineCount: config.content.length,
      // השורות שבעמוד קובעות את כותרת הלשונית ואת הקישורים הגלויים.
      onVisibleLinesChanged: (lines) =>
          config.tab.bloc.add(UpdateVisibleIndecies(lines)),
    );
  }
}

/// ספר טקסט של מסכת בצורת הדף: ממפה את השורה לעמוד ופותח אותו.
/// [onVisibleLinesChanged] מקבל בכל דפדוף את שורות הטקסט של העמוד.
class TalmudDafBookView extends StatefulWidget {
  const TalmudDafBookView({
    super.key,
    required this.dbPath,
    required this.book,
    required this.textIndex,
    required this.lineCount,
    this.onVisibleLinesChanged,
  });

  final String dbPath;
  final TextBook book;
  final int textIndex;
  final int lineCount;
  final ValueChanged<List<int>>? onVisibleLinesChanged;

  @override
  State<TalmudDafBookView> createState() => _TalmudDafBookViewState();
}

class _TalmudDafBookViewState extends State<TalmudDafBookView> {
  late final Future<TalmudDafLocation?> _location = _locate();

  /// החיבור שנפתח לאיתור העמוד נשמר עד שהמסך נסגר, כך ש-[TalmudDafView]
  /// מקבל את אותו חיבור פתוח ואינו קורא ומאמת את המסד שוב.
  TalmudDafRepository? _held;
  bool _disposed = false;

  Future<TalmudDafLocation?> _locate() async {
    final repository = await TalmudDafRepository.acquire(widget.dbPath);
    if (_disposed) {
      await repository.release();
      return null;
    }
    _held = repository;
    return locateTalmudDaf(widget.book, widget.textIndex, repository);
  }

  @override
  void dispose() {
    _disposed = true;
    _held?.release();
    _held = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<TalmudDafLocation?>(
      future: _location,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LoadingIndicator();
        }
        final error = snapshot.error;
        if (error is TalmudDafMissingDataException) {
          return const OtzariaEmptyState(
            icon: FluentIcons.book_question_mark_24_regular,
            title: 'נתוני צורת הדף אינם מותקנים',
          );
        }
        if (error is TalmudDafInvalidDataException) {
          return OtzariaErrorState(
            title: 'לא ניתן לפתוח את נתוני צורת הדף',
            details: error,
          );
        }
        final location = snapshot.data;
        if (location == null) {
          return const OtzariaEmptyState(
            icon: FluentIcons.book_question_mark_24_regular,
            title: 'אין לספר הזה צורת דף',
          );
        }
        return TalmudDafView(
          dbPath: widget.dbPath,
          tract: location.tract,
          initialStem: location.ref.stem,
          onPageChanged: (ref) {
            final lines = talmudDafPageLines(
              location.map,
              location.map.stems.indexOf(ref.stem),
              lineCount: widget.lineCount,
            );
            if (lines.isNotEmpty) widget.onVisibleLinesChanged?.call(lines);
          },
        );
      },
    );
  }
}

/// שורות הטקסט של העמוד [page], עד העוגן הבא או סוף הספר (עד [maxLines]).
/// לעמוד בלי כותרת משלו מוחזרת שורת העוגן הקודם בלבד.
@visibleForTesting
List<int> talmudDafPageLines(
  TalmudDafIndexMap map,
  int page, {
  required int lineCount,
  int maxLines = 200,
}) {
  final start = map.textIndexOf(page);
  if (start == null || start.index < 0 || start.index >= lineCount) {
    return const [];
  }
  if (!start.exact) return [start.index];
  final next = map.nextTextIndexAfter(start.index);
  final end = (next ?? lineCount).clamp(start.index, lineCount);
  return [
    for (var i = start.index; i < end && i < start.index + maxLines; i++) i,
  ];
}
