import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/models/marker_query.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

/// העדפות המרקר, שמורות בהגדרות האפליקציה: נכללות בגיבוי ההגדרות, ומתעדכנות
/// מכל כתיבה לאחסון ([Settings.changes]) — גם משחזור או מחלון אחר.
class MarkerSettings extends ChangeNotifier {
  MarkerSettings._();

  static final MarkerSettings instance = MarkerSettings._();

  static const String keyPalette = 'key-marker-palette';
  static const String keyShowHighlights = 'key-marker-show-highlights';
  static const String keyHiddenBooks = 'key-marker-hidden-books';
  static const String keyShowInContextMenu = 'key-marker-context-menu';
  static const String keyShowInCommentaryMenu =
      'key-marker-commentary-context-menu';
  static const String keyShowInPdfMenu = 'key-marker-pdf-context-menu';
  static const String keyShowToolbarButton = 'key-marker-toolbar-button';
  static const String keySort = 'key-marker-sort';
  static const String keyGroup = 'key-marker-group';

  static const Set<String> keys = {
    keyPalette,
    keyShowHighlights,
    keyHiddenBooks,
    keyShowInContextMenu,
    keyShowInCommentaryMenu,
    keyShowInPdfMenu,
    keyShowToolbarButton,
    keySort,
    keyGroup,
  };

  StreamSubscription<String>? _stored;

  /// נרשם לשינויים רק אחרי [Settings.init]: לפניו הזרם ריק ולא היה מתחדש.
  bool _watch() {
    if (!Settings.isInitialized) return false;
    _stored ??= Settings.changes.where(keys.contains).listen(_onStored);
    return true;
  }

  @override
  void addListener(VoidCallback listener) {
    _watch();
    super.addListener(listener);
  }

  MarkerPalette? _palette;
  Set<String>? _hiddenBooks;
  _HiddenIndex? _hiddenIndex;

  /// לפני האתחול — ברירת המחדל, בלי לשמור אותה כערך שנקרא.
  MarkerPalette get palette => _watch()
      ? _palette ??= MarkerPalette.decode(_read<String>(keyPalette))
      : _palette ?? MarkerPalette.decode(null);

  bool get showHighlights => _read<bool>(keyShowHighlights) ?? true;

  bool get showInContextMenu => _read<bool>(keyShowInContextMenu) ?? true;

  /// גם בתפריט של המפרשים; חל רק כשהסימון מהתפריט מופעל. כבוי כברירת מחדל:
  /// התפריט של המפרשים קצר, והסימון בהם פחות נפוץ.
  bool get showInCommentaryMenu =>
      showInContextMenu && (_read<bool>(keyShowInCommentaryMenu) ?? false);

  /// גם בתפריט של ספרי PDF; חל רק כשהסימון מהתפריט מופעל.
  bool get showInPdfMenu =>
      showInContextMenu && (_read<bool>(keyShowInPdfMenu) ?? true);

  bool get showToolbarButton => _read<bool>(keyShowToolbarButton) ?? false;

  /// ספרים שבהם הסימונים מוסתרים בלי להימחק, לפי [hiddenKey]: ספר PDF וספר
  /// טקסט, או שני ספרים יציבים באותה כותרת, מוסתרים כל אחד בנפרד.
  Set<String> get hiddenBooks =>
      _watch() ? _hiddenBooks ??= _decodeBooks() : _hiddenBooks ?? const {};

  _HiddenIndex get _index {
    final books = hiddenBooks;
    final index = _hiddenIndex;
    if (index != null && identical(index.books, books)) return index;
    return _hiddenIndex = _HiddenIndex(books);
  }

  /// מפתח לפי כותרת (גם השמור מלפני המזהים) מסתיר כל ספר בכותרת הזו. בלי
  /// [bookUid] הספר אינו ידוע, ולכן כל הסתרה באותה כותרת חלה עליו.
  bool isBookHidden(String bookTitle, {bool pdf = false, String? bookUid}) {
    final index = _index;
    if (index.byTitle.contains((bookTitle, pdf))) return true;
    if (bookUid == null) return index.uidTitles.contains((bookTitle, pdf));
    return markerStableUid(bookUid) && index.byUid.contains((bookUid, pdf));
  }

  static const String _pdfPrefix = 'pdf:';
  static const String _uidPrefix = '@';

  /// ספר עם מזהה יציב נשמר לפי המזהה, ואחר לפי הכותרת. אורך המזהה שבמפתח
  /// מפריד בינו לבין הכותרת, שנשמרת לתצוגה בהגדרות.
  static String hiddenKey(
    String bookTitle, {
    bool pdf = false,
    String? bookUid,
  }) {
    final book = bookUid != null && markerStableUid(bookUid)
        ? '$_uidPrefix${bookUid.length}:$bookUid$bookTitle'
        : bookTitle;
    return pdf ? '$_pdfPrefix$book' : book;
  }

  /// הספר שמפתח מ-[hiddenBooks] מתאר; [uid] ריק במפתח לפי כותרת.
  static ({String title, String? uid, bool pdf}) bookOfHiddenKey(String key) {
    final pdf = key.startsWith(_pdfPrefix);
    final book = pdf ? key.substring(_pdfPrefix.length) : key;
    final split = book.startsWith(_uidPrefix) ? book.indexOf(':') : -1;
    final length = split < 0
        ? null
        : int.tryParse(book.substring(_uidPrefix.length, split));
    if (length == null || split + 1 + length > book.length) {
      return (title: book, uid: null, pdf: pdf);
    }
    final uidEnd = split + 1 + length;
    return (
      title: book.substring(uidEnd),
      uid: book.substring(split + 1, uidEnd),
      pdf: pdf,
    );
  }

