part of 'rtl_text_field.dart';

/// ניווט הסמן בחיצים ובלחיצה בשורות RTL ובגבולות בין עברית ללטינית.
extension _RtlTextFieldCaretNavigation on _RtlTextFieldState {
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
}
