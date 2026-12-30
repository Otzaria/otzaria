import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/plugins/services/plugin_highlight_anchor_service.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/plugin_highlight_reveal_service.dart';

/// הספר שמסלול ציור מבקש את הדגשותיו: הספר הנקרא או מפרש שלצדו.
/// [bookVersion] — שם המהדורה החלופית, שחולקת עם הספר את המזהה.
typedef ReaderHighlightTarget = ({
  String bookTitle,
  String? bookUid,
  String? bookVersion,
});

/// מקור הדגשות של התוכנה עצמה (המרקר), שמצויר לצד הדגשות התוספים. הקריאות
/// סינכרוניות ומהזיכרון, וההדגשות כבר ממוקמות ב-`sourceText` של התצוגה.
abstract interface class ReaderHighlightLayer {
  /// קריאות עם אותם ארגומנטים שוות (==), כדי ש-ListenableBuilder לא יירשם
  /// מחדש בכל בנייה.
  Listenable sectionListenable(ReaderHighlightTarget target, int sectionIndex);

  /// כל שינוי, לתצוגה שמצוירת כולה יחד.
  Listenable get changes;

  List<PluginHighlight> forSection(
    ReaderHighlightTarget target,
    int sectionIndex, {
    String Function()? sourceText,
  });

  List<PluginHighlight> forPdfPage(
    PdfBook book,
    int page, {
    String Function()? sourceText,
  });

  /// הדגשת תוסף שהשכבה מציירת בעצמה, ולכן לא תצויר ולא תילחץ פעמיים.
  bool hidesPluginHighlight(PluginHighlight highlight);
}

/// נקודת הקריאה היחידה של מסלולי הציור, בכל התצוגות.
abstract final class ReaderHighlights {
  static PluginHighlightRegistry get _registry =>
      PluginHighlightRegistry.instance;

  static ReaderHighlightLayer Function()? _createLayer;
  static ReaderHighlightLayer? _layer;

  /// [create] רץ רק בבקשה הראשונה של מסלול ציור.
  static set layer(ReaderHighlightLayer Function()? create) {
    _createLayer = create;
    _layer = null;
  }

  static ReaderHighlightLayer? get _current => _layer ??= _createLayer?.call();

  static Listenable sectionListenable(
    ReaderHighlightTarget target,
    int sectionIndex,
  ) => _merged(
    _registry.sectionListenable(
      bookId: target.bookTitle,
      sectionIndex: sectionIndex,
      bookUid: target.bookUid,
    ),
    _current?.sectionListenable(target, sectionIndex),
  );

  static Listenable _merged(Listenable plugins, Listenable? layer) =>
      layer == null ? plugins : _MergedListenable(plugins, layer);

  /// לשער הסנכרון של הפסקאות: משתנה בכל שינוי.
  static int get revision => _registry.revision;

  /// ההדגשות של הקטע. עם [sourceText] הן ממוקמות בו, והדגשה שאינה נמצאת בו
  /// בוודאות נשמטת; הרשומות עצמן אינן משתנות.
  static List<PluginHighlight> forSection(
    ReaderHighlightTarget target,
    int sectionIndex, {
    String Function()? sourceText,
  }) => _joined(
    _current?.forSection(target, sectionIndex, sourceText: sourceText),
    pluginsInSection(target, sectionIndex, sourceText: sourceText),
  );

  static List<PluginHighlight> _joined(
    List<PluginHighlight>? layer,
    List<PluginHighlight> plugins,
  ) => layer == null || layer.isEmpty
      ? plugins
      : plugins.isEmpty
      ? layer
      : ([...layer, ...plugins]..sort(PluginHighlight.paintOrder));

  /// כמו [forSection], הדגשות התוספים בלבד: למה שנמסר לתוספים.
  static List<PluginHighlight> pluginsInSection(
    ReaderHighlightTarget target,
    int sectionIndex, {
    String Function()? sourceText,
  }) => _located(
    _registry.getAllHighlights(
      bookId: target.bookTitle,
      sectionIndex: sectionIndex,
      bookUid: target.bookUid,
      includeStale: sourceText != null,
    ),
    sourceText,
  );

  static List<PluginHighlight> _located(
    List<PluginHighlight> highlights,
    String Function()? sourceText,
  ) {
    final layer = _current;
    if (highlights.isNotEmpty &&
        layer != null &&
        highlights.any(layer.hidesPluginHighlight)) {
      highlights = [
        for (final highlight in highlights)
          if (!layer.hidesPluginHighlight(highlight)) highlight,
      ];
    }
    if (highlights.isEmpty || sourceText == null) return highlights;
    final text = sourceText();
    return [
      for (final highlight in highlights) ?_locations.locate(highlight, text),
    ];
  }

  /// ההדגשות של עמוד PDF ([page] מ-1), ממוקמות בטקסט שחולץ ממנו כמו
  /// ב-[forSection].
  static List<PluginHighlight> forPdfPage(
    PdfBook book,
    int page, {
    String Function()? sourceText,
  }) => _joined(
    _current?.forPdfPage(book, page, sourceText: sourceText),
    pluginsInPdfPage(book, page, sourceText: sourceText),
  );

