import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/pdf_book/models/pdf_reading_marker_anchor.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/app_cursors.dart';
import 'package:pdfrx/pdfrx.dart';

/// סמן בשכבת העמוד של pdfrx. רק הידית לוכדת מחוות;
/// שאר העמוד משאיר את הבחירה, הקישורים והגלילה פעילים.
class PdfReadingMarker extends StatefulWidget {
  const PdfReadingMarker({
    super.key,
    required this.controller,
    required this.page,
    required this.pageRect,
    required this.anchor,
    required this.isActive,
    required this.onDismiss,
  });

  final PdfViewerController controller;
  final PdfPage page;
  final Rect pageRect;
  final ValueNotifier<PdfReadingMarkerAnchor?> anchor;
  final bool Function() isActive;
  final VoidCallback onDismiss;

  @override
  State<PdfReadingMarker> createState() => _PdfReadingMarkerState();
}

class _PdfReadingMarkerState extends State<PdfReadingMarker> {
  final _focus = FocusNode(debugLabel: 'PDF reading marker');
  Offset? _grabOffset;
  static const _keyboardStep = 8.0;

  bool get _canMove =>
      mounted &&
      widget.isActive() &&
      widget.controller.isReady &&
      widget.anchor.value?.pageNumber == widget.page.pageNumber &&
      widget.page.pageNumber >= 1 &&
      widget.page.pageNumber <= widget.controller.pages.length &&
      identical(
        widget.controller.pages[widget.page.pageNumber - 1],
        widget.page,
      );

  Offset? _globalPosition() {
    if (!_canMove) return null;
    return widget.controller.documentToGlobal(
      widget.anchor.value!.inPage(
        page: widget.page,
        pageRect:
            widget.controller.layout.pageLayouts[widget.page.pageNumber - 1],
      ),
    );
  }

  void _moveTo(Offset global) {
    if (!_canMove) return;
    final controller = widget.controller;
    final point = controller.globalToDocument(global);
    if (point == null) return;
    final pageRect = controller.layout.pageLayouts[widget.page.pageNumber - 1];
    // Keep the whole hit target reachable even when dragged past a page edge.
    final inset = AppDensity.minTapTarget(context) / controller.currentZoom / 2;
    final dx = math.min(inset, pageRect.width / 2);
    final dy = math.min(inset, pageRect.height / 2);
    widget.anchor.value = PdfReadingMarkerAnchor.fromDocumentPoint(
      Offset(
        point.dx.clamp(pageRect.left + dx, pageRect.right - dx),
        point.dy.clamp(pageRect.top + dy, pageRect.bottom - dy),
      ),
      page: widget.page,
      pageRect: pageRect,
    );
  }

  void _moveBy(Offset delta) {
    final position = _globalPosition();
    if (position != null) _moveTo(position + delta);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_canMove || event is KeyUpEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      _focusMarker();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onDismiss();
      return KeyEventResult.handled;
    }
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => const Offset(-_keyboardStep, 0),
      LogicalKeyboardKey.arrowRight => const Offset(_keyboardStep, 0),
      LogicalKeyboardKey.arrowUp => const Offset(0, -_keyboardStep),
      LogicalKeyboardKey.arrowDown => const Offset(0, _keyboardStep),
      _ => null,
    };
    if (delta == null) return KeyEventResult.ignored;
    _moveBy(delta);
    return KeyEventResult.handled;
  }

  void _endDrag() {
    if (!mounted || _grabOffset == null) return;
    setState(() => _grabOffset = null);
  }

  void _focusMarker() {
    if (_canMove) _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hitSize = AppDensity.minTapTarget(context);
    final hint = context.settingsText(
      'גררו את הסמן למקום הקריאה בעמוד. במקלדת: חצים להזזה, Esc להסרה.',
    );
    return ValueListenableBuilder<PdfReadingMarkerAnchor?>(
      valueListenable: widget.anchor,
      builder: (context, anchor, _) {
        if (anchor == null || anchor.pageNumber != widget.page.pageNumber) {
          return const SizedBox.shrink();
        }
        final point = anchor.inPage(
          page: widget.page,
          pageRect: Offset.zero & widget.pageRect.size,
        );
        // ui-lint: allow UIL-021 — the PDF page uses physical coordinates in both interface directions (DD-20, §6.1).
        return Positioned(
          left: point.dx - hitSize / 2,
          top: point.dy - hitSize / 2,
          width: hitSize,
          height: hitSize,
          child: SizedBox(
            key: const ValueKey('pdf-reading-marker-handle'),
            child: ListenableBuilder(
              listenable: Listenable.merge([
                _focus,
                AppFocusRing.keyboardFocusChanges,
              ]),
              builder: (context, _) => Focus(
                focusNode: _focus,
                onKeyEvent: _onKey,
                child: Semantics(
                  label: context.settingsText('סמן קריאה ב־PDF'),
                  hint: hint,
                  button: true,
                  focusable: true,
                  focused: _focus.hasFocus,
                  onTap: _focusMarker,
                  onIncrease: () => _moveBy(const Offset(0, _keyboardStep)),
                  onDecrease: () => _moveBy(const Offset(0, -_keyboardStep)),
                  onDismiss: widget.onDismiss,
                  child: Tooltip(
                    message: hint,
                    child: MouseRegion(
                      cursor: _grabOffset == null
                          ? AppCursors.grabOf(context)
                          : AppCursors.grabbingOf(context),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        dragStartBehavior: DragStartBehavior.down,
                        supportedDevices: const {
                          PointerDeviceKind.mouse,
                          PointerDeviceKind.touch,
                          PointerDeviceKind.stylus,
                          PointerDeviceKind.invertedStylus,
                        },
                        onTap: _focusMarker,
                        onPanStart: (details) {
                          final position = _globalPosition();
                          if (position == null) return;
                          _focus.requestFocus();
                          setState(
                            () =>
                                _grabOffset = details.globalPosition - position,
                          );
                        },
                        onPanUpdate: (details) {
                          final offset = _grabOffset;
                          if (offset != null) {
                            _moveTo(details.globalPosition - offset);
                          }
                        },
                        onPanEnd: (_) => _endDrag(),
                        onPanCancel: _endDrag,
                        child: Center(
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              color: colors.primaryContainer,
                              shape: AppTokens.roundedShape.copyWith(
                                side:
                                    _focus.hasFocus &&
                                        AppFocusRing.isKeyboardFocusVisible
                                    ? AppFocusRing.side(colors)
                                    : BorderSide(color: colors.primary),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(AppTokens.spaceXS),
                              child: Icon(
                                FluentIcons.location_24_regular,
                                size: AppTokens.iconMD,
                                color: colors.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
