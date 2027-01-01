import 'dart:convert';
import 'dart:isolate';

import 'package:otzaria/models/books.dart';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/tzurat_hadaf/utils/daf_page_text_profile.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// ערכי [DafCoveredSource]: ספר, כותרת, שורה ראשונה, שורה אחרונה וחתימת התוכן.
typedef DafSourceKey = (int, String, int, int, String);

/// זהות שורות בספר הרשמי, כולל חתימת התוכן למניעת התאמה לקטלוג אחר.
class DafCoveredSource {
  const DafCoveredSource(
    this.bookId,
    this.title,
    this.firstLine,
    this.lastLine,
    this.contentSha256,
  );
  final int bookId, firstLine, lastLine;
  final String title, contentSha256;

  /// זהה לכל מקור עם אותם ערכים, גם כשהוא אובייקט נפרד בכל ריצה.
  DafSourceKey get key => (bookId, title, firstLine, lastLine, contentSha256);

  bool get _isValid =>
      bookId > 0 && title.isNotEmpty && firstLine >= 0 && lastLine >= firstLine;
}

class DafCoveredRun {
  const DafCoveredRun(
    this.element,
    this.run,
    this.textSha256, {
    this.source,
    this.reviewedUnrestricted = false,
  });
  final int element, run;
  final String textSha256;
  final DafCoveredSource? source;
  final bool reviewedUnrestricted;
}

