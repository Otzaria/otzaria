import 'package:otzaria/core/windowing/app_window_keys.dart';

import 'dart:math' as math;

import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart'
    show DomElementExtension;
import 'package:html/dom.dart' as html_dom;
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/text_book/utils/commentary_title_visibility.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/misc/scroll_pixel_snap.dart';
import 'package:otzaria/widgets/smart_text/exact_line_height.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';
import 'package:otzaria/widgets/text/overflow_tooltip_text.dart';

/// פרופיל המפרשים מהמדיניות הגלובלית, עם עקיפת הדגלים הישנים כשסופקו.
///
/// יעדי קישורים הם מפרשים ולכן החרגות התנ"ך אינן חלות עליהם. גשר לקוראים
/// שעדיין מעבירים `removeNikud`/`removePunctuation` במקום פרופיל.
TextDisplayProfile commentaryProfileFromLegacyFlags(
  SettingsState settingsState, {
  bool? removeNikud,
  bool? removePunctuation,
}) {
  return settingsState.textDisplayPolicy
      .resolve(TextDisplaySlot.commentaryDisplay)
      .copyWith(
        nikud: removeNikud == null ? null : visibilityOf(removeNikud),
        punctuation: removePunctuation == null
            ? null
            : visibilityOf(removePunctuation),
      );
}

/// בונה פריט תפריט הקשר עבור קישור בודד בתת-תפריט "קישורים".
///
/// מאחד מימוש שהיה משוכפל בתצוגה המשולבת, בצורת הדף וב-PDF: תווית עם
/// כתובת תצוגה מלאה (נטענת ברקע), פתיחת היעד בלחיצה, וחלונית תצוגה
/// מקדימה צפה עם תוכן הקישור ברפרוף ([AppContextMenuEntry.hoverPreviewBuilder]).
/// [removeNikud]/[removePunctuation] — מסלול תאימות; העדיפו [displayProfile].
/// [onReportTarget] — "דווח על יעד הקישור" בהצצה (#8494); נבנה בידי הקורא,
/// שיודע מהו ספר המקור, וקונטקסט הקורא נשאר חי אחרי סגירת התפריט.
AppContextMenuEntry buildLinkContextMenuEntry({
  required Link link,
  required VoidCallback onTap,
  VoidCallback? onReportTarget,
  TextDisplayProfile? displayProfile,
  bool? removeNikud,
  bool? removePunctuation,
  double? maxFontSize,
  String labelPrefix = '',
  IconData? icon,
}) {
  final fallbackLabel = '$labelPrefix${link.fallbackDisplayReference}';
  var resolvedLabel = fallbackLabel;
  final labelFuture = link.displayReference.then(
    (ref) => resolvedLabel = '$labelPrefix$ref',
  )..ignore();
  return AppContextMenuEntry(
    label: fallbackLabel,
    labelWidget: FutureBuilder<String>(
      future: labelFuture,
      builder: (_, _) => Text(
        resolvedLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
    labelFuture: labelFuture,
    icon: icon,
    onTap: onTap,
    hoverPreviewBuilder: (context) => LinkHoverPreviewContent(
      link: link,
      onOpen: () {
        LinkPreviewOverlay.dismiss(window: AppWindowKeys.of(context));
        onTap();
      },
      onReportTarget: onReportTarget == null
          ? null
          : () {
              LinkPreviewOverlay.dismiss(window: AppWindowKeys.of(context));
              onReportTarget();
            },
      displayProfile: displayProfile,
      removeNikud: removeNikud,
      removePunctuation: removePunctuation,
      maxFontSize: maxFontSize,
    ),
  );
}

/// גודל הגופן של חלונית תצוגה מקדימה: גודל המפרשים, אך לא גדול מ-[maxFontSize]
/// (גודל הטקסט שעליו נפתחה), כדי שהחלונית לא תסתיר יותר מהטקסט עצמו.
double previewFontSize(SettingsState settingsState, double? maxFontSize) =>
    maxFontSize == null
    ? settingsState.commentatorsFontSize
    : math.min(settingsState.commentatorsFontSize, maxFontSize);

/// גודל הכותרת (שם הספר והמקום) בחלונית, גם בתפריט: ×0.85 מגודל התוכן, כמו
/// כותרת מפרש (DESIGN_SYSTEM §2.4.2), כך שהיא גדלה עם גודל הקריאה. התקרה 14
/// (titleSmall, כותרת כרטיס) כדי שהכותרת לא תתחרה בתוכן בגדלים גדולים, והרצפה
/// 11 (labelSmall, הגודל הקודם) כדי שלא תקטן ממנו.
double compactPreviewTitleFontSize(double contentFontSize) =>
    (contentFontSize * 0.85).clamp(11.0, 14.0);

/// כותרת של חלונית תצוגה מקדימה, אחת לכולן: קישור, מפרש, הערות הספר והערה
/// אישית (#8191).
class PreviewPanelTitle extends StatelessWidget {
  final String title;

  /// גודל התוכן שמתחת לכותרת; ראה [compactPreviewTitleFontSize].
  final double contentFontSize;

  /// שורה אחת ואייקון קטן, לחלונית קופצת קטנה.
  final bool compact;

  /// כשמסופק — הכותרת לחיצה, ולצידה אייקון פתיחה.
  final VoidCallback? onOpen;

  const PreviewPanelTitle({
    super.key,
    required this.title,
    required this.contentFontSize,
    this.compact = false,
    this.onOpen,
  });

  static double iconSize({required bool compact}) =>
      compact ? AppTokens.iconXS : AppTokens.iconSM;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final style = TextStyle(
      fontSize: compactPreviewTitleFontSize(contentFontSize),
      fontWeight: FontWeight.bold,
      fontFamily: AppFonts.renderFontFamily(
        context.select<SettingsBloc, String>(
          (bloc) => bloc.state.commentatorsFontFamily,
        ),
      ),
      color: color,
    );
    final text = compact
        ? Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          )
        : OverflowTooltipText(text: title, maxLines: 2, style: style);
    if (onOpen == null) return text;
    return InkWell(
      onTap: onOpen,
      child: Row(
        children: [
          Expanded(child: text),
          const SizedBox(width: AppTokens.spaceSM),
          Icon(
            FluentIcons.open_24_regular,
            size: iconSize(compact: compact),
            color: color,
          ),
        ],
      ),
    );
  }
}

