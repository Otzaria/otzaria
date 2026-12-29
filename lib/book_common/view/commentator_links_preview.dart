import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/selection/commentary_copy_guard.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

/// כמה קטעים נבנים בפתיחת ההצצה, וכמה נוספים בכל לחיצה על "הצג עוד" או
/// בגלילה אל סוף מה שנבנה (#8171). מפרש יכול להיות מקושר למאות קטעים באותה
/// פסקה; בנייתם יחד בריחוף אחד תקפיא את הממשק, לכן הרשימה נבנית בהדרגה
/// וגוללת בתוך החלונית.
const int kCommentatorPreviewInitialCount = 3;
const int kCommentatorPreviewStep = 5;

/// כפתור "הצג עוד" של ההצצה. כשהגלילה מגיעה למרחק מסך מסוף התוכן, הוא
/// מוסיף מנה בעצמו (פעם אחת לפריים); הלחיצה נשארת למקלדת, לקורא מסך ולתוכן
/// שאינו גולל.
class _ShowMoreButton extends StatefulWidget {
  final int remaining;
  final VoidCallback onShowMore;

  const _ShowMoreButton({required this.remaining, required this.onShowMore});

  @override
  State<_ShowMoreButton> createState() => _ShowMoreButtonState();
}

class _ShowMoreButtonState extends State<_ShowMoreButton> {
  final _buttonFocus = FocusNode();
  ScrollPosition? _position;
  bool _loadScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (identical(position, _position)) return;
    _position?.removeListener(_onScroll);
    _position = position?..addListener(_onScroll);
  }

  void _onScroll() {
    final position = _position!;
    if (_loadScheduled ||
        !position.hasContentDimensions ||
        position.extentAfter >= position.viewportDimension) {
      return;
    }
    _loadScheduled = true;
    final alreadyFocused = _buttonFocus.hasFocus;
    final remaining = widget.remaining;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadScheduled = false;
      if (!mounted ||
          !identical(position, _position) ||
          remaining != widget.remaining) {
        return;
      }
      // Tab גולל אל הכפתור לפני שהפוקוס מוחל. משאירים את הטעינה ל-Enter.
      if (!alreadyFocused && _buttonFocus.hasFocus) return;
      widget.onShowMore();
    });
  }

  @override
  void dispose() {
    _position?.removeListener(_onScroll);
    _buttonFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ActionButton.ghost(
    text: 'הצג עוד (${widget.remaining})',
    focusNode: _buttonFocus,
    onPressed: widget.onShowMore,
  );
}

/// תצוגה מקדימה של קטעי מפרש אחד בפסקה, בריחוף על שמו בתפריט.
///
/// קטע בודד מוצג כמו כל הצצה בקישורים. כמה קטעים נערמים בעמודה גוללת,
/// והחלונית תוחמת את הגובה. כל הקטעים מאותו מפרש, ולכן כפתור המעבר רק בראשון,
/// וכותרת שחוזרת על הקודמת אינה חוזרת (#7729). מה שמוצג הוא גם מה שנבחר ומועתק.
class CommentatorLinksPreview extends StatefulWidget {
  final List<Link> links;

  /// "דווח על יעד הקישור" של כל קטע (#8494); null — בלי כפתור.
  final VoidCallback? Function(Link link)? reportActionForLink;

  final TextDisplayProfile? displayProfile;
  final double? maxFontSize;

  /// נקרא בלחיצה על כותרת הקטע הראשון, אחרי סגירת החלונית.
  final VoidCallback onOpen;

  const CommentatorLinksPreview({
    super.key,
    required this.links,
    required this.onOpen,
    this.displayProfile,
    this.maxFontSize,
    this.reportActionForLink,
  });

  @override
  State<CommentatorLinksPreview> createState() =>
      _CommentatorLinksPreviewState();
}

class _CommentatorLinksPreviewState extends State<CommentatorLinksPreview> {
  int _visibleCount = kCommentatorPreviewInitialCount;

