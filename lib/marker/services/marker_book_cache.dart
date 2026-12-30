import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:otzaria/book_common/highlights/section_channels.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/book_common/text_anchor/range_anchor_locator.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
import 'package:otzaria/marker/services/marker_library_check.dart';
import 'package:otzaria/marker/services/marker_paint.dart';
import 'package:otzaria/marker/services/marker_locator.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';

/// סימוני הספרים הפתוחים, לציור. ספר נטען בבקשה הראשונה ומתעדכן מ-[MarkerChanges];
/// כל פסקה מודיעה רק כשהציור שלה משתנה, כמו בהדגשות התוספים.
class MarkerBookCache {
  MarkerBookCache({
    MarkerRepository? repository,
    MarkerChanges? changes,
    MarkerSettings? settings,
    MarkerBookIndex? Function()? catalog,
  }) : _repository = repository ?? MarkerRepository(),
       _changesSource = changes ?? MarkerChanges.instance,
       _settingsSource = settings,
       _catalog = catalog ?? _libraryCatalog;

  static MarkerBookCache? _instance;
  static MarkerBookCache get instance => _instance ??= MarkerBookCache();

  /// בדיקות מחליפות את המטמון ומחזירות את הקודם; זה שהוחלף נסגר ב-[dispose].
  @visibleForTesting
  static set instance(MarkerBookCache cache) => _instance = cache;

  /// הקטלוג נטען או התחלף: סימון שמזהה ספרו התחלף מוצג או מוסתר לפיו. בלי
  /// מטמון שכבר נוצר אינו בונה דבר ואינו נוגע במסד.
  static void catalogChanged() => _instance?._onCatalogChanged();

  @visibleForTesting
  static bool get hasInstance => _instance != null;

  static const int _maxBooks = 64;

  /// טעינה שנכשלה (מסד נעול, העברת ספרייה) מנוסה שוב אחרי המתנה שמכפילה את עצמה.
  static const Duration _retryDelay = Duration(seconds: 2);
  static const int _maxRetryDoublings = 5;

  final MarkerRepository _repository;
  final MarkerChanges _changesSource;
  final MarkerSettings? _settingsSource;

  /// הקטלוג שמאשר קישור סימון לספר; null כשהספרייה עוד לא נטענה.
  final MarkerBookIndex? Function() _catalog;

  static MarkerBookIndex? _libraryCatalog() {
    final library = DataRepository.loadedLibrary;
    return library == null ? null : MarkerBookIndex.of(library);
  }

  final LinkedHashMap<_BookKey, _BookEntry> _entries = LinkedHashMap();
  final Map<String, _BookNotifier> _notifiers = {};
  late final SectionChannels<_SectionKey> _sections = SectionChannels(
    onListen: (_) => _attach(),
  );
  StreamSubscription<MarkerChange>? _changes;
  bool _listeningToSettings = false;
  final _paintChanges = _Notifier();

  MarkerSettings get _settings => _settingsSource ?? MarkerSettings.instance;

  /// מודיע בכל שינוי שמשפיע על הציור, בכל ספר.
  Listenable get paintListenable => _paintChanges;

  /// מודיע כשהציור של [bookTitle] משתנה בפסקה כלשהי; שורה — [sectionListenable].
  Listenable listenable(String bookTitle) => _notifierOf(bookTitle).paint;

  /// מודיע רק כשהציור של פסקה [sectionIndex] משתנה; פלטה ונראות — בכל הפסקאות.
  Listenable sectionListenable({
    required String bookTitle,
    String? bookUid,
    required int sectionIndex,
    bool pdf = false,
  }) => _sections.listenable((
    book: (title: bookTitle, uid: bookUid, pdf: pdf),
    section: sectionIndex,
  ));

  /// מודיע על כל שינוי בסימוני [bookTitle], גם בהערה או בתגית.
  Listenable contentListenable(String bookTitle) =>
      _notifierOf(bookTitle).content;