/// מפתח: JSON של [tract,page]. [anchored]: עמודים מעוגנים ומקורותיהם;
/// [sources]: מקורות עמודי פורמט 1 שריצותיהם עוד לא נטענו.
class DafSourceCoverage {
  const DafSourceCoverage(
    this.pages, {
    this.anchored = const {},
    this.sources = const {},
  });
  final Map<String, List<DafCoveredRun>> pages;
  final Map<String, List<DafCoveredSource>> anchored;
  final Map<String, List<DafCoveredSource>> sources;
  static String pageKey(String tract, String page) => jsonEncode([tract, page]);
  static String textHash(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  static final _verified = Expando<(DafSourceCoverage, List<DafCoveredRun>)>();
  static final _displayed = Expando<(DafSourceCoverage, List<DafCoveredRun>)>();

  /// רשומות ש-[page] כבר אומת מולן (ב-isolate הקריאה), כדי לא לחשב שוב את חתימות הריצות.
  void remember(DafPage page, List<DafCoveredRun> records) =>
      _verified[page] = (this, List.unmodifiable(records));

  /// משמר את מיפוי הריצות להדגשות אחרי החלת פרופיל התצוגה.
  void rememberDisplay(DafPage raw, DafPage displayed) {
    final verified = _verified[raw];
    if (!identical(raw, displayed) && identical(verified?.$1, this)) {
      _displayed[displayed] = verified;
    }
  }

  List<DafCoveredRun>? highlightRecords(DafPage page) {
    final key = pageKey(page.tract, page.page);
    if (anchored.containsKey(key)) return null;
    final cached = _displayed[page] ?? _verified[page];
    return identical(cached?.$1, this) ? cached!.$2 : pages[key];
  }

  /// המקורות של עמוד [key] בלי לטעון אותו; אינם מאומתים עד [verify].
  Iterable<DafCoveredSource> sourcesOf(String key) =>
      anchored[key] ??
      sources[key] ??
      [for (final run in pages[key] ?? const <DafCoveredRun>[]) ?run.source];

  List<DafCoveredRun> verify(DafPage page) {
    if (_verified[page] case (final coverage, final records)
        when identical(coverage, this)) {
      return records;
    }
    final records = _verify(page);
    _verified[page] = (this, records);
    return records;
  }

  List<DafCoveredRun> _verify(DafPage page) {
    final key = pageKey(page.tract, page.page);
    final records = pages[key];
    if (records == null) {
      final sources = anchored[key];
      if (sources == null) throw StateError('Missing reviewed page coverage');
      return _anchoredRuns(page, sources);
    }
    final expected = <(int, int), DafCoveredRun>{};
    for (final entry in records) {
      if (expected.containsKey((entry.element, entry.run)) ||
          (entry.source == null) == !entry.reviewedUnrestricted) {
        throw StateError('Ambiguous reviewed run coverage');
      }
      final source = entry.source;
      if (source != null && !source._isValid) {
        throw StateError('Invalid covered source');
      }
      expected[(entry.element, entry.run)] = entry;
    }
    for (var e = 0; e < page.elements.length; e++) {
      final runs = page.elements[e].runs;
      for (var r = 0; r < runs.length; r++) {
        if (runs[r].text.isEmpty) continue;
        final entry = expected.remove((e, r));
        if (entry == null || entry.textSha256 != textHash(runs[r].text)) {
          throw StateError('Page text differs from reviewed coverage');
        }
      }
    }
    if (expected.isNotEmpty) throw StateError('Extraneous reviewed coverage');
    return records;
  }

  /// רשומות הריצות של עמוד מעוגן: עוגן — המקור שבטווחו השורה שלו, בלי עוגן — ללא מקור.
  /// יעד ([DafRun.target]) אינו תלות: הוא אינו נבדק מול [sources].
  // חתימת העמוד כוללת את הטקסט ואת העוגנים; חתימות הריצות נגזרות מהטקסט המאומת.
  static List<DafCoveredRun> _anchoredRuns(
    DafPage page,
    List<DafCoveredSource> sources,
  ) {
    final books = <String, int>{};
    for (final (i, source) in sources.indexed) {
      if (!source._isValid) throw StateError('Invalid covered source');
      if (books.putIfAbsent(source.title, () => source.bookId) !=
              source.bookId ||
          sources
              .take(i)
              .any(
                (other) =>
                    other.bookId == source.bookId &&
                    other.firstLine <= source.lastLine &&
                    source.firstLine <= other.lastLine,
              )) {
        throw StateError('Ambiguous covered sources');
      }
    }
    final used = <int>{};
    final records = <DafCoveredRun>[];
    for (final (e, element) in page.elements.indexed) {
      for (final (r, run) in element.runs.indexed) {
        if (run.text.isEmpty) continue;
        DafCoveredSource? covered;
        if (run.source case final anchor?) {
          final address =
              anchor.sourceIndex >= 0 &&
                  anchor.sourceIndex < page.sourceDetails.length
              ? page.sourceDetails[anchor.sourceIndex]
              : null;
          final line = address?.lineIndex;
          final match = sources.indexWhere(
            (source) =>
                line != null &&
                source.title == address!.title &&
                source.firstLine <= line &&
                line <= source.lastLine,
          );
          if (match < 0) throw StateError('Anchored run outside coverage');
          used.add(match);
          covered = sources[match];
        }
        records.add(
          DafCoveredRun(
            e,
            r,
            textHash(run.text),
            source: covered,
            reviewedUnrestricted: covered == null,
          ),
        );
      }
    }
    if (used.length != sources.length) {
      throw StateError('Extraneous reviewed coverage');
    }
    return records;
  }

  /// עמוד מעוגן במסד: ריצה עם טקסט נושאת עוגן או null מפורש, ואחריו אפשר יעד;
  /// ריצה ריקה או של U+0020 בלבד — בלי סיווג. [DafPage.fromJson] אינו דוחה צורות אחרות.
  /// עוגן: `[srcIndex, firstWord, nWords]`, או `[srcIndex, firstWord, nSource, nText]`
  /// כשהדפוס שונה מהמקור (`nSource` 0: תוספת). יעד: אינדקס ב-`srcs`.
  static void requireAnchoredRuns(Map<String, dynamic> json) {
    final srcs = switch (json['srcs']) {
      final List<dynamic> list => list,
      _ => const <dynamic>[],
    };
    Object? address(int index) =>
        index >= 0 && index < srcs.length ? srcs[index] : null;
    bool isLine(int index) => switch (address(index)) {
      {'title': final String title, 'lineIndex': final int line} =>
        title.isNotEmpty && line >= 0,
      _ => false,
    };
    // היעד מזוהה לפי שם הספר והכתובת; מספר השורה הוא רמז, ולכן אינו נדרש.
    bool isTarget(int index) => switch (address(index)) {
      {'title': final String title, 'ref': final String ref} =>
        title.isNotEmpty && ref.isNotEmpty,
      _ => false,
    };
    bool isAnchor(Object? anchor, int words) => switch (anchor) {
      null => true,
      [final int index, final int first, final int n] =>
        first >= 0 && n > 0 && n == words && isLine(index),
      [
        final int index,
        final int first,
        final int nSource,
        final int nText,
      ] =>
        first >= 0 &&
            nSource >= 0 &&
            nText > 0 &&
            nText == words &&
            isLine(index),
      _ => false,
    };
    for (final element in json['els'] as List) {
      for (final run in (element as Map)['runs'] as List) {
        final text = (run as List).first as String;
        final blank = text.codeUnits.every((unit) => unit == 0x20);
        final valid = switch (run) {
          [_, _] => blank,
          [_, _, final Object? anchor] =>
            !blank && isAnchor(anchor, wordRanges(text).length),
          [_, _, final Object? anchor, final int target] =>
            !blank &&
                isAnchor(anchor, wordRanges(text).length) &&
                isTarget(target),
          _ => false,
        };
        if (!valid) throw StateError('Invalid anchored run');
      }
    }
  }
}

typedef DafSourceProtectionResolver = Future<BookProtection> Function(
  DafCoveredSource,
);

/// ממשיך לבדוק את גרסת הספרייה גם לאחר יצירת ה-PDF.
Future<void Function()> captureDafLibraryVersion() async {
  final repository = SqliteDataProvider.instance.repository;
  if (repository == null) throw StateError('Official library unavailable');
  final assertDataVersion = await repository.captureDataVersion();
  void validate() {
    if (!identical(repository, SqliteDataProvider.instance.repository)) {
      throw StateError('Official library changed during output verification');
    }
    assertDataVersion();
  }

  validate();
  return validate;
}

/// מאמת ספר ושורות במסד הפעיל; שגיאת זהות או הגנה אינה היתר לפלט.
Future<BookProtection> resolveDafSourceProtection(
  DafCoveredSource source, {
  SeforimRepository? officialRepository,
}) async {
  final repository =
      officialRepository ?? SqliteDataProvider.instance.repository;
  if (repository == null) throw StateError('Official library unavailable');
  final assertDataVersion = await repository.captureDataVersion();
  await _verifyDafSource(source, repository);
  final tables = await _protectionTables(repository);
  if (officialRepository == null &&
      !identical(repository, SqliteDataProvider.instance.repository)) {
    throw StateError('Official library changed during output verification');
  }
  assertDataVersion();
  return _bookProtection(source.bookId, tables);
}

BookProtection _bookProtection(int bookId, BookProtectionTables tables) =>
    BookProtection(
      level: tables.levels[bookId] ?? 0,
      bannerText: tables.banners[bookId],
    );

/// אימותי מקורות וטבלאות ההגנה של חיבור ספרייה אחד, כל עוד גרסת הנתונים שלו לא השתנתה.
class _LibraryVerification {
  _LibraryVerification(this.repository, this.assertVersion);
  final SeforimRepository repository;
  final void Function() assertVersion;
  Future<BookProtectionTables>? tables;
  final sources = <DafSourceKey, Future<void>>{};

