import 'dart:convert';
import 'dart:ui' show FontFeature;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:opentype_shaper/opentype_shaper.dart';
import 'package:otzaria/printing/shaped_text/pdf_shaped_font.dart';
import 'package:otzaria/printing/shaped_text/shaped_text_layout.dart';
import 'package:otzaria/printing/shaped_text/shaper_font_scope.dart';
import 'package:pdf/pdf.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../repository/talmud_daf_fonts.dart';

/// קובצי הגופן של משפחה כפי שהקורא רשם אותה; null כשאינה ידועה.
typedef DafFontFacesResolver = Future<List<Uint8List>?> Function(String family);

/// קובצי המשפחה [family]: שנרשמו לקורא, או משפחת האפליקציה לפי FontManifest.
Future<List<Uint8List>?> resolveDafPrintFaces(String family) async {
  final registered = TalmudDafFontLoader.registeredFaces(family);
  if (registered != null) return registered;
  final fonts = (await _fontManifest)[family];
  if (fonts == null) return null;
  return [
    for (final asset in fonts)
      (await rootBundle.load(asset)).buffer.asUint8List(),
  ];
}

/// נכסי הגופן לפי משפחה, נקרא פעם אחת לתהליך; כשל נרשם פעם אחת והמפה ריקה.
final Future<Map<String, List<String>>> _fontManifest = () async {
  try {
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    return {
      for (final entry in manifest.cast<Map<String, dynamic>>())
        entry['family'] as String: [
          for (final font in (entry['fonts'] as List).cast<Map>())
            font['asset'] as String,
        ],
    };
  } catch (error, stackTrace) {
    ErrorLogFile.appendInBackground(
      title: '[TalmudDaf] FontManifest unreadable for printing',
      error: error,
      stackTrace: stackTrace,
    );
    return const <String, List<String>>{};
  }
}();

/// עמוד שאין לשרטט וקטורית (גופן או גליף חסר); מודפס כתמונה.
class DafVectorUnavailable implements Exception {
  const DafVectorUnavailable(this.reason);
  final String reason;

  @override
  String toString() => 'DafVectorUnavailable: $reason';
}

class _Face {
  _Face(this.shaper, this.bytes, this._document)
    : weight = shaper.metrics.weightClass;

  final ShaperFont shaper;
  final Uint8List bytes;
  final PdfDocument _document;
  final int weight;

  late final ShapedRun? space = () {
    final run = shaper.shape(' ', rtl: true);
    return run.glyphCount == 1 && run.glyphId(0) != 0 ? run : null;
  }();

  // נוצר רק כשגליף משורטט: גופן ריק היה מוטמע במלואו.
  late final PdfShapedFont pdf = PdfShapedFont(
    _document,
    shaper: shaper,
    fontBytes: bytes,
  );
}

/// גופני מסמך אחד: נרשמים לפי הצורך ומשתחררים ב-[dispose] אחרי השמירה.
class DafVectorFonts {
  DafVectorFonts(this.document, {DafFontFacesResolver? resolve})
    : _resolve = resolve ?? resolveDafPrintFaces;

  final PdfDocument document;
  final DafFontFacesResolver _resolve;
  final _families = <String, Future<List<_Face>?>>{};
  final _shapers = <ShaperFont>[];

  Future<List<_Face>?> _family(String name) => _families[name] ??= _load(name);

  static var _unreadableFontLogged = false;

  Future<List<_Face>?> _load(String name) async {
    final files = await _resolve(name);
    if (files == null || files.isEmpty) return null;
    await preloadShaperLibrary();
    final faces = <_Face>[];
    for (final bytes in files) {
      final ShaperFont shaper;
      try {
        shaper = ShaperFont.register(bytes);
      } catch (error, stackTrace) {
        // קובץ פגום: המשפחה בלעדיו, ובלי אף קובץ העמוד מודפס כתמונה.
        if (!_unreadableFontLogged) {
          _unreadableFontLogged = true;
          ErrorLogFile.appendInBackground(
            title: '[TalmudDaf] font file unreadable for printing',
            error: error,
            stackTrace: stackTrace,
            details: {'Family': name},
          );
        }
        continue;
      }
      _shapers.add(shaper);
      debugLiveShapers++;
      faces.add(_Face(shaper, bytes, document));
    }
    return faces.isEmpty ? null : faces;
  }

  /// שייפרים שנרשמו ועוד לא שוחררו, בכל המסמכים (לבדיקות דליפה).
  @visibleForTesting
  static int debugLiveShapers = 0;

  void dispose() {
    for (final shaper in _shapers) {
      shaper.dispose();
      debugLiveShapers--;
    }
    _shapers.clear();
    _families.clear();
  }
}