  _BookNotifier _notifierOf(String bookTitle) {
    _attach();
    return _notifiers.putIfAbsent(bookTitle, _BookNotifier.new);
  }

  /// הסימונים של הספר אם כבר נטענו; אחרת מתחיל טעינה ומחזיר null.
  List<MarkerHighlight>? marksOf(
    String bookTitle,
    String? bookUid, {
    bool pdf = false,
  }) => _touch((title: bookTitle, uid: bookUid, pdf: pdf))?.marks;

  /// הרשומה של ספר שנטען, אחרונה בתור הפינוי; ספר שלא נטען מתחיל להיטען.
  _BookEntry? _touch(_BookKey key) {
    _attach();
    final entry = _entries.remove(key);
    if (entry != null) {
      _entries[key] = entry;
      // טעינה שנכשלה מנוסה שוב רק כשההמתנה שלה עברה, לא בכל ציור.
      if (entry.failed && entry.retry == null && entry.loading == null) {
        entry.loading = _load(key);
      }
      return entry.loaded ? entry : null;
    }
    unawaited(ensureLoaded(key.title, key.uid, pdf: key.pdf));
    return null;
  }

  Future<List<MarkerHighlight>> ensureLoaded(
    String bookTitle,
    String? bookUid, {
    bool pdf = false,
  }) {
    _attach();
    final key = (title: bookTitle, uid: bookUid, pdf: pdf);
    final entry = _entries[key];
    if (entry != null && entry.loaded) return Future.value(entry.marks);
    return (entry ?? _put(key)).loading ??= _load(key);
  }

  /// ספר שמישהו מאזין לו אינו נדחק: הוא מוצג, וציור בלעדיו היה ריק עד שייטען.
  _BookEntry _put(_BookKey key) {
    final entry = _BookEntry();
    _entries[key] = entry;
    var excess = _entries.length - _maxBooks;
    if (excess <= 0) return entry;
    for (final old in _entries.keys.toList()) {
      if (excess <= 0) break;
      if (old == key || _listened(old)) continue;
      _entries.remove(old)!.retry?.cancel();
      _forgetNotifier(old.title);
      excess--;
    }
    return entry;
  }

  bool _listened(_BookKey key) =>
      _sections.keys.any((listened) => listened.book == key) ||
      !(_notifiers[key.title]?.idle ?? true);

  Future<List<MarkerHighlight>> _load(_BookKey key) async {
    final entry = _entries[key] ?? _put(key);
    final generation = ++entry.generation;
    List<MarkerHighlight> marks;
    bool movedId;
    try {
      final loaded = await _repository.loadBook(
        bookTitle: key.title,
        bookUid: key.uid,
        pdf: key.pdf,
      );
      movedId = loaded.any(
        (mark) => _matchOf(mark, key) == MarkerBookMatch.movedId,
      );
      marks = [
        for (final mark in loaded)
          if (_shows(mark, key)) mark,
      ];
    } catch (error, stackTrace) {
      // הקורא ממשיך עם מה שכבר הוצג, וספר שלא נטען נשאר לא טעון עד הניסיון הבא.
      debugPrint('MarkerBookCache: loading "${key.title}" failed: $error');
      debugPrintStack(stackTrace: stackTrace, maxFrames: 5);
      if (generation == entry.generation && identical(_entries[key], entry)) {
        entry.loading = null;
        _scheduleRetry(key, entry);
      }
      return entry.marks ?? const [];
    }
    // מה שנשאר לבדוק מהפעלה קודמת קובע מה מותר לצייר כבר בציור הראשון.
    if (marks.isNotEmpty && !key.pdf) await MarkerLibraryCheck.restored;
    if (generation != entry.generation) return marks;
    if (!identical(_entries[key], entry)) {
      // הספר נדחק מהמטמון בזמן הטעינה: מי שמחכה לו יבקש אותו שוב.
      _notifySections(key, _sectionsOf(marks));
      return marks;
    }
    final before = entry.marks;
    entry
      ..reset(marks)
      ..movedId = movedId
      ..setWaiting(_isWaiting(key))
      ..loading = null
      ..failures = 0
      ..failed = false;
    entry.retry?.cancel();
    entry.retry = null;
    // טעינה שלא שינתה דבר (ספר בלי סימונים, ייבוא לספר אחר) אינה מודיעה.
    if (!listEquals(before ?? const [], marks)) {
      _repainted(key, entry, _changedSections(before ?? const [], marks));
    }
    return marks;
  }

