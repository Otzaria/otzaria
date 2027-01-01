/// כינויי ספרים — המקום היחיד שקובע מה נחשב שם של ספר מלבד כותרתו, לכל הצרכנים:
/// איתור מקורות, חיפוש הכותרות בספרייה, צמצום `@שם` בחיפוש, והחיפוש ברשימות
/// ההיסטוריה והסימניות.
///
/// שלושה מקורות, באותו סדר עדיפות:
/// 1. **כינויים מילוליים** מטבלת `book_acronym` של המסד (רשמי או מצורף). הם נקראים
///    ומנורמלים ב-[collectBookAliasTerms] בלבד.
/// 2. **כינויים שנגזרים מהכותרת** בכללי `book_alias_rule` של המסד הראשי
///    ([BookAliasRules], [derivedBookAliases]) — חלים גם על ספר אישי ומסד מצורף.
/// 3. **צורות ההשוואה** של כינוי מול שאילתה ([bookNameAcronymForm],
///    [bookNameTractateAcronymForm]): מילות קישור שאינן מכריעות.
///
/// כל הקלטים כבר עברו `normalizeForFindRefMatch`. הקובץ Dart טהור, בלי Flutter,
/// ורץ גם ב-isolate של איתור המקורות.
library;

import 'dart:typed_data';

import 'package:otzaria/find_ref/book_name_match.dart';
import 'package:otzaria/utils/text/find_ref_text_matching.dart';

// ── מילות קישור ───────────────────────────────────────────────────────────────

/// צורת ההשוואה בין שאילתה לכינוי: [bookNameSpellingForm] בלי "על" שבין מילים
/// (#5599, #5611). "על" בקצה הצירוף נשארת: בראש היא חלק מהשם ("על התורה").
String bookNameAcronymForm(String text) {
  final t = bookNameSpellingForm(text);
  return t.contains(' על ') ? t.replaceAll(' על ', ' ') : t;
}

/// גיבוי נוסף לכינוי שלא נמצא, גם בלי "מסכת" שבין מילים (#5609, #5620).
String bookNameTractateAcronymForm(String acronymForm) {
  if (!acronymForm.contains(' מסכת ')) return acronymForm;
  final words = acronymForm.split(' ');
  return [
    for (var i = 0; i < words.length; i++)
      if (i == 0 || i == words.length - 1 || !isTractateWord(words[i]))
        words[i],
  ].join(' ');
}

/// המילה המפורשת "מסכת". אחרי נרמול "מס'" ו"מס" אינן ניתנות להבחנה.
bool isTractateWord(String word) => word == 'מסכת';

// ── כינויים שנגזרים מהכותרת ───────────────────────────────────────────────────

/// שורה של טבלת `book_alias_rule` במסד הראשי.
typedef BookAliasRuleRow = ({
  int id,
  String kind,
  String pattern,
  String replacement,
});

typedef _CatalogAliases = ({
  List<String> derived,
  List<String>? literal,
  List<String>? merged,
});

class _PhraseRule {
  const _PhraseRule(this.words, this.replacement, {required this.afterAl});

  final List<String> words;
  final String replacement;
  final bool afterAl;
}

/// כללי הכינויים הכלליים של הספרייה, מטבלת `book_alias_rule` של המסד הראשי
/// (מקורם ב-SeforimAcronymizer, `AliasRules`; ההגדרה ב-DATABASE_STRUCTURE.md שם).
/// סוג לא מוכר נשמט. [legacy] משמר את כינויי פירוש המשניות גם כשהטבלה חלקית.
class BookAliasRules {
  BookAliasRules._(
    this._collective,
    this._sections,
    this._novellaePrefixes,
    this._phrases, {
    this._catalogAliases = const {},
    this._categories = const [],
  }) : _collectiveLetters = [
         for (final (prefix, _) in _collective) _firstLetters(prefix),
       ],
       _phraseLetters = {
         for (final rules in _phrases.values)
           for (final rule in rules) _letters(rule.words.join()),
       }.toList(growable: false);