  /// כמו [forPdfPage], הדגשות התוספים בלבד.
  static List<PluginHighlight> pluginsInPdfPage(
    PdfBook book,
    int page, {
    String Function()? sourceText,
  }) => _located(
    _registry.getAllHighlights(
      bookId: book.title,
      sectionIndex: page,
      bookUid: PluginBookIdentity.uidOf(book),
      pdf: true,
      includeStale: sourceText != null,
    ),
    sourceText,
  );

  /// כל שינוי בהדגשות או בהדגשה המובלטת, לתצוגה שמצוירת כולה יחד.
  static Listenable get changes => _merged(_pluginChanges, _current?.changes);

  static final Listenable _pluginChanges = Listenable.merge([
    PluginHighlightRegistry.instance,
    PluginHighlightRevealService.instance,
  ]);

  /// הדגשות של כמה קטעים שמוצגים כטקסט אחד, כמו קטע מפרש של כמה שורות.
  /// כל קטע תופס ב-[joined] את [start] עד [end] (UTF-16), וההדגשות מוזזות לשם.
  static List<PluginHighlight> forLines(
    ReaderHighlightTarget target,
    String joined,
    List<({int section, int start, int end})> lines,
  ) => [
    for (final line in lines)
      ...shiftedInto(
        forSection(
          target,
          line.section,
          sourceText: () => joined.substring(line.start, line.end),
        ),
        joined,
        line.start,
      ),
  ];

  /// [highlights] של קטע שתופס ב-[joined] את התחום מ-[start] (UTF-16), כשהם
  /// מוזזים למקומם בטקסט המחובר.
  static List<PluginHighlight> shiftedInto(
    List<PluginHighlight> highlights,
    String joined,
    int start,
  ) {
    if (start == 0 || highlights.isEmpty) return highlights;
    final before = joined.substring(0, start);
    final base = PluginTextOffset(
      grapheme: before.characters.length,
      codePoint: before.runes.length,
      utf16: start,
    );
    PluginTextOffset plus(PluginTextOffset o) => PluginTextOffset(
      grapheme: o.grapheme + base.grapheme,
      codePoint: o.codePoint + base.codePoint,
      utf16: o.utf16 + base.utf16,
    );
    return [
      for (final highlight in highlights)
        highlight.withRange(
          highlight.range.movedTo(
            plus(highlight.range.start),
            plus(highlight.range.end),
          ),
        ),
    ];
  }

  /// עיגון מחדש של הרשומות מול הטקסט הראשי, מתוך מסלול הסנכרון שלו. מהדורה
  /// חלופית אינה הטקסט שההדגשות נשמרו בו, והיא רק מצוירת.
  static void reanchorSection(
    ReaderHighlightTarget target,
    int sectionIndex, {
    required String sourceText,
  }) {
    if (target.bookVersion != null) return;
    _registry.reanchorSection(
      bookId: target.bookTitle,
      sectionIndex: sectionIndex,
      sourceText: sourceText,
      bookUid: target.bookUid,
    );
  }

  static final _locations = _HighlightLocations();
}

/// איחוד ששווה (==) לאיחוד של אותם מקורות, בשונה מ-[Listenable.merge].
final class _MergedListenable implements Listenable {
  const _MergedListenable(this._a, this._b);

  final Listenable _a, _b;

  @override
  void addListener(VoidCallback listener) {
    _a.addListener(listener);
    _b.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    _a.removeListener(listener);
    _b.removeListener(listener);
  }

  @override
  bool operator ==(Object other) =>
      other is _MergedListenable && other._a == _a && other._b == _b;

  @override
  int get hashCode => Object.hash(_a, _b);
}

/// מיקום הדגשות בטקסט שתצוגה מציגה, שמור כל עוד הרשומה קיימת: בנייה חוזרת
/// של אותה שורה מקבלת את אותם מופעים ואינה מחפשת שוב.
final class _HighlightLocations {
  static const _anchors = PluginHighlightAnchorService();
  final _entries = Expando<({String text, PluginHighlight? found})>();

  PluginHighlight? locate(PluginHighlight highlight, String text) {
    // הדגשת שורה שלמה (החתימה הישנה) אינה תלויה בטקסט.
    if (highlight.range.exactText.isEmpty) return highlight;
    final known = _entries[highlight];
    if (known != null && known.text == text) return known.found;
    final found = _resolve(highlight, text);
    _entries[highlight] = (text: text, found: found);
    return found;
  }

  static PluginHighlight? _resolve(PluginHighlight highlight, String text) {
    if (text.isEmpty) return null;
    try {
      // מהעוגן שהתוסף שמר, ולא ממקום שחושב לנוסח קודם: א←ב←ג הוא א←ג.
      final result = _anchors.resolve(
        anchor: highlight.savedRange ?? highlight.range,
        sourceText: text,
      );
      final range = result.range;
      if (result.status != 'active' || range == null) return null;
      return identical(range, highlight.range) && highlight.status == 'active'
          ? highlight
          : highlight.withRange(range);
    } on FormatException {
      return null;
    }
  }
}