  /// הניסיון הבא: כשההמתנה נגמרת אם מישהו מאזין לספר, ואחרת בבקשה הבאה שלו.
  void _scheduleRetry(_BookKey key, _BookEntry entry) {
    final delay =
        _retryDelay * (1 << min(entry.failures++, _maxRetryDoublings));
    entry.failed = true;
    entry.retry?.cancel();
    entry.retry = Timer(delay, () {
      entry.retry = null;
      if (!identical(_entries[key], entry) || entry.loading != null) return;
      if (_listened(key)) {
        entry.loading = _load(key);
      } else {
        // תצוגה שמצוירת כולה יחד (צורת הדף, PDF) אינה מאזינה לספר, ותבקש שוב.
        _paintChanges.changed();
      }
    });
  }

  /// מזהי ההדגשות של התוסף הישן שיובאו, בכל הספרים וגם כאלה שנמחקו מאז.
  /// המזהים ייחודיים, ולכן גם ספר ששמו השתנה אינו מצייר את עותק התוסף.
  Set<String>? _legacy;
  Future<void>? _legacyLoading;

  /// עולה כשהרשימה שבטעינה כבר אינה נכונה (מסד שהוחלף, ייבוא): תוצאתה נזרקת.
  int _legacyGeneration = 0;

  void _reloadLegacy() {
    _legacyGeneration++;
    _legacyLoading = _loadLegacy();
  }

  Future<void> _loadLegacy() async {
    final generation = _legacyGeneration;
    try {
      final ids = await _repository.allImportedLegacyIds();
      if (generation != _legacyGeneration) return;
      final before = _legacy;
      _legacy = ids;
      if (!setEquals(before ?? const {}, ids)) _notifyAll();
    } catch (error) {
      if (generation != _legacyGeneration) return;
      // כשל אינו מסתיר דבר: הדגשות התוסף פשוט מצוירות כמקודם.
      debugPrint('MarkerBookCache: reading the old plugin ids failed: $error');
      _legacy ??= const {};
    } finally {
      if (generation == _legacyGeneration) _legacyLoading = null;
    }
  }

  static MarkerBookMatch _matchOf(MarkerHighlight mark, _BookKey key) =>
      markerBookMatch(
        mark.bookUid,
        key.uid,
        markSource: mark.bookSource,
        markTitle: mark.bookTitle,
        bookTitle: key.title,
      );

  /// סימון מוצג בספר כשהמזהה והכותרת מתאימים. מזהה `id:` שהתחלף באותה
  /// כותרת — רק כשהקטלוג מאשר; בלי קטלוג אין ניחוש, והוא מוסתר עד שייטען.
  bool _shows(MarkerHighlight mark, _BookKey key) =>
      switch (_matchOf(mark, key)) {
        MarkerBookMatch.same => true,
        MarkerBookMatch.movedId => switch (_catalog()) {
          final catalog? =>
            catalog.holds(key.title, key.uid!) &&
                catalog.confirms(mark, bookTitle: key.title, bookUid: key.uid!),
          null => false,
        },
        MarkerBookMatch.renamed || MarkerBookMatch.other => false,
      };

  /// ספרים שיש בהם סימון שמזהה ספרו התחלף נטענים מחדש: הקריאה אינה כותבת,
  /// והציור משתנה רק אם ההחלטה השתנתה.
  void _onCatalogChanged() {
    for (final entry in _entries.entries.toList()) {
      final book = entry.value;
      if (!book.movedId || !book.loaded || book.loading != null) continue;
      book.loading = _load(entry.key);
    }
  }