  MarkerSort get sort => MarkerSort.values.firstWhere(
    (sort) => sort.name == _read<String>(keySort),
    orElse: () => MarkerSort.newest,
  );

  MarkerGroup get group => MarkerGroup.values.firstWhere(
    (group) => group.name == _read<String>(keyGroup),
    orElse: () => MarkerGroup.none,
  );

  Future<void> setPalette(MarkerPalette palette) async {
    _palette = palette;
    notifyListeners();
    await Settings.setValue<String>(keyPalette, palette.encode());
  }

  Future<void> setShowHighlights(bool value) =>
      _write<bool>(keyShowHighlights, value);

  Future<void> setShowInContextMenu(bool value) =>
      _write<bool>(keyShowInContextMenu, value);

  Future<void> setShowInCommentaryMenu(bool value) =>
      _write<bool>(keyShowInCommentaryMenu, value);

  Future<void> setShowInPdfMenu(bool value) =>
      _write<bool>(keyShowInPdfMenu, value);

  Future<void> setShowToolbarButton(bool value) =>
      _write<bool>(keyShowToolbarButton, value);

  /// הצגה מסירה גם מפתח לפי הכותרת, שהסתיר את הספר יחד עם אחרים באותה
  /// כותרת; בלי [bookUid] היא מציגה כל ספר בכותרת.
  Future<void> setBookHidden(
    String bookTitle,
    bool hidden, {
    bool pdf = false,
    String? bookUid,
  }) async {
    final stable = bookUid != null && markerStableUid(bookUid);
    // מה ש-[isBookHidden] מסתיר בו את הספר.
    bool hides(String key) {
      final book = bookOfHiddenKey(key);
      if (book.pdf != pdf) return false;
      if (book.uid == null) return book.title == bookTitle;
      return stable
          ? book.uid == bookUid
          : bookUid == null && book.title == bookTitle;
    }

    final next = {...hiddenBooks};
    if (hidden) {
      if (isBookHidden(bookTitle, pdf: pdf, bookUid: bookUid)) return;
      next.add(hiddenKey(bookTitle, pdf: pdf, bookUid: bookUid));
    } else {
      next.removeWhere(hides);
    }
    if (setEquals(next, hiddenBooks)) return;
    _hiddenBooks = next;
    notifyListeners();
    await Settings.setValue<String>(
      keyHiddenBooks,
      jsonEncode((next.toList()..sort())),
    );
  }

  Future<void> setListOrder(MarkerSort sort, MarkerGroup group) async {
    await Settings.setValue<String>(keySort, sort.name);
    await Settings.setValue<String>(keyGroup, group.name);
  }

  /// קורא מחדש את הערכים השמורים — למשל אחרי שחזור הגדרות או אתחול מחדש.
  void reload() {
    unawaited(_stored?.cancel());
    _stored = null;
    _watch();
    _palette = null;
    _hiddenBooks = null;
    _hiddenIndex = null;
    notifyListeners();
  }

  /// כתיבה שכבר ידועה כאן (מ-[setPalette] או [setBookHidden]) אינה מודיעה
  /// שוב; פלטה או ספרים מוסתרים שהשתנו מבחוץ נקראים מחדש.
  void _onStored(String key) {
    switch (key) {
      case keyPalette:
        final stored = MarkerPalette.decode(_read<String>(keyPalette));
        if (stored == _palette) return;
        _palette = stored;
      case keyHiddenBooks:
        final stored = _decodeBooks();
        if (_hiddenBooks != null && setEquals(stored, _hiddenBooks)) return;
        _hiddenBooks = stored;
      // סדר הרשימה נקרא רק כשמסך המרקר נפתח.
      case keySort || keyGroup:
        return;
      default:
        if (!_valuesChanged()) return;
    }
    notifyListeners();
  }

  Future<void> _write<T>(String key, T value) async {
    await Settings.setValue<T>(key, value);
    if (_valuesChanged()) notifyListeners();
  }

  /// שאר ההעדפות כפי שהודעו לאחרונה, כדי שכתיבה תודיע פעם אחת בלבד — בין
  /// שההודעה מהאחסון מגיעה לפני סוף הכתיבה ובין שאחריה.
  Object? _notifiedValues;

  Object _values() => (
    showHighlights,
    showInContextMenu,
    _read<bool>(keyShowInCommentaryMenu),
    _read<bool>(keyShowInPdfMenu),
    showToolbarButton,
  );

  bool _valuesChanged() {
    final values = _values();
    if (values == _notifiedValues) return false;
    _notifiedValues = values;
    return true;
  }

  static T? _read<T>(String key) =>
      Settings.isInitialized ? Settings.getValue<T>(key) : null;

  static Set<String> _decodeBooks() {
    final raw = _read<String>(keyHiddenBooks);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? {...decoded.whereType<String>()} : const {};
    } on FormatException {
      return const {};
    }
  }

  @override
  void dispose() {
    unawaited(_stored?.cancel());
    super.dispose();
  }
}

/// [MarkerSettings.hiddenBooks] לפי מה שנבדק בכל ציור: כותרת, מזהה, וכותרות
/// של ספרים שהוסתרו לפי מזהה.
class _HiddenIndex {
  _HiddenIndex(this.books) {
    for (final key in books) {
      final book = MarkerSettings.bookOfHiddenKey(key);
      if (book.uid case final uid?) {
        byUid.add((uid, book.pdf));
        uidTitles.add((book.title, book.pdf));
      } else {
        byTitle.add((book.title, book.pdf));
      }
    }
  }

  final Set<String> books;
  final Set<(String, bool)> byTitle = {};
  final Set<(String, bool)> byUid = {};
  final Set<(String, bool)> uidTitles = {};
}
