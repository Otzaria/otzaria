import 'package:flutter/material.dart';
import 'package:otzaria/book_common/selection/commentary_copy_guard.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

/// כמה קטעים נבנים בפתיחת ההצצה, וכמה נוספים בכל לחיצה על "הצג עוד".
/// מפרש יכול להיות מקושר למאות קטעים באותה פסקה; בנייתם יחד בריחוף אחד
/// תקפיא את הממשק, לכן הרשימה נבנית בהדרגה וגוללת בתוך החלונית.
const int kCommentatorPreviewInitialCount = 3;
const int kCommentatorPreviewStep = 5;

/// תצוגה מקדימה של קטעי מפרש אחד בפסקה, בריחוף על שמו בתפריט.
///
/// קטע בודד מוצג כמו כל הצצה בקישורים. כמה קטעים נערמים בעמודה גוללת,
/// והחלונית תוחמת את הגובה. כל הקטעים מאותו מפרש, ולכן כפתור המעבר רק בראשון,
/// וכותרת שחוזרת על הקודמת אינה חוזרת (#7729). מה שמוצג הוא גם מה שנבחר ומועתק.
class CommentatorLinksPreview extends StatefulWidget {
  final List<Link> links;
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

  Widget _preview(Link link, {Link? previous}) => LinkHoverPreviewContent(
    key: ObjectKey(link),
    link: link,
    previousLink: previous,
    displayProfile: widget.displayProfile,
    maxFontSize: widget.maxFontSize,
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

  @override
  Widget build(BuildContext context) {
    final links = widget.links;
    if (links.length == 1) return _preview(links.single);
    final shown = links.take(_visibleCount).toList();
    final remaining = links.length - shown.length;
    return SingleChildScrollView(
      primary: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, link) in shown.indexed) ...[
            if (index > 0) const SizedBox(height: AppTokens.spaceLG),
            _preview(link, previous: index > 0 ? shown[index - 1] : null),
          ],
          if (remaining > 0) ...[
            const SizedBox(height: AppTokens.spaceSM),
            // כל קטע מתיישר בעצמו לפי הריווח של החלונית (#7500); הכפתור כמוהם.
            Padding(
              padding: LinkPreviewOverlay.scrollPaddingOf(context),
              child: ActionButton.ghost(
                text: 'הצג עוד ($remaining)',
                onPressed: () => setState(
                  () => _visibleCount += kCommentatorPreviewStep,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