  factory BookAliasRules.fromRows(Iterable<BookAliasRuleRow> rows) {
    final sorted = rows.toList()..sort((a, b) => a.id.compareTo(b.id));
    final collective = <(String, String)>[];
    final sections = <(String, String)>[];
    final novellae = <String>[];
    final phrases = <String, List<_PhraseRule>>{};
    final categories = <(String, String)>[];
    for (final (id: _, :kind, :pattern, :replacement) in sorted) {
      if (pattern.isEmpty) continue;
      switch (kind) {
        case 'collective' when replacement.isNotEmpty:
          collective.add((pattern, replacement));
        case 'section' when replacement.isNotEmpty:
          sections.add((pattern, replacement));
        case 'novellae_prefix':
          novellae.add(pattern);
        case 'phrase' when replacement.isNotEmpty:
        case 'after_al':
          final words = pattern.split(' ');
          (phrases[words.first] ??= []).add(
            _PhraseRule(words, replacement, afterAl: kind == 'after_al'),
          );
        case 'category' when replacement.isNotEmpty:
          categories.add((pattern, replacement));
      }
    }
    return BookAliasRules._(
      collective,
      sections,
      novellae,
      phrases,
      categories: categories,
    );
  }

  const BookAliasRules._none()
    : _collective = const [],
      _sections = const [],
      _novellaePrefixes = const [],
      _phrases = const {},
      _collectiveLetters = const [],
      _phraseLetters = const [],
      _catalogAliases = const {},
      _categories = const [];

  static const BookAliasRules empty = BookAliasRules._none();

  static final legacy = BookAliasRules._(
    [
      for (final name in const [
        'פירוש המשניות',
        'פרוש המשניות',
        'פיהמ',
        'פיהמש',
      ])
        for (final variant in [name, '$name לרמבם', '$name להרמבם'])
          ('רמבם על משנה', variant),
    ],
    const [],
    const [],
    const {},
  );

  /// שורות `SELECT id, kind, pattern, replacement FROM book_alias_rule`; שורה
  /// פגומה נשמטת.
  factory BookAliasRules.fromSqlRows(Iterable<Map<String, Object?>> rows) =>
      BookAliasRules.fromRows([
        for (final row in rows)
          if ((row['id'], row['kind'], row['pattern'], row['replacement'] ?? '')
              case (
                final int id,
                final String kind,
                final String pattern,
                final String replacement,
              ))
            (id: id, kind: kind, pattern: pattern, replacement: replacement),
      ]);

  /// גבול הווריאציות לכל מקור (כותרת או כינוי מבני) — כמו במימוש המפנה.
  static const int maxPhraseVariants = 32;

  final List<(String, String)> _collective;
  final List<(String, String)> _sections;
  final List<String> _novellaePrefixes;
  final Map<String, List<_PhraseRule>> _phrases;
  final List<String> _collectiveLetters;
  final List<String> _phraseLetters;
  final Map<String, _CatalogAliases> _catalogAliases;

  /// `category`: (קטגוריית שורש, קידומת). הכינויים תלויים בספר ולא בכותרת, ולכן
  /// אינם בגזירה לפי כותרת אלא ב-[categoryAliasesOfCatalog].
  final List<(String, String)> _categories;

  /// הקיצור שכלל `section` נותן ל-[section] ("בבא קמא" ← "בק"), או null.
  String? sectionAbbreviation(String section) {
    for (final (name, abbreviation) in _sections) {
      if (name == section) return abbreviation;
    }
    return null;
  }

  /// יש כללי `category`, ולכן הקטלוג הראשי צריך את קטגוריית השורש של ספרי היסוד.
  bool get hasCategoryRules => _categories.isNotEmpty;

