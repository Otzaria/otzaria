import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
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

/// ספר מקרא מחולק (שמואל, מלכים, דברי הימים, עזרא ונחמיה): כשהקורא מגיע לסוף
/// החלק הראשון מופיעה תיבה המעבירה לתחילת השני באותו טאב, ובראש החלק השני —
/// תיבה החוזרת לסוף הראשון. עוטף את רשימת הטקסט הראשי — במסך העיון ובצורת הדף.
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

/// השורה האחרונה של [book] — לחזרה מן החלק השני אל סוף הראשון. מבחנים
/// מחליפים אותה.
@visibleForTesting
Future<int> Function(TextBook book) splitBookPartLastLine = (book) async =>
    math.max(0, (await book.text).trimRight().split('\n').length - 1);

/// מפרשי [book] — להתאמת המפרשים הפעילים אל החלק הבא. מבחנים מחליפים אותה.
@visibleForTesting
Future<List<String>> Function(TextBook book, TextBookBloc bloc)
splitBookPartCommentators = (book, bloc) =>
    bloc.repository.getAvailableCommentators(book);

/// הודעה כשהחלק אינו נפתח. מבחנים מחליפים אותה.
@visibleForTesting
void Function(String title) splitBookPartOpenFailed = (title) =>
    UiSnack.showError(CommonMessages.cannotOpenBook(title));

Future<TextBook?> _loadPart(String title, TextBook current) async {
  final library = await DataRepository.instance.library;
  return findTextBookByExactCategory(library, title, current.categoryId);
}

class _SplitBookNextPartButtonState extends State<SplitBookNextPartButton> {
  final ValueNotifier<bool> _atEnd = ValueNotifier(false);
  final ValueNotifier<bool> _atStart = ValueNotifier(true);
  final GlobalKey _nextBarKey = GlobalKey();
  bool _opening = false;

  @override
  void dispose() {
    _atEnd.dispose();
    _atStart.dispose();
    super.dispose();
  }

  bool _onScrollMetrics(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return false;
    _atStart.value = metrics.extentBefore <= 0.5;
    // הפס שבתחתית מקטין את אזור הטקסט בגובהו, ולכן בעודו מוצג מותר לגלול
    // עד סוף הטקסט בלי שיעלם. הגובה נמדד מן הפס עצמו ולא מגובה החלון,
    // כדי ששינוי גודל החלון לא יעלים אותו לרגע.
    final bar = _atEnd.value
        ? _nextBarKey.currentContext?.findRenderObject() as RenderBox?
        : null;
    final reserved = bar != null && bar.hasSize ? bar.size.height : 0.0;
    _atEnd.value = metrics.extentAfter <= reserved + 0.5;
    return false;
  }

  /// הספר שבמצב, כשהוא מקרא מחולק והרשימה היא הטקסט שלו; אחרת null.
  TextBookLoaded? _splitState(TextBookState state) {
    if (!widget.enabled || state is! TextBookLoaded || !state.isTanach) {
      return null;
    }
    if (!identical(widget.content, state.content)) return null;
    return state;
  }