  bool _visible(String bookTitle, String? bookUid, bool pdf) =>
      _settings.showHighlights &&
      !_settings.isBookHidden(bookTitle, pdf: pdf, bookUid: bookUid);

  /// מה לצייר בפסקה [sectionIndex] של הספר. [sourceText] — טקסט הפסקה כפי
  /// שהתצוגה הקוראת מציגה אותו: כל סימון מאותר בו בנפרד, בלי לשנות את העוגן
  /// השמור ובלי להודיע לאיש, ולכן שתי תצוגות עם טקסט שונה אינן מעירות זו את זו.
  /// בלי טקסט מצויר המיקום השמור. ספר שממתין לבדיקה אחרי עדכון ספרייה מצויר
  /// רק בפסקאות שלא השתנו, ובלי ניחוש, עד שהיא מסתיימת.
  List<PluginHighlight> paint({
    required String bookTitle,
    String? bookUid,
    required int sectionIndex,
    required Brightness brightness,
    bool pdf = false,
    String Function()? sourceText,
  }) {
    if (!_visible(bookTitle, bookUid, pdf)) return const [];
    final entry = _touch((title: bookTitle, uid: bookUid, pdf: pdf));
    final marks = entry?.inSection(sectionIndex) ?? const [];
    if (marks.isEmpty) return const [];
    // טקסט ריק הוא טעינה שלא הושלמה, ואיתור מולו היה מסתיר הכול.
    final text = sourceText?.call();
    final usable = text == null || text.isEmpty ? null : text;
    return entry!.paint.putIfAbsent(
      (section: sectionIndex, brightness: brightness, text: usable),
      () => markerSectionPaint(
        highlights: entry.located(sectionIndex, usable, marks),
        sectionIndex: sectionIndex,
        palette: _settings.palette,
        brightness: brightness,
      ),
    );
  }

  /// הסימונים שיש להם מקטע בפסקה, בכל מצב עוגן.
  List<MarkerHighlight> marksInSection({
    required String bookTitle,
    String? bookUid,
    required int sectionIndex,
    bool pdf = false,
  }) =>
      _touch((
        title: bookTitle,
        uid: bookUid,
        pdf: pdf,
      ))?.inSection(sectionIndex) ??
      const [];

  /// מזהי ההדגשות של התוסף הישן שיובאו. נטענים רק כשיש לתוסף מה לצייר;
  /// עד אז הרשימה ריקה.
  Set<String> legacyIds() {
    _attach();
    final ids = _legacy;
    if (ids != null) return ids;
    _legacyLoading ??= _loadLegacy();
    return const {};
  }

  void _attach() {
    // מזהי התוסף הישן נטענים עם הספר הראשון, כדי שהעותק שלו לא יהבהב.
    if (_legacy == null) _legacyLoading ??= _loadLegacy();
    _changes ??= _changesSource.stream.listen(_onChange);
    if (!_listeningToSettings) {
      _listeningToSettings = true;
      _paintInputs = _currentPaintInputs();
      _hiddenBooks = _settings.hiddenBooks.toSet();
      _settings.addListener(_onSettingsChanged);
      MarkerLibraryCheck.waitingChanges.addListener(_onWaitingChanged);
    }
  }

  /// הבדיקה אחרי עדכון ספרייה קוראת רק ספרי טקסט.
  static bool _isWaiting(_BookKey key) =>
      !key.pdf && MarkerLibraryCheck.isWaiting(key.uid);

  /// ספר שנכנס להמתנה מצויר לפיה בציור הבא שלו, בלי הודעה; בסיום הבדיקה
  /// מצוירות מחדש רק הפסקאות שהיה בהן סימון שלא צויר.
  void _onWaitingChanged() {
    for (final MapEntry(:key, value: entry) in _entries.entries.toList()) {
      final waiting = _isWaiting(key);
      if (waiting == entry.waiting) continue;
      entry.setWaiting(waiting);
      final held = {...entry.held};
      entry.forgetAll();
      if (!waiting) _notifySections(key, held);
    }
  }