  /// משמר את כינויי פירוש המשניות שהיו זמינים לפני הוספת הטבלה.
  BookAliasRules withLegacyAliases() => BookAliasRules._(
    {..._collective, ...legacy._collective}.toList(growable: false),
    _sections,
    _novellaePrefixes,
    _phrases,
    categories: _categories,
  );

  /// גזירה ואיחוד הכינויים של הספרייה פעם אחת ב-worker.
  BookAliasRules withCatalogBooks(Iterable<(String, List<String>?)> books) {
    if (isEmpty) return this;
    final aliases = <String, _CatalogAliases>{};
    for (final (rawTitle, literal) in books) {
      final title = normalizeForFindRefMatch(rawTitle);
      aliases.putIfAbsent(title, () {
        final terms = derivedBookAliases(title, this);
        final derived = terms.isEmpty
            ? const <String>[]
            : List<String>.unmodifiable(terms);
        final merged = bookAliasesOf(literal, title, this, derived: derived);
        return (
          derived: derived,
          literal: literal,
          merged:
              merged == null ||
                  identical(merged, literal) ||
                  identical(merged, derived)
              ? merged
              : List<String>.unmodifiable(merged),
        );
      });
    }
    return BookAliasRules._(
      _collective,
      _sections,
      _novellaePrefixes,
      _phrases,
      catalogAliases: aliases,
      categories: _categories,
    );
  }

  /// כללי גזירה בלבד, ללא הקטלוג הראשי, לבנייה של אינדקס במסד משני.
  BookAliasRules get withoutCatalogTitles => _catalogAliases.isEmpty
      ? this
      : BookAliasRules._(
          _collective,
          _sections,
          _novellaePrefixes,
          _phrases,
          categories: _categories,
        );

  bool get isEmpty =>
      _collective.isEmpty && _sections.isEmpty && _phrases.isEmpty;

  /// `collective` ואחריהם `section` (עם `novellae_prefix`).
  List<String> _structural(String title) {
    final out = <String>[];
    for (final (prefix, name) in _collective) {
      if (title.length > prefix.length && title.startsWith('$prefix ')) {
        out.add('$name ${title.substring(prefix.length + 1)}');
      }
    }
    for (final (section, abbreviation) in _sections) {
      if (!title.endsWith(' $section')) continue;
      var owner = title.substring(0, title.length - section.length - 1);
      if (owner.endsWith(' מסכת')) owner = owner.substring(0, owner.length - 5);
      if (!owner.endsWith(' על') || owner.length <= 3) continue;
      owner = owner.substring(0, owner.length - 3);
      out.add('$owner $abbreviation');
      for (final p in _novellaePrefixes) {
        if (owner.length > p.length + 1 && owner.startsWith('$p ')) {
          out.add('${owner.substring(p.length + 1)} $abbreviation');
        }
      }
    }
    return out;
  }

