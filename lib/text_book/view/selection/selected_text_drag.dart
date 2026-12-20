import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:bidi/bidi.dart' show CharacterType, getCharacterType;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:super_native_extensions/raw_clipboard.dart';
import 'package:super_native_extensions/raw_drag_drop.dart';

import 'drag_preserving_selection.dart';

export 'drag_preserving_selection.dart'
    show DragPreservingSelectableRegion, DragPreservingSelectionArea;

typedef SelectedTextDragContent = ({
  String plainText,
  String htmlText,
  String fontFamily,
  double fontSize,
});

typedef SelectedTextDragPreparation =
    Future<SelectedTextDragContent?> Function();

/// תוכן גרירה לטקסט שאינו תוכן ספר (הערות, חלונות מידע): הטקסט כפי שהוא,
/// בגופן שבו הוא מוצג.
SelectedTextDragContent plainSelectedTextDragContent(
  BuildContext context,
  String text,
) {
  final style = DefaultTextStyle.of(context).style;
  return (
    plainText: text,
    htmlText: const HtmlEscape(HtmlEscapeMode.element).convert(text),
    fontFamily: style.fontFamily ?? '',
    fontSize: style.fontSize ?? 14,
  );
}

/// Windows CF_HTML: offsets are UTF-8 *byte* positions, not Dart code units.
Uint8List buildWindowsHtmlDragData(String html) {
  const prefix = '<html><body><!--StartFragment-->';
  const suffix = '<!--EndFragment--></body></html>';
  String offset(int value) => value.toString().padLeft(10, '0');
  String header(
    int startHtml,
    int endHtml,
    int startFragment,
    int endFragment,
  ) =>
      'Version:0.9\r\n'
      'StartHTML:${offset(startHtml)}\r\n'
      'EndHTML:${offset(endHtml)}\r\n'
      'StartFragment:${offset(startFragment)}\r\n'
      'EndFragment:${offset(endFragment)}\r\n';

  final startHtml = utf8.encode(header(0, 0, 0, 0)).length;
  final startFragment = startHtml + utf8.encode(prefix).length;
  final endFragment = startFragment + utf8.encode(html).length;
  final endHtml = endFragment + utf8.encode(suffix).length;
  return Uint8List.fromList(
    utf8.encode(
      '${header(startHtml, endHtml, startFragment, endFragment)}$prefix$html$suffix',
    ),
  );
}

/// התמונה שנגררת עם הסמן: הטקסט הנבחר עצמו, כמו בוורד ובדפדפן.
typedef SelectedTextDragPreview = ({ui.Image image, Size size, Offset anchor});

@visibleForTesting
const selectedTextDragPreviewMaxLines = 4;

@visibleForTesting
const selectedTextDragPreviewMaxWidth = 360.0;

const _previewPadding = 6.0;

/// יותר ממה שנכנס ב-4 שורות. בלי הקיצוץ בחירה של ספר שלם נפרסת כולה
/// (שניות) רק כדי לצייר ממנה 4 שורות.
const _previewMaxChars = 1000;

/// כיוון הטקסט הנגרר לפי התו החזק הראשון בו, כמו `dir="auto"` בדפדפן: שם
/// מצויר הגליף הראשון, ושם צריך לעמוד הסמן. [fallback] (כיוון הדף) רק
/// כשאין בטקסט תו בעל כיווניות חזקה.
@visibleForTesting
TextDirection selectedTextDragDirection(
  String text, {
  required TextDirection fallback,
}) {
  for (final rune in text.runes) {
    switch (getCharacterType(rune)) {
      case CharacterType.rtl || CharacterType.al:
        return TextDirection.rtl;
      case CharacterType.ltr:
        return TextDirection.ltr;
      default:
        break;
    }
  }
  return fallback;
}

@visibleForTesting
String selectedTextDragPreviewText(String text) {
  final trimmed = text.trim();
  if (trimmed.length <= _previewMaxChars) return trimmed;
  var end = 0;
  for (final cluster in trimmed.characters) {
    if (end + cluster.length > _previewMaxChars) break;
    end += cluster.length;
  }
  return trimmed.substring(0, end);
}