  /// שינוי עם הסימונים שנשמרו מעדכן רק אותם; בלי ([MarkerChange.all] —
  /// ייבוא ושחזור) הספר נטען מחדש.
  void _onChange(MarkerChange change) {
    // ייבוא ושחזור רושמים מזהים של התוסף הישן, גם באמצע הטעינה הראשונה;
    // הרשימה הקודמת נשארת עד שהחדשה מגיעה, כדי שעותק התוסף לא יהבהב.
    if (change.isAll && (_legacy != null || _legacyLoading != null)) {
      _reloadLegacy();
    }
    for (final key in _entries.keys.toList()) {
      if (!change.affects(key.title, key.uid)) continue;
      final entry = _entries[key]!;
      final saved = change.saved;
      if (saved == null || !entry.loaded || entry.loading != null) {
        entry.loading = _load(key);
      } else {
        _applyDelta(key, entry, saved, change.removedIds);
      }
    }
  }

  void _applyDelta(
    _BookKey key,
    _BookEntry entry,
    List<MarkerHighlight> saved,
    Set<String> removedIds,
  ) {
    bool belongs(MarkerHighlight mark) =>
        mark.pdf == key.pdf &&
        (mark.bookTitle == key.title ||
            (key.uid != null && mark.bookUid == key.uid)) &&
        _shows(mark, key);
    final sections = <int>{};
    for (final mark in saved) {
      if (mark.pdf == key.pdf &&
          _matchOf(mark, key) == MarkerBookMatch.movedId) {
        entry.movedId = true;
      }
      final old = entry.byId(mark.id);
      if (removedIds.contains(mark.id) || !belongs(mark)) {
        if (old != null) sections.addAll(_sectionsOf([entry.remove(old.id)!]));
        continue;
      }
      entry.put(mark);
      if (old == null || !_samePaint(old, mark)) {
        sections.addAll(_sectionsOf([mark, ?old]));
      }
    }
    for (final id in removedIds) {
      final old = entry.remove(id);
      if (old != null) sections.addAll(_sectionsOf([old]));
    }
    _repainted(key, entry, sections);
  }

  /// מעדכן את מי שמאזין אחרי שהסימונים של [key] הוחלפו: הפסקאות ב-[sections]
  /// מצוירות מחדש, ושינוי שאינו בציור (הערה, תגית) מודיע רק על התוכן.
  void _repainted(_BookKey key, _BookEntry entry, Set<int> sections) {
    if (sections.isEmpty) {
      _notifiers[key.title]?.content.changed();
      return;
    }
    entry.forgetSections(sections);
    _notifySections(key, sections);
  }

  /// הפסקאות שהציור שלהן שונה בין [before] ל-[after].
  static Set<int> _changedSections(
    List<MarkerHighlight> before,
    List<MarkerHighlight> after,
  ) {
    final old = {for (final mark in before) mark.id: mark};
    final sections = <int>{};
    for (final mark in after) {
      final previous = old.remove(mark.id);
      if (previous != null && _samePaint(previous, mark)) continue;
      sections.addAll(_sectionsOf([mark, ?previous]));
    }
    return sections..addAll(_sectionsOf(old.values));
  }

  static Set<int> _sectionsOf(Iterable<MarkerHighlight> marks) => {
    for (final mark in marks)
      for (final segment in mark.segments) segment.sectionIndex,
  };

  /// מה שהציור והלחיצה תלויים בו; הערה, תגית, מועדף או עיצוב לרשימות אינם
  /// מציירים מחדש.
  static bool _samePaint(MarkerHighlight a, MarkerHighlight b) {
    if (a.colorId != b.colorId ||
        a.colorHex != b.colorHex ||
        a.createdAt != b.createdAt ||
        a.segments.length != b.segments.length) {
      return false;
    }
    for (var i = 0; i < a.segments.length; i++) {
      final x = a.segments[i];
      final y = b.segments[i];
      if (x.sectionIndex != y.sectionIndex ||
          x.status != y.status ||
          x.start != y.start ||
          x.end != y.end ||
          x.range.start.utf16 != y.range.start.utf16 ||
          x.range.end.utf16 != y.range.end.utf16 ||
          x.range.exactText != y.range.exactText) {
        return false;
      }
    }
    return true;
  }