  /// הצירופים (`phrase`, `after_al`) של [text]: בכל מקום הצירוף הארוך ביותר
  /// שמתאים, וכל צירופי החלופות לפי סדר הכללים, בלי הצירוף המקורי.
  List<String> _phraseVariants(String text) {
    final words = text.split(' ');
    if (!words.any(_phrases.containsKey)) return const [];
    final slots = <List<String>>[];
    for (var i = 0; i < words.length;) {
      var best = 0;
      final alternatives = <String>[];
      for (final rule in _phrases[words[i]] ?? const <_PhraseRule>[]) {
        final n = rule.words.length;
        if (n < best || i + n > words.length) continue;
        if (rule.afterAl &&
            (i == 0 ||
                words[i - 1] != 'על' ||
                (rule.replacement.isEmpty && i + n == words.length))) {
          continue;
        }
        var match = true;
        for (var k = 1; k < n && match; k++) {
          match = words[i + k] == rule.words[k];
        }
        if (!match) continue;
        if (n > best) {
          best = n;
          alternatives.clear();
        }
        alternatives.add(rule.replacement);
      }
      if (best == 0) {
        slots.add([words[i]]);
        i++;
        continue;
      }
      final slot = [words.sublist(i, i + best).join(' ')];
      for (final alternative in alternatives) {
        if (!slot.contains(alternative)) slot.add(alternative);
      }
      slots.add(slot);
      i += best;
    }
    if (slots.every((slot) => slot.length == 1)) return const [];
    // מכפלה קרטזית: המקום השמאלי מתחלף לאט מכולם.
    final choice = List.filled(slots.length, 0);
    final out = <String>[];
    final parts = <String>[];
    while (out.length < maxPhraseVariants) {
      var k = slots.length - 1;
      while (k >= 0 && ++choice[k] == slots[k].length) {
        choice[k--] = 0;
      }
      if (k < 0) break;
      parts.clear();
      for (var s = 0; s < slots.length; s++) {
        final part = slots[s][choice[s]];
        if (part.isNotEmpty) parts.add(part);
      }
      out.add(parts.join(' '));
    }
    return out;
  }
}

/// הכינויים שנגזרים מ-[normalizedTitle] בכללי [rules], בלי הכותרת עצמה:
/// הכינויים המבניים ואחריהם הצירופים של הכותרת ושל כל אחד מהם.
List<String> derivedBookAliases(String normalizedTitle, BookAliasRules rules) {
  if (rules.isEmpty || normalizedTitle.isEmpty) return const [];
  final cached = rules._catalogAliases[normalizedTitle];
  if (cached != null) return cached.derived;
  final structural = rules._structural(normalizedTitle);
  final seen = {normalizedTitle};
  final result = [
    for (final alias in structural)
      if (seen.add(alias)) alias,
  ];
  for (final source in [normalizedTitle, ...structural]) {
    for (final alias in rules._phraseVariants(source)) {
      if (seen.add(alias)) result.add(alias);
    }
  }
  return result.isEmpty ? const [] : result;
}

/// בדיקה זולה לפני נרמול הכותרת: האם [rawTitle] עשויה לקבל כינויים נגזרים.
/// הנרמול שומר את סדר האותיות, ולכן די להשוות את אותיות הכותרת לאותיות הכללים.
bool mayHaveDerivedBookAliases(String rawTitle, BookAliasRules rules) {
  if (rules.isEmpty) return false;
  if (rules._collectiveLetters.any((p) => _startsWithLetters(rawTitle, p)) ||
      rules._sections.any((r) => _endsWithLetters(rawTitle, r.$1))) {
    return true;
  }
  if (rules._phraseLetters.isEmpty) return false;
  final letters = _letters(rawTitle);
  return rules._phraseLetters.any(letters.contains);
}

bool _isHebrewLetter(int c) => c >= 0x05D0 && c <= 0x05EA;

/// אותיות [text] בלבד, ברצף.
String _letters(String text) {
  final out = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (_isHebrewLetter(c)) out.writeCharCode(c);
  }
  return out.toString();
}

/// עד שלוש האותיות הראשונות של [text].
String _firstLetters(String text) {
  final letters = _letters(text);
  return letters.length > 3 ? letters.substring(0, 3) : letters;
}

/// האותיות הראשונות של [rawTitle] הן [letters].
bool _startsWithLetters(String rawTitle, String letters) {
  var k = 0;
  for (var i = 0; i < rawTitle.length && k < letters.length; i++) {
    final c = rawTitle.codeUnitAt(i);
    if (!_isHebrewLetter(c)) continue;
    if (c != letters.codeUnitAt(k)) return false;
    k++;
  }
  return letters.isNotEmpty && k == letters.length;
}