/// בחירת משקל כמו ב-CSS, כפי שהמנוע בוחר בין קובצי המשפחה.
_Face _pickWeight(List<_Face> faces, int wanted) {
  final sorted = [...faces]..sort((a, b) => a.weight.compareTo(b.weight));
  for (final face in sorted) {
    if (face.weight == wanted) return face;
  }
  final lighter = sorted.where((f) => f.weight < wanted).toList().reversed;
  final heavier = sorted.where((f) => f.weight > wanted);
  final order = wanted > 500
      ? [...heavier, ...lighter]
      : wanted >= 400
      ? [
          ...heavier.where((f) => f.weight <= 500),
          ...lighter,
          ...heavier.where((f) => f.weight > 500),
        ]
      : [...lighter, ...heavier];
  return order.first;
}

// תווים חסרי צורה (Default_Ignorable) שגופן רשאי לא למפות. לא isSearchInvisibleUnit:
// הוא כולל את U+FB1E הנראה, וחסרים בו מקף רך ובוררי וריאציה.
bool _isIgnorable(int c) =>
    c == 0xAD ||
    c == 0x34F ||
    c == 0x61C ||
    (c >= 0x200B && c <= 0x200F) ||
    (c >= 0x202A && c <= 0x202E) ||
    (c >= 0x2060 && c <= 0x206F) ||
    (c >= 0xFE00 && c <= 0xFE0F) ||
    c == 0xFEFF;

/// תכונות ה-OpenType של הקטע בתחביר המעצב, כדי שהמודפס יבחר אותן צורות אות.
String? _shaperFeatures(List<FontFeature> features) => features.isEmpty
    ? null
    : [for (final f in features) '${f.feature}=${f.value}'].join(',');

bool _covers(ShapedRun run) {
  for (var i = 0; i < run.glyphCount; i++) {
    if (run.glyphId(i) == 0) return false;
  }
  return true;
}

/// גליפים של יחידה אחת (אשכול או צירוף) עם הצד השמאלי של התיבה שלה.
ShapedRun _slice(
  ShapedRun run,
  int first,
  int last,
  int textStart,
  String text,
) {
  final fields = run.fieldsPerGlyph;
  final records = Int32List.fromList(
    run.records.sublist(first * fields, (last + 1) * fields),
  );
  for (var i = 0; i < last - first + 1; i++) {
    records[i * fields + 1] -= textStart;
  }
  return ShapedRun(
    text: text,
    glyphCount: last - first + 1,
    records: records,
    fieldsPerGlyph: fields,
    unitsPerEm: run.unitsPerEm,
  );
}

class _Placed {
  _Placed(this.face, this.fontSize, this.rise, this.x, this.run);
  final _Face face;
  final double fontSize, rise, x;
  final ShapedRun run;
}

class _LinePlan {
  _LinePlan(DafExportLine line, this.glyphs)
    : anchorRight = line.anchorRight,
      baseline = line.baseline,
      scaleX = line.scaleX;
  final double anchorRight, baseline, scaleX;
  final List<_Placed> glyphs;
}

/// עמוד מוכן לשרטוט וקטורי: הגופנים נפתרו והטקסט עוצב מראש. אינו מחזיק את
/// הייצוא עצמו, כי עמודי הגיליון נשמרים עד שמירת המסמך.
class DafVectorPagePlan {
  DafVectorPagePlan._(DafLayoutExport export, this._lines, this._diagrams)
    : size = export.size,
      _tiles = [for (final frame in export.frames) ...frame.tiles],
      _rules = [for (final rule in export.rules) rule.rect];
  final Size size;
  final List<DafFrameTile> _tiles;
  final List<_LinePlan> _lines;
  final List<(Rect, PdfImage)> _diagrams;
  final List<Rect> _rules;
}

class _Unit {
  _Unit(this.start, this.end);
  int start, end;
  int firstGlyph = 1 << 30, lastGlyph = -1;
  Rect? rect;
}