  bool get isCurrent {
    try {
      assertVersion();
      return true;
    } on Object {
      return false;
    }
  }
}

_LibraryVerification? _verification;

Future<_LibraryVerification> _verificationOf(
  SeforimRepository repository,
) async {
  final current = _verification;
  if (current != null &&
      identical(current.repository, repository) &&
      current.isCurrent) {
    return current;
  }
  final next = _LibraryVerification(
    repository,
    await repository.captureDataVersion(),
  );
  final latest = _verification;
  if (latest != null &&
      identical(latest.repository, repository) &&
      latest.isCurrent) {
    return latest;
  }
  return _verification = next;
}

Future<T> _remembered<K, T>(
  Map<K, Future<T>> cache,
  K key,
  Future<T> Function() compute,
) {
  final cached = cache[key];
  if (cached != null) return cached;
  final future = compute();
  cache[key] = future;
  future.ignore();
  future.then<void>(
    (_) {},
    onError: (Object _) {
      if (identical(cache[key], future)) cache.remove(key);
    },
  );
  return future;
}

/// טבלאות ההגנה נקראות פעם אחת לכל גרסת נתונים של הספרייה.
Future<BookProtectionTables> _protectionTables(
  SeforimRepository repository,
) async {
  final verification = await _verificationOf(repository);
  final pending = verification.tables;
  if (pending != null) return pending;
  final future = repository.readFreshBookProtectionTables();
  verification.tables = future;
  try {
    return await future;
  } catch (_) {
    if (identical(verification.tables, future)) verification.tables = null;
    rethrow;
  }
}

Future<void> _verifyDafSource(
  DafCoveredSource source,
  SeforimRepository repository,
) async {
  final verification = await _verificationOf(repository);
  await _remembered(
    verification.sources,
    source.key,
    () => _verifyDafSourceContent(source, repository),
  );
}

/// טווח גדול נחתם מחוץ ל-UI isolate; בטווח קטן המעבר יקר מהחישוב.
const _isolateHashChars = 64 * 1024;

Future<void> _verifyDafSourceContent(
  DafCoveredSource source,
  SeforimRepository repository,
) async {
  final db = await repository.database.database;
  final books = db.select('SELECT title FROM book WHERE id=?', [source.bookId]);
  if (books.length != 1 || books.single['title'] != source.title) {
    throw StateError('Covered book identity changed');
  }
  final lines = await repository.getLines(
    source.bookId,
    source.firstLine,
    source.lastLine,
  );
  if (lines.length != source.lastLine - source.firstLine + 1) {
    throw StateError('Covered source content changed');
  }
  final pairs = [
    for (final line in lines) [line.lineIndex, line.content],
  ];
  final chars = lines.fold(0, (sum, line) => sum + line.content.length);
  String hash() => DafSourceCoverage.textHash(jsonEncode(pairs));
  final digest = chars < _isolateHashChars ? hash() : await Isolate.run(hash);
  if (digest != source.contentSha256) {
    throw StateError('Covered source content changed');
  }
}

/// Preserve every required source credit when combining output policies.
BookProtection combineDafOutputProtection(BookProtection a, BookProtection b) {
  final banners = <String>{};
  for (final value in [a.bannerText, b.bannerText]) {
    if (value != null) {
      banners.addAll(
        value.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty),
      );
    }
  }
  return BookProtection(
    level: a.effectiveLevel >= b.effectiveLevel ? a.level : b.level,
    bannerText: banners.isEmpty ? null : banners.join('\n'),
  );
}