/// אותיות [name] (בלי רווחים) הן אותיותיה האחרונות של [rawTitle].
bool _endsWithLetters(String rawTitle, String name) {
  var k = name.length - 1;
  for (var i = rawTitle.length - 1; i >= 0 && k >= 0; i--) {
    final c = rawTitle.codeUnitAt(i);
    if (!_isHebrewLetter(c)) continue;
    if (name.codeUnitAt(k) == 0x20) k--;
    if (c != name.codeUnitAt(k)) return false;
    k--;
  }
  return k < 0;
}

/// הכינויים הנגזרים של כל הספרים ב-[normalizedTitles], בלי אלו ששווים לכותרת או
/// לכינוי מילולי ([literalOf]) של ספר אחר — כינוי מפורש אינו נדחק בכלל — או
/// לכינוי שנגזר גם לספר אחר (דו-משמעי). כל כינוי נשמר פעם אחת, בצורת ההשוואה
/// (בלי "על"/"מסכת" באמצע): כך גם מסננת הביגרמים מוצאת אותו לשאילתה בלעדיהן.
Map<int, List<String>> derivedBookAliasesOfCatalog(
  Map<int, String> normalizedTitles,
  List<String>? Function(int bookId) literalOf,
  BookAliasRules rules,
) {
  if (rules.isEmpty) return const {};
  String form(String text) =>
      bookNameTractateAcronymForm(bookNameAcronymForm(text));
  final derived = <int, List<String>>{
    for (final MapEntry(key: id, value: title) in normalizedTitles.entries)
      if (derivedBookAliases(title, rules) case final aliases
          when aliases.isNotEmpty)
        id: aliases.map(form).toSet().toList(),
  };
  final claimedBy = <String, Set<int>>{};
  for (final MapEntry(key: id, value: forms) in derived.entries) {
    for (final f in forms) {
      (claimedBy[f] ??= {}).add(id);
    }
  }
  void claim(int id, String text) => claimedBy[form(text)]?.add(id);
  for (final MapEntry(key: id, value: title) in normalizedTitles.entries) {
    claim(id, title);
    literalOf(id)?.forEach((alias) => claim(id, alias));
  }
  return {
    for (final MapEntry(key: id, value: forms) in derived.entries)
      if ([
            for (final f in forms)
              if (claimedBy[f]!.length == 1) f,
          ]
          case final kept when kept.isNotEmpty)
        id: kept,
  };
}

/// כינויי `category` לפי מזהה ספר יסוד ([baseCategoryOf]: קטגוריית השורש, או null), עם
/// אותו סינון התנגשויות של [derivedBookAliasesOfCatalog].
Map<int, List<String>> categoryAliasesOfCatalog(
  Map<int, String> normalizedTitles,
  String? Function(int bookId) baseCategoryOf,
  List<String>? Function(int bookId) literalOf,
  BookAliasRules rules,
) {
  if (rules._categories.isEmpty) return const {};
  String form(String text) =>
      bookNameTractateAcronymForm(bookNameAcronymForm(text));
  final candidates = <int, List<String>>{};
  for (final MapEntry(key: id, value: title) in normalizedTitles.entries) {
    final category = baseCategoryOf(id);
    if (category == null) continue;
    final root = normalizeForFindRefMatch(category);
    final aliases = <String>{};
    for (final (pattern, prefix) in rules._categories) {
      // ספר ששמו הוא שם הקטגוריה אינו מקבל "משניות משנה".
      if (pattern != root || title == pattern) continue;
      final name = title.startsWith('$pattern ')
          ? title.substring(pattern.length + 1)
          : title;
      final alias = '$prefix $name';
      aliases
        ..add(alias)
        ..addAll(rules._phraseVariants(alias));
    }
    aliases.remove(title);
    if (aliases.isNotEmpty) candidates[id] = aliases.toList();
  }
  final claimedBy = <String, Set<int>>{};
  for (final MapEntry(key: id, value: aliases) in candidates.entries) {
    for (final alias in aliases) {
      (claimedBy[form(alias)] ??= {}).add(id);
    }
  }
  if (claimedBy.isEmpty) return const {};
  void claim(int id, String text) => claimedBy[form(text)]?.add(id);
  for (final MapEntry(key: id, value: title) in normalizedTitles.entries) {
    claim(id, title);
    literalOf(id)?.forEach((alias) => claim(id, alias));
  }
  return {
    for (final MapEntry(key: id, value: aliases) in candidates.entries)
      if ([
            for (final alias in aliases)
              if (claimedBy[form(alias)]!.length == 1) alias,
          ]
          case final kept when kept.isNotEmpty)
        id: kept,
  };
}

