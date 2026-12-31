import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show HitTestTarget;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/book_common/utils/link_anchor_variants.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/widgets/smart_text/raised_markers.dart';
import 'package:otzaria/widgets/smart_text/selection_fill_text.dart';

final RegExp _leadingVisibleChar = RegExp('[^\u2066-\u2069]');

/// שכבת הציור: עוטפת את ווידג'ט הטקסט ומציירת כל סימון מורם מעל המלבן
/// שהגליפים השקופים שלו תופסים בשורה.
class RaisedMarkerOverlay extends SingleChildRenderObjectWidget {
  final List<RaisedMarker> markers;

  /// סגנון הטקסט של הקטע. הסגנון של כל סימון נגזר ממנו לפי
  /// [RaisedMarker.scale] ו-[RaisedMarker.italic], כך שהציור מתלבש בדיוק על
  /// הגליפים השקופים שבשורה.
  final TextStyle baseStyle;

  /// צבע הציור של סימון עם [RaisedMarker.useLinkColor] (אות מפרש).
  /// null — נופל לצבע הטקסט.
  final Color? linkColor;

  /// רקע הציור של אות מפרש פעילה ([RaisedMarker.active]).
  final Color? activeBackground;

  /// צבע האות הפעילה; ברירת המחדל היא onPrimaryContainer.
  final Color? activeForeground;

  /// הגדלת הטקסט שהפסקה שמתחת מציירת בה. בלעדיה האות המורמת נמדדת ומצוירת
  /// בגודל הגולמי, קטנה מהטקסט שלידה ובגובה שגוי.
  final TextScaler textScaler;

  const RaisedMarkerOverlay({
    super.key,
    required this.markers,
    required this.baseStyle,
    this.textScaler = const TextScaler.linear(1),
    this.linkColor,
    this.activeBackground,
    this.activeForeground,
    required super.child,
  });

  /// נקודת הכניסה האחידה לכל תצוגת טקסט: עוטף את [child] בשכבת הסימונים אם
  /// יש כאלה, ומשלים צבע טקסט מהסביבה כש-[baseStyle] בא בלעדיו. כל מסלול
  /// רינדור חדש שמציג טקסט ספר צריך לקרוא לזה — לא לבנות עטיפה משלו.
  ///
  /// [linkColor] ו-[activeBackground] — צבעי אותיות המפרשים; כשאינם מסופקים
  /// נגזרים מצבע קישורי הספר ו-primaryContainer, כמו ב-SmartTextWidget.
  static Widget wrap({
    required BuildContext context,
    required List<RaisedMarker> markers,
    required TextStyle baseStyle,
    required Widget child,
    Color? linkColor,
    Color? activeBackground,
    Color? activeForeground,
  }) {
    if (markers.isEmpty) return child;
    final colorScheme = Theme.of(context).colorScheme;
    final style = baseStyle.color != null
        ? baseStyle
        : baseStyle.copyWith(
            color:
                DefaultTextStyle.of(context).style.color ??
                colorScheme.onSurface,
          );
    return RaisedMarkerOverlay(
      markers: markers,
      baseStyle: style,
      linkColor: linkColor ?? AppSurfaces.readerLink(colorScheme),
      activeBackground: activeBackground ?? colorScheme.primaryContainer,
      activeForeground: activeForeground ?? colorScheme.onPrimaryContainer,
      textScaler: MediaQuery.textScalerOf(context),
      child: child,
    );
  }

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderRaisedMarkerOverlay(
        markers,
        baseStyle,
        linkColor,
        activeBackground,
        activeForeground,
        textScaler,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderRaisedMarkerOverlay renderObject,
  ) {
    renderObject
      ..markers = markers
      ..baseStyle = baseStyle
      ..linkColor = linkColor
      ..activeBackground = activeBackground
      ..activeForeground = activeForeground
      ..textScaler = textScaler;
  }
}

/// מיקום מחושב של סימון אחד — חשוף לצורכי בדיקות.
@immutable
class RaisedMarkerPlacement {
  /// המלבן שהגליפים השקופים תופסים בשורה (בקואורדינטות של השכבה).
  final Rect anchorRect;

  /// המלבן שבו הסימון מצויר בפועל — מורם מעל [anchorRect].
  final Rect paintRect;