  /// הסדר שהמסד מחזיר: לפי הפסקה הראשונה ואז לפי זמן היצירה.
  static int _byPosition(MarkerHighlight a, MarkerHighlight b) {
    final bySection = a.segments.first.sectionIndex.compareTo(
      b.segments.first.sectionIndex,
    );
    return bySection != 0 ? bySection : a.createdAt.compareTo(b.createdAt);
  }

  /// מה שהציור תלוי בו מתוך ההגדרות; שינוי בשאר (כמו סדר הרשימה) אינו
  /// מצייר מחדש את הספרים הפתוחים, והסתרת ספר מציירת מחדש רק אותו.
  Object? _paintInputs;
  Set<String> _hiddenBooks = const {};

  void _onSettingsChanged() {
    final inputs = _currentPaintInputs();
    final hidden = _settings.hiddenBooks.toSet();
    final toggled = hidden
        .difference(_hiddenBooks)
        .union(_hiddenBooks.difference(hidden));
    _hiddenBooks = hidden;
    if (inputs != _paintInputs) {
      _paintInputs = inputs;
      _invalidatePaint();
    } else if (toggled.isNotEmpty) {
      // הנראות נבדקת לפני הזיכרון של הציור, ולכן אין מה לנקות.
      _paintChanges.changed();
      for (final hiddenKey in toggled) {
        final book = MarkerSettings.bookOfHiddenKey(hiddenKey);
        // כמו [MarkerSettings.isBookHidden]: מפתח לפי מזהה חל גם על ספר ששמו
        // השתנה, ועל ספר באותה כותרת שאין לו מזהה.
        bool affected(_BookKey key) =>
            key.pdf == book.pdf &&
            switch (book.uid) {
              null => key.title == book.title,
              final uid =>
                key.uid == uid || (key.uid == null && key.title == book.title),
            };
        final titles = {
          book.title,
          for (final key in [
            ..._entries.keys,
            for (final s in _sections.keys) s.book,
          ])
            if (affected(key)) key.title,
        };
        for (final title in titles) {
          _notifiers[title]?.changed();
        }
        _sections.notifyWhere((key) => affected(key.book));
      }
    }
  }

  Object _currentPaintInputs() => (_settings.palette, _settings.showHighlights);

  void _invalidatePaint() {
    for (final entry in _entries.values) {
      entry.paint.clear();
    }
    _notifyAll();
  }

  void _notifyAll() {
    _paintChanges.changed();
    for (final notifier in _notifiers.values.toList()) {
      notifier.changed();
    }
    _sections.notifyAll();
  }

  void _notifySections(_BookKey key, Set<int> sections) {
    if (sections.isEmpty) return;
    _paintChanges.changed();
    _notifiers[key.title]?.changed();
    _fire(key, sections);
  }

  void _fire(_BookKey key, Iterable<int> sections) {
    for (final section in sections) {
      _sections.notify((book: key, section: section));
    }
  }

  /// שוכח את כל מה שנטען — אחרי שהמסד הוחלף (העברת ספרייה, שחזור).
  void clear() {
    _cancelRetries();
    _entries.clear();
    _legacy = null;
    _legacyGeneration++;
    _legacyLoading = null;
    _invalidatePaint();
    for (final title in _notifiers.keys.toList()) {
      _forgetNotifier(title);
    }
  }

  /// מודיע של ספר שאיש אינו מאזין לו ואינו במטמון — כדי שלא יצטברו.
  void _forgetNotifier(String title) {
    if (_entries.keys.any((key) => key.title == title)) return;
    if (_notifiers[title]?.idle ?? false) _notifiers.remove(title);
  }