/// כל הכינויים של ספר: המילוליים ([literal], מנורמלים) ואחריהם הנגזרים מהכותרת
/// שאינם כבר ביניהם. [literal] חוזר כפי שהוא כשאין מה להוסיף, כך שמטמונים
/// שמזהים שינוי לפי זהות הרשימה נשארים תקפים. `null` — אין כינויים כלל.
///
/// הכינויים המילוליים הם תחילית הרשימה: מקום `i >= literal.length` הוא כינוי
/// נגזר, שהתאמה מילולית קודמת לו. [derived] — הנגזרים כשכבר חושבו
/// ([derivedBookAliasesOfCatalog]).
List<String>? bookAliasesOf(
  List<String>? literal,
  String normalizedTitle,
  BookAliasRules rules, {
  List<String>? derived,
}) {
  if (derived == null) {
    final cached = rules._catalogAliases[normalizedTitle];
    // ספר אחר עם אותה כותרת עשוי להחזיק כינויים מילוליים משלו.
    if (cached != null && identical(cached.literal, literal)) {
      return cached.merged;
    }
    derived = cached?.derived ?? derivedBookAliases(normalizedTitle, rules);
  }
  if (derived.isEmpty) return literal;
  if (literal == null || literal.isEmpty) return derived;
  final own = literal.map(bookNameSpellingForm).toSet();
  final extra = [
    for (final alias in derived)
      if (!own.contains(bookNameSpellingForm(alias))) alias,
  ];
  return extra.isEmpty ? literal : [...literal, ...extra];
}

/// [bookAliasesOf] לפי הכותרת הגולמית [rawTitle].
List<String> bookAliasesForTitle(
  List<String>? literal,
  String rawTitle,
  BookAliasRules rules,
) {
  if (rules._catalogAliases.isEmpty &&
      !mayHaveDerivedBookAliases(rawTitle, rules)) {
    return literal ?? const [];
  }
  return bookAliasesOf(literal, normalizeForFindRefMatch(rawTitle), rules) ??
      const [];
}

// ── קריאת הכינויים המילוליים ──────────────────────────────────────────────────

/// הכינויים המילוליים מזוגות `(bookId, term)` גולמיים של `book_acronym`, אחרי
/// [normalize]. מסלול הקריאה היחיד — לקטלוג הרשמי ולמסדים המצורפים.
({
  Map<int, List<String>> aliasesByBookId,
  Map<int, Set<String>> quotedWordsByBookId,
  int rowCount,
})
collectBookAliasTerms(
  Iterable<(int, String)> rawPairs,
  String Function(String) normalize, {
  bool withQuotedWords = true,
}) {
  final aliasesByBookId = <int, List<String>>{};
  final quotedWordsByBookId = <int, Set<String>>{};
  var rowCount = 0;
  for (final (bookId, term) in rawPairs) {
    rowCount++;
    if (term.isEmpty) continue;
    final normalized = normalize(term);
    if (normalized.isEmpty) continue;
    aliasesByBookId.putIfAbsent(bookId, () => <String>[]).add(normalized);
    if (!withQuotedWords) continue;
    final quoted = quotedWordsOf(term, normalize);
    if (quoted.isNotEmpty) {
      quotedWordsByBookId.putIfAbsent(bookId, () => <String>{}).addAll(quoted);
    }
  }
  return (
    aliasesByBookId: aliasesByBookId,
    quotedWordsByBookId: quotedWordsByBookId,
    rowCount: rowCount,
  );
}