class DafOutputPolicy {
  DafOutputPolicy(
    this.coverage, {
    DafSourceProtectionResolver? resolve,
    SeforimRepository? Function()? currentLibrary,
  }) : _resolve = resolve ?? debugResolve,
       _currentLibrary = (resolve ?? debugResolve) == null
           ? (currentLibrary ?? (() => SqliteDataProvider.instance.repository))
           : null {
    _repository = _currentLibrary?.call();
  }

  /// בבדיקות: אישור מקורות בלי מסד הספרייה.
  @visibleForTesting
  static DafSourceProtectionResolver? debugResolve;
  final DafSourceCoverage coverage;
  final DafSourceProtectionResolver? _resolve;
  final SeforimRepository? Function()? _currentLibrary;
  late final SeforimRepository? _repository;
  void Function()? _assertDataVersion;
  Future<BookProtectionTables>? _tables;

  void assertCurrentLibrary() {
    if (_currentLibrary != null &&
        (_repository == null || !identical(_repository, _currentLibrary()))) {
      throw StateError('Official library changed during output verification');
    }
    _assertDataVersion?.call();
  }

  Future<BookProtectionTables> _readTables(SeforimRepository repository) async {
    _assertDataVersion = await repository.captureDataVersion();
    assertCurrentLibrary();
    return _protectionTables(repository);
  }

