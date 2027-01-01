import 'package:flutter/material.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/text/partial_book_mark.dart';

/// כותרת הספר בסרגל העליון, אחת לקורא הטקסט ולקורא ה-PDF: שם הספר והמיקום,
/// ומתחתיה [subtitle] כשיש לו מקום. אינה ניתנת לבחירה (#6776, #8235). גובה
/// הסרגל קבוע, ולכן היא גדלה עם הגדלת הטקסט רק עד [AppTopBar.maxTextScale].
class ReaderBookTitle extends StatelessWidget {
  /// הכותרת המלאה: שם הספר, ואחריו המיקום אם יש.
  final String title;

  /// שם הספר כפי שהוא מופיע בתחילת [title].
  final String bookTitle;

  /// שורה שנייה (מחבר או שם מהדורה); null — אין.
  final String? subtitle;

  /// שם הספר והכותרות שמהן מורכבת [title], לקיצור מתחילתה כשאינה נכנסת.
  final List<String>? headings;

  /// "שם, מיקום" ממורכז בכל הרוחב הפנוי, כמו בקורא הטקסט. בלי זה הוא ברוחב
  /// הטקסט, כדי שמספר העמוד ב-PDF יישאר צמוד לכותרת (#4945).
  /// ברוחב הטקסט מפצלים את המיקום רק כשצריך לקצר את שם הספר.
  final bool fillWidth;

  /// מציג סימון "ספר חלקי" לפני שם הספר.
  final bool isPartial;

  const ReaderBookTitle({
    super.key,
    required this.title,
    required this.bookTitle,
    this.subtitle,
    this.headings,
    this.fillWidth = false,
    this.isPartial = false,
  });

  @override
  Widget build(BuildContext context) => AppTopBarTitle(
    child: LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final subtitle = this.subtitle;
        final hasSubtitle = subtitle != null && subtitle.isNotEmpty;
        // line-height מרוסן כדי ששתי השורות ייכנסו בגובה הסרגל הקומפקטי
        // (פונטים עבריים בעלי מטריקות גבוהות גרמו לחריגת RenderFlex).
        final barTitleStyle = AppTopBar.titleStyle(context);
        final titleStyle = fillWidth || hasSubtitle
            ? barTitleStyle.copyWith(height: 1.1)
            : barTitleStyle;
        final authorStyle = AppTopBar.subtitleStyle(
          context,
        ).copyWith(height: 1.1);
        final markWidth = isPartial
            ? PartialBookMark.dimensionsOf(context, titleStyle).size.width
            : 0.0;
        final showsMark = isPartial && constraints.maxWidth > 2 * markWidth;
        final titleWidth = showsMark
            ? constraints.maxWidth - markWidth
            : constraints.maxWidth;
        final painter = TextPainter(
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        );
        void measure(String text) => painter
          ..text = TextSpan(text: text, style: titleStyle)
          ..layout(maxWidth: titleWidth);

        final namePrefix = '$bookTitle, ';
        final location = title.startsWith(namePrefix)
            ? title.substring(namePrefix.length)
            : null;
        var subtitleFits = true;
        final bool titleOverflows;
        var hasSeparateLocation = false;
        String? elided;
        try {
          measure(title);
          titleOverflows = painter.didExceedMaxLines;
          // ב-PDF כותרת שנכנסת נשארת פסקה אחת כדי לשמור על סדר bidi טבעי.
          // פיצול דורש מקום למיקום ולאליפסה (#891).
          if (location != null && (fillWidth || titleOverflows)) {
            measure(location);
            final locationWidth = painter.width;
            measure('…');
            hasSeparateLocation = locationWidth + painter.width <= titleWidth;
          }
          final headings = this.headings;
          if (!hasSeparateLocation &&
              titleOverflows &&
              headings != null &&
              headings.join(', ') == title) {
            elided = startTruncatedTitle(headings, (text) {
              measure(text);
              return !painter.didExceedMaxLines;
            });
          }
          // המחבר נשאר מתחת לכותרת רק כששתי השורות נכנסות בגובה שהסרגל נותן
          // (הוא קבוע, והגדלת הטקסט מגדילה את השורות). בלי מקום הוא נשאר ב-tooltip.
          if (hasSubtitle && constraints.hasBoundedHeight) {
            measure(title);
            final titleHeight = painter.height;
            painter
              ..text = TextSpan(text: subtitle, style: authorStyle)
              ..layout(maxWidth: constraints.maxWidth);
            subtitleFits =
                titleHeight + painter.height <= constraints.maxHeight;
          }
        } finally {
          painter.dispose();
        }

        final mark = PartialBookMark(style: titleStyle, isBeforeName: true);
        final titleWidget = hasSeparateLocation
            ? Row(
                mainAxisSize: fillWidth ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: showsMark
                    ? CrossAxisAlignment.baseline
                    : CrossAxisAlignment.center,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  if (showsMark) mark,
                  Flexible(
                    child: Text(
                      namePrefix,
                      style: titleStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(location!, style: titleStyle, maxLines: 1),
                ],
              )
            : _withMark(
                showsMark ? mark : null,
                Text(
                  elided ?? title,
                  semanticsLabel: elided == null ? null : title,
                  style: titleStyle,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              );
        // אם יש מחבר (או שם מהדורה), מציגים אותו מתחת לכותרת
        final child = hasSubtitle && subtitleFits
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  titleWidget,
                  Text(
                    subtitle,
                    style: authorStyle,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              )
            : titleWidget;

        if (titleOverflows || (hasSubtitle && !subtitleFits)) {
          return Tooltip(
            message: subtitle != null ? '$title\n$subtitle' : title,
            child: child,
          );
        }

        return child;
      },
    ),
  );
}

Widget _withMark(Widget? mark, Widget title) => mark == null
    ? title
    : Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          mark,
          Flexible(child: title),
        ],
      );

/// מקצרת כותרת לפי [headings] (שם הספר והכותרות, מהעליונה לעמוקה) מתחילתה:
/// "…, " ואחריו הסיפא הארוכה ביותר של כותרות שלמות שנכנסת לפי [fits]. כשאין
/// מקום אף ל"…, " ולכותרת העמוקה מוצגת הכותרת העמוקה לבדה (ותיחתך מסופה אם
/// צריך). פחות משתי כותרות — null.
@visibleForTesting
String? startTruncatedTitle(
  List<String> headings,
  bool Function(String text) fits,
) {
  if (headings.length < 2) return null;
  final last = headings.length - 1;
  if (!fits('…, ${headings[last]}')) return headings[last];
  var first = last;
  while (first > 1 && fits('…, ${headings.sublist(first - 1).join(', ')}')) {
    first--;
  }
  return '…, ${headings.sublist(first).join(', ')}';
}