// ── אינדקס הכינויים ───────────────────────────────────────────────────────────

/// קבוצת-על ממוינת של מזהי ספרים שכינוי שלהם עלול להתאים לשאילתה.
/// הבדיקה היא חיפוש בינארי — ללא הקצאות, כדי שתרוץ פעם אחת לכל ספר בכל הקלדה.
class AcronymCandidateBooks {
  const AcronymCandidateBooks._(this._sortedBookIds);

  final List<int> _sortedBookIds;

  /// האם ייתכן שכינוי של [bookId] מתאים לשאילתה. ההכרעה נשארת בידי הקורא —
  /// זו קבוצת-על.
  bool contains(int bookId) {
    var low = 0;
    var high = _sortedBookIds.length - 1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      final value = _sortedBookIds[mid];
      if (value == bookId) return true;
      if (value < bookId) {
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return false;
  }

  /// המזהים עצמם, ממוינים.
  Iterable<int> get bookIds => _sortedBookIds;

  /// לבדיקות — מספר הספרים שנותרו לסריקה.
  int get length => _sortedBookIds.length;
}

final AcronymCandidateBooks _noCandidates = AcronymCandidateBooks._(
  Int32List(0),
);

/// כינויים מנורמלים לפי ספר, עם אינדקס ביגרמים שמצמצם את הסריקה.
class AcronymCacheData {
  final Map<int, List<String>> acronymsByBookId;
  final Map<int, String> titlesByBookId;

  /// לכל צמד תווים סמוכים שמופיע במונח כלשהו — מזהי הספרים שלהם יש מונח כזה,
  /// ממוינים. המפתח הוא `(תו ראשון << 16) | תו שני`.
  final Map<int, List<int>> bookIdsByBigram;
  final int rowCount;

  /// מילים שכינוי של הספר כותב בגרשיים ("רמב"ם"), בצורתן המנורמלת — הנרמול
  /// מוחק את הגרשיים, והאיתור מעדיף בשוויון ספר שכתוב כמו השאילתה.
  final Map<int, Set<String>> quotedWordsByBookId;

  /// כללי הכינויים הנגזרים של המסד ([BookAliasRules]); רק בקטלוג הרשמי.
  final BookAliasRules aliasRules;

  const AcronymCacheData({
    required this.acronymsByBookId,
    required this.bookIdsByBigram,
    required this.rowCount,
    this.titlesByBookId = const {},
    this.quotedWordsByBookId = const {},
    this.aliasRules = BookAliasRules.empty,
  });