// שורת כותרת לבדה נשארת בלי attributes, במסלול המהיר של SmartTextWidget.
final _headingLineBreak = RegExp(r'<br><h[1-6][\s>]|</h[1-6]><br>');

/// מצמצם רווחי כותרת בתוכן קישור; עיצוב פריסה מפורש נשאר בבלוק.
String _inlineHeadingLines(String html) {
  if (!_headingLineBreak.hasMatch(html)) return html;
  final fragment = html_parser.parseFragment(html, generateSpans: true);
  final headings = fragment.querySelectorAll('h1,h2,h3,h4,h5,h6');
  if (!headings.any(
    (heading) =>
        heading.previousElementSibling?.localName == 'br' ||
        heading.nextElementSibling?.localName == 'br',
  )) {
    return html;
  }
  // כתיבה מחדש של HTML מפענחת ישויות לפני סינון הניקוד; עורכים רק את המקור.
  headings.sort(
    (a, b) => a.sourceSpan!.start.offset.compareTo(b.sourceSpan!.start.offset),
  );
  final result = StringBuffer();
  var cursor = 0;
  for (final heading in headings) {
    final style = heading.attributeValueSpans!['style'];
    final emptyStyle = style == null ? heading.attributeSpans!['style'] : null;
    final offset =
        style?.start.offset ??
        emptyStyle?.start.offset ??
        heading.sourceSpan!.start.offset + 3;
    // כותרת שחולקת שורה עם טקסט נשארת בלוק, כמו בספר. לפני ה-style הקיים,
    // כדי שערך מפורש בו יגבר.
    final declaration = _canInlineHeading(heading)
        ? 'display:inline'
        : 'margin:0';
    result
      ..write(html.substring(cursor, offset))
      ..write(style == null ? ' style="$declaration"' : '$declaration;');
    cursor = emptyStyle?.end.offset ?? offset;
  }
  return (result..write(html.substring(cursor))).toString();
}

