import 'dart:async';

import 'package:otzaria/theme/app_tokens.dart';

import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:intl/intl.dart' show Bidi;
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/widgets/text/rtl_hard_break_workaround.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';

/// שדה קלט עם ניווט, בחירה ותפריט הקשר מותאמים ל-RTL.
class RtlTextField extends StatefulWidget {
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final InputDecoration? decoration;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final GestureTapCallback? onTap;

  /// מפעיל את [onTap] גם בלחיצות רצופות, כמו [TextField.onTapAlwaysCalled].
  final bool onTapAlwaysCalled;
  final bool autofocus;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final int? maxLines;
  final int? minLines;
  final bool enabled;
  final TextStyle? style;
  final TextAlign textAlign;
  final TextAlignVertical? textAlignVertical;
  final List<TextInputFormatter>? inputFormatters;
  final bool obscureText;
  final Color? cursorColor;
  final ScrollController? scrollController;

  /// ממלא את הגובה הזמין. מחייב `maxLines: null` ו-`minLines: null`.
  final bool expands;

  const RtlTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.decoration,
    this.onChanged,
    this.onSubmitted,
    this.onTap,
    this.onTapAlwaysCalled = false,
    this.autofocus = false,
    this.keyboardType,
    this.textInputAction,
    this.maxLines = 1,
    this.minLines,
    this.enabled = true,
    this.style,
    this.textAlign = TextAlign.start,
    this.textAlignVertical,
    this.inputFormatters,
    this.obscureText = false,
    this.cursorColor,
    this.scrollController,
    this.expands = false,
  });

  @override
  State<RtlTextField> createState() => _RtlTextFieldState();
}

class _RtlTextFieldState extends State<RtlTextField> {
  /// חצי-מחזור הבהוב (תואם ל-_kCursorBlinkHalfPeriod של Flutter).
  static const Duration _blinkHalfPeriod = Duration(milliseconds: 500);

  /// משך ההבהוב מאז הפעולה האחרונה; אחריו הסמן נשאר גלוי עד לפעולה הבאה.
  static const Duration _blinkTimeout = Duration(seconds: 8);

  late TextEditingController _effectiveController;
  late FocusNode _effectiveFocusNode;

  // שדה רב-שורתי: ה-TextField מקבל עותק עם \r\n (rtl_hard_break_workaround),
  // ו-_effectiveController נשאר עם \n בלבד — זה מה שהאפליקציה רואה.
  _HardBreakController? _rawController;
  final _expandMapper = HardBreakValueMapper(expand: true);
  final _collapseMapper = HardBreakValueMapper(expand: false);
  int _rawSyncDepth = 0;
  late String _lastChangedText;

  bool get _hardBreakWorkaroundActive => _rawController != null;

  /// ה-controller שבאמת מוזן ל-TextField (ושאליו מתייחסים ניווט/בחירה
  /// פנימיים) — הגולמי כשהעוקף פעיל, אחרת ה-controller הרגיל.
  TextEditingController get _boundController =>
      _rawController ?? _effectiveController;

  Timer? _blinkTimer;
  int _blinkTicks = 0;
  bool _cursorVisible = true;