/// מעצב את העמוד בגופנים שהקורא שרטט בהם. זורק [DafVectorUnavailable].
Future<DafVectorPagePlan> planDafVectorPage(
  DafLayoutExport export,
  DafVectorFonts fonts,
) async {
  final lines = <_LinePlan>[];
  for (final line in export.lines) {
    final placed = <_Placed>[];
    for (final run in line.runs) {
      if (run.text.trim().isEmpty && run.clusters.isEmpty) continue;
      final faces = await fonts._family(run.fontFamily);
      if (faces == null) {
        throw DafVectorUnavailable('font family ${run.fontFamily}');
      }
      final face = _pickWeight(faces, run.fontWeight.value);
      final features = _shaperFeatures(run.fontFeatures);
      final rise = run.rise;
      (_Face, double, double, bool)? last;
      for (final segment in _segments(run)) {
        final rtl = ShapedTextLayout.strongDirection(segment.text) ?? true;
        final shaped = face.shaper.shape(
          segment.text,
          rtl: rtl,
          features: features,
        );
        for (final unit in _units(run, segment, shaped)) {
          final text = segment.text.substring(
            unit.start - segment.start,
            unit.end - segment.start,
          );
          if (text.runes.every(_isIgnorable)) continue;
          final rect = unit.rect;
          if (rect == null || unit.lastGlyph < 0) {
            throw DafVectorUnavailable('unmatched cluster "$text"');
          }
          var font = face;
          var glyphs = _slice(
            shaped,
            unit.firstGlyph,
            unit.lastGlyph,
            unit.start - segment.start,
            text,
          );
          if (!_covers(glyphs)) {
            if (text.trim().isEmpty) continue;
            final fallback = await _fallback(fonts, run, text, rtl);
            if (fallback == null) {
              throw DafVectorUnavailable(
                'no glyph for ${text.runes.map((c) => 'U+${c.toRadixString(16)}').join(' ')}',
              );
            }
            (font, glyphs) = fallback;
          }
          final x = (rect.left - line.anchorRight) / line.scaleX;
          placed.add(_Placed(font, run.fontSize, rise, x, glyphs));
          last = (font, x, (rect.right - line.anchorRight) / line.scaleX, rtl);
        }
      }
      // רווח שקוף אחרי סימן מוגבה בסדר הקריאה: pdfium מוציא את הסימן מהשורה,
      // ובלעדיו מדביק אותו למילה שאחריו.
      final space = rise == 0 ? null : last?.$1.space;
      if (last != null && space != null) {
        final width = space.xAdvance(0) * run.fontSize / space.unitsPerEm;
        final (font, left, right, rtl) = last;
        placed.add(
          _Placed(font, run.fontSize, rise, rtl ? left - width : right, space),
        );
      }
    }
    placed.sort((a, b) => a.x.compareTo(b.x));
    lines.add(_LinePlan(line, placed));
  }
  final diagrams = <(Rect, PdfImage)>[
    for (final diagram in export.diagrams)
      (diagram.rect, _diagramImage(fonts.document, diagram)),
  ];
  return DafVectorPagePlan._(export, lines, diagrams);
}

Future<(_Face, ShapedRun)?> _fallback(
  DafVectorFonts fonts,
  DafExportRun run,
  String text,
  bool rtl,
) async {
  for (final family in run.fontFamilyFallback) {
    final faces = await fonts._family(family);
    if (faces == null) continue;
    final face = _pickWeight(faces, run.fontWeight.value);
    final shaped = face.shaper.shape(
      text,
      rtl: rtl,
      features: _shaperFeatures(run.fontFeatures),
    );
    if (shaped.isNotEmpty && _covers(shaped)) {
      return (face, shaped);
    }
  }
  return null;
}

/// המילים, ובנוסף אשכולות הרווח שביניהן, כדי שהטקסט המחולץ ישמור רווחים.
List<DafExportBox> _segments(DafExportRun run) {
  final out = <DafExportBox>[...run.words];
  var w = 0;
  for (final cluster in run.clusters) {
    while (w < run.words.length && run.words[w].end <= cluster.start) {
      w++;
    }
    final inWord =
        w < run.words.length &&
        run.words[w].start <= cluster.start &&
        cluster.end <= run.words[w].end;
    if (!inWord) out.add(cluster);
  }
  return out;
}