  @visibleForTesting
  void dispose() {
    _changes?.cancel();
    _changes = null;
    if (_listeningToSettings) {
      _settings.removeListener(_onSettingsChanged);
      MarkerLibraryCheck.waitingChanges.removeListener(_onWaitingChanged);
    }
    _listeningToSettings = false;
    _cancelRetries();
    _entries.clear();
    _legacyGeneration++;
    _legacyLoading = null;
  }

  void _cancelRetries() {
    for (final entry in _entries.values) {
      entry.retry?.cancel();
    }
  }
}

typedef _BookKey = ({String title, String? uid, bool pdf});
typedef _SectionKey = ({_BookKey book, int section});

/// סימוני ספר אחד, עם אינדקס לפי פסקה: ציור ושאילתה של פסקה אינם סורקים את
/// כל הספר, ושינוי מעדכן רק את הפסקאות של הסימון.
class _BookEntry {
  Future<List<MarkerHighlight>>? loading;
  int generation = 0;

  /// הטעינה האחרונה נכשלה; [retry] — ההמתנה עד הניסיון הבא.
  bool failed = false;
  int failures = 0;
  Timer? retry;
  final Map<
    ({int section, Brightness brightness, String? text}),
    List<PluginHighlight>
  >
  paint = {};

  /// המיקום של סימוני פסקה בטקסט מסוים, לפי הפסקה והטקסט. מתחשב מחדש רק
  /// כשסימוני הפסקה משתנים, ונשמר בזיכרון בלבד.
  final LinkedHashMap<({int section, String text}), List<MarkerHighlight>>
  _located = LinkedHashMap();
  static const int _maxLocated = 256;

  /// בספר יש סימון שמזהה ספרו התחלף, ולכן הוא נטען מחדש כשהקטלוג משתנה.
  bool movedId = false;

  /// הספר ממתין לבדיקה אחרי עדכון ספרייה ([MarkerLibraryCheck.isWaiting]).
  bool get waiting => _waitingSince != null;
  DateTime? _waitingSince;

  /// באלפיות שנייה, כמו מועד היצירה שנשמר במסד.
  void setWaiting(bool value) => _waitingSince = value
      ? _waitingSince ??
            DateTime.fromMillisecondsSinceEpoch(
              DateTime.now().millisecondsSinceEpoch,
            )
      : null;

  /// סימון שנוצר בזמן ההמתנה נעשה על הטקסט שמוצג. סימון קודם אינו מצויר עד
  /// הבדיקה, גם בפסקה זהה: במקומו יכול לעמוד עותק, וכך גם בהערות.
  bool _madeWhileWaiting(MarkerHighlight mark) =>
      waiting && !mark.createdAt.isBefore(_waitingSince!);

  /// הפסקאות שבהן ההמתנה מנעה ציור של סימון.
  final Set<int> held = {};

  /// הסימונים של [marks] כפי שהם נמצאים ב-[text]: מקטע שנמצא בוודאות מקבל את
  /// המיקום שחושב לו, ואחר אינו מצויר. הרשומות עצמן אינן משתנות.
  List<MarkerHighlight> located(
    int section,
    String? text,
    List<MarkerHighlight> marks,
  ) {
    if (text == null) {
      if (!waiting) return marks;
      held.add(section);
      return const [];
    }
    final key = (section: section, text: text);
    final cached = _located.remove(key);
    if (cached != null) {
      _located[key] = cached;
      return cached;
    }
    final result = [
      for (final mark in marks) _locate(mark, section, text),
    ];
    _located[key] = result;
    if (_located.length > _maxLocated) _located.remove(_located.keys.first);
    return result;
  }

  MarkerHighlight _locate(MarkerHighlight mark, int section, String text) {
    var changed = false;
    final segments = [
      for (final segment in mark.segments)
        if (segment.sectionIndex != section)
          segment
        else
          () {
            // חלק מסימון שאחר ממקטעיו אבד היה נראה כסימון שלם.
            final location =
                mark.status.needsRepair || waiting && !_madeWhileWaiting(mark)
                ? RangeAnchorLocation.uncertain
                : locateMarkerSegment(segment, text, unchangedOnly: waiting);
            changed = true;
            if (waiting && !location.found) held.add(section);
            return segment.copyWith(
              range: location.range,
              status: markerStatusOf(location.status),
            );
          }(),
    ];
    return changed
        ? mark.copyWith(segments: List.unmodifiable(segments))
        : mark;
  }