  @override
  void initState() {
    super.initState();

    _effectiveController = widget.controller ?? TextEditingController();
    // FocusNode פנימי דרוש לניהול ההבהוב לפי מצב הפוקוס
    _effectiveFocusNode = widget.focusNode ?? FocusNode();

    _setUpHardBreakWorkaround();
    _boundController.addListener(_restartCursorBlink);
    _effectiveFocusNode.addListener(_handleFocusChange);

    final focusNode = _effectiveFocusNode;
    final alreadyFocused = focusNode.hasPrimaryFocus;
    if (alreadyFocused || _usesAndroidAutofocus) {
      // פתיחת מקלדת לשדה שכבר בפוקוס לא צריכה להחזיר פוקוס שאבד.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(_effectiveFocusNode, focusNode)) return;
        if (!alreadyFocused || focusNode.hasPrimaryFocus) {
          _editable?.requestKeyboard();
        }
      });
    }
  }

  EditableTextState? get _editable =>
      _effectiveFocusNode.context?.findAncestorStateOfType<EditableTextState>();

  @override
  void didUpdateWidget(RtlTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // עדכון controller ו/או מעבר חד-שורתי↔רב-שורתי: בונים מחדש את העוקף
    // (הגולמי תלוי ב-controller הנוכחי וב-maxLines).
    final controllerChanged = widget.controller != oldWidget.controller;
    final multilineChanged =
        (widget.maxLines != 1) != (oldWidget.maxLines != 1);
    if (controllerChanged || multilineChanged) {
      _boundController.removeListener(_restartCursorBlink);
      _tearDownHardBreakWorkaround();
      if (controllerChanged) {
        if (oldWidget.controller == null) _effectiveController.dispose();
        _effectiveController = widget.controller ?? TextEditingController();
      }
      _setUpHardBreakWorkaround();
      _boundController.addListener(_restartCursorBlink);
    }
    // עדכון focusNode אם השתנה
    if (widget.focusNode != oldWidget.focusNode) {
      _effectiveFocusNode.removeListener(_handleFocusChange);
      if (oldWidget.focusNode == null) {
        _effectiveFocusNode.dispose();
      }
      _effectiveFocusNode = widget.focusNode ?? FocusNode();
      _effectiveFocusNode.addListener(_handleFocusChange);
    }
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _boundController.removeListener(_restartCursorBlink);
    _tearDownHardBreakWorkaround();
    _effectiveFocusNode.removeListener(_handleFocusChange);
    // נקה controller/focusNode רק אם יצרנו אותם
    if (widget.controller == null) {
      _effectiveController.dispose();
    }
    if (widget.focusNode == null) {
      _effectiveFocusNode.dispose();
    }
    super.dispose();
  }

  void _setUpHardBreakWorkaround() {
    _lastChangedText = _effectiveController.text;
    if (widget.maxLines == 1) return;
    // לא משנים כאן את ה-controller של הקורא: זה רץ בזמן build, ומאזינים שלו
    // היו מופעלים באמצע הבנייה. \r שכבר היה בטקסט ינוקה בפעולה הראשונה בשדה.
    _rawController = _HardBreakController(
      _effectiveController,
      _expandMapper.map(_effectiveController.value),
      _collapseMapper,
    );
    _rawController!.addListener(_syncCleanFromRawLive);
    _effectiveController.addListener(_syncRawFromCleanExternally);
  }

  /// מסיר את עוקף באג-הסמן ומשחרר את ה-controller הגולמי.
  void _tearDownHardBreakWorkaround() {
    if (!_hardBreakWorkaroundActive) return;
    _rawController!.removeListener(_syncCleanFromRawLive);
    _effectiveController.removeListener(_syncRawFromCleanExternally);
    _rawController!.dispose();
    _rawController = null;
  }

  /// מסנכרן גם תזוזת סמן בלבד: יש קוראים שקוראים את controller.selection
  /// ישירות, ו-onChanged מופעל רק כשהטקסט השתנה.
  void _syncCleanFromRawLive() {
    final mapped = _collapseMapper.map(
      _rawController!.stored,
      matchingText: _effectiveController.text,
    );
    // ערך שהוחזר מהיסטוריית הביטול נושא את הערך הנקי שלו, עם המטא-נתונים.
    final restored = _rawController!.restoredClean;
    final clean = restored != null && restored.text == mapped.text
        ? restored.copyWith(
            selection: mapped.selection,
            composing: mapped.composing,
          )
        : mapped;
    _rawSyncDepth++;
    try {
      if (_effectiveController.value != clean) {
        _effectiveController.value = clean;
      }
    } finally {
      _rawSyncDepth--;
    }
  }

  void _handleRawOnChanged(String rawText) {
    final text = _effectiveController.text;
    if (text == _lastChangedText) return;
    _lastChangedText = text;
    widget.onChanged?.call(text);
  }

  void _handleRawOnSubmitted(String rawText) {
    widget.onSubmitted?.call(_effectiveController.text);
  }

  void _syncRawFromCleanExternally() {
    // השוואת הערכים מאפשרת למאזין חיצוני לתקן עריכה בלי לאבד את התיקון.
    if (_effectiveController.value ==
        _collapseMapper.map(
          _rawController!.value,
          matchingText: _effectiveController.text,
        )) {
      return;
    }
    final clean = _effectiveController.value;
    // כתיבה חיצונית משנה את נקודת הייחוס של onChanged, אך תיקון מאזין
    // במהלך קלט משתמש עדיין חייב להימסר פעם אחת עם הטקסט הסופי.
    if (_rawSyncDepth == 0) _lastChangedText = clean.text;
    final raw = clean.composing.isValid && !clean.composing.isCollapsed
        ? clean
        : _expandMapper.map(clean, matchingText: _rawController!.text);
    if (_rawController!.value != raw) _rawController!.value = raw;
  }

  void _copySelection(
    CopySelectionTextIntent intent, {
    bool fromToolbar = false,
  }) {
    final value = _effectiveController.value;
    final selection = value.selection;
    if (!widget.enabled ||
        widget.obscureText ||
        !selection.isValid ||
        selection.isCollapsed) {
      return;
    }
    unawaited(
      Clipboard.setData(ClipboardData(text: selection.textInside(value.text)))
          .catchError((Object error, StackTrace stackTrace) {
            FlutterError.reportError(
              FlutterErrorDetails(
                exception: error,
                stack: stackTrace,
                context: ErrorDescription('בעת העתקת טקסט'),
              ),
            );
          }),
    );
    final editable = _editable;
    if (editable == null) return;
    final raw = _boundController.value;
    if (intent.collapseSelection) {
      editable.userUpdateTextEditingValue(
        raw.replaced(raw.selection, ''),
        intent.cause,
      );
    } else if (fromToolbar) {
      editable.bringIntoView(raw.selection.extent);
      if (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.fuchsia) {
        editable.userUpdateTextEditingValue(
          raw.copyWith(
            selection: TextSelection.collapsed(offset: raw.selection.end),
            composing: TextRange.empty,
          ),
          SelectionChangedCause.toolbar,
        );
      }
    }
    if (fromToolbar || intent.cause == SelectionChangedCause.toolbar) {
      editable.hideToolbar(false);
    }
    editable.clipboardStatus.update();
  }

  // ניהול הבהוב הסמן: ההבהוב המובנה מנוטרל (debugDeterministicCursor, ראו
  // main.dart) ומוחלף בהחלפת cursorColor — מתאפס בכל פעולה ונעצר אחרי timeout.

  void _handleFocusChange() {
    if (_effectiveFocusNode.hasFocus) {
      _restartCursorBlink();
    } else {
      _stopCursorBlink();
    }
  }

  /// מציג את הסמן מיידית ומתחיל מחזור הבהוב חדש.
  void _restartCursorBlink() {
    if (!_effectiveFocusNode.hasFocus) return;
    _blinkTimer?.cancel();
    _blinkTicks = 0;
    _setCursorVisible(true);
    _blinkTimer = Timer.periodic(_blinkHalfPeriod, _onBlinkTick);
  }

  void _stopCursorBlink() {
    _blinkTimer?.cancel();
    _blinkTimer = null;
    _setCursorVisible(false);
  }

  void _onBlinkTick(Timer timer) {
    _blinkTicks++;
    if (_blinkHalfPeriod * _blinkTicks >= _blinkTimeout) {
      timer.cancel();
      _blinkTimer = null;
      _setCursorVisible(true); // ההבהוב מסתיים, אבל הסמן נשאר גלוי בפוקוס
      return;
    }
    _setCursorVisible(!_cursorVisible);
  }

  void _setCursorVisible(bool visible) {
    if (visible == _cursorVisible) return;
    setState(() => _cursorVisible = visible);
  }

  bool get _usesAndroidAutofocus =>
      widget.autofocus &&
      widget.focusNode != null &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  PointerDeviceKind? _lastPointerKind;
  int? _tapPointer;
  Offset? _tapDownPosition;
  final _verticalCaret = _DefaultVerticalCaretAction();

  @override
  Widget build(BuildContext context) {
    final bool isRtl = Directionality.of(context) == TextDirection.rtl;

    // באנדרואיד, לא משתמשים ב-autofocus ישירות אלא דרך requestFocus ב-initState
    final shouldUseAutofocus = widget.autofocus && !_usesAndroidAutofocus;

    Widget textField = TextField(
      controller: _boundController,
      scrollController: widget.scrollController,
      expands: widget.expands,
      focusNode: _effectiveFocusNode,
      decoration: widget.decoration,
      contextMenuBuilder: (context, editableTextState) {
        // לחיצה ימנית פותחת את התפריט מה-Listener; במגע Flutter מבקש כאן את
        // התפריט שלו אחרי לחיצה ארוכה, ובמקומו נפתח שלנו.
        if (_lastPointerKind
            case PointerDeviceKind.touch ||
                PointerDeviceKind.stylus ||
                PointerDeviceKind.invertedStylus) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            editableTextState.hideToolbar(false);
            _showContextMenu(
              this.context,
              editableTextState.contextMenuAnchors.primaryAnchor,
              // תפריט שלוקח פוקוס מוחק את ידיות הבחירה, והמקלדת נסגרת ונפתחת.
              requestFocus: false,
            );
          });
        }
        return const SizedBox.shrink();
      },
      // ה-callbacks של TextField מקבלים טקסט עם \r\n; בשדה רב-שורתי
      // onChanged מקבל את הטקסט הנקי אחרי סנכרון ה-controller.
      onChanged: _hardBreakWorkaroundActive
          ? _handleRawOnChanged
          : widget.onChanged,
      onSubmitted: _hardBreakWorkaroundActive
          ? _handleRawOnSubmitted
          : widget.onSubmitted,
      onTapAlwaysCalled: widget.onTapAlwaysCalled,
      // קודם תיקון הסמן בשורת RTL, ואחריו ה-callback של הקורא (גם בשדה LTR).
      onTap: isRtl || widget.onTap != null
          ? () {
              if (isRtl) _snapTapPastLineEdge();
              widget.onTap?.call();
            }
          : null,
      autofocus: shouldUseAutofocus,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      maxLines: widget.maxLines,
      minLines: widget.minLines,
      enabled: widget.enabled,
      style: widget.style,
      textAlign: widget.textAlign,
      textAlignVertical: widget.textAlignVertical,
      inputFormatters: _hardBreakWorkaroundActive
          ? ((widget.inputFormatters?.isNotEmpty ?? false)
                ? [CleanSpaceFormatterAdapter(widget.inputFormatters!)]
                : const [HardBreakInputFormatter()])
          : widget.inputFormatters,
      obscureText: widget.obscureText,
      cursorWidth: 1.0, // דק יותר מברירת המחדל (2.0)
      // שקוף רק בשלב ה"כבוי" של ההבהוב (ראו ניהול ההבהוב למעלה)
      cursorColor: _cursorVisible ? widget.cursorColor : Colors.transparent,
      // ברירת המחדל max מציירת בטקסט RTL רב-שורתי כל בחירה עד הקצה השמאלי.
      selectionWidthStyle: ui.BoxWidthStyle.tight,
    );

    // SelectionArea מעל השדה קורס בחץ למעלה/למטה (#5868); עוקפים אותו.
    // TODO(flutter/flutter#196172): להסיר כשהתיקון ייכלל ב-Flutter.
    textField = Actions(
      actions: {ExtendSelectionVerticallyToAdjacentLineIntent: _verticalCaret},
      child: textField,
    );

    // עטיפה בתיקון חיצים אם RTL
    // שימוש ב-CallbackShortcuts כדי להבטיח קדימות על פני ה-TextField
    if (isRtl) {
      // רמת מילה: Ctrl ב-Windows/Linux, Alt ב-macOS/iOS — תואם למיפוי
      // הפלטפורמה של Flutter (ב-Windows/Linux Alt+חץ שמור לקפיצת שורה).
      final wordByAlt = usesAltForWordNavigation();
      textField = CallbackShortcuts(
        bindings: {
          // חיצים רגילים (ללא Shift)
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _handleArrowKey(isVisualRight: false, extendSelection: false),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _handleArrowKey(isVisualRight: true, extendSelection: false),

          // Shift+חיצים (בחירה ברמת תו)
          const SingleActivator(
            LogicalKeyboardKey.arrowLeft,
            shift: true,
          ): () =>
              _handleArrowKey(isVisualRight: false, extendSelection: true),
          const SingleActivator(
            LogicalKeyboardKey.arrowRight,
            shift: true,
          ): () =>
              _handleArrowKey(isVisualRight: true, extendSelection: true),

          // Ctrl/Alt+חיצים (הזזת סמן ברמת מילה)
          SingleActivator(
            LogicalKeyboardKey.arrowLeft,
            control: !wordByAlt,
            alt: wordByAlt,
          ): () => _handleArrowKey(
            isVisualRight: false,
            extendSelection: false,
            byWord: true,
          ),
          SingleActivator(
            LogicalKeyboardKey.arrowRight,
            control: !wordByAlt,
            alt: wordByAlt,
          ): () => _handleArrowKey(
            isVisualRight: true,
            extendSelection: false,
            byWord: true,
          ),

          // Ctrl/Alt+Shift+חיצים (בחירה ברמת מילה)
          SingleActivator(
            LogicalKeyboardKey.arrowLeft,
            shift: true,
            control: !wordByAlt,
            alt: wordByAlt,
          ): () => _handleArrowKey(
            isVisualRight: false,
            extendSelection: true,
            byWord: true,
          ),
          SingleActivator(
            LogicalKeyboardKey.arrowRight,
            shift: true,
            control: !wordByAlt,
            alt: wordByAlt,
          ): () => _handleArrowKey(
            isVisualRight: true,
            extendSelection: true,
            byWord: true,
          ),
        },
        child: textField,
      );
    }

    if (_hardBreakWorkaroundActive) {
      textField = Actions(
        actions: {
          CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
            onInvoke: (intent) {
              _copySelection(intent);
              return null;
            },
          ),
        },
        child: textField,
      );
    }

    if (_hardBreakWorkaroundActive) {
      // נגישות מפעילה copySelection ישירות; המיזוג נותן קדימות לפעולות הנקיות.
      textField = AnimatedBuilder(
        animation: Listenable.merge([_boundController, _effectiveFocusNode]),
        child: textField,
        builder: (context, child) {
          final value = _boundController.value;
          final canCopy =
              _effectiveFocusNode.hasFocus &&
              widget.enabled &&
              !widget.obscureText &&
              value.selection.isValid &&
              !value.selection.isCollapsed;
          return MergeSemantics(
            child: Semantics(
              onCopy: canCopy
                  ? () => _copySelection(
                      CopySelectionTextIntent.copy,
                      fromToolbar: true,
                    )
                  : null,
              onCut: canCopy
                  ? () => _copySelection(
                      const CopySelectionTextIntent.cut(
                        SelectionChangedCause.toolbar,
                      ),
                    )
                  : null,
              child: child,
            ),
          );
        },
      );
    }

    // עטיפה בטיפול בתפריט הקשר
    return Listener(
      onPointerDown: (event) {
        _lastPointerKind = event.kind;
        if (isRtl && _tapPointer == null && event.buttons == kPrimaryButton) {
          _tapPointer = event.pointer;
          _tapDownPosition = HardwareKeyboard.instance.isShiftPressed
              ? null
              : event.position;
        }
        if (event.buttons == 2) {
          _showContextMenu(context, event.position);
        }
      },
      onPointerUp: (event) {
        if (event.pointer == _tapPointer) _tapPointer = null;
      },
      onPointerCancel: (event) {
        if (event.pointer == _tapPointer) {
          _tapPointer = null;
          _tapDownPosition = null;
        }
      },
      child: textField,
    );
  }

  /// מטפל בלחיצת חץ ב-RTL לפי הסדר החזותי של מיקומי הסמן: החץ חוצה את
  /// הגרפמה שלידו בצד החץ, גם בגבול בין קטע עברי ללטיני (issue #3445).
  void _handleArrowKey({
    required bool isVisualRight,
    required bool extendSelection,
    bool byWord = false,
  }) {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    final editable = _editable;
    final selection = _boundController.selection;
    if (focusContext == null || editable == null || !selection.isValid) return;
    final render = editable.renderEditable;

    final TextPosition target;
    if (!extendSelection && !byWord && !selection.isCollapsed) {
      // כמו ב-Flutter: חץ בלי Shift מכווץ את הבחירה, כאן לקצה שבכיוון החץ.
      final start = TextPosition(offset: selection.start);
      final end = TextPosition(
        offset: selection.end,
        affinity: TextAffinity.upstream,
      );
      final s = _caretPoint(render, start);
      final e = _caretPoint(render, end);
      final toEnd = (e.dy - s.dy).abs() > 0.5
          ? !isVisualRight
          : (e.dx < s.dx) != isVisualRight;
      target = toEnd ? end : start;
    } else {
      // ה-affinity השמור, לא זה של extent: בבחירה פתוחה extent נצמד תמיד
      // לטקסט הנבחר, ובגבול בין קטעים זה מיקום חזותי אחר.
      final caret = TextPosition(
        offset: selection.extentOffset,
        affinity: selection.affinity,
      );
      var position = caret;
      final boundary = byWord ? render.wordBoundaries.moveByWordBoundary : null;
      while (true) {
        final step = _crossAdjacentText(
          render,
          position,
          isVisualRight,
          boundary: boundary,
        );
        if (step != null) {
          if (step.useNativeWord) {
            // במילה LTR שנגלשת נשמרת פעולת המילה המקורית.
            final index =
                (selection.affinity == TextAffinity.downstream
                        ? selection.extentOffset
                        : selection.extentOffset - 1)
                    .clamp(0, _boundController.text.length - 1);
            final direction = render
                .getBoxesForSelection(
                  TextSelection(baseOffset: index, extentOffset: index + 1),
                )
                .firstOrNull
                ?.direction;
            Actions.invoke(
              focusContext,
              ExtendSelectionToNextWordBoundaryIntent(
                forward: direction == TextDirection.ltr
                    ? isVisualRight
                    : !isVisualRight,
                collapseSelection: !extendSelection,
              ),
            );
            return;
          }
          position = step.position;
        } else {
          final edge = _adjacentLineEdge(render, position, isVisualRight);
          if (edge == null) break;
          final crossedHardBreak = TextSelection(
            baseOffset: position.offset,
            extentOffset: edge.offset,
          ).textInside(_boundController.text).contains('\n');
          position = edge;
          if (byWord && !crossedHardBreak) continue;
        }
        // בבחירה פתוחה Flutter מתעלם משינוי affinity בלבד, גם בגלישת שורה.
        if (!extendSelection || position.offset != caret.offset) break;
      }
      target = position;
    }
    // כמו בתנועה הלוגית: downstream, אלא אם הוא מצויר במקום אחר (גבול קטעים).
    final downstream = TextPosition(offset: target.offset);
    final position =
        (_caretPoint(render, downstream) - _caretPoint(render, target))
                .distance <
            0.5
        ? downstream
        : target;

    Actions.invoke(
      focusContext,
      UpdateSelectionIntent(
        editable.textEditingValue,
        extendSelection
            ? TextSelection(
                baseOffset: selection.baseOffset,
                extentOffset: position.offset,
                affinity: position.affinity,
              )
            : TextSelection.fromPosition(position),
        SelectionChangedCause.keyboard,
      ),
    );
  }

  /// חוצה גרפמה סמוכה, או מתקדם עד [boundary] כשהטווח בעל כיוון אחיד.
  /// null בקצה השורה.
  ({TextPosition position, bool useNativeWord})? _crossAdjacentText(
    RenderEditable render,
    TextPosition caret,
    bool toRight, {
    TextBoundary? boundary,
  }) {
    final text = _boundController.text;
    final from = _caretPoint(render, caret);
    // נקודה בתוך הגרפמה הסמוכה; המיקום שחוזר צמוד לאחד מקצותיה.
    final hit = render.getPositionForPoint(
      render.localToGlobal(
        Offset(
          toRight ? from.dx + render.cursorWidth + 1.5 : from.dx - 1.5,
          from.dy,
        ),
      ),
    );
    final chars = CharacterBoundary(text);
    final after =
        hit.affinity == TextAffinity.downstream && hit.offset < text.length;
    if (!after && hit.offset == 0) return null;
    final grapheme = chars.getTextBoundaryAt(
      after ? hit.offset : hit.offset - 1,
    );
    final box = render
        .getBoxesForSelection(
          TextSelection(baseOffset: grapheme.start, extentOffset: grapheme.end),
        )
        .firstOrNull;
    if (box == null) return null;
    // הקצה השמאלי של גרפמה LTR הוא תחילתה, ושל RTL — סופה.
    final position = (box.direction == TextDirection.ltr) != toRight
        ? TextPosition(offset: grapheme.start)
        : TextPosition(offset: grapheme.end, affinity: TextAffinity.upstream);
    final moved = _caretPoint(render, position) - from;
    if (moved.dy.abs() > 0.5) return null;
    if (toRight ? moved.dx <= 0.5 : moved.dx >= -0.5) return null;
    if (boundary == null) return (position: position, useNativeWord: false);

    final forward = position.offset == grapheme.end;
    final leading = boundary.getLeadingTextBoundaryAt(grapheme.end - 1) ?? 0;
    final trailing =
        boundary.getTrailingTextBoundaryAt(grapheme.start) ?? text.length;
    // במילה LTR נגלשת, הגבול הלוגי עשוי להיות בשורה הפוכה לכיוון החץ.
    if (box.direction == TextDirection.ltr &&
        render.getLineAtOffset(TextPosition(offset: leading)).start !=
            render
                .getLineAtOffset(
                  TextPosition(
                    offset: trailing,
                    affinity: TextAffinity.upstream,
                  ),
                )
                .start) {
      return (position: position, useNativeWord: true);
    }
    final limit = forward ? trailing : leading;
    final mixedWord = render
        .getBoxesForSelection(
          TextSelection(
            baseOffset: forward ? grapheme.start : limit,
            extentOffset: forward ? limit : grapheme.end,
          ),
        )
        .any((part) => part.direction != box.direction);
    // פעולת המילה המובנית לוגית ולכן במילה מעורבת (מספר ליד אות, "5%") היא
    // מקפיצה את הסמן לצד ההפוך; צועדים גרפמה אחת (issue #7129).
    if (mixedWord) return (position: position, useNativeWord: false);

    final offset = forward
        ? chars.getLeadingTextBoundaryAt(limit)!
        : chars.getTrailingTextBoundaryAt(limit - 1)!;
    return (
      position: TextPosition(
        offset: offset,
        affinity: forward ? TextAffinity.upstream : TextAffinity.downstream,
      ),
      useNativeWord: false,
    );
  }

  /// בקצה השורה החץ עובר לשורה הסמוכה בסדר הקריאה (שמאלה = הבאה), אל הקצה
  /// שממנו ממשיכים לקרוא. null כשאין שורה כזו.
  TextPosition? _adjacentLineEdge(
    RenderEditable render,
    TextPosition caret,
    bool toRight,
  ) {
    final text = _boundController.text;
    final chars = CharacterBoundary(text);
    final from = _caretPoint(render, caret);
    final lineHeight = render.preferredLineHeight;
    final hit = render.getPositionForPoint(
      render.localToGlobal(
        from.translate(0, toRight ? -lineHeight : lineHeight),
      ),
    );
    // בעוקף שבירת השורה המיקום עשוי ליפול בין \r ל-\n — חוזרים לתחילת הגרפמה.
    final edge = TextPosition(
      offset: chars.getLeadingTextBoundaryAt(hit.offset)!,
      affinity: hit.affinity,
    );
    if ((_caretPoint(render, edge).dy - from.dy).abs() < 0.5) return null;
    // בשורה האחרונה הריקה getLineAtOffset מחזיר את השורה שלפניה.
    if (edge.offset == text.length && text.endsWith('\n')) {
      return edge;
    }
    // בוחרים תיבה קיצונית בשאילתה אחת; נקודה מחוץ לטקסט אינה אמינה.
    final line = render.getLineAtOffset(edge);
    // מדלגים על גרפמת השבירה לפני בחירת התיבה החזותית.
    final lineEnd = chars.getLeadingTextBoundaryAt(line.end)!;
    final contentEnd =
        lineEnd > line.start && text.codeUnitAt(lineEnd - 1) == 10
        ? chars.getLeadingTextBoundaryAt(lineEnd - 1)!
        : lineEnd;
    ui.TextBox? outer;
    for (final box in render.getBoxesForSelection(
      TextSelection(baseOffset: line.start, extentOffset: contentEnd),
    )) {
      if (box.left == box.right) continue;
      if (outer == null ||
          (toRight ? box.left < outer.left : box.right > outer.right)) {
        outer = box;
      }
    }
    if (outer == null) return edge;
    final inset = ((outer.right - outer.left) / 2).clamp(0.0, 0.1);
    final edgeHit = render.getPositionForPoint(
      render.localToGlobal(
        Offset(
          toRight ? outer.left + inset : outer.right - inset,
          (outer.top + outer.bottom) / 2,
        ),
      ),
    );
    final after =
        edgeHit.affinity == TextAffinity.downstream &&
        edgeHit.offset < text.length;
    if (!after && edgeHit.offset == 0) return edge;
    final grapheme = chars.getTextBoundaryAt(
      after ? edgeHit.offset : edgeHit.offset - 1,
    );
    final forward = (outer.direction == TextDirection.ltr) != toRight;
    return TextPosition(
      offset: forward ? grapheme.end : grapheme.start,
      affinity: forward ? TextAffinity.upstream : TextAffinity.downstream,
    );
  }

  /// לחיצה מעבר לקצה של שורת RTL: המנוע מחזיר את קצה מילת ה-LTR שבקצה, ולכן
  /// הסמן עובר לקצה הלוגי של השורה (משמאל — סופה, מימין — תחילתה).
  void _snapTapPastLineEdge() {
    final point = _tapDownPosition;
    _tapDownPosition = null;
    if (!mounted || point == null) return;
    final editable = _editable;
    final controller = _boundController;
    final selection = controller.selection;
    final text = controller.text;
    if (editable == null ||
        !selection.isValid ||
        !selection.isCollapsed ||
        selection.end > text.length) {
      return;
    }
    final render = editable.renderEditable;
    var position = selection.extent;
    // אחרי LF, פגיעת upstream בשולי השורה שייכת לשורה שלפני השבר.
    if (position.affinity == TextAffinity.upstream &&
        position.offset > 0 &&
        text.codeUnitAt(position.offset - 1) == 10) {
      position = TextPosition(
        offset: snapOffsetOutOfCrlf(text, position.offset - 1),
      );
    }
    final line = render.getLineAtOffset(position);
    // לפני פריסה של ערך חדש השורה לא ידועה.
    if (!line.isValid || line.end > text.length) return;
    var end = line.end;
    while (end > line.start &&
        (text.codeUnitAt(end - 1) == 10 || text.codeUnitAt(end - 1) == 13)) {
      end--;
    }
    final boxes = render.getBoxesForSelection(
      TextSelection(baseOffset: line.start, extentOffset: end),
    );
    final tap = render.globalToLocal(point);
    // רק כשהלחיצה בגובה השורה של הסמן: אחרי שבירת שורה המנוע עשוי להחזיר
    // מיקום בשורה הבאה.
    if (!boxes.any((box) => box.direction == TextDirection.rtl) ||
        !boxes.any((box) => tap.dy >= box.top && tap.dy <= box.bottom)) {
      return;
    }
    final x = tap.dx;
    final TextSelection target;
    if (boxes.every((box) => x < box.left)) {
      // בגלישה רכה upstream משאיר את הסמן בסוף השורה ולא בתחילת הבאה.
      final wraps =
          end < text.length &&
          !TextLayoutMetrics.isLineTerminator(text.codeUnitAt(end));
      target = TextSelection.collapsed(
        offset: end,
        affinity: wraps ? TextAffinity.upstream : TextAffinity.downstream,
      );
    } else if (boxes.every((box) => x > box.right)) {
      target = TextSelection.collapsed(offset: line.start);
    } else {
      return;
    }
    // גם תיבות של פיסוק לטיני עשויות לקבל כיוון RTL.
    if (target != selection &&
        Bidi.hasAnyRtl(text.substring(line.start, end))) {
      controller.selection = target;
    }
  }

  /// מרכז הסמן ב-[position] בקואורדינטות של [render], כולל הגלילה.
  Offset _caretPoint(RenderEditable render, TextPosition position) => render
      .getEndpointsForSelection(TextSelection.fromPosition(position))
      .first
      .point
      .translate(0, -render.preferredLineHeight / 2);

  void _showContextMenu(
    BuildContext context,
    Offset position, {
    bool requestFocus = true,
  }) {
    final controller = _effectiveController;
    final selection = controller.selection;
    final textAtMenuOpen = controller.text;
    final hasSelection = selection.isValid && !selection.isCollapsed;

    final RenderBox overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox;

    List<PopupMenuEntry<String>> menuItems = [];

    if (hasSelection) {
      menuItems.addAll([
        _buildMenuItem(context, 'cut', 'גזור', FluentIcons.cut_24_regular),
        _buildMenuItem(context, 'copy', 'העתק', FluentIcons.copy_24_regular),
      ]);
    }

    menuItems.add(
      _buildMenuItem(
        context,
        'paste',
        'הדבק',
        FluentIcons.clipboard_paste_24_regular,
      ),
    );

    if (controller.text.isNotEmpty) {
      menuItems.addAll([
        const PopupMenuDivider(height: 8),
        _buildMenuItem(
          context,
          'selectAll',
          'בחר הכל',
          FluentIcons.select_all_on_24_regular,
        ),
      ]);
    }

    showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        position & const Size(40, 40),
        Offset.zero & overlay.size,
      ),
      items: menuItems,
      requestFocus: requestFocus,
      shape: RoundedRectangleBorder(borderRadius: AppTokens.borderRadiusAll),
      color: Theme.of(context).colorScheme.surface,
    ).then((value) async {
      if (value == null) return;

      // שימוש ב-selection שנלכדה בפתיחת התפריט: לחיצה ימנית בלי פוקוס
      // מכווצת אותה אסינכרונית ברקע (secondary tap המובנה של Flutter).
      final currentText = controller.text;
      final currentSelection = currentText == textAtMenuOpen
          ? selection
          : controller.selection;
      if (!currentSelection.isValid ||
          currentSelection.end > currentText.length) {
        return;
      }

      void replaceSelection(String replacement) {
        if (!mounted ||
            controller != _effectiveController ||
            controller.text != currentText) {
          return;
        }
        if (controller.selection != currentSelection) {
          controller.selection = currentSelection;
        }
        controller.value = TextEditingValue(
          text: currentText.replaceRange(
            currentSelection.start,
            currentSelection.end,
            replacement,
          ),
          selection: TextSelection.collapsed(
            offset: currentSelection.start + replacement.length,
          ),
        );
        widget.onChanged?.call(controller.text);
      }

      switch (value) {
        case 'cut':
          final selectedText = currentText.substring(
            currentSelection.start,
            currentSelection.end,
          );
          await Clipboard.setData(ClipboardData(text: selectedText));
          replaceSelection('');
          break;
        case 'copy':
          final selectedText = currentText.substring(
            currentSelection.start,
            currentSelection.end,
          );
          await Clipboard.setData(ClipboardData(text: selectedText));
          break;
        case 'paste':
          final data = await Clipboard.getData('text/plain');
          if (!mounted || controller != _effectiveController) return;
          if (data?.text != null) {
            // טקסט שהועתק מ-Notepad/Word מגיע עם \r\n אמיתי; מנקים לפני
            // שהוא נכנס ל-controller ה"נקי" (ראו rtl_hard_break_workaround.dart).
            final pasted = _hardBreakWorkaroundActive
                ? collapseHardBreaks(data!.text!)
                : data!.text!;
            replaceSelection(pasted);
          }
          break;
        case 'selectAll':
          controller.selection = TextSelection(
            baseOffset: 0,
            extentOffset: currentText.length,
          );
          break;
      }
    });
  }

  PopupMenuItem<String> _buildMenuItem(
    BuildContext context,
    String value,
    String label,
    IconData icon,
  ) {
    return PopupMenuItem<String>(
      value: value,
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: AppTokens.iconSM,
            color: Theme.of(context).colorScheme.onSurface,
          ),
          const SizedBox(width: 8),
          Text(
            context.settingsText(label),
            style: const TextStyle(fontSize: 14),
          ),
        ],
      ),
    );
  }
}