/// מצייר את הטקסט הנבחר (עד [selectedTextDragPreviewMaxLines] שורות, "…"
/// כשהוא ארוך יותר) על רקע שקוף למחצה, ברזולוציה של המסך. [SelectedTextDragPreview.anchor]
/// הוא המקום של הסמן בתמונה: תחילת השורה הראשונה לפי [textDirection]
/// (בימין בטקסט עברי, בשמאל בטקסט LTR).
@visibleForTesting
Future<SelectedTextDragPreview> buildSelectedTextDragPreview({
  required String text,
  required TextStyle style,
  required Color selectionColor,
  required Color backgroundColor,
  required double devicePixelRatio,
  required TextDirection textDirection,
}) async {
  final shown = selectedTextDragPreviewText(text);
  final painter = TextPainter(
    text: TextSpan(text: shown, style: style),
    maxLines: selectedTextDragPreviewMaxLines,
    ellipsis: '…',
    textDirection: textDirection,
    textWidthBasis: TextWidthBasis.longestLine,
  )..layout(maxWidth: selectedTextDragPreviewMaxWidth - 2 * _previewPadding);
  final size = Size(
    painter.width + 2 * _previewPadding,
    painter.height + 2 * _previewPadding,
  );
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(devicePixelRatio);
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(AppTokens.radius),
    ),
    Paint()..color = backgroundColor,
  );
  const origin = Offset(_previewPadding, _previewPadding);
  final highlight = Paint()..color = selectionColor;
  for (final box in painter.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: shown.length),
  )) {
    canvas.drawRect(box.toRect().shift(origin), highlight);
  }
  painter.paint(canvas, origin);
  final lines = painter.computeLineMetrics();
  final firstLineHeight = lines.isEmpty
      ? painter.preferredLineHeight
      : lines.first.height;
  painter.dispose();
  final picture = recorder.endRecording();
  final ui.Image image;
  try {
    image = await picture.toImage(
      (size.width * devicePixelRatio).ceil(),
      (size.height * devicePixelRatio).ceil(),
    );
  } finally {
    picture.dispose();
  }
  image.devicePixelRatio = devicePixelRatio;
  return (
    image: image,
    size: size,
    anchor: Offset(
      textDirection == TextDirection.rtl
          ? size.width - _previewPadding
          : _previewPadding,
      _previewPadding + firstLineHeight / 2,
    ),
  );
}

/// Platforms where selected reader text can be dragged out to another app.
/// Desktop only: it starts from a primary-button mouse drag. On touch devices
/// a drag starting on a selection would compete with the selection handles.
bool supportsSelectedTextDrag(TargetPlatform platform) =>
    platform == TargetPlatform.windows ||
    platform == TargetPlatform.macOS ||
    platform == TargetPlatform.linux;

/// The native data formats to offer a drop target: plain text and HTML in the
/// platform's own format names. Only Windows needs the CF_HTML envelope.
@visibleForTesting
List<DataRepresentation> buildSelectedTextDragRepresentations({
  required TargetPlatform platform,
  required String plainText,
  required String html,
}) {
  switch (platform) {
    case TargetPlatform.windows:
      return [
        // Windows CF_UNICODETEXT (13), rather than a custom "text/plain" format.
        DataRepresentation.simple(
          format: 'NativeShell_CF_13',
          data: plainText,
        ),
        DataRepresentation.simple(
          format: 'HTML Format',
          data: buildWindowsHtmlDragData(html),
        ),
      ];
    case TargetPlatform.macOS:
    case TargetPlatform.iOS:
      return [
        DataRepresentation.simple(
          format: 'public.utf8-plain-text',
          data: plainText,
        ),
        // The same wrapper super_clipboard adds for Formats.htmlText.
        DataRepresentation.simple(
          format: 'public.html',
          data: "<meta charset='utf-8'>$html",
        ),
      ];
    case TargetPlatform.linux:
    case TargetPlatform.android:
    case TargetPlatform.fuchsia:
      return [
        DataRepresentation.simple(format: 'text/plain', data: plainText),
        DataRepresentation.simple(format: 'text/html', data: html),
      ];
  }
}

/// A native drag is allowed only when it began inside an existing
/// selection, with the primary mouse button held past the motion threshold.
@visibleForTesting
bool shouldStartSelectedTextDrag({
  required bool isSelectedTextHit,
  required bool primaryMouseHeld,
  required double distance,
}) => isSelectedTextHit && primaryMouseHeld && distance >= kTouchSlop;

/// Adds drag-out of selected text to other apps (Word on Windows, any text
/// target on macOS and Linux) without participating in Flutter's gesture arena.
/// A normal first drag still creates/extends a selection; only a second drag
/// beginning on already selected text starts the native OS drag.
class SelectedTextDragRegion extends StatefulWidget {
  const SelectedTextDragRegion({
    super.key,
    required this.selectedText,
    required this.captureContent,
    required this.child,
  }) : _captureAtPointerDown = null;

  /// לגרירה מתצוגה שמנהלת ומציירת את הבחירה בעצמה.
  const SelectedTextDragRegion.customSelection({
    super.key,
    required SelectedTextDragPreparation? Function(PointerDownEvent) capture,
    required this.child,
  }) : _captureAtPointerDown = capture,
       selectedText = _noSelectedText,
       captureContent = _noCaptureContent;

  static String? _noSelectedText() => null;
  static SelectedTextDragPreparation? _noCaptureContent(String _) => null;