  Future<BookProtection> verifySource(DafCoveredSource source) async {
    assertCurrentLibrary();
    final repository = _repository;
    final resolve = _resolve;
    final BookProtection policy;
    if (resolve != null) {
      policy = await resolve(source);
    } else {
      final active = repository!;
      final tables = await (_tables ??= _readTables(active));
      await _verifyDafSource(source, active);
      policy = _bookProtection(source.bookId, tables);
    }
    assertCurrentLibrary();
    return policy;
  }

  BookProtection selectedProtection = BookProtection.none;

  Future<void> includeSelectedBook(TextBook book) async {
    selectedProtection = await _officialBookProtection(book);
    protection = combineDafOutputProtection(protection, selectedProtection);
  }

  Future<BookProtection> _officialBookProtection(TextBook book) async {
    assertCurrentLibrary();
    final repository = _repository;
    if (repository == null ||
        !book.isOfficialLibraryBook ||
        book.versionTitle != null ||
        book.id == null) {
      throw StateError('Selected official book unavailable');
    }
    final tables = await (_tables ??= _readTables(repository));
    final db = await repository.database.database;
    final books = db.select('SELECT title FROM book WHERE id=?', [book.id!]);
    if (books.length != 1 || books.single['title'] != book.title) {
      throw StateError('Selected book identity changed');
    }
    assertCurrentLibrary();
    return _bookProtection(book.id!, tables);
  }

  final _lines = <int, Set<int>>{};
  final _policies = <int, BookProtection>{};
  final _resolved = <DafSourceKey, BookProtection>{};
  final _decorations = <(String, int)>{};
  BookProtection protection = BookProtection.none;

  Future<void> include(DafPage page, {Map<int, (int, int)>? ranges}) async {
    assertCurrentLibrary();
    final records = coverage.verify(page);
    // בעמוד יש מאות ריצות ומעט מקורות, וכל בדיקת מקור קוראת את גרסת המסד.
    final included = <DafSourceKey>{};
    for (final entry in records) {
      final source = entry.source;
      if (ranges != null) {
        final range = ranges[entry.element];
        if (range == null) continue;
        final runs = page.elements[entry.element].runs;
        var start = 0;
        for (var i = 0; i < entry.run; i++) {
          start += runs[i].text.length;
        }
        if (start >= range.$2 ||
            start + runs[entry.run].text.length <= range.$1) {
          continue;
        }
      }
      if (source == null) {
        _decorations.add((
          DafSourceCoverage.pageKey(page.tract, page.page),
          entry.element,
        ));
        continue;
      }
      if (!included.add(source.key)) continue;
      final policy = await protectionOf(source);
      _policies[source.bookId] =
          (_policies[source.bookId] ?? BookProtection.none).strictest(policy);
      protection = combineDafOutputProtection(protection, policy);
      (_lines[source.bookId] ??= {}).addAll([
        for (var i = source.firstLine; i <= source.lastLine; i++) i,
      ]);
    }
    assertCurrentLibrary();
  }

  /// The verified protection of [source], resolved once per policy.
  Future<BookProtection> protectionOf(DafCoveredSource source) async {
    final known = _resolved[source.key];
    // [verifySource] בודק את הספרייה בעצמו, לפני הקריאה ואחריה.
    if (known == null) {
      return _resolved[source.key] = await verifySource(source);
    }
    assertCurrentLibrary();
    return known;
  }

  /// שורות [bookId] שנכללו, למגבלות ספר הבסיס.
  int linesOf(int bookId) => _lines[bookId]?.length ?? 0;