  final _bodies = <Link, ({GlobalKey key, RenderSettings settings})>{};
  AppSelectionAreaState? _selectionArea;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateProtectionScope();
  }

  @override
  void didUpdateWidget(CommentatorLinksPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bodies.removeWhere((link, _) => !widget.links.contains(link));
    _updateProtectionScope();
  }

  void _updateProtectionScope() {
    final area = widget.links.length > 1
        ? AppSelectionArea.maybeOf(context)
        : null;
    if (identical(area, _selectionArea)) return;
    _selectionArea?.removeProtectionScope(this);
    _selectionArea = area?..addProtectionScope(this, _captureProtection);
  }

  Widget _trackBody(Link link, Widget child, RenderSettings settings) {
    final key = _bodies[link]?.key ?? GlobalKey();
    _bodies[link] = (key: key, settings: settings);
    return CommentarySelectionTracker(key: key, child: child);
  }

  AppSelectionProtectionGuard? _captureProtection() {
    final selections = <Link, CommentarySourceSelection>{};
    for (final entry in _bodies.entries) {
      final captured = CommentarySelectionTracker.captureIn(entry.value.key);
      if (captured == null) return null;
      if (captured.selection case final selection?) {
        selections[entry.key] = selection;
      }
    }
    final renderSettings = _bodies[selections.keys.firstOrNull]?.settings;
    if (renderSettings == null) {
      return () async => (protection: BookProtection.none, segmentCount: 0);
    }
    return () => buildCommentaryCopyGuard(
      selections.keys,
      selectionOf: (link) => selections[link],
      renderSettings: renderSettings,
    );
  }

  @override
  void dispose() {
    _selectionArea?.removeProtectionScope(this);
    super.dispose();
  }

  VoidCallback? _reportAction(Link link) {
    final report = widget.reportActionForLink?.call(link);
    if (report == null) return null;
    return () {
      LinkPreviewOverlay.dismiss(window: AppWindowKeys.of(context));
      report();
    };
  }

  Widget _preview(Link link, {Link? previous}) => LinkHoverPreviewContent(
    // הראשון עוטף את אזור הגלילה של כולם, ולכן אינו מוחלף עם הקטע.
    key: previous == null && widget.links.length > 1 ? null : ObjectKey(link),
    link: link,
    previousLink: previous,
    displayProfile: widget.displayProfile,
    maxFontSize: widget.maxFontSize,
    onReportTarget: _reportAction(link),
    trailing: previous == null ? _rest() : null,
    selectionSource: _selectionArea == null
        ? null
        : (
            scope: this,
            wrapBody: (child, settings) => _trackBody(link, child, settings),
          ),
    onOpen: previous != null
        ? null
        : () {
            LinkPreviewOverlay.dismiss(window: AppWindowKeys.of(context));
            widget.onOpen();
          },
  );

  // כותרת הראשון קבועה כמו בקטע בודד; השאר נגללים מתחת לגוף שלו (#8169).
  @override
  Widget build(BuildContext context) => _preview(widget.links.first);

  /// הקטעים שאחרי הראשון וכפתור "הצג עוד"; null — קטע בודד.
  Widget? _rest() {
    final links = widget.links;
    if (links.length == 1) return null;
    final shown = links.take(_visibleCount).toList();
    final remaining = links.length - shown.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, link) in shown.indexed.skip(1)) ...[
          const SizedBox(height: AppTokens.spaceMD),
          _preview(link, previous: shown[index - 1]),
        ],
        if (remaining > 0) ...[
          const SizedBox(height: AppTokens.spaceSM),
          // כל קטע מתיישר בעצמו לפי הריווח של החלונית (#7500); הכפתור כמוהם.
          Padding(
            padding: LinkPreviewOverlay.scrollPaddingOf(context),
            child: _ShowMoreButton(
              remaining: remaining,
              onShowMore: () => setState(
                () => _visibleCount += kCommentatorPreviewStep,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// הצצה להערות הפסקה בריחוף על "הערות" בתפריט המפרשים (#7926): כותרת כמו
/// בהצצת מפרש, ומתחתיה ההערות כפי שהן בחלונית ההערות, באותה הדרגה ("הצג
/// עוד"). ההערות הן מגוף הספר, ולכן ההעתקה מהן כפופה להגנת הספר.
class CommentatorNotesPreview extends StatefulWidget {
  /// ההערות בסדר של חלונית ההערות, עם שורות המקור להגנת ההעתקה.
  final List<BookNoteWithSource> notes;
  final BookProtection protection;
  final TextDisplayProfile? displayProfile;
  final double? maxFontSize;

  /// נקרא בלחיצה על הכותרת, אחרי סגירת החלונית.
  final VoidCallback onOpen;

  const CommentatorNotesPreview({
    super.key,
    required this.notes,
    required this.onOpen,
    this.protection = BookProtection.none,
    this.displayProfile,
    this.maxFontSize,
  });

  @override
  State<CommentatorNotesPreview> createState() =>
      _CommentatorNotesPreviewState();
}

class _CommentatorNotesPreviewState extends State<CommentatorNotesPreview> {
  int _visibleCount = kCommentatorPreviewInitialCount;
  AppSelectionAreaState? _selectionArea;
  final _noteKeys = <int, GlobalKey>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateProtectionScope();
  }

  @override
  void didUpdateWidget(CommentatorNotesPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateProtectionScope();
  }

  void _updateProtectionScope() {
    final area = widget.protection.isProtected
        ? AppSelectionArea.maybeOf(context)
        : null;
    if (identical(area, _selectionArea)) return;
    _selectionArea?.removeProtectionScope(this);
    _selectionArea = area?..addProtectionScope(this, _captureProtection);
  }

  AppSelectionProtectionGuard _captureProtection() {
    final protection = widget.protection;
    final sourceLines = <int>{};
    for (final (index, note) in widget.notes.take(_visibleCount).indexed) {
      final key = _noteKeys[index];
      final capture = key == null
          ? null
          : CommentarySelectionTracker.captureIn(key);
      // כשמעקב הבחירה חסר, סופרים את שורת המקור המוצגת.
      if (capture == null || capture.selection != null) {
        sourceLines.add(note.lineIndex);
      }
    }
    return () async =>
        (protection: protection, segmentCount: sourceLines.length);
  }

  Widget _noteBody(
    BookNoteWithSource note,
    int index,
    RenderSettings settings,
  ) {
    final body = SmartTextWidget(text: note.html, settings: settings);
    if (_selectionArea == null) return body;
    return CommentarySelectionTracker(
      key: _noteKeys.putIfAbsent(index, GlobalKey.new),
      child: body,
    );
  }

  @override
  void dispose() {
    _selectionArea?.removeProtectionScope(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settingsState = context.watch<SettingsBloc>().state;
    final colorScheme = Theme.of(context).colorScheme;
    final fontSize = previewFontSize(settingsState, widget.maxFontSize);
    final scrollPadding = LinkPreviewOverlay.scrollPaddingOf(context);
    final renderSettings = RenderSettings.fromProfile(
      widget.displayProfile ?? commentaryProfileFromLegacyFlags(settingsState),
      fontSize: fontSize,
      fontFamily: settingsState.commentatorsFontFamily,
      fontWeight: settingsState.commentatorsFontBold ? FontWeight.bold : null,
      lineHeight: settingsState.lineHeight,
      justifyText: true,
    );
    final shown = widget.notes.take(_visibleCount).toList();
    final remaining = widget.notes.length - shown.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: scrollPadding,
          child: InkWell(
            onTap: () {
              LinkPreviewOverlay.dismiss(window: AppWindowKeys.of(context));
              widget.onOpen();
            },
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    kNotesCommentatorTitle,
                    style: TextStyle(
                      fontSize: compactPreviewTitleFontSize(fontSize),
                      fontWeight: FontWeight.bold,
                      fontFamily: AppFonts.renderFontFamily(
                        settingsState.commentatorsFontFamily,
                      ),
                      color: colorScheme.primary,
                    ),
                  ),
                ),
                const SizedBox(width: AppTokens.spaceSM),
                Icon(
                  FluentIcons.open_24_regular,
                  size: AppTokens.iconSM,
                  color: colorScheme.primary,
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: scrollPadding,
          child: const Divider(height: AppTokens.spaceMD),
        ),
        Flexible(
          child: SingleChildScrollView(
            primary: false,
            padding: scrollPadding,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, note) in shown.indexed) ...[
                  if (index > 0) const SizedBox(height: AppTokens.spaceSM),
                  _noteBody(note, index, renderSettings),
                ],
                if (remaining > 0) ...[
                  const SizedBox(height: AppTokens.spaceSM),
                  _ShowMoreButton(
                    remaining: remaining,
                    onShowMore: () => setState(
                      () => _visibleCount += kCommentatorPreviewStep,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