/// מציג את העיצוב של ה-controller של הקורא כשהעוקף לא הוסיף לטקסט CR.
class _HardBreakController extends TextEditingController {
  final TextEditingController source;
  final HardBreakValueMapper _collapseMapper;

  _HardBreakController(
    this.source,
    TextEditingValue initial,
    this._collapseMapper,
  ) : super.fromValue(initial);

  @override
  TextEditingValue get value {
    final raw = super.value;
    final clean = source.value;
    // גם מטא-נתונים של בקר הקורא צריכים להגיע להיסטוריית הביטול של השדה.
    return raw == clean ? clean : HardBreakValue(raw, clean);
  }

  /// הערך כפי שהוצב, בלי העטיפה של הערך הנקי.
  TextEditingValue get stored => super.value;

  /// הערך הנקי שנושא הערך שמוצב כרגע, רק בזמן ההצבה (ביטול/ביצוע חוזר).
  TextEditingValue? restoredClean;

  @override
  set value(TextEditingValue value) {
    restoredClean = value is HardBreakValue ? value.clean : null;
    var raw = value is HardBreakValue ? value.plain : value;
    // לחיצה בסוף שורה נוחתת בין \r ל-\n, ושם הסמן מצויר ומקליד בשורה הבאה.
    final selection = raw.selection;
    final base = snapOffsetOutOfCrlf(raw.text, selection.baseOffset);
    final extent = snapOffsetOutOfCrlf(raw.text, selection.extentOffset);
    if (base != selection.baseOffset || extent != selection.extentOffset) {
      raw = raw.copyWith(
        selection: selection.copyWith(baseOffset: base, extentOffset: extent),
      );
    }
    try {
      super.value = raw;
    } finally {
      restoredClean = null;
    }
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (source.text == text) {
      return source.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    // אם ההיסטים הנקיים של ההרכבה תואמים, אפשר להרחיב גם את העלים שלה.
    final composing = withComposing && stored.isComposingRangeValid;
    final sameComposing =
        !composing ||
        _collapseMapper.map(stored, matchingText: source.text).composing ==
            source.value.composing;
    final span = sameComposing
        ? source.buildTextSpan(
            context: context,
            style: style,
            withComposing: composing,
          )
        : null;
    final expanded = span?.children == null ? null : _expandSpan(span!);
    if (expanded != null &&
        expanded.toPlainText(includeSemanticsLabels: false) == text) {
      return expanded;
    }
    return super.buildTextSpan(
      context: context,
      style: style,
      withComposing: withComposing,
    );
  }

  static final RegExp _newline = RegExp(r'\r\n|\n');

  /// null כשיש בעץ משהו שאינו טקסט, ואז אי אפשר להבטיח שההרחבה מדויקת.
  static TextSpan? _expandSpan(TextSpan span) {
    final children = <InlineSpan>[];
    for (final child in span.children ?? const <InlineSpan>[]) {
      if (child is! TextSpan) return null;
      final expanded = _expandSpan(child);
      if (expanded == null) return null;
      children.add(expanded);
    }
    return TextSpan(
      text: span.text?.replaceAll(_newline, '\r\n'),
      children: children.isEmpty ? null : children,
      style: span.style,
    );
  }
}

/// מפעיל את פעולת ברירת המחדל של השדה בלי לעבור ב-override של SelectableRegion.
class _DefaultVerticalCaretAction
    extends Action<DirectionalCaretMovementIntent> {
  @override
  bool isEnabled(DirectionalCaretMovementIntent intent) =>
      callingAction?.isEnabled(intent) ?? false;

  @override
  bool consumesKey(DirectionalCaretMovementIntent intent) =>
      callingAction?.consumesKey(intent) ?? false;

  @override
  Object? invoke(DirectionalCaretMovementIntent intent) =>
      callingAction?.invoke(intent);
}