  /// שוכח את הציור והמיקומים של [sections], אחרי שהסימונים שלהן השתנו.
  void forgetSections(Set<int> sections) {
    paint.removeWhere((key, _) => sections.contains(key.section));
    _located.removeWhere((key, _) => sections.contains(key.section));
    held.removeAll(sections);
  }

  void forgetAll() {
    paint.clear();
    _located.clear();
    held.clear();
  }

  Map<String, MarkerHighlight>? _byId;
  final Map<int, List<MarkerHighlight>> _bySection = {};
  List<MarkerHighlight>? _all;

  bool get loaded => _byId != null;

  /// כל הסימונים בסדר של המסד; נבנה מחדש מהאינדקס רק אחרי שינוי.
  List<MarkerHighlight>? get marks {
    if (_byId == null) return null;
    return _all ??= List.unmodifiable([
      for (final section in _bySection.keys.toList()..sort())
        for (final mark in _bySection[section]!)
          if (mark.sectionStart == section) mark,
    ]);
  }

  List<MarkerHighlight> inSection(int section) =>
      _bySection[section] ?? const [];

  MarkerHighlight? byId(String id) => _byId?[id];

  void reset(List<MarkerHighlight> marks) {
    _located.clear();
    _byId = {for (final mark in marks) mark.id: mark};
    final grouped = <int, List<MarkerHighlight>>{};
    for (final mark in marks) {
      for (final section in _sectionsOfMark(mark)) {
        grouped.putIfAbsent(section, () => []).add(mark);
      }
    }
    _bySection
      ..clear()
      ..addAll(grouped.map((s, list) => MapEntry(s, List.unmodifiable(list))));
    _all = List.unmodifiable(marks);
  }

  /// מוסיף או מחליף סימון; רשימות הפסקאות מועתקות, כי הן נמסרות החוצה.
  void put(MarkerHighlight mark) {
    final old = _byId![mark.id];
    if (old != null) _unindex(old);
    _byId![mark.id] = mark;
    for (final section in _sectionsOfMark(mark)) {
      final list = [...inSection(section)];
      list.insert(_insertionPoint(list, mark), mark);
      _bySection[section] = List.unmodifiable(list);
    }
    _all = null;
  }

  MarkerHighlight? remove(String id) {
    final old = _byId?.remove(id);
    if (old == null) return null;
    _unindex(old);
    _all = null;
    return old;
  }

  void _unindex(MarkerHighlight mark) {
    for (final section in _sectionsOfMark(mark)) {
      final list = [...inSection(section)]
        ..removeWhere((other) => other.id == mark.id);
      if (list.isEmpty) {
        _bySection.remove(section);
      } else {
        _bySection[section] = List.unmodifiable(list);
      }
    }
  }

  static Iterable<int> _sectionsOfMark(MarkerHighlight mark) => {
    for (final segment in mark.segments) segment.sectionIndex,
  };

  /// אחרי כל מי שקודם לו או שווה לו ב-[MarkerBookCache._byPosition].
  static int _insertionPoint(List<MarkerHighlight> list, MarkerHighlight mark) {
    var low = 0;
    var high = list.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (MarkerBookCache._byPosition(list[mid], mark) <= 0) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }
}

class _BookNotifier {
  final _Notifier paint = _Notifier();
  final _Notifier content = _Notifier();

  bool get idle => !paint.hasListeners && !content.hasListeners;

  void changed() {
    paint.changed();
    content.changed();
  }
}

class _Notifier extends ChangeNotifier {
  void changed() => notifyListeners();

  @override
  bool get hasListeners => super.hasListeners;
}
