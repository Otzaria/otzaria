import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/split_book_parts.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';

/// ספר מקרא מחולק (שמואל, מלכים, דברי הימים, עזרא ונחמיה): כשהקורא מגיע לסוף
/// החלק הראשון מופיע כפתור המעביר לתחילת השני באותו טאב. עוטף את רשימת
/// הטקסט הראשי — במסך העיון ובצורת הדף.
class SplitBookNextPartButton extends StatefulWidget {
  const SplitBookNextPartButton({
    super.key,
    required this.tab,
    required this.content,
    required this.child,
    this.enabled = true,
  });

  final TextBookTab tab;

  /// התוכן שהרשימה מציגה; כשאינו תוכן הספר שבמצב — אין כפתור.
  final List<String> content;
  final bool enabled;
  final Widget child;

  @override
  State<SplitBookNextPartButton> createState() =>
      _SplitBookNextPartButtonState();
}

/// החלק [title] שבקטגוריה של [current]; null — אין.
typedef SplitBookPartLoader = Future<TextBook?> Function(
  String title,
  TextBook current,
);

/// מאתר את החלק בספרייה. מבחנים מחליפים אותו.
@visibleForTesting
SplitBookPartLoader splitBookPartLoader = _loadPart;

Future<TextBook?> _loadPart(String title, TextBook current) async {
  final library = await DataRepository.instance.library;
  return findTextBookByExactCategory(library, title, current.categoryId);
}

class _SplitBookNextPartButtonState extends State<SplitBookNextPartButton> {
  final ValueNotifier<bool> _atEnd = ValueNotifier(false);
  bool _opening = false;
  double _fullViewport = 0;

  @override
  void dispose() {
    _atEnd.dispose();
    super.dispose();
  }

  bool _onScrollMetrics(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return false;
    if (!_atEnd.value) {
      if (metrics.extentAfter <= 0.5) {
        _fullViewport = metrics.viewportDimension;
        _atEnd.value = true;
      }
    } else {
      // הכפתור מקטין את אזור הטקסט; מותר לגלול עד סוף הטקסט בלי שיעלם.
      final reserved = _fullViewport - metrics.viewportDimension;
      _atEnd.value = metrics.extentAfter <= reserved + 0.5;
    }
    return false;
  }

  /// כותרת החלק הבא; null — הספר אינו מקרא מחולק, או שהרשימה אינה הטקסט שלו.
  String? _nextTitle(TextBookState state) {
    if (!widget.enabled || state is! TextBookLoaded || !state.isTanach) {
      return null;
    }
    if (!identical(widget.content, state.content)) return null;
    return splitBookNextPart(state.book.title);
  }

  Future<void> _openNextPart(TextBookLoaded state, String title) async {
    if (_opening) return;
    _opening = true;
    try {
      final book = await splitBookPartLoader(title, state.book);
      if (book == null || !mounted) return;
      context.read<TabsBloc>().add(
        ReplaceTab(
          oldTab: widget.tab,
          newTab: TextBookTab(
            book: book,
            index: 0,
            commentators: List.of(state.activeCommentators),
            openLeftPane: state.showLeftPane,
            splitedView: state.showSplitView,
            // צורת הדף נשמרת במעבר — החלק הבא נפתח כמו שהיה הקודם.
            showPageShapeView: state.showPageShapeView,
            isPinned: widget.tab.isPinned,
          ),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<TextBookBloc>().state;
    final nextTitle = _nextTitle(state);
    return ValueListenableBuilder<bool>(
      valueListenable: _atEnd,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => _onScrollMetrics(n.metrics),
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) => _onScrollMetrics(n.metrics),
          child: widget.child,
        ),
      ),
      builder: (context, atEnd, text) => Column(
        children: [
          Expanded(child: text!),
          if (nextTitle != null && atEnd)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSM),
              child: ActionButton.recommended(
                key: const ValueKey('split-book-next-part'),
                text: 'המשך ל$nextTitle',
                icon: FluentIcons.arrow_right_24_regular,
                iconAlignment: IconAlignment.end,
                onPressed: () =>
                    _openNextPart(state as TextBookLoaded, nextTitle),
              ),
            )
          else
            const SizedBox.shrink(),
        ],
      ),
    );
  }
}