  final String? Function() selectedText;
  final SelectedTextDragPreparation? Function(PointerDownEvent)?
  _captureAtPointerDown;

  @visibleForTesting
  SelectedTextDragPreparation? Function(PointerDownEvent)?
  get captureAtPointerDown => _captureAtPointerDown;

  /// Captures source indices, protection and formatting before selection changes.
  /// The returned preparation runs only after the drag threshold is crossed.
  final SelectedTextDragPreparation? Function(String capturedText)
  captureContent;
  final Widget child;

  @override
  State<SelectedTextDragRegion> createState() => _SelectedTextDragRegionState();
}

class _SelectedTextDragRegionState extends State<SelectedTextDragRegion> {
  int? _pointer;
  Offset? _start;
  String? _selectionAtDown;
  SelectedTextDragPreparation? _prepareAtDown;
  bool _dragging = false;
  bool _listeningForKeys = false;
  late final _selection = NativeDragSelectionController(
    onSelectionGesture: _abandonCandidate,
  );
  DragContext? _pendingContext;
  DragSession? _pendingSession;

  void _cancelPendingSession() {
    final session = _pendingSession;
    if (session?.dragStarted == true) return;
    _pendingSession = null;
    if (session != null) _pendingContext?.cancelSession(session);
    _pendingContext = null;
  }

  void _stopListeningForKeys() {
    if (!_listeningForKeys) return;
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    _listeningForKeys = false;
  }

  void _abandonCandidate() {
    _cancelPendingSession();
    _pointer = null;
    _start = null;
    _selectionAtDown = null;
    _prepareAtDown = null;
    _stopListeningForKeys();
  }