  Set<int> _exclusiveLinesOf(int? bookId) => _lines.length == 1
      ? Set.unmodifiable(_lines[bookId] ?? const <int>{})
      : const {};

  // A conservative combined-book bound: distinct source lines plus synthetic elements.
  int get baseCopySegments =>
      _lines.values.fold(0, (n, lines) => n + lines.length) +
      _decorations.length;

  /// [selectedBookSegments]: שורות ספר הבסיס כשהוא ידוע; אחרת כל השורות.
  void requireCopy({
    int? selectedBookSegments,
    BookProtection baseProtection = BookProtection.none,
  }) {
    assertCurrentLibrary();
    final base = baseProtection.strictest(selectedProtection);
    if (!base.allowsCopyOf(selectedBookSegments ?? baseCopySegments)) {
      throw DafCopyLimitError(base.maxCopySegments!);
    }
    for (final entry in _lines.entries) {
      final policy = _policies[entry.key]!;
      if (!policy.allowsCopyOf(entry.value.length)) {
        throw DafCopyLimitError(policy.maxCopySegments!);
      }
    }
  }

  void requirePrint({
    int? selectedBookSegments,
    BookProtection baseProtection = BookProtection.none,
  }) {
    assertCurrentLibrary();
    final selectedLimit = baseProtection
        .strictest(selectedProtection)
        .maxPrintSegments;
    if (selectedLimit != null &&
        (selectedBookSegments == null ||
            selectedBookSegments > selectedLimit)) {
      throw DafPrintLimitError(
        selectedBookSegments == null ? null : selectedLimit,
      );
    }
    for (final entry in _lines.entries) {
      final limit = _policies[entry.key]!.maxPrintSegments;
      if (limit != null && entry.value.length > limit) {
        throw DafPrintLimitError(limit);
      }
    }
  }
}

/// העתקה שחורגת ממגבלת המו"ל; [maxLines] הוא מספר השורות המותר.
class DafCopyLimitError extends StateError {
  DafCopyLimitError(this.maxLines) : super('Copy exceeds publisher limit');
  final int maxLines;
}

/// הדפסה שחורגת ממגבלת המו"ל. [maxLines] null כששורות הספר הנבחר אינן ידועות.
class DafPrintLimitError extends StateError {
  DafPrintLimitError(this.maxLines) : super('Print exceeds publisher limit');
  final int? maxLines;
}

/// טקסט בחירה שעבר את מגבלות כל מקורותיו, וההגנה המשולבת שלהם ושל ספר הבסיס.
typedef DafCoveredText = ({
  String text,
  BookProtection protection,
  Set<int> exclusiveBookLines,
});

/// ההגנה של כל הספרים שעל [page], לכיתוב המקור של הקורא.
Future<BookProtection> dafPageProtection(
  DafPage page,
  DafSourceCoverage coverage,
) async {
  final policy = DafOutputPolicy(coverage);
  await policy.include(page);
  return policy.protection;
}