  final HitTestTarget? hitTestTarget;

  final RaisedMarker marker;

  /// סגנון הגליף השקוף שבשורה, עם מה שירש מאבות ה-HTML.
  final TextStyle? glyphStyle;

  const RaisedMarkerPlacement({
    required this.anchorRect,
    required this.paintRect,
    this.hitTestTarget,
    required this.marker,
    this.glyphStyle,
  });

  String get text => marker.text;
}

class RenderRaisedMarkerOverlay extends RenderProxyBox {
  RenderRaisedMarkerOverlay(
    this._markers,
    this._baseStyle,
    this._linkColor,
    this._activeBackground,
    this._activeForeground,
    this._textScaler,
  ) : _hasClickableMarkers = _markers.any((marker) => marker.clickable);

  List<RaisedMarker> _markers;
  TextStyle _baseStyle;
  Color? _linkColor;
  Color? _activeBackground;
  Color? _activeForeground;
  TextScaler _textScaler;

  // מחושב פעם אחת: קטע בלי סימונים לחיצים לא משלם דבר על hit-test.
  bool _hasClickableMarkers;

  // TextPainter לכל (טקסט, מטריקות), ממוזג בין פריימים; מתאפס עם שינוי סגנון.
  final Map<(String, TextStyle?), TextPainter> _painters = {};

  // איתור הסימונים תלוי רק בפריסה; המטמון חוסך סריקת טקסט חוזרת בזמן גלילה.
  // המיקומים יחסיים לשכבה, ולכן תזוזתה בלי פריסה אינה מבטלת אותם.
  List<RaisedMarkerPlacement>? _placements;
  List<Object?>? _placementsSignature;

  set markers(List<RaisedMarker> value) {
    if (listEquals(value, _markers)) return;
    _markers = value;
    _hasClickableMarkers = value.any((marker) => marker.clickable);
    _invalidatePlacements();
    markNeedsPaint();
  }

  set baseStyle(TextStyle value) {
    if (value == _baseStyle) return;
    _baseStyle = value;
    _disposePainters();
    _invalidatePlacements();
    markNeedsPaint();
  }

  set textScaler(TextScaler value) {
    if (value == _textScaler) return;
    _textScaler = value;
    _disposePainters();
    _invalidatePlacements();
    markNeedsPaint();
  }

  // צבע משנה רק את הציור, לא את המטריקות — המיקומים נשארים תקפים.
  set linkColor(Color? value) {
    if (value == _linkColor) return;
    _linkColor = value;
    _disposePainters();
    markNeedsPaint();
  }

  set activeBackground(Color? value) {
    if (value == _activeBackground) return;
    _activeBackground = value;
    _disposePainters();
    markNeedsPaint();
  }

  set activeForeground(Color? value) {
    if (value == _activeForeground) return;
    _activeForeground = value;
    _disposePainters();
    markNeedsPaint();
  }

  void _invalidatePlacements() {
    _placements = null;
    _placementsSignature = null;
  }

  @override
  void performLayout() {
    super.performLayout();
    _invalidatePlacements();
  }

  void _disposePainters() {
    for (final painter in _painters.values) {
      painter.dispose();
    }
    _painters.clear();
  }

  @override
  void dispose() {
    _disposePainters();
    super.dispose();
  }

  double _fontSizeOf(RaisedMarker marker) =>
      (_baseStyle.fontSize ?? 18.0) * marker.scale;

