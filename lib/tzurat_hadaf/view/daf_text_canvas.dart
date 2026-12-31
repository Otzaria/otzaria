import 'dart:typed_data';
import 'dart:ui';

/// קנבס שמעביר את ציור העמוד כמו שהוא, ובמקום הטקסט קורא פעם אחת ל-[paintText]:
/// בקואורדינטות העמוד, מעל הסימונים שמתחת לטקסט ומתחת לאלה שמעליו.
class DafTextReplacingCanvas extends _ForwardingCanvas {
  DafTextReplacingCanvas(super.canvas, this.paintText);

  final void Function(Canvas canvas) paintText;

  /// עומק ה-save שבו העמוד מצייר את התוכן שלו. שורת טקסט מוסיפה עליו משלה.
  static const _pageDepth = 1;

  int _depth = 0;
  bool _found = false, _painted = false;

  void _text() {
    _found = true;
    _paintAtPageDepth();
  }

  void _paintAtPageDepth() {
    if (!_found || _painted || _depth != _pageDepth) return;
    _painted = true;
    paintText(canvas);
  }

  @override
  void drawParagraph(Paragraph paragraph, Offset offset) => _text();

  /// החבילה מקליטה מראש רק טקסט.
  @override
  void drawPicture(Picture picture) => _text();

  @override
  void save() {
    _depth++;
    super.save();
  }

  @override
  void saveLayer(Rect? bounds, Paint paint) {
    _depth++;
    super.saveLayer(bounds, paint);
  }

  @override
  void restore() {
    super.restore();
    _depth--;
    _paintAtPageDepth();
  }
}

/// קנבס שמצייר רק את הטקסט של העמוד.
class DafTextOnlyCanvas implements Canvas {
  DafTextOnlyCanvas(this.canvas);

  final Canvas canvas;

  @override
  void save() => canvas.save();
  @override
  void restore() => canvas.restore();
  @override
  void translate(double dx, double dy) => canvas.translate(dx, dy);
  @override
  void scale(double sx, [double? sy]) => canvas.scale(sx, sy);
  @override
  void transform(Float64List matrix4) => canvas.transform(matrix4);
  @override
  void clipRect(
    Rect rect, {
    ClipOp clipOp = ClipOp.intersect,
    bool doAntiAlias = true,
  }) => canvas.clipRect(rect, clipOp: clipOp, doAntiAlias: doAntiAlias);
  @override
  void drawPicture(Picture picture) => canvas.drawPicture(picture);
  @override
  void drawParagraph(Paragraph paragraph, Offset offset) =>
      canvas.drawParagraph(paragraph, offset);

  /// כל ציור אחר נזרק.
  @override
  void noSuchMethod(Invocation invocation) {}
}

class _ForwardingCanvas implements Canvas {
  _ForwardingCanvas(this.canvas);

  final Canvas canvas;