  /// פותח את החלק [title]: הבא — בתחילתו; הקודם — בסופו, כהמשך הקריאה לאחור.
  Future<void> _openPart(
    TextBookLoaded state,
    String title, {
    required bool atEnd,
  }) async {
    if (_opening) return;
    _opening = true;
    final bloc = context.read<TextBookBloc>();
    final tabs = context.read<TabsBloc>();
    try {
      final book = await splitBookPartLoader(title, state.book);
      if (book == null) throw StateError('$title not found');
      final index = atEnd ? await splitBookPartLastLine(book) : 0;
      final commentators = await _commentatorsFor(state, book, bloc);
      if (!mounted) return;
      final newTab = TextBookTab(
        book: book,
        index: index,
        commentators: commentators,
        // חלונית המפרשים נשארת כמו שהייתה — פתוחה או סגורה.
        commentaryPaneOpen: widget.tab.commentaryPaneOpen,
        openLeftPane: state.showLeftPane,
        splitedView: state.showSplitView,
        // צורת הדף נשמרת במעבר — החלק הבא נפתח כמו שהיה הקודם.
        showPageShapeView: state.showPageShapeView,
        isPinned: widget.tab.isPinned,
      );
      // טורי צורת הדף שנבחרו בלשונית; שמות המפרשים נפתרים מול הספר החדש.
      newTab.pageShapeLayout.setOverride(
        widget.tab.pageShapeLayout.localLayout,
      );
      tabs.add(ReplaceTab(oldTab: widget.tab, newTab: newTab));
    } catch (error, stackTrace) {
      // כולל DbReadWorkerBusy בזמן טעינת הטקסט; הקורא נשאר בחלק הנוכחי.
      debugPrint('⚠️ Failed to open split book part $title: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) splitBookPartOpenFailed(title);
    } finally {
      _opening = false;
    }
  }

  /// המפרשים הפעילים, מותאמים אל מפרשי [book]. null — ברירת המחדל של
  /// [book]: כשרשימת מפרשיו אינה נטענת, או כששום מפרש פעיל אינו נמצא בו.
  Future<List<String>?> _commentatorsFor(
    TextBookLoaded state,
    TextBook book,
    TextBookBloc bloc,
  ) async {
    final active = state.activeCommentators;
    if (active.isEmpty) {
      return state.hasExplicitCommentators ? const <String>[] : null;
    }
    final List<String> available;
    try {
      available = await splitBookPartCommentators(book, bloc);
    } catch (error) {
      debugPrint('⚠️ Failed to load commentators of ${book.title}: $error');
      return null;
    }
    final mapped = splitBookCommentatorsFor(
      active: active,
      fromTitle: state.book.title,
      toTitle: book.title,
      available: available,
    );
    return mapped.isEmpty ? null : mapped;
  }

  @override
  Widget build(BuildContext context) {
    final state = _splitState(context.watch<TextBookBloc>().state);
    final nextTitle = state == null
        ? null
        : splitBookNextPart(state.book.title);
    final previousTitle = state == null
        ? null
        : splitBookPreviousPart(state.book.title);
    final text = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _onScrollMetrics(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _onScrollMetrics(n.metrics),
        child: widget.child,
      ),
    );
    return ValueListenableBuilder<bool>(
      valueListenable: _atStart,
      builder: (context, atStart, _) => ValueListenableBuilder<bool>(
        valueListenable: _atEnd,
        builder: (context, atEnd, _) => Column(
          children: [
            if (previousTitle != null && atStart)
              SplitBookPartLink(
                buttonKey: const ValueKey('split-book-previous-part'),
                text: 'חזור ל$previousTitle',
                up: true,
                onPressed: () => _openPart(state!, previousTitle, atEnd: true),
              ),
            Expanded(child: text),
            if (nextTitle != null && atEnd)
              SplitBookPartLink(
                key: _nextBarKey,
                buttonKey: const ValueKey('split-book-next-part'),
                text: 'המשך ל$nextTitle',
                up: false,
                onPressed: () => _openPart(state!, nextTitle, atEnd: false),
              ),
          ],
        ),
      ),
    );
  }
}

/// תיבה מעודנת בין חלקי הספר: קו דק בגוון הבהיר של הערכה, הכיתוב בגוון
/// הכהה, וחץ קטן לכיוון הגלילה — למטה אל החלק הבא, למעלה אל הקודם.
class SplitBookPartLink extends StatelessWidget {
  const SplitBookPartLink({
    super.key,
    this.buttonKey,
    required this.text,
    required this.up,
    required this.onPressed,
  });

  /// מפתח הכפתור עצמו (בלי הריווח שסביבו).
  final Key? buttonKey;
  final String text;
  final bool up;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: cs.primary, letterSpacing: 0.2);
    final radius = BorderRadius.circular(AppTokens.radius);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSM),
      child: Center(
        child: Material(
          key: buttonKey,
          type: MaterialType.transparency,
          child: Semantics(
            button: true,
            child: InkWell(
              onTap: onPressed,
              borderRadius: radius,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTokens.spaceMD,
                  vertical: AppTokens.spaceXS,
                ),
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(color: cs.primaryContainer, width: 1),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(text, style: style),
                    const SizedBox(width: AppTokens.spaceSM),
                    Icon(
                      up
                          ? FluentIcons.arrow_up_16_regular
                          : FluentIcons.arrow_down_16_regular,
                      size: AppTokens.iconXS,
                      color: cs.primary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