  TextPainter _painterFor(RaisedMarker marker, TextStyle? glyph) {
    final key = (
      '${marker.scale}|${marker.italic}|${marker.useLinkColor}'
          '|${marker.variantIndex}|${marker.active}|${marker.text}|${marker.inlineHtml}',
      glyph,
    );
    return _painters.putIfAbsent(key, () {
      var style = _baseStyle.copyWith(
        fontSize: glyph?.fontSize ?? _fontSizeOf(marker),
        fontWeight: glyph?.fontWeight,
        fontVariations: glyph?.fontVariations,
        fontFamily: glyph?.fontFamily,
        fontFamilyFallback: glyph?.fontFamilyFallback,
        fontFeatures: glyph?.fontFeatures,
        letterSpacing: glyph?.letterSpacing,
        wordSpacing: glyph?.wordSpacing,
        locale: glyph?.locale,
        // עוגני קישור מסתירים גם את הקו בגליף; הווריאנט משחזר אותו בהמשך.
        decoration: marker.useLinkColor ? null : glyph?.decoration,
        decorationColor: marker.useLinkColor ? null : glyph?.decorationColor,
        decorationStyle: marker.useLinkColor ? null : glyph?.decorationStyle,
        decorationThickness: marker.useLinkColor
            ? null
            : glyph?.decorationThickness,
        fontStyle: marker.italic
            ? FontStyle.italic
            : glyph?.fontStyle ?? FontStyle.normal,
        height: 1.0,
      );
      // אות מפרש: הווריאנט הטיפוגרפי של המפרש, צבע הקישור, והדגשה עם רקע
      // כשחלונית התצוגה שלה פתוחה — אותו מראה שהיה לגליף לפני שהוסתר.
      final variantIndex = marker.variantIndex;
      if (variantIndex != null) {
        style = applyLinkAnchorVariant(
          kLinkAnchorVariants[variantIndex],
          style,
        );
      }
      if (marker.useLinkColor && _linkColor != null) {
        style = style.copyWith(
          color: linkAnchorVariantColor(
            variantIndex == null ? null : kLinkAnchorVariants[variantIndex],
            _linkColor!,
          ),
        );
      }
      // רק רקע, בלי הדגשה: אות רחבה יותר הייתה פורסת מחדש את השורה.
      if (marker.active && _activeBackground != null) {
        style = style.copyWith(
          backgroundColor: _activeBackground,
          color: _activeForeground ?? style.color,
        );
      }
      final painter = TextPainter(
        text: marker.textSpan(style),
        textDirection: TextDirection.rtl,
        textScaler: _textScaler,
        maxLines: 1,
      );
      painter.layout();
      return painter;
    });
  }