bool _canInlineHeading(html_dom.Element heading) {
  // inline מבטל יישור, מידות ועיצוב בלוק; רק סגנונות טקסט בטוחים כאן.
  if (heading.attributes.containsKey('align') ||
      heading.attributes.containsKey('dir') ||
      heading.styles.any((style) {
        final property = style.property;
        return property != 'color' &&
            !property.startsWith('font-') &&
            !property.startsWith('text-decoration') &&
            !{'line-height', 'white-space', 'text-shadow'}.contains(property);
      })) {
    return false;
  }

  final siblings = heading.parentNode!.nodes;
  final index = siblings.indexOf(heading);
  bool isLineEdge(int i) {
    if (i < 0 || i >= siblings.length) return true;
    final node = siblings[i];
    return node is html_dom.Element && node.localName == 'br';
  }

  return isLineEdge(index - 1) && isLineEdge(index + 1);
}

/// תוכן חלונית התצוגה המקדימה של קישור — כותרת (כתובת היעד) ותוכן הקטע,
/// מעוצב לפי הגדרות תצוגת המפרשים (גופן, ניקוד, טעמים).
class LinkHoverPreviewContent extends StatefulWidget {
  final Link link;

  /// מגביל את גובה התוכן למספר שורות; תוכן ארוך נגלל בתוך אותו שטח.
  final int? maxContentLines;

  /// כותרת זעירה ומרווחים צמודים — לחלונית קופצת קטנה (עוגן-מילה).
  final bool compact;

  /// כשמסופק — הכותרת הופכת ללחיצה (מעבר ליעד) ומופיע לצידה אייקון פתיחה.
  final VoidCallback? onOpen;

  /// כשמסופק — כפתור "דווח על יעד הקישור" בשורת הכותרת, כמו בתפריטי הקישורים
  /// (#7631). [LinkPreviewOverlay.show] סוגר את החלונית לפני פתיחת הדיווח.
  final VoidCallback? onReportTarget;

  /// פרופיל תצוגת המפרשים של הכרטיסייה שממנה נפתחה החלונית. כשמסופק — גובר
  /// על ההגדרות הגלובליות, כדי שהתצוגה המקדימה תשקף את מה שהמשתמש רואה בטאב.
  final TextDisplayProfile? displayProfile;

  /// מסלול תאימות לדגלים הישנים; ראה [commentaryProfileFromLegacyFlags].
  final bool? removeNikud;
  final bool? removePunctuation;

  /// גודל הטקסט שעליו נפתחה החלונית; ראה [previewFontSize].
  final double? maxFontSize;

  /// עטיפת הגוף לצורך מדידת בחירה בתחומה של הגנת העתקה משותפת.
  final ({Object scope, Widget Function(Widget, RenderSettings) wrapBody})?
  selectionSource;

  /// הקטע שמעליו ברצף קטעים; כותרת זהה לשלו אינה חוזרת (#7729, כמו #4616).
  final Link? previousLink;

  /// נגלל מתחת לגוף, והכותרת נשארת קבועה מעל שניהם (#8169).
  final Widget? trailing;

  const LinkHoverPreviewContent({
    super.key,
    required this.link,
    this.maxContentLines,
    this.compact = false,
    this.onOpen,
    this.onReportTarget,
    this.displayProfile,
    this.removeNikud,
    this.removePunctuation,
    this.maxFontSize,
    this.selectionSource,
    this.previousLink,
    this.trailing,
  });

  @override
  State<LinkHoverPreviewContent> createState() =>
      _LinkHoverPreviewContentState();
}

class _LinkHoverPreviewContentState extends State<LinkHoverPreviewContent> {
  AppSelectionAreaState? _selectionArea;
  late Future<BookProtection> Function() _protection;

  void _registerProtection(AppSelectionAreaState? area) {
    _selectionArea?.removeProtectionSource(_protection);
    final link = widget.link;
    _protection = () => BookProtectionRepository.instance.forLink(link);
    _selectionArea = area
      ?..addProtectionSource(_protection, scope: widget.selectionSource?.scope);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final area = AppSelectionArea.maybeOf(context);
    if (!identical(area, _selectionArea)) _registerProtection(area);
  }

  /// האם הכותרת חוזרת על כותרת [LinkHoverPreviewContent.previousLink];
  /// `null` — אין קטע קודם.
  Future<bool>? _repeatsPrevious;