  @override
  void save() => canvas.save();
  @override
  void saveLayer(Rect? bounds, Paint paint) => canvas.saveLayer(bounds, paint);
  @override
  void restore() => canvas.restore();
  @override
  void restoreToCount(int count) => canvas.restoreToCount(count);
  @override
  int getSaveCount() => canvas.getSaveCount();
  @override
  void translate(double dx, double dy) => canvas.translate(dx, dy);
  @override
  void scale(double sx, [double? sy]) => canvas.scale(sx, sy);
  @override
  void rotate(double radians) => canvas.rotate(radians);
  @override
  void skew(double sx, double sy) => canvas.skew(sx, sy);
  @override
  void transform(Float64List matrix4) => canvas.transform(matrix4);
  @override
  Float64List getTransform() => canvas.getTransform();
  @override
  void clipRect(
    Rect rect, {
    ClipOp clipOp = ClipOp.intersect,
    bool doAntiAlias = true,
  }) => canvas.clipRect(rect, clipOp: clipOp, doAntiAlias: doAntiAlias);
  @override
  void clipRRect(RRect rrect, {bool doAntiAlias = true}) =>
      canvas.clipRRect(rrect, doAntiAlias: doAntiAlias);
  @override
  void clipRSuperellipse(
    RSuperellipse rsuperellipse, {
    bool doAntiAlias = true,
  }) => canvas.clipRSuperellipse(rsuperellipse, doAntiAlias: doAntiAlias);
  @override
  void clipPath(Path path, {bool doAntiAlias = true}) =>
      canvas.clipPath(path, doAntiAlias: doAntiAlias);
  @override
  Rect getLocalClipBounds() => canvas.getLocalClipBounds();
  @override
  Rect getDestinationClipBounds() => canvas.getDestinationClipBounds();
  @override
  void drawColor(Color color, BlendMode blendMode) =>
      canvas.drawColor(color, blendMode);
  @override
  void drawLine(Offset p1, Offset p2, Paint paint) =>
      canvas.drawLine(p1, p2, paint);
  @override
  void drawPaint(Paint paint) => canvas.drawPaint(paint);
  @override
  void drawRect(Rect rect, Paint paint) => canvas.drawRect(rect, paint);
  @override
  void drawRRect(RRect rrect, Paint paint) => canvas.drawRRect(rrect, paint);
  @override
  void drawDRRect(RRect outer, RRect inner, Paint paint) =>
      canvas.drawDRRect(outer, inner, paint);
  @override
  void drawRSuperellipse(RSuperellipse rsuperellipse, Paint paint) =>
      canvas.drawRSuperellipse(rsuperellipse, paint);
  @override
  void drawOval(Rect rect, Paint paint) => canvas.drawOval(rect, paint);
  @override
  void drawCircle(Offset c, double radius, Paint paint) =>
      canvas.drawCircle(c, radius, paint);
  @override
  void drawArc(
    Rect rect,
    double startAngle,
    double sweepAngle,
    bool useCenter,
    Paint paint,
  ) => canvas.drawArc(rect, startAngle, sweepAngle, useCenter, paint);
  @override
  void drawPath(Path path, Paint paint) => canvas.drawPath(path, paint);
  @override
  void drawImage(Image image, Offset offset, Paint paint) =>
      canvas.drawImage(image, offset, paint);
  @override
  void drawImageRect(Image image, Rect src, Rect dst, Paint paint) =>
      canvas.drawImageRect(image, src, dst, paint);
  @override
  void drawImageNine(Image image, Rect center, Rect dst, Paint paint) =>
      canvas.drawImageNine(image, center, dst, paint);
  @override
  void drawPicture(Picture picture) => canvas.drawPicture(picture);
  @override
  void drawParagraph(Paragraph paragraph, Offset offset) =>
      canvas.drawParagraph(paragraph, offset);
  @override
  void drawPoints(PointMode pointMode, List<Offset> points, Paint paint) =>
      canvas.drawPoints(pointMode, points, paint);
  @override
  void drawRawPoints(PointMode pointMode, Float32List points, Paint paint) =>
      canvas.drawRawPoints(pointMode, points, paint);
  @override
  void drawVertices(Vertices vertices, BlendMode blendMode, Paint paint) =>
      canvas.drawVertices(vertices, blendMode, paint);
  @override
  void drawAtlas(
    Image atlas,
    List<RSTransform> transforms,
    List<Rect> rects,
    List<Color>? colors,
    BlendMode? blendMode,
    Rect? cullRect,
    Paint paint,
  ) => canvas.drawAtlas(
    atlas,
    transforms,
    rects,
    colors,
    blendMode,
    cullRect,
    paint,
  );
  @override
  void drawRawAtlas(
    Image atlas,
    Float32List rstTransforms,
    Float32List rects,
    Int32List? colors,
    BlendMode? blendMode,
    Rect? cullRect,
    Paint paint,
  ) => canvas.drawRawAtlas(
    atlas,
    rstTransforms,
    rects,
    colors,
    blendMode,
    cullRect,
    paint,
  );
  @override
  void drawShadow(
    Path path,
    Color color,
    double elevation,
    bool transparentOccluder,
  ) => canvas.drawShadow(path, color, elevation, transparentOccluder);
}