  /// מפנה פגיעה בציור לספאן המקורי; תיבות הפגיעה הגולמיות של Skia עלולות
  /// להיות מוזזות, ואפילו לצאת מגבולות הפסקה לפני שבירה קשיחה.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (child != null && _hasClickableMarkers) {
      for (final placement in _resolvePlacements()) {
        if (!placement.marker.clickable) continue;
        if (!placement.paintRect.contains(position)) continue;
        final target = placement.hitTestTarget;
        if (target == null) continue;
        result
          ..add(HitTestEntry(target))
          ..add(BoxHitTestEntry(this, position));
        return true;
      }
    }
    return super.hitTest(result, position: position);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (child == null || _markers.isEmpty) return;
    for (final placement in _resolvePlacements()) {
      _painterFor(
        placement.marker,
        placement.glyphStyle,
      ).paint(context.canvas, offset + placement.paintRect.topLeft);
    }
  }

  /// מחזיר את המיקומים מהמטמון, ומחשב מחדש רק כשהפריסה בפועל השתנתה.
  ///
  /// [performLayout] מנקה את המטמון, אבל פסקה פנימית יכולה להתפרס מחדש בלי
  /// שהפריסה של השכבה תרוץ (relayout boundary). לכן נבנית כאן חתימה זולה —
  /// זהות הפסקאות, ההיסט, הגודל, ואובייקט הטקסט — והחישוב היקר רץ רק כשהיא
  /// משתנה. הליכה על העץ היא O(צמתים) ולא נוגעת בטקסט עצמו.
  List<RaisedMarkerPlacement> _resolvePlacements() {
    final paragraphs = _collectParagraphs();
    final signature = <Object?>[];
    for (final info in paragraphs) {
      signature
        ..add(info.paragraph)
        ..add(info.offset)
        ..add(info.paragraph.size)
        ..add(info.paragraph.text);
    }

    final cached = _placements;
    if (cached != null && listEquals(_placementsSignature, signature)) {
      return cached;
    }

    final computed = _computePlacements(paragraphs);
    _placements = computed;
    _placementsSignature = signature;
    return computed;
  }

  /// אוסף את כל ה-RenderParagraph-ים שמתחת לשכבה, בסדר המסמך. זול בכוונה —
  /// בלי לגעת בטקסט — כדי שיוכל לרוץ בכל פריים ציור לצורך בדיקת החתימה.
  List<_ParagraphInfo> _collectParagraphs() {
    final paragraphs = <_ParagraphInfo>[];
    void visit(RenderObject object) {
      if (object is RenderParagraph) {
        if (object.attached && object.hasSize) {
          paragraphs.add(
            _ParagraphInfo(
              paragraph: object,
              offset: object.localToGlobal(Offset.zero, ancestor: this),
            ),
          );
        }
        return;
      }
      object.visitChildren(visit);
    }

    visit(child!);
    return paragraphs;
  }

  /// מיקומי כל הסימונים ביחס לפינת השכבה.
  ///
  /// מאחד את הטקסט הגלוי של הפסקאות עם '\n' כמפריד (מונע התאמה שחוצה
  /// פסקאות), מאתר את המופע ה-n של כל סימון באותה ספירת indexOf שביצע
  /// החילוץ, וממפה למלבני הפריסה. אינדקסים של indexOf הם UTF-16 — בדיוק
  /// היחידות ש-getBoxesForSelection מצפה להן.
  List<RaisedMarkerPlacement> _computePlacements(
    List<_ParagraphInfo> paragraphs,
  ) {
    if (paragraphs.isEmpty) return const [];

    final joined = StringBuffer();
    final paragraphStarts = <int>[];
    for (final info in paragraphs) {
      paragraphStarts.add(joined.length);
      joined.write(_plainTextOf(info.paragraph));
      joined.write('\n');
    }
    final joinedText = joined.toString();

    final placements = <RaisedMarkerPlacement>[];
    final located = <String, (int, int)>{};
    for (final marker in _markers) {
      final known = located[marker.text];
      final globalIndex = _nthOccurrence(
        joinedText,
        marker.text,
        marker.occurrence,
        known != null && known.$1 <= marker.occurrence ? known : (0, 0),
      );
      if (globalIndex < 0) continue;
      located[marker.text] = (marker.occurrence, globalIndex);

      // הפסקה שההתאמה בתוכה ('\n' מבטיח שההתאמה לא חוצה פסקאות).
      var paragraphIndex = paragraphStarts.length - 1;
      while (paragraphIndex > 0 &&
          paragraphStarts[paragraphIndex] > globalIndex) {
        paragraphIndex--;
      }
      final info = paragraphs[paragraphIndex];
      final localStart = globalIndex - paragraphStarts[paragraphIndex];

      final boxes = glyphBoxesForSelection(
        info.paragraph,
        TextSelection(
          baseOffset: localStart,
          extentOffset: localStart + marker.text.length,
        ),
      );
      if (boxes.isEmpty) continue;

      final anchorRect = sameLineAnchorRect(boxes)!.shift(info.offset);

      // תו הבידוד שבראש הסימון נמצא מחוץ ל-small של הסוגריים; דוגמים תו גלוי.
      final visible = marker.text.indexOf(_leadingVisibleChar);
      final span = marker.clickable
          ? info.paragraph.text.getSpanForPosition(
              TextPosition(offset: localStart + math.max(visible, 0)),
            )
          : null;
      final glyphStyle = _styleAt(
        info.paragraph.text,
        localStart + math.max(visible, 0),
      );
      final painter = _painterFor(marker, glyphStyle);
      // ציון מפרש בקומה שאינה עילית יושב על קו הבסיס (#4394).
      final variantIndex = marker.variantIndex;
      final raise =
          variantIndex != null && !kLinkAnchorVariants[variantIndex].tier.raised
          ? 0.0
          : _textScaler.scale(painter.text!.style!.fontSize!) *
                kRaisedMarkerRaiseFactor;
      // אותו גופן ואותו גודל: תחתית התיבה ההדוקה מגדירה את קו הבסיס בשניהם, בלי
      // תלות במטריקות ה-ascent של הגופן. הצמדה לראש השכבה מונעת חיתוך.
      final dx = anchorRect.center.dx - painter.width / 2;
      final dy = math.max(
        0.0,
        anchorRect.bottom - _glyphBottomOf(painter, marker) - raise,
      );

      placements.add(
        RaisedMarkerPlacement(
          anchorRect: anchorRect,
          paintRect: Rect.fromLTWH(dx, dy, painter.width, painter.height),
          hitTestTarget: switch (span) {
            final HitTestTarget target => target,
            _ => null,
          },
          marker: marker,
          glyphStyle: glyphStyle,
        ),
      );
    }
    return placements;
  }

  /// הסגנון הממוזג של התו ב-[offset] (יחידות toPlainText; placeholder = תו אחד).
  static TextStyle? _styleAt(InlineSpan root, int offset) {
    var position = 0;
    TextStyle? visit(InlineSpan span, TextStyle inherited) {
      final style = inherited.merge(span.style);
      if (span is! TextSpan) return ++position > offset ? style : null;
      position += span.text?.length ?? 0;
      if (position > offset) return style;
      for (final child in span.children ?? const <InlineSpan>[]) {
        final found = visit(child, style);
        if (found != null) return found;
      }
      return null;
    }

    return visit(root, const TextStyle());
  }

  double _glyphBottomOf(TextPainter painter, RaisedMarker marker) {
    final boxes = painter.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: marker.text.length),
    );
    return boxes.isEmpty ? painter.height : sameLineAnchorRect(boxes)!.bottom;
  }

  /// [known] — (מספר מופע, אינדקס) שכבר אותר, להמשך הסריקה ממנו; (0, 0) — מההתחלה.
  static int _nthOccurrence(
    String text,
    String pattern,
    int n,
    (int, int) known,
  ) {
    if (pattern.isEmpty || n < 1) return -1;
    if (known.$1 == n) return known.$2;
    var from = known.$1 == 0 ? 0 : known.$2 + pattern.length;
    for (var i = known.$1; i < n; i++) {
      final idx = text.indexOf(pattern, from);
      if (idx < 0) return -1;
      if (i == n - 1) return idx;
      from = idx + pattern.length;
    }
    return -1;
  }

  @visibleForTesting
  List<RaisedMarkerPlacement> debugPlacements() => _resolvePlacements();

  @visibleForTesting
  InlineSpan debugPaintedSpan(RaisedMarkerPlacement placement) =>
      _painterFor(placement.marker, placement.glyphStyle).text!;
}

