import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';

/// הספר שמסלול ציור מבקש את הדגשותיו. [bookVersion] הוא שם המהדורה החלופית.
typedef ReaderHighlightTarget = ({
  String bookTitle,
  String? bookUid,
  String? bookVersion,
});

/// מקור הדגשות שמצויר לצד הדגשות התוספים. כל הקריאות סינכרוניות ומהזיכרון,
/// ומודיעות רק על הקטע שהשתנה.
abstract class ReaderHighlightLayer {
  /// קריאות עם אותם ארגומנטים מחזירות ערכים שווים (==), כדי ש-ListenableBuilder
  /// לא יירשם מחדש בכל בנייה.
  Listenable sectionListenable(ReaderHighlightTarget target, int sectionIndex);

  /// [sourceText] — טקסט המקור של הקטע כפי שהתצוגה הקוראת מציגה אותו, כדי
  /// שהשכבה תמקם את הדגשותיה לפיו ולא לפי מה שתצוגה אחרת ראתה.
  List<PluginHighlight> forSection(
    ReaderHighlightTarget target,
    int sectionIndex,
    Brightness brightness, {
    String Function()? sourceText,
  });

  /// עולה בכל שינוי שמחייב עיגון מחדש.
  int get revision;

  /// האם יש לשכבה מה לעגן בקטע. בדיקה זולה שחוסכת את חישוב הטקסט.
  bool hasSection(ReaderHighlightTarget target, int sectionIndex);

  void reanchorSection(
    ReaderHighlightTarget target,
    int sectionIndex, {
    required String sourceText,
    ({String raw, String processed}) Function()? display,
  });

  /// הדגשת תוסף שהשכבה מציירת בעצמה, ולכן לא תצויר פעמיים.
  bool hidesPluginHighlight(PluginHighlight highlight) => false;
}

/// נקודת הקריאה היחידה של מסלולי הציור: הדגשות התוספים ושל השכבות הרשומות.
abstract final class ReaderHighlights {
  static final List<ReaderHighlightLayer> _registered = [];
  static final List<ReaderHighlightLayer Function()> _pending = [];

  static void register(ReaderHighlightLayer layer) {
    if (!_registered.contains(layer)) _registered.add(layer);
  }

  /// רישום בעלייה בלי לבנות דבר: [create] רץ בבקשה הראשונה של מסלול ציור.
  static void registerLazy(ReaderHighlightLayer Function() create) =>
      _pending.add(create);

  static void unregister(ReaderHighlightLayer layer) => _layers.remove(layer);

  static List<ReaderHighlightLayer> get _layers {
    if (_pending.isNotEmpty) {
      final pending = List.of(_pending);
      _pending.clear();
      for (final create in pending) {
        register(create());
      }
    }
    return _registered;
  }

  static bool get hasLayers => _layers.isNotEmpty;

  @visibleForTesting
  static void resetForTest() {
    _pending.clear();
    _registered.clear();
  }

  /// [plugins] false בשורת מפרש, שבה מצוירות רק השכבות.
  static Listenable sectionListenable(
    ReaderHighlightTarget target,
    int sectionIndex, {
    bool plugins = true,
  }) {
    final sources = <Listenable>[
      if (plugins)
        PluginHighlightRegistry.instance.sectionListenable(
          bookId: target.bookTitle,
          sectionIndex: sectionIndex,
          bookUid: target.bookUid,
        ),
      for (final layer in _layers)
        layer.sectionListenable(target, sectionIndex),
    ];
    return switch (sources.length) {
      0 => const _SilentListenable(),
      1 => sources.single,
      _ => _MergedListenable(sources),
    };
  }

  /// לשער הסנכרון של הפסקאות. סכום של מונים עולים, ולכן משתנה בכל שינוי.
  static int get revision =>
      PluginHighlightRegistry.instance.revision + layersRevision;

  /// כמו [revision] בלי התוספים, לשורת מפרש שמעגנת רק את השכבות.
  static int get layersRevision {
    var revision = 0;
    for (final layer in _layers) {
      revision += layer.revision;
    }
    return revision;
  }

  /// השכבות קודם והתוספים אחריהן, כך שהדגשת תוסף מצוירת מעל.
  static List<PluginHighlight> forSection(
    ReaderHighlightTarget target,
    int sectionIndex,
    Brightness brightness, {
    bool plugins = true,
    String Function()? sourceText,
  }) {
    List<PluginHighlight>? result;
    for (final layer in _layers) {
      final highlights = layer.forSection(
        target,
        sectionIndex,
        brightness,
        sourceText: sourceText,
      );
      if (highlights.isEmpty) continue;
      result = result == null ? highlights : [...result, ...highlights];
    }
    if (plugins) {
      final plugin = pluginHighlights(target, sectionIndex);
      if (plugin.isNotEmpty) {
        result = result == null ? plugin : [...result, ...plugin];
      }
    }
    return result ?? const [];
  }

