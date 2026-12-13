import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:otzaria/theme/readable_ink.dart';

/// גובה השורה של הערה אישית, כמו בהערה בטקסט רגיל בכרטיס.
const double personalNoteLineHeight = 1.5;

/// רווח אחרי כל פסקה (Enter). בלעדיו מעבר Enter נראה כמו גלישת שורה אוטומטית.
const double personalNoteParagraphSpacing = 8;

/// סגנונות Quill של הערה אישית, מקור אחד לעורך, לתצוגה בכרטיס ולתצוגה
/// המקדימה, כדי שההערה תיראה בעריכה כמו אחריה.
///
/// ברירת המחדל של Quill היא שורה 1.15 וללא רווח בין פסקאות, צפופה לטקסט עברי
/// מנוקד. הכותרות וגובה שורה שהמשתמש בחר (`line-height`) נשארים של Quill.
quill.DefaultStyles personalNoteStyles(BuildContext context) {
  final base = quill.DefaultStyles.getInstance(context);
  final paragraph = base.paragraph!;
  final lists = base.lists!;
  return base.merge(
    quill.DefaultStyles(
      paragraph: paragraph.copyWith(
        style: paragraph.style.copyWith(height: personalNoteLineHeight),
        verticalSpacing: const quill.VerticalSpacing(
          0,
          personalNoteParagraphSpacing,
        ),
      ),
      lists: lists.copyWith(
        style: lists.style.copyWith(height: personalNoteLineHeight),
      ),
      quote: base.quote!.copyWith(
        style: base.quote!.style.copyWith(height: personalNoteLineHeight),
      ),
      placeHolder: base.placeHolder!.copyWith(
        style: base.placeHolder!.style.copyWith(height: personalNoteLineHeight),
      ),
    ),
  );
}

/// צבע הרקע של כפתור "הדגשה". צבע תוכן קבוע: נשמר בהערה עצמה, ולכן אינו תלוי
/// בערכת הנושא.
const String personalNoteHighlightBackground = '#fff59d';

/// צבע `#rrggbb` או `#aarrggbb` של Quill, או null כשהערך אינו צבע כזה.
Color? parseNoteColor(Object? value) {
  if (value is! String || !value.startsWith('#')) return null;
  var hex = value.substring(1);
  if (hex.length == 6) hex = 'ff$hex';
  final parsed = int.tryParse(hex, radix: 16);
  return parsed == null ? null : Color(parsed);
}

/// הרקע שמאחורי הערה מוצגת, דרך משטחי Material שקופים.
Color personalNoteSurface(BuildContext context) {
  final theme = Theme.of(context);
  var surface = Colors.transparent;
  context.visitAncestorElements((element) {
    final widget = element.widget;
    if (widget is! Material || widget.type == MaterialType.transparency) {
      return true;
    }
    final color =
        widget.color ??
        (widget.type == MaterialType.card
            ? theme.cardColor
            : theme.canvasColor);
    final painted = theme.useMaterial3
        ? ElevationOverlay.applySurfaceTint(
            color,
            widget.surfaceTintColor,
            widget.elevation,
          )
        : ElevationOverlay.applyOverlay(context, color, widget.elevation);
    surface = Color.alphaBlend(surface, painted);
    return surface.a < 1;
  });
  return Color.alphaBlend(surface, theme.scaffoldBackgroundColor);
}

/// דיו להדגשה שמורכב על המשטח בפועל. בלי הדגשה גלויה נשמר צבע הערכה.
Color? personalNoteHighlightInk(Color? background, Color surface) =>
    background == null || background.a == 0
    ? null
    : readableInkOn(Color.alphaBlend(background, surface));

/// מחיל דיו אוטומטי רק כשאין צבע טקסט מפורש בקטע.
quill.TextSpanBuilder personalNoteSpanBuilder(Color surface) =>
    (context, node, offset, text, style, recognizer) {
      final attributes = node.style.attributes;
      if (attributes[quill.Attribute.color.key]?.value == null) {
        final ink = personalNoteHighlightInk(
          parseNoteColor(attributes[quill.Attribute.background.key]?.value),
          surface,
        );
        if (ink != null) {
          style = (style ?? const TextStyle()).copyWith(color: ink);
        }
      }
      return quill.defaultSpanBuilder(
        context,
        node,
        offset,
        text,
        style,
        recognizer,
      );
    };
