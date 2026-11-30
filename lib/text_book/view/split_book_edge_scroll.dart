import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/text_book/utils/split_book_parts.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';

/// ספר מקרא מחולק (שמואל, מלכים, דברי הימים, עזרא ונחמיה): דחיפה אל מעבר
/// לסוף החלק הראשון ממשיכה לתחילת השני באותו טאב, ומעבר לתחילת השני — לסוף
/// הראשון. עוטף את רשימת הטקסט הראשי — במסך העיון ובצורת הדף.
class SplitBookEdgeScroll extends StatefulWidget {
  const SplitBookEdgeScroll({
    super.key,
    required this.tab,
    required this.content,
    required this.child,
    this.enabled = true,
  });

  final TextBookTab tab;

  /// התוכן שהרשימה מציגה; כשאינו תוכן הספר שבמצב — אין מעבר.
  final List<String> content;
  final bool enabled;
  final Widget child;

  @override
  State<SplitBookEdgeScroll> createState() => _SplitBookEdgeScrollState();
}

/// החלק [title] שבקטגוריה של [current], ומספר שורותיו; null — אין.
typedef SplitBookPartLoader =
    Future<({TextBook book, int totalLines})?> Function(
      String title,
      TextBook current,
    );

/// מאתר את החלק בספרייה ומונה את שורותיו מן המסד. מבחנים מחליפים אותו.
@visibleForTesting
SplitBookPartLoader splitBookPartLoader = _loadPart;

Future<({TextBook book, int totalLines})?> _loadPart(
  String title,
  TextBook current,
) async {
  final library = await DataRepository.instance.library;
  final book = findTextBookByExactCategory(library, title, current.categoryId);
  if (book == null) return null;
  final range = await TextBookRepository(
    fileSystem: FileSystemData.instance,
  ).getBookContentRange(book, startLine: 0, endLine: 0);
  return (book: book, totalLines: range?.totalLines ?? 0);
}

class _SplitBookEdgeScrollState extends State<SplitBookEdgeScroll> {
  final SplitBookEdgeTracker _edge = SplitBookEdgeTracker();
  bool _opening = false;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (event) {
      if (event is PointerScrollEvent) _onEdgeScroll(event.scrollDelta.dy);
    },
    child: NotificationListener<OverscrollNotification>(
      onNotification: (notification) {
        // גרירה (מגע) אל מעבר לקצה; הגלגלת מטופלת ב-onPointerSignal.
        if (notification.dragDetails != null &&
            notification.metrics.axis == Axis.vertical) {
          _onEdgeScroll(notification.overscroll);
        }
        return false;
      },
      child: widget.child,
    ),
  );

  void _onEdgeScroll(double delta) {
    if (_opening || !widget.enabled) return;
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded || !state.isTanach) return;
    if (!identical(widget.content, state.content)) return;
    final title = state.book.title;
    final next = splitBookNextPart(title);
    final previous = splitBookPreviousPart(title);
    if (next == null && previous == null) return;
    final scroll = widget.tab.lines.itemController.scrollController;
    if (scroll == null || !scroll.hasClients) return;
    final position = scroll.position;
    final step = _edge.push(
      delta,
      atStart: previous != null && position.extentBefore <= 0.5,
      atEnd: next != null && position.extentAfter <= 0.5,
    );
    if (step == null) return;
    _openPart(
      state,
      step == SplitBookStep.next ? next! : previous!,
      toEnd: step == SplitBookStep.previous,
    );
  }

  Future<void> _openPart(
    TextBookLoaded state,
    String title, {
    required bool toEnd,
  }) async {
    _opening = true;
    try {
      final part = await splitBookPartLoader(title, state.book);
      if (part == null || !mounted) return;
      final book = part.book;
      var line = 0;
      if (toEnd) {
        if (part.totalLines <= 0) return;
        line = part.totalLines - 1;
      }
      final tab = TextBookTab(
        book: book,
        index: line,
        // אחורה — בסוף החלק הראשון, השורה האחרונה בתחתית המסך.
        initialReadingAnchor: toEnd
            ? ReadingAnchor(line: line, alignment: 1)
            : null,
        commentators: List.of(state.activeCommentators),
        openLeftPane: state.showLeftPane,
        splitedView: state.showSplitView,
        // צורת הדף נשמרת במעבר — החלק הבא נפתח כמו שהיה הקודם.
        showPageShapeView: state.showPageShapeView,
        isPinned: widget.tab.isPinned,
      );
      if (!mounted) return;
      context.read<TabsBloc>().add(
        ReplaceTab(oldTab: widget.tab, newTab: tab),
      );
    } finally {
      _opening = false;
    }
  }
}