  /// קבוצת-על של הספרים שכינוי שלהם עלול להתאים ל-[normalizedQuery] — בזהות,
  /// בתחילית או בהכלה. `null` פירושו "אין צמצום, סרוק את כל הספרים".
  ///
  /// המסננת אינה מחמיצה: כל שלוש צורות ההתאמה דורשות מונח **שמכיל** את
  /// השאילתה, ומונח כזה מכיל בהכרח כל ביגרם שלה — ולכן הספר מופיע בכל רשימות
  /// הביגרמים, כולל הנדירה שבהן. שאילתה קצרה מ-2 תווים אינה ניתנת לאינדוקס.
  AcronymCandidateBooks? candidatesFor(String normalizedQuery) {
    // אינדקס ריק מול מונחים קיימים — נפילה לסריקה מלאה. קבוצה ריקה כאן
    // הייתה משתיקה כל התאמת כינויים, בלי שגיאה.
    if (bookIdsByBigram.isEmpty || normalizedQuery.length < 2) return null;

    List<int>? rarestBookIds;
    for (var i = 0; i + 1 < normalizedQuery.length; i++) {
      final bookIds =
          bookIdsByBigram[_bigramKey(
            normalizedQuery.codeUnitAt(i),
            normalizedQuery.codeUnitAt(i + 1),
          )];
      // ביגרם שאינו במאגר — אף מונח אינו מכיל את השאילתה.
      if (bookIds == null) return _noCandidates;
      if (rarestBookIds == null || bookIds.length < rarestBookIds.length) {
        rarestBookIds = bookIds;
      }
    }
    return AcronymCandidateBooks._(rarestBookIds!);
  }
}

/// מנרמל זוגות `(bookId, term)` ובונה מהם את [AcronymCacheData].
AcronymCacheData buildAcronymCacheData(
  Iterable<(int, String)> rawPairs,
  String Function(String) normalize, {
  BookAliasRules aliasRules = BookAliasRules.empty,
}) {
  final terms = collectBookAliasTerms(rawPairs, normalize);
  return AcronymCacheData(
    acronymsByBookId: terms.aliasesByBookId,
    bookIdsByBigram: buildBookAliasBigrams(terms.aliasesByBookId),
    rowCount: terms.rowCount,
    quotedWordsByBookId: terms.quotedWordsByBookId,
    aliasRules: aliasRules,
  );
}

/// [data] עם כינויי `category` ([categoryAliasesOfCatalog]) אחרי הכינויים המילוליים
/// של כל ספר יסוד, כך שהם שייכים לספר הרשמי ולא לכל ספר באותה כותרת.
AcronymCacheData withCategoryAliases(
  AcronymCacheData data,
  Iterable<({int id, String title, String? baseCategory})> books,
  BookAliasRules rules,
) {
  if (!rules.hasCategoryRules) return data;
  final titles = <int, String>{};
  final roots = <int, String>{};
  for (final (:id, :title, :baseCategory) in books) {
    titles[id] = normalizeForFindRefMatch(title);
    if (baseCategory != null) roots[id] = baseCategory;
  }
  final extra = categoryAliasesOfCatalog(
    titles,
    (id) => roots[id],
    (id) => data.acronymsByBookId[id],
    rules,
  );
  if (extra.isEmpty) return data;
  final merged = {...data.acronymsByBookId};
  for (final MapEntry(key: id, value: aliases) in extra.entries) {
    final own = merged[id] ?? const <String>[];
    merged[id] = [...own, ...aliases.where((a) => !own.contains(a))];
  }
  return AcronymCacheData(
    acronymsByBookId: merged,
    bookIdsByBigram: buildBookAliasBigrams(merged),
    rowCount: data.rowCount,
    quotedWordsByBookId: data.quotedWordsByBookId,
    aliasRules: data.aliasRules,
  );
}

/// אינדקס הביגרמים של [AcronymCacheData.bookIdsByBigram] לכינויים מנורמלים.
Map<int, List<int>> buildBookAliasBigrams(
  Map<int, List<String>> aliasesByBookId,
) {
  final postings = <int, List<int>>{};
  final bookIds = aliasesByBookId.keys.toList()..sort();
  for (final bookId in bookIds) {
    for (final term in aliasesByBookId[bookId]!) {
      var previous = -1;
      for (var i = 0; i < term.length; i++) {
        final current = term.codeUnitAt(i);
        if (previous >= 0) {
          final key = (previous << 16) | current;
          final list = postings[key];
          if (list == null) {
            postings[key] = <int>[bookId];
          } else if (list.last != bookId) {
            list.add(bookId);
          }
        }
        previous = current;
      }
    }
  }
  return {
    for (final MapEntry(key: bigram, value: ids) in postings.entries)
      // במסד מצורף מזהה SQLite יכול לחרוג מטווח Int32.
      bigram: ids.first >= -0x80000000 && ids.last <= 0x7fffffff
          ? Int32List.fromList(ids)
          : ids,
  };
}

int _bigramKey(int first, int second) => (first << 16) | second;