/// מאחד אשכולות של המעצב ותיבות של המנוע שחופפים בטקסט: כל יחידה ממוקמת
/// בצד השמאלי של תיבתה, כך שגם צירוף שחוצה אותיות נשאר במקומו.
List<_Unit> _units(DafExportRun run, DafExportBox segment, ShapedRun shaped) {
  final items = <(int, int, Object)>[
    for (final c in shaped.clusters())
      (segment.start + c.textStart, segment.start + c.textEnd, c),
    for (final box in run.clusters)
      if (box.start >= segment.start && box.end <= segment.end)
        (box.start, box.end, box),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final units = <_Unit>[];
  for (final (start, end, item) in items) {
    var unit = units.lastOrNull;
    if (unit == null || start >= unit.end) {
      units.add(unit = _Unit(start, end));
    } else if (end > unit.end) {
      unit.end = end;
    }
    switch (item) {
      case final ShapedCluster c:
        if (c.firstGlyph < unit.firstGlyph) unit.firstGlyph = c.firstGlyph;
        if (c.lastGlyph > unit.lastGlyph) unit.lastGlyph = c.lastGlyph;
      case final DafExportBox box:
        unit.rect = unit.rect?.expandToInclude(box.rect) ?? box.rect;
    }
  }
  return units;
}

PdfImage _diagramImage(PdfDocument document, DafExportDiagram diagram) {
  final alpha = diagram.alphaMask();
  final rgba = Uint8List(alpha.length * 4);
  for (var i = 0; i < alpha.length; i++) {
    rgba[i * 4 + 3] = alpha[i];
  }
  return PdfImage(
    document,
    image: rgba,
    width: diagram.mask.width,
    height: diagram.mask.height,
  );
}

/// משרטט את העמוד ב-[target] (נקודות PDF, ראשית בפינה השמאלית התחתונה),
/// בדיו שחור ובלי נייר.
void paintDafVectorPage(
  PdfGraphics canvas,
  DafVectorPagePlan plan,
  PdfRect target,
) {
  final k = target.width / plan.size.width;
  final top = target.y + target.height;
  Matrix4 pageToPdf() =>
      Matrix4.translationValues(target.x, top, 0)..scaleByDouble(k, -k, 1, 1);

  canvas
    ..saveContext()
    ..setFillColor(PdfColors.black)
    ..setStrokeColor(PdfColors.black);
  for (final tile in plan._tiles) {
    _paintTile(canvas, pageToPdf(), tile);
  }
  for (final (rect, image) in plan._diagrams) {
    canvas.drawImage(
      image,
      target.x + rect.left * k,
      top - rect.bottom * k,
      rect.width * k,
      rect.height * k,
    );
  }
  for (final rect in plan._rules) {
    canvas
      ..drawRect(
        target.x + rect.left * k,
        top - rect.bottom * k,
        rect.width * k,
        rect.height * k,
      )
      ..fillPath();
  }
  for (final line in plan._lines) {
    if (line.glyphs.isEmpty) continue;
    canvas
      ..saveContext()
      ..setTransform(
        Matrix4.translationValues(
          target.x + line.anchorRight * k,
          top - line.baseline * k,
          0,
        )..scaleByDouble(k * line.scaleX, k, 1, 1),
      );
    final groups = <List<_Placed>>[];
    var start = 0;
    while (start < line.glyphs.length) {
      final first = line.glyphs[start];
      var end = start + 1;
      while (end < line.glyphs.length &&
          identical(line.glyphs[end].face, first.face) &&
          line.glyphs[end].fontSize == first.fontSize &&
          line.glyphs[end].rise == first.rise) {
        end++;
      }
      groups.add(line.glyphs.sublist(start, end));
      start = end;
    }
    // סימן מוגבה באמצע השורה שובר אותה ב-pdfium (גם בהזזת Td/Tm במקום Ts),
    // ולכן הסימנים אחרונים בזרם; pdftotext ממקם אותם לפי מיקומם.
    PdfShapedFont.drawShapedSpans(canvas, [
      for (final group in [
        ...groups.where((g) => g.first.rise == 0),
        ...groups.where((g) => g.first.rise != 0),
      ])
        ShapedSpan(
          group.first.face.pdf,
          group.first.fontSize,
          [for (final placed in group) PlacedShapedRun(placed.run, placed.x)],
          rise: group.first.rise,
        ),
    ], y: 0);
    canvas.restoreContext();
  }
  canvas.restoreContext();
}

void _paintTile(PdfGraphics canvas, Matrix4 pageToPdf, DafFrameTile tile) {
  final d = tile.destination, s = tile.source;
  canvas
    ..saveContext()
    ..setTransform(pageToPdf)
    ..drawRect(d.left, d.top, d.width, d.height)
    ..clipPath()
    ..setTransform(
      Matrix4.translationValues(d.left, d.top, 0)
        ..scaleByDouble(d.width / s.width, d.height / s.height, 1, 1)
        ..translateByDouble(-s.left, -s.top, 0, 1),
    );
  for (final shape in DafExportFrame.art) {
    final width = shape.strokeWidth;
    if (width != null) canvas.setLineWidth(width);
    switch (shape) {
      case DafFrameRect(:final rect):
        canvas.drawRect(rect.left, rect.top, rect.width, rect.height);
      case DafFrameCircle(:final center, :final radius):
        canvas.drawEllipse(center.dx, center.dy, radius, radius);
      case DafFramePath(:final subpaths):
        for (final p in subpaths) {
          canvas.moveTo(p[0].dx, p[0].dy);
          var from = p[0];
          for (var i = 1; i + 1 < p.length; i += 2) {
            final c = p[i], to = p[i + 1];
            canvas.curveTo(
              from.dx + 2 / 3 * (c.dx - from.dx),
              from.dy + 2 / 3 * (c.dy - from.dy),
              to.dx + 2 / 3 * (c.dx - to.dx),
              to.dy + 2 / 3 * (c.dy - to.dy),
              to.dx,
              to.dy,
            );
            from = to;
          }
        }
    }
    if (width == null) {
      canvas.fillPath();
    } else {
      canvas.strokePath();
    }
  }
  canvas.restoreContext();
}