/// מצלם את הבחירה לפני await, כדי לאשר ולהעתיק בדיוק אותו טקסט.
/// [loader] טוען את העמוד השמור: הבחירה נעשתה על המוצג, והאישור נעשה על השמור.
/// [forPrint] בודק את מגבלת ההדפסה; לספר הבסיס נספרות רק שורותיו שלו.
/// אותיות ציון (`mk`) אינן בטקסט המוחזר, אלא אם הבחירה כולה אותיות ציון. המגבלות
/// והמקורות נבדקים על כל הבחירה.
Future<DafCoveredText> coveredDafSelection(
  DafSelectionController selection,
  Future<DafPage> Function(int) loader,
  DafSourceCoverage coverage, {
  DafSourceProtectionResolver? resolve,
  BookProtection baseProtection = BookProtection.none,
  TextBook? selectedBook,
  bool forPrint = false,
}) async {
  final ends = selection.ordered;
  if (ends == null || !selection.hasSelection) {
    return (
      text: '',
      protection: baseProtection,
      exclusiveBookLines: const <int>{},
    );
  }
  final (a, b) = ends;
  final wholePage = selection.selectedPage;
  final policy = DafOutputPolicy(coverage, resolve: resolve);
  if (selectedBook != null) await policy.includeSelectedBook(selectedBook);
  final loaded = <int, DafPage>{}, shown = <int, DafPage>{};
  for (var p = a.page; p <= b.page; p++) {
    loaded[p] = await loader(p);
    // הטקסט נלקח מהעמודים שהבחירה רואה; העמוד השמור לבדיקת המקורות.
    shown[p] = await selection.loader(p);
  }
  DafSelectionController select(Map<int, DafPage> pages) {
    final copy = DafSelectionController(
      length: selection.length,
      loader: (i) async => pages[i]!,
    );
    // Endpoints first: ranges uses logical ranks, not physical element indices.
    copy.register(a.page, pages[a.page]!);
    if (b.page != a.page) copy.register(b.page, pages[b.page]!);
    // בחירת עמוד שלם (Ctrl+A) כוללת את כל הזרמים; begin/extend נשארים בזרם אחד.
    if (wholePage case final page?) {
      copy.selectPage(page);
    } else {
      copy.begin(a.page, a.element, a.offset);
      copy.extend(b.page, b.element, b.offset);
    }
    return copy;
  }

  final snapshot = select(shown);
  final unmarked = select({
    for (final MapEntry(:key, :value) in shown.entries)
      key: maskDafMarks(value),
  });
  try {
    for (var p = a.page; p <= b.page; p++) {
      final page = shown[p]!;
      snapshot.register(p, page);
      await policy.include(
        loaded[p]!,
        ranges: _storedRanges(page, loaded[p]!, snapshot.ranges(p)),
      );
    }
    final baseId = selectedBook?.id;
    final baseLines = baseId == null
        ? policy.baseCopySegments
        : policy.linesOf(baseId);
    if (forPrint) {
      policy.requirePrint(
        baseProtection: baseProtection,
        selectedBookSegments: baseLines,
      );
    } else {
      policy.requireCopy(
        baseProtection: baseProtection,
        selectedBookSegments: baseLines,
      );
    }
    final plain = withoutMaskedMarks(
      await unmarked.selectedText(includeMarks: true),
    );
    final text = plain.isEmpty
        ? await snapshot.selectedText(includeMarks: true)
        : plain;
    policy.assertCurrentLibrary();
    return (
      text: text,
      protection: combineDafOutputProtection(baseProtection, policy.protection),
      exclusiveBookLines: policy._exclusiveLinesOf(baseId),
    );
  } finally {
    snapshot.dispose();
    unmarked.dispose();
  }
}

/// ממיר טווחי בחירה בעמוד המוצג לטווחים שמכסים את אותן ריצות בעמוד השמור;
/// הפרופיל משנה אורכי ריצות אך לא את מספרן.
Map<int, (int, int)> _storedRanges(
  DafPage shown,
  DafPage stored,
  Map<int, (int, int)> ranges,
) {
  if (identical(shown, stored)) return ranges;
  return {
    for (final MapEntry(key: e, value: (from, to)) in ranges.entries)
      e: _storedRange(
        shown.elements[e].runs,
        stored.elements[e].runs,
        from,
        to,
      ),
  };
}

(int, int) _storedRange(
  List<DafRun> shown,
  List<DafRun> stored,
  int from,
  int to,
) {
  int? first, last;
  var at = 0;
  for (var r = 0; r < shown.length; r++) {
    final length = shown[r].text.length;
    if (length > 0 && at < to && at + length > from) {
      first ??= r;
      last = r;
    }
    at += length;
  }
  if (first == null) return (0, 0);
  var start = 0;
  for (var r = 0; r < first; r++) {
    start += stored[r].text.length;
  }
  var end = start;
  for (var r = first; r <= last!; r++) {
    end += stored[r].text.length;
  }
  return (start, end);
}
