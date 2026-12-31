import 'package:flutter/widgets.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// טקסט כהה על נייר בהיר יוצא חיוור בגודל קטן; בהיר על כהה יוצא עבה גם כך.
bool dafNeedsSecondInk(DafStyle style) =>
    style.ink.computeLuminance() < style.paper.computeLuminance();

/// [source] שהטקסט שלו מצויר פעמיים, בדיוק באותו מקום.
class DafInkedPage extends DafPageWrapper {
  DafInkedPage(super.source);

  @override
  void paintPage(
    Canvas canvas,
    Rect dst, {
    Rect? visible,
    List<DafDecoration> decorations = const [],
  }) {
    source.paintPage(canvas, dst, visible: visible, decorations: decorations);
    final scale = dst.width / source.layoutWidth;
    final local = visible?.shift(-dst.topLeft);
    canvas
      ..save()
      ..translate(dst.left, dst.top)
      ..scale(scale);
    source.paintContent(
      canvas,
      visible: local == null
          ? null
          : Rect.fromLTRB(
              local.left / scale,
              local.top / scale,
              local.right / scale,
              local.bottom / scale,
            ),
    );
    canvas.restore();
  }

  /// [source] שייך למטמון העמודים.
  @override
  void dispose() {}
}

/// עמוד מוכן שמצויר אחרת. כל השאר (בחירה, סימונים, נגישות) הוא של [source].
abstract class DafPageWrapper implements DafPreparedPage {
  DafPageWrapper(this.source);

  final DafPreparedPage source;

  @override
  DafPage get page => source.page;
  @override
  DafStyle get style => source.style;
  @override
  get layout => source.layout;
  @override
  int get buildMicros => source.buildMicros;
  @override
  set buildMicros(int value) => source.buildMicros = value;
  @override
  int get decideMicros => source.decideMicros;
  @override
  double get layoutWidth => source.layoutWidth;
  @override
  Size get size => source.size;
  @override
  bool get isDisposed => source.isDisposed;
  @override
  int get paragraphCount => source.paragraphCount;
  @override
  int get heldParagraphCount => source.heldParagraphCount;
  @override
  int get estimatedBytes => source.estimatedBytes;
  @override
  bool get isDrawingPrepared => source.isDrawingPrepared;
  @override
  void prepareDrawing() => source.prepareDrawing();
  @override
  bool recordSome(int? budgetMicros) => source.recordSome(budgetMicros);
  @override
  int get recordMicros => source.recordMicros;
  @override
  set recordMicros(int value) => source.recordMicros = value;
  @override
  void paintContent(Canvas canvas, {Rect? visible}) =>
      source.paintContent(canvas, visible: visible);
  @override
  int get lastPaintedCount => source.lastPaintedCount;
  @override
  set lastPaintedCount(int value) => source.lastPaintedCount = value;
  @override
  bool get lastPaintUsedRecording => source.lastPaintUsedRecording;
  @override
  set lastPaintUsedRecording(bool value) =>
      source.lastPaintUsedRecording = value;
  @override
  Matrix4 paintTransform(Rect dst) => source.paintTransform(dst);
  @override
  List<Rect> decorationRects(DafDecoration decoration) =>
      source.decorationRects(decoration);
  @override
  Offset toPage(Offset local, Size widgetSize) =>
      source.toPage(local, widgetSize);
  @override
  Offset fromPage(Offset page, Size widgetSize) =>
      source.fromPage(page, widgetSize);
  @override
  Rect? elementRect(int element) => source.elementRect(element);
  @override
  Rect? caretRect(
    int element,
    int offset, {
    TextAffinity affinity = TextAffinity.downstream,
  }) => source.caretRect(element, offset, affinity: affinity);
  @override
  String get semanticsText => source.semanticsText;
  @override
  List<({String text, Rect rect})> get semanticsBlocks =>
      source.semanticsBlocks;
  @override
  Iterable<int> get drawnElements => source.drawnElements;
  @override
  DafHit? hitTest(Offset p, {String? stream, bool nearest = false}) =>
      source.hitTest(p, stream: stream, nearest: nearest);
  @override
  List<Rect> boxesForRange(int element, int start, int end) =>
      source.boxesForRange(element, start, end);
  @override
  DafLayoutExport exportLayout() => source.exportLayout();
  @override
  void releaseLayoutExport() => source.releaseLayoutExport();
}