  KeyEventResult _onKey(KeyEvent event) {
    if (!_selection.isHolding) return KeyEventResult.ignored;
    if (_selection.isDragging) {
      final pointer = _pointer;
      if (pointer != null &&
          event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        if (_pendingSession?.dragStarted != true) {
          _cancelPendingSession();
          GestureBinding.instance.cancelPointer(pointer);
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    _selection.finish(applyPending: true);
    _abandonCandidate();
    return KeyEventResult.ignored;
  }

  @override
  void deactivate() {
    _selection.finish();
    _abandonCandidate();
    super.deactivate();
  }

  @override
  void dispose() {
    _selection.finish();
    _abandonCandidate();
    super.dispose();
  }

  void _down(PointerDownEvent event) {
    _selection.finish();
    _abandonCandidate();
    if (_dragging ||
        event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryMouseButton) {
      return;
    }
    final capture = widget._captureAtPointerDown;
    final preserveSelection = capture == null && _selection.hasSelectionRegion;
    final keyboard = HardwareKeyboard.instance;
    if (preserveSelection &&
        (keyboard.isShiftPressed ||
            keyboard.isControlPressed ||
            keyboard.isAltPressed ||
            keyboard.isMetaPressed)) {
      return;
    }
    String? selected;
    final SelectedTextDragPreparation? prepare;
    if (capture != null) {
      prepare = capture(event);
    } else {
      selected = widget.selectedText();
      if (selected == null || selected.trim().isEmpty) return;
      if (!_isOnSelection(event.position)) return;
      try {
        prepare = widget.captureContent(selected);
      } catch (error) {
        debugPrint('Selected text drag capture failed: $error');
        return;
      }
    }
    if (prepare == null) return;
    if (preserveSelection) {
      if (!_selection.begin()) return;
      // יש לבטל את הגרירה לפני שקיצור ה־Esc של הקורא מנקה את הבחירה.
      FocusManager.instance.addEarlyKeyEventHandler(_onKey);
      _listeningForKeys = true;
    }
    _prepareAtDown = prepare;
    _pointer = event.pointer;
    _start = event.position;
    _selectionAtDown = selected;
  }

  bool _isOnSelection(Offset position) {
    var hit = false;
    void visit(Element element) {
      if (hit) return;
      final container = element.widget;
      if (container is SelectionContainer) {
        final root = element.findRenderObject();
        if (root is RenderBox) {
          final local = root.globalToLocal(position);
          hit =
              container.delegate?.value.selectionRects.any(
                (rect) => rect.contains(local),
              ) ??
              false;
        }
        // The outer delegate already aggregates its nested selection containers.
        return;
      }
      element.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return hit;
  }

  void _move(PointerMoveEvent event) {
    final start = _start;
    final selected = _selectionAtDown;
    final prepare = _prepareAtDown;
    if (_dragging ||
        _pointer != event.pointer ||
        start == null ||
        prepare == null) {
      return;
    }
    if (!shouldStartSelectedTextDrag(
      isSelectedTextHit: true,
      primaryMouseHeld: event.buttons & kPrimaryMouseButton != 0,
      distance: (event.position - start).distance,
    )) {
      return;
    }
    _start = null;
    _selectionAtDown = null;
    _prepareAtDown = null;
    _dragging = true;
    _selection.markDragging();
    final prepared = Future<SelectedTextDragContent?>.sync(prepare);
    unawaited(
      _startSystemDrag(
        prepared,
        position: event.position,
        pointer: event.pointer,
        fallbackText: selected,
      ),
    );
  }

  void _up(PointerEvent event) {
    if (_pointer != event.pointer) return;
    final preserveSelection =
        _selection.isDragging || event is PointerCancelEvent;
    _abandonCandidate();
    if (!_selection.isHolding) return;
    if (preserveSelection) {
      _selection.finishAfterPointerEvent();
    } else {
      _selection.finish(applyPending: true);
    }
  }

  Future<void> _startSystemDrag(
    Future<SelectedTextDragContent?> prepared, {
    required Offset position,
    required int pointer,
    required String? fallbackText,
  }) async {
    bool isActive() => mounted && _pointer == pointer;
    // לפני ה-await הראשון, כדי לא לקרוא ל-Theme.of(context) אחרי פער אסינכרוני.
    final theme = Theme.of(context);
    final platform = theme.platform;
    final colors = theme.colorScheme;
    final selectionTheme = TextSelectionTheme.of(context);
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final pageDirection = Directionality.of(context);

    DataProviderHandle? handle;
    DragConfiguration? configuration;
    bool started = false;
    try {
      final content = await prepared;
      if (!isActive() || content == null || content.plainText.trim().isEmpty) {
        return;
      }
      final plain = withoutDivineNameJoiners(content.plainText).trimRight();
      final html = CopyUtils.buildStyledHtml(
        htmlText: withoutDivineNameJoiners(content.htmlText),
        fontFamily: content.fontFamily,
        fontSize: content.fontSize,
      );
      handle = await DataProvider(
        representations: buildSelectedTextDragRepresentations(
          platform: platform,
          plainText: plain,
          html: html,
        ),
      ).register();
      if (!isActive()) return;
      final dragContext = await DragContext.instance();
      if (!isActive()) return;
      final previewText = fallbackText ?? plain;
      final preview = await buildSelectedTextDragPreview(
        text: previewText,
        style: TextStyle(
          fontFamily: content.fontFamily.isEmpty ? null : content.fontFamily,
          fontSize: content.fontSize,
          color: colors.onSurface,
        ),
        selectionColor:
            selectionTheme.selectionColor ?? AppThemeData.textSelection(colors),
        backgroundColor: AppSurfaces.dragPreviewBackground(colors),
        devicePixelRatio: devicePixelRatio,
        textDirection: selectedTextDragDirection(
          previewText,
          fallback: pageDirection,
        ),
      );
      if (!isActive()) {
        preview.image.dispose();
        return;
      }
      final snapshot = TargetedWidgetSnapshot(
        WidgetSnapshot.image(preview.image),
        (position - preview.anchor) & preview.size,
      );
      configuration = DragConfiguration(
        items: [
          DragItem(dataProvider: handle, image: snapshot, liftImage: null),
        ],
        allowedOperations: [DropOperation.copy],
      );
      final session = dragContext.newSession(pointer: pointer);
      _pendingContext = dragContext;
      _pendingSession = session;
      session.dragCompleted.addListener(() {
        if (session.dragStarted) _dragging = false;
      });
      if (!mounted) return;
      await dragContext.startDrag(
        buildContext: context,
        session: session,
        configuration: configuration,
        position: position,
        // A single item already has the image needed by the combined path.
        combinedDragImage: snapshot,
      );
      started = session.dragStarted;
      _pendingContext = null;
      _pendingSession = null;
      // Keep receiving release/cancel while preparing and serializing the request.
      if (started) GestureBinding.instance.cancelPointer(pointer);
    } catch (error) {
      debugPrint('Selected text drag failed: $error');
    } finally {
      _cancelPendingSession();
      // הכנה שנכשלה עדיין משאירה את הטווח מוגן עד לשחרור המצביע.
      if (_pointer == pointer && !_selection.isHolding) _pointer = null;
      configuration?.disposeImages();
      if (!started && handle != null) await handle.dispose();
      if (!started || !mounted) _dragging = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    if (kIsWeb || !supportsSelectedTextDrag(platform)) {
      return widget.child;
    }
    final listener = Listener(
      // Some selection regions only contribute translucent hit-test entries.
      // Observe their pointer events without taking over selection gestures.
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: widget.child,
    );
    return platform == TargetPlatform.windows &&
            widget._captureAtPointerDown == null
        ? NativeDragSelectionScope(controller: _selection, child: listener)
        : listener;
  }
}
