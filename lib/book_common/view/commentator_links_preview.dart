import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

/// כמה קטעים נבנים בפתיחת ההצצה, וכמה נוספים בכל לחיצה על "הצג עוד".
/// מפרש יכול להיות מקושר למאות קטעים באותה פסקה; בנייתם יחד בריחוף אחד
/// תקפיא את הממשק, לכן הרשימה נבנית בהדרגה וגוללת בתוך החלונית.
const int kCommentatorPreviewInitialCount = 3;
const int kCommentatorPreviewStep = 5;

/// תצוגה מקדימה של קטעי מפרש אחד בפסקה, בריחוף על שמו בתפריט.
///
/// קטע בודד מוצג כמו כל הצצה בקישורים. כמה קטעים נערמים בעמודה גוללת עם
/// כותרת לכל קטע, והחלונית תוחמת את הגובה. מה שמוצג הוא גם מה שנבחר ומועתק.
class CommentatorLinksPreview extends StatefulWidget {
  final List<Link> links;
  final TextDisplayProfile? displayProfile;
  final double? maxFontSize;

  /// נקרא בלחיצה על כותרת קטע, אחרי סגירת החלונית.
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

  Widget _preview(Link link) => LinkHoverPreviewContent(
    key: ObjectKey(link),
    link: link,
    displayProfile: widget.displayProfile,
    maxFontSize: widget.maxFontSize,
    onOpen: () {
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
            _preview(link),
          ],
          if (remaining > 0) ...[
            const SizedBox(height: AppTokens.spaceSM),
            ActionButton.ghost(
              text: 'הצג עוד ($remaining)',
              onPressed: () => setState(
                () => _visibleCount += kCommentatorPreviewStep,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
