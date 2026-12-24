import 'package:flutter/foundation.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/book_common/highlights/section_channels.dart';
import 'package:otzaria/marker/legacy/legacy_marker_plugin.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_paint.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_reveal_service.dart';

/// סימוני המרקר כשכבת הדגשה של הקורא, מעל [MarkerBookCache].
final class MarkerReaderLayer extends ReaderHighlightLayer {
  MarkerReaderLayer({
    MarkerBookCache Function()? cache,
    PluginHighlightRevealService? reveal,
  }) : _cacheOf = cache ?? (() => MarkerBookCache.instance),
       _reveal = reveal ?? PluginHighlightRevealService.instance;

  static bool _installed = false;

  /// נקרא מ-initState של מסכי הספר. השכבה נבנית בבקשה הראשונה של מסלול ציור,
  /// והסימונים נטענים רק בבקשה הראשונה של ספר.
  static void ensureRegistered() {
    if (_installed) return;
    _installed = true;
    ReaderHighlights.registerLazy(MarkerReaderLayer.new);
  }

  final MarkerBookCache Function() _cacheOf;
  final PluginHighlightRevealService _reveal;
  // כל קטע מאזין למטמון פעם אחת, והשורות שלו דרכו.
  late final SectionChannels<_SectionKey> _channels = SectionChannels(
    source: (key) => _cache.sectionListenable(
      bookTitle: key.title,
      bookUid: key.uid,
      sectionIndex: key.section,
    ),
    onListen: (_) {
      if (!_channels.isEmpty) return;
      _revealed = _reveal.highlight;
      _reveal.addListener(_onRevealChanged);
    },
    onIdle: () => _reveal.removeListener(_onRevealChanged),
  );
  PluginHighlight? _revealed;

  MarkerBookCache get _cache => _cacheOf();

  static _SectionKey _keyOf(ReaderHighlightTarget target, int sectionIndex) => (
    title: target.bookTitle,
    uid: switch (target.bookUid) {
      final uid? => markerBookUid(uid, target.bookVersion),
      null => null,
    },
    section: sectionIndex,
  );

  @override
  Listenable sectionListenable(
    ReaderHighlightTarget target,
    int sectionIndex,
  ) => _channels.listenable(_keyOf(target, sectionIndex));

  @override
  List<PluginHighlight> forSection(
    ReaderHighlightTarget target,
    int sectionIndex,
    Brightness brightness, {
    String Function()? sourceText,
  }) {
    final key = _keyOf(target, sectionIndex);
    return _cache.paint(
      bookTitle: key.title,
      bookUid: key.uid,
      sectionIndex: sectionIndex,
      brightness: brightness,
      sourceText: sourceText,
    );
  }

  @override
  int get revision => _cache.revision;

  @override
  bool hasSection(ReaderHighlightTarget target, int sectionIndex) =>
      _hasMark(_keyOf(target, sectionIndex));

  bool _hasMark(_SectionKey key, [String? markId]) {
    final marks = _cache.marksInSection(
      bookTitle: key.title,
      bookUid: key.uid,
      sectionIndex: key.section,
    );
    return markId == null
        ? marks.isNotEmpty
        : marks.any((mark) => mark.id == markId);
  }

  @override
  void reanchorSection(
    ReaderHighlightTarget target,
    int sectionIndex, {
    required String sourceText,
    ({String raw, String processed}) Function()? display,
  }) {
    final key = _keyOf(target, sectionIndex);
    _cache.reanchorSection(
      bookTitle: key.title,
      bookUid: key.uid,
      sectionIndex: sectionIndex,
      sourceText: sourceText,
      display: display,
    );
  }

  /// הדגשה של התוסף הישן שיובאה למרקר מצוירת ונלחצת מהמרקר בלבד. רשימת
  /// המיובאים נקראת רק כשיש לתוסף הדגשה כזו.
  @override
  bool hidesPluginHighlight(PluginHighlight highlight) =>
      highlight.ownerPluginId == kLegacyMarkerPluginId &&
      _cache.legacyIds().contains(highlight.highlightId);

  /// הבלטה של סימון (מעבר מרשימת המרקר) בונה מחדש רק את הקטעים שלו.
  void _onRevealChanged() {
    final previous = _revealed;
    final current = _reveal.highlight;
    _revealed = current;
    final ids = {
      for (final highlight in [previous, current])
        if (highlight != null &&
            highlight.ownerPluginId == kMarkerHighlightOwner)
          highlight.highlightId,
    };
    if (ids.isEmpty) return;
    _channels.notifyWhere((key) => ids.any((id) => _hasMark(key, id)));
  }
}

typedef _SectionKey = ({String title, String? uid, int section});
