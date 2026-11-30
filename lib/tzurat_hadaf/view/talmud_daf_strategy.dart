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
      key: ValueKey(('talmud-daf', config.tab.book.title)),
      dbPath: dbPath,
      book: config.tab.book,
      textIndex: config.tab.index,
      // כמו בצורת הדף הקיימת: השורות שבעמוד מעדכנות את הכותרת ואת מקום
      // הקריאה של הלשונית.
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
    this.onVisibleLinesChanged,
  });

  final String dbPath;
  final TextBook book;
  final int textIndex;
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
    final TalmudDafRepository repository;
    try {
      repository = await TalmudDafRepository.acquire(widget.dbPath);
    } on Object {
      // מצבי "חסר" ו"פגום" מוצגים בתוך TalmudDafView.
      return null;
    }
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
        final location = snapshot.data;
        if (snapshot.hasError) {
          return const OtzariaEmptyState(
            icon: FluentIcons.book_question_mark_24_regular,
            title: 'אין לספר הזה צורת דף',
          );
        }
        return TalmudDafView(
          dbPath: widget.dbPath,
          tract: location?.tract ?? widget.book.title,
          initialStem: location?.ref.stem,
          onPageChanged: location == null
              ? null
              : (ref) {
                  final lines = talmudDafPageLines(
                    location.map,
                    location.map.stems.indexOf(ref.stem),
                  );
                  if (lines.isNotEmpty) {
                    widget.onVisibleLinesChanged?.call(lines);
                  }
                },
        );
      },
    );
  }
}

/// שורות הטקסט של העמוד [page]: מהעוגן שלו עד העוגן של העמוד הבא, לכל היותר
/// [maxLines]. לעמוד בלי כותרת משלו, שורת העוגן שלפניו בלבד.
@visibleForTesting
List<int> talmudDafPageLines(
  TalmudDafIndexMap map,
  int page, {
  int maxLines = 200,
}) {
  final start = map.textIndexOf(page);
  if (start == null) return const [];
  if (!start.exact) return [start.index];
  final next = map.textIndexOf(page + 1);
  final end = next != null && next.exact && next.index > start.index
      ? next.index
      : start.index + 1;
  return [
    for (var i = start.index; i < end && i < start.index + maxLines; i++) i,
  ];
}
