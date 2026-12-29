part of 'talmud_daf_pager.dart';

extension _DafPagerKeyboard on TalmudDafPagerState {
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (bookViewMatchesFitShortcut(event)) {
      final g = _geometry;
      if (g == null) return KeyEventResult.ignored;
      _fit(bookViewNextFitIsPage(zoom: _scale, widthZoom: g.fitWidth));
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    // חזרה אוטומטית של מקש פעולה נבלעת בלי לפתוח שוב הדפסה או העתקה.
    final repeat = event is KeyRepeatEvent;
    if (_command(event, LogicalKeyboardKey.keyP) && widget.onPrint != null) {
      if (!repeat) unawaited(_printShortcut());
      return KeyEventResult.handled;
    }
    if (_command(event, LogicalKeyboardKey.keyC) && selection.hasSelection) {
      if (!repeat) unawaited(_copy());
      return KeyEventResult.handled;
    }
    if (_command(event, LogicalKeyboardKey.keyA)) {
      if (!repeat) _selectAll();
      return KeyEventResult.handled;
    }
    final move = _selectionMove(event);
    if (move != null && selection.anchor != null) {
      selection.moveFocus(move.by, forward: move.forward, extend: move.extend);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && selection.anchor != null) {
      selection.clear();
      _contextMenu.remove();
      return KeyEventResult.handled;
    }
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    // רווח על לחצן בסרגל מפעיל אותו; רק בעמוד עצמו הוא מדפדף.
    if (key == LogicalKeyboardKey.space && node.hasPrimaryFocus) {
      _screenStep(forward: !keyboard.isShiftPressed);
      return KeyEventResult.handled;
    }
    if (keyboard.isShiftPressed) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.home || key == LogicalKeyboardKey.end) {
      _go(key == LogicalKeyboardKey.home ? 0 : _ready.pages.length - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.pageDown) {
      _next();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.pageUp) {
      _previous();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      _panBy(Offset(0, key == LogicalKeyboardKey.arrowDown ? -40 : 40));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Ctrl+[key] (Cmd ב-mac) בדיוק, בלי מקשי שינוי נוספים.
  static bool _command(KeyEvent event, LogicalKeyboardKey key) {
    final apple = usesAltForWordNavigation();
    return SingleActivator(
      key,
      control: !apple,
      meta: apple,
    ).accepts(event, HardwareKeyboard.instance);
  }

  /// מקשי הבחירה של הקורא הרגיל ([RtlSelectionShortcuts]); חץ שמאלה מתקדם
  /// בסדר הקריאה. ב-mac, Cmd+Shift+חצים לקצה השורה או הזרם כברירת המחדל שם.
  static ({DafTextGranularity by, bool forward, bool extend})? _selectionMove(
    KeyEvent event,
  ) {
    const left = LogicalKeyboardKey.arrowLeft,
        down = LogicalKeyboardKey.arrowDown;
    final m = RtlSelectionShortcuts.match(event);
    if (m != null) {
      final horizontal =
          m.key == left || m.key == LogicalKeyboardKey.arrowRight;
      final vertical = m.key == down || m.key == LogicalKeyboardKey.arrowUp;
      return (
        by: horizontal
            ? (m.word ? DafTextGranularity.word : DafTextGranularity.character)
            : vertical
            ? DafTextGranularity.line
            : m.control
            ? DafTextGranularity.stream
            : DafTextGranularity.lineBoundary,
        forward:
            m.key == left || m.key == down || m.key == LogicalKeyboardKey.end,
        extend: !m.collapse,
      );
    }
    if (!usesAltForWordNavigation()) return null;
    for (final key in const [
      left,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowUp,
      down,
    ]) {
      if (SingleActivator(
        key,
        meta: true,
        shift: true,
      ).accepts(event, HardwareKeyboard.instance)) {
        final horizontal = key == left || key == LogicalKeyboardKey.arrowRight;
        return (
          by: horizontal
              ? DafTextGranularity.lineBoundary
              : DafTextGranularity.stream,
          forward: key == left || key == down,
          extend: true,
        );
      }
    }
    return null;
  }

  /// Ctrl+A: הזרם שבו היתה הלחיצה האחרונה, ובלעדיה כל העמוד.
  void _selectAll() {
    _contextMenu.remove();
    final last = _lastStream;
    if (last != null &&
        _visiblePages.contains(last.page) &&
        selection.indexOf(last.page) != null) {
      selection.selectAll(last.page, stream: last.stream);
    } else if (selection.indexOf(_ready.index) != null) {
      selection.selectPage(_ready.index);
    }
  }

  Future<void> _printShortcut() =>
      widget.commands?.printCurrent() ?? _requestPrint(DafPrintKind.page);

  Future<void> _copy() async {
    final host = widget.selectionHost;
    if (host != null) {
      _contextMenu.remove();
      return host.copy(selection);
    }
    try {
      final text =
          await (widget.copyText?.call(selection) ??
              selection.selectedText(includeMarks: true));
      if (text.isNotEmpty) {
        await Clipboard.setData(
          ClipboardData(text: dafCopiedText(text)),
        );
      }
    } catch (_) {
      if (mounted) UiSnack.showError(CommonMessages.loadFailed);
    }
    _contextMenu.remove();
  }
}