/// מאחד את תיבות הבחירה של סימון אחד למלבן עוגן אחד — רק אלו שבשורה
/// הראשונה, כי סימון שנשבר בין שורות נצמד לחלק שבראשונה.
///
/// "אותה שורה" נקבעת בחפיפה אנכית ולא בהשוואת `top`: תווי בידוד הכיווניות
/// (RLI/PDI) שעוטפים את הסימון חסרים בגופני הקריאה ונופלים לגופן גיבוי גבוה
/// יותר, ולכן התיבה שלהם מתחילה כמה פיקסלים מעל תיבת האותיות באותה שורה.
/// השוואת top הפילה כך את העוגן לתיבת בקרה ברוחב 0.3px, והסימון צויר ממורכז
/// עליה — מוזז כחצי רוחב שמאלה, מעל הרווח והמילה הבאה.
@visibleForTesting
Rect? sameLineAnchorRect(List<TextBox> boxes) {
  if (boxes.isEmpty) return null;
  final first = boxes.first;
  var rect = first.toRect();
  for (final box in boxes.skip(1)) {
    final overlap =
        math.min(first.bottom, box.bottom) - math.max(first.top, box.top);
    final shorter = math.min(first.bottom - first.top, box.bottom - box.top);
    if (overlap <= shorter / 2) break;
    rect = rect.expandToInclude(box.toRect());
  }
  return rect;
}

class _ParagraphInfo {
  final RenderParagraph paragraph;
  final Offset offset;

  _ParagraphInfo({required this.paragraph, required this.offset});
}

/// `toPlainText` בונה את המחרוזת מחדש בכל קריאה בהליכה על עץ הספאנים. הטקסט
/// נגזר מאובייקט הספאן, ולכן ממוזג לפיו — ה-Expando משתחרר עם ה-GC כשהספאן
/// מוחלף בבנייה מחדש.
final Expando<String> _plainTextCache = Expando<String>('raisedMarkerText');

String _plainTextOf(RenderParagraph paragraph) {
  final span = paragraph.text;
  final cached = _plainTextCache[span];
  if (cached != null) return cached;
  final text = span.toPlainText();
  _plainTextCache[span] = text;
  return text;
}