  /// השכבות של כמה קטעים שמוצגים כטקסט אחד, כמו קטע מפרש של כמה שורות.
  /// כל קטע תופס ב-[joined] את [start] עד [end] (UTF-16), וההדגשות מוזזות לשם.
  static List<PluginHighlight> forLines(
    ReaderHighlightTarget target,
    String joined,
    List<({int section, int start, int end})> lines,
    Brightness brightness,
  ) {
    List<PluginHighlight>? result;
    for (final line in lines) {
      final source = joined.substring(line.start, line.end);
      final highlights = forSection(
        target,
        line.section,
        brightness,
        plugins: false,
        sourceText: () => source,
      );
      if (highlights.isEmpty) continue;
      final before = joined.substring(0, line.start);
      final base = PluginTextOffset(
        grapheme: before.characters.length,
        codePoint: before.runes.length,
        utf16: line.start,
      );
      for (final highlight in highlights) {
        (result ??= []).add(_shifted(highlight, base));
      }
    }
    return result ?? const [];
  }

  /// [highlights] של קטע שתופס ב-[joined] את התחום מ-[start] (UTF-16), כשהם
  /// מוזזים למקומם בטקסט המחובר.
  static List<PluginHighlight> shiftedInto(
    List<PluginHighlight> highlights,
    String joined,
    int start,
  ) {
    final before = joined.substring(0, start);
    final base = PluginTextOffset(
      grapheme: before.characters.length,
      codePoint: before.runes.length,
      utf16: start,
    );
    return [for (final highlight in highlights) _shifted(highlight, base)];
  }

  static PluginHighlight _shifted(PluginHighlight h, PluginTextOffset base) {
    if (base.grapheme == 0 && base.utf16 == 0) return h;
    PluginTextOffset plus(PluginTextOffset o) => PluginTextOffset(
      grapheme: o.grapheme + base.grapheme,
      codePoint: o.codePoint + base.codePoint,
      utf16: o.utf16 + base.utf16,
    );
    final r = h.range;
    return PluginHighlight(
      highlightId: h.highlightId,
      ownerPluginId: h.ownerPluginId,
      bookId: h.bookId,
      bookUid: h.bookUid,
      sectionIndex: h.sectionIndex,
      currentRef: h.currentRef,
      range: PluginTextRangeAnchor(
        layer: r.layer,
        sourceTextHash: null,
        renderedTextHash: null,
        start: plus(r.start),
        end: plus(r.end),
        exactText: r.exactText,
        beforeText: r.beforeText,
        afterText: r.afterText,
        occurrenceIndexInSection: r.occurrenceIndexInSection,
        occurrenceCountInSection: r.occurrenceCountInSection,
        startWordIndex: r.startWordIndex,
        endWordIndex: r.endWordIndex,
        normalizationProfile: r.normalizationProfile,
      ),
      style: h.style,
      metadata: h.metadata,
      status: h.status,
      version: h.version,
      createdAt: h.createdAt,
      updatedAt: h.updatedAt,
    );
  }

  /// הדגשות התוספים בקטע, בלי אלה ששכבה מציירת בעצמה.
  static List<PluginHighlight> pluginHighlights(
    ReaderHighlightTarget target,
    int sectionIndex,
  ) {
    final plugin = PluginHighlightRegistry.instance.getAllHighlights(
      bookId: target.bookTitle,
      sectionIndex: sectionIndex,
      bookUid: target.bookUid,
    );
    if (plugin.isEmpty || _layers.isEmpty) return plugin;
    final shown = [
      for (final highlight in plugin)
        if (!_layers.any((layer) => layer.hidesPluginHighlight(highlight)))
          highlight,
    ];
    return shown.length == plugin.length ? plugin : shown;
  }

  /// עיגון מחדש של התוספים ושל השכבות, מתוך מסלול הסנכרון של הטקסט הראשי.
  static void reanchorSection(
    ReaderHighlightTarget target,
    int sectionIndex, {
    required String sourceText,
    ({String raw, String processed}) Function()? display,
  }) {
    PluginHighlightRegistry.instance.reanchorSection(
      bookId: target.bookTitle,
      sectionIndex: sectionIndex,
      sourceText: sourceText,
      bookUid: target.bookUid,
    );
    reanchorLayers(
      target,
      sectionIndex,
      sourceText: () => sourceText,
      display: display,
    );
  }

  /// האם יש לשכבה כלשהי מה לעגן בקטע.
  static bool layersHaveSection(
    ReaderHighlightTarget target,
    int sectionIndex,
  ) => _layers.any((layer) => layer.hasSection(target, sectionIndex));

  /// עיגון השכבות בלבד, למשל בשורת מפרש. קטע בלי הדגשות אינו עולה דבר.
  static void reanchorLayers(
    ReaderHighlightTarget target,
    int sectionIndex, {
    required String Function() sourceText,
    ({String raw, String processed}) Function()? display,
  }) {
    String? text;
    for (final layer in List.of(_layers)) {
      if (!layer.hasSection(target, sectionIndex)) continue;
      layer.reanchorSection(
        target,
        sectionIndex,
        sourceText: text ??= sourceText(),
        display: display,
      );
    }
  }
}

/// איחוד מאזינים ששווה (==) לאיחוד של אותם מקורות, בשונה מ-[Listenable.merge].
final class _MergedListenable implements Listenable {
  const _MergedListenable(this._sources);

  final List<Listenable> _sources;

  @override
  void addListener(VoidCallback listener) {
    for (final source in _sources) {
      source.addListener(listener);
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    for (final source in _sources) {
      source.removeListener(listener);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is _MergedListenable && listEquals(other._sources, _sources);

  @override
  int get hashCode => Object.hashAll(_sources);
}

final class _SilentListenable implements Listenable {
  const _SilentListenable();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