  void _updateRepeatsPrevious() {
    final previous = widget.previousLink;
    _repeatsPrevious = previous == null
        ? null
        : Future.wait([previous.displayReference, link.displayReference]).then(
            (titles) => commentaryTitleRepeatsPrevious(
              displayTitle: titles[1],
              previousLink: previous,
              previousDisplayTitle: titles[0],
            ),
          );
  }

  @override
  void initState() {
    super.initState();
    _updateRepeatsPrevious();
  }

  @override
  void didUpdateWidget(LinkHoverPreviewContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.link, widget.link) ||
        !identical(oldWidget.previousLink, widget.previousLink)) {
      _updateRepeatsPrevious();
    }
    if (!identical(oldWidget.link, widget.link) ||
        oldWidget.selectionSource?.scope != widget.selectionSource?.scope) {
      _registerProtection(_selectionArea);
    }
  }

  @override
  void dispose() {
    _selectionArea?.removeProtectionSource(_protection);
    super.dispose();
  }

  Link get link => widget.link;
  int? get maxContentLines => widget.maxContentLines;
  bool get compact => widget.compact;
  VoidCallback? get onOpen => widget.onOpen;

  TextDisplayProfile _profileFor(SettingsState settingsState) =>
      widget.displayProfile ??
      commentaryProfileFromLegacyFlags(
        settingsState,
        removeNikud: widget.removeNikud,
        removePunctuation: widget.removePunctuation,
      );

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, settingsState) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final textTheme = theme.textTheme;
        final profile = _profileFor(settingsState);
        final fontSize = previewFontSize(settingsState, widget.maxFontSize);
        // בחלונית של LinkPreviewOverlay הריווח בצד הפס עובר לכאן: אזורי
        // הגלילה מחילים אותו בתוכם, כדי שהפס ישב בשולי החלונית, ושאר החלקים
        // מקבלים אותו מבחוץ, כדי שיתיישרו עם הטקסט (#7500).
        final scrollPadding = LinkPreviewOverlay.scrollPaddingOf(context);
        Widget padded(Widget child) =>
            Padding(padding: scrollPadding, child: child);
        final title = FutureBuilder<String>(
          future: link.displayReference,
          builder: (context, snapshot) {
            var title = snapshot.data ?? link.fallbackDisplayReference;
            if (profile.replaceHolyNames) {
              title = utils.replaceHolyNames(
                title,
                style: profile.holyNameStyle,
              );
            }
            final opener = PreviewPanelTitle(
              title: title,
              contentFontSize: fontSize,
              compact: compact,
              onOpen: onOpen,
            );
            final onReportTarget = widget.onReportTarget;
            if (onReportTarget == null) return opener;
            return Row(
              children: [
                Expanded(child: opener),
                const SizedBox(width: AppTokens.spaceXS),
                AppIconButton(
                  icon: const Icon(FluentIcons.error_circle_24_regular),
                  tooltip: context.settingsText('דווח על יעד הקישור'),
                  size: AppIconButtonSize.small,
                  extent:
                      PreviewPanelTitle.iconSize(compact: compact) +
                      AppTokens.spaceSM,
                  foregroundColor: colorScheme.onSurfaceVariant,
                  onPressed: onReportTarget,
                ),
              ],
            );
          },
        );
        final repeatsPrevious = _repeatsPrevious;
        // כותרת שחוזרת על הקודמת מוסתרת יחד עם הקו שמתחתיה.
        Widget unlessRepeated(Widget child) => repeatsPrevious == null
            ? child
            : FutureBuilder<bool>(
                future: repeatsPrevious,
                // עד שהכתובות נטענות משווים את החלופיות, כדי שלא תהבהב כותרת.
                initialData: commentaryTitleRepeatsPrevious(
                  displayTitle: link.fallbackDisplayReference,
                  previousLink: widget.previousLink,
                  previousDisplayTitle: null,
                ),
                builder: (context, repeats) =>
                    repeats.data ?? false ? const SizedBox.shrink() : child,
              );
        final shownTitle = unlessRepeated(title);
        return LayoutBuilder(
          builder: (context, constraints) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (constraints.hasBoundedHeight && maxContentLines == null)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight / 2,
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    padding: scrollPadding,
                    child: shownTitle,
                  ),
                )
              else
                padded(shownTitle),
              unlessRepeated(
                padded(
                  Divider(
                    height: compact ? AppTokens.spaceSM : AppTokens.spaceMD,
                  ),
                ),
              ),
              _flexibleBody(
                child: FutureBuilder<String>(
                  future: link.content,
                  builder: (context, snapshot) {
                    // הודעות ממשק בתוך אזור התוכן: textTheme, לא גודל הקריאה.
                    if (snapshot.hasError) {
                      return padded(
                        Text(
                          'שגיאה בטעינת התוכן',
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.error,
                          ),
                        ),
                      );
                    }
                    if (!snapshot.hasData) {
                      final placeholderHeight = maxContentLines != null
                          ? fontSize *
                                settingsState.lineHeight *
                                maxContentLines!
                          : 72.0;
                      return padded(
                        SizedBox(
                          height: placeholderHeight,
                          child: const Center(
                            child: LoadingIndicator.inline(),
                          ),
                        ),
                      );
                    }

                    // ה-HTML הגולמי עובר ל-SmartTextWidget כדי שגוף ההערות המוטמעות
                    // יוסר ומעברי השורה יישמרו; הטקסט הנקי משמש רק לבדיקת תוכן ריק.
                    final rawContent = snapshot.data!;
                    final cleanContent =
                        TextRendererService.stripHtml(
                              stripInlineNotes(rawContent),
                            )
                            .replaceAll('&nbsp;', ' ')
                            .replaceAll(RegExp(r'[^\S\r\n]+'), ' ')
                            .trim();
                    if (cleanContent.isEmpty) {
                      return padded(
                        Text(
                          'אין תוכן זמין',
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      );
                    }

                    final renderSettings = RenderSettings.fromProfile(
                      profile,
                      fontSize: fontSize,
                      fontFamily: settingsState.commentatorsFontFamily,
                      fontWeight: settingsState.commentatorsFontBold
                          ? FontWeight.bold
                          : null,
                      lineHeight: settingsState.lineHeight,
                      justifyText: true,
                    );
                    final text = SmartTextWidget(
                      text: _inlineHeadingLines(rawContent),
                      settings: renderSettings,
                    );
                    final content =
                        widget.selectionSource?.wrapBody(
                          text,
                          renderSettings,
                        ) ??
                        text;
                    if (widget.trailing != null) return padded(content);
                    if (maxContentLines == null) {
                      return SingleChildScrollView(
                        primary: false,
                        padding: scrollPadding,
                        child: ScrollPixelSnap(child: content),
                      );
                    }
                    final lineHeight = settingsState.lineHeight;
                    // גובה השורה כמו בתוכן, שיורש את סגנון ברירת המחדל.
                    final measureStyle = DefaultTextStyle.of(context).style
                        .merge(
                          TextStyle(
                            fontSize: fontSize,
                            fontFamily: AppFonts.renderFontFamily(
                              settingsState.commentatorsFontFamily,
                            ),
                            height: lineHeight,
                            fontWeight: settingsState.commentatorsFontBold
                                ? FontWeight.bold
                                : null,
                          ),
                        );
                    final measureSpan = TextSpan(style: measureStyle);
                    final painter = TextPainter(
                      text: measureSpan,
                      strutStyle: exactLineHeightStrut(
                        measureStyle,
                        measureSpan,
                      ),
                      textDirection: TextDirection.rtl,
                      textScaler: MediaQuery.textScalerOf(context),
                    );
                    // הפריסה מעגלת כל שורה לפיקסל שלם, ולכן החיתוך נמדד בשורה
                    // הפרוסה ולא ב-fontSize×height.
                    final maxHeight =
                        painter.preferredLineHeight * maxContentLines!;
                    painter.dispose();

                    return ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxHeight),
                      child: SingleChildScrollView(
                        primary: false,
                        padding: scrollPadding,
                        child: ScrollPixelSnap(child: content),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// הגוף, ומתחתיו [LinkHoverPreviewContent.trailing] באותו אזור גלילה.
  Widget _flexibleBody({required Widget child}) {
    final trailing = widget.trailing;
    return Flexible(
      child: trailing == null
          ? child
          : SingleChildScrollView(
              primary: false,
              child: ScrollPixelSnap(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [child, trailing],
                ),
              ),
            ),
    );
  }
}
