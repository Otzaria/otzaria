import 'dart:convert';

import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart' show Link;
import 'package:otzaria/user_content_import/models/user_import_models.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show getTitleFromPath;

/// מפענח קבצי CSV שהוכנו מראש לייבוא דורות וקישורי-משתמש.
///
/// פענוח ה-CSV סלחני: גרש כפול (") נחשב תו-ציטוט רק בתחילת שדה, אחרת הוא תו
/// ספרותי — כך כותרת עם גרשיים (שו"ת) נקראת נכון, וגם שדה מצוטט "רטו, א" עובד.
class UserImportParser {
  /// מפענח קובץ דורות (עמודות: ספר, דור, [מחבר], [קטגוריה]).
  static ParseResult<ParsedBookGeneration> parseGenerations(String content) {
    final rows = <ParsedBookGeneration>[];
    final errors = <ImportRowError>[];
    final records = _parseCsv(content);
    if (records.isEmpty) return ParseResult(rows, errors);

    final header = _indexHeader(records.first.cells, const {
      'title': ['ספר', 'כותרת'],
      'era': ['דור', 'תקופה'],
      'author': ['מחבר'],
      'categoryId': ['קטגוריה', 'קטגוריית_מקור'],
    });
    final titleCol = header['title'];
    final eraCol = header['era'];
    if (titleCol == null || eraCol == null) {
      errors.add(
        const ImportRowError(
          1,
          'כותרת הקובץ חייבת לכלול את העמודות "ספר" ו-"דור"',
        ),
      );
      return ParseResult(rows, errors);
    }

    for (final record in records.skip(1)) {
      final cells = record.cells;
      final title = _at(cells, titleCol);
      final eraRaw = _at(cells, eraCol);
      if (title.isEmpty && eraRaw.isEmpty) continue;
      if (title.isEmpty) {
        errors.add(ImportRowError(record.lineNumber, 'חסר שם ספר'));
        continue;
      }
      final era = _canonicalEra(eraRaw);
      if (era == null) {
        errors.add(ImportRowError(record.lineNumber, 'דור לא חוקי: "$eraRaw"'));
        continue;
      }
      rows.add(
        ParsedBookGeneration(
          bookTitle: title,
          eraName: era,
          author: _nullable(_at(cells, header['author'])),
          categoryId: _parseIntOrNull(_at(cells, header['categoryId'])),
        ),
      );
    }
    return ParseResult(rows, errors);
  }

  /// שם המבנה כשבקובץ אין עמודת "מבנה".
  static const defaultHeadingStructure = 'כותרות';

  /// מפענח קובץ כותרות (עמודות: [ספר], [קטגוריה], [מבנה], [רמה], כותרת,
  /// [שורה], [טקסט]). [requireBook] — קובץ רוחבי, שבו עמודת "ספר" חובה.
  /// כותרת בלי שורה ובלי טקסט היא כותרת-אב, שמקומה נגזר מצאצאיה.
  static ParseResult<ParsedHeading> parseHeadings(
    String content, {
    required bool requireBook,
  }) {
    final rows = <ParsedHeading>[];
    final errors = <ImportRowError>[];
    final records = _parseCsv(content);
    if (records.isEmpty) return ParseResult(rows, errors);

    final header = _indexHeader(records.first.cells, const {
      'book': ['ספר'],
      'categoryId': ['קטגוריה'],
      'structure': ['מבנה'],
      'level': ['רמה'],
      'title': ['כותרת'],
      'line': ['שורה'],
      'anchor': ['טקסט', 'עוגן'],
    });
    final titleCol = header['title'];
    if (titleCol == null ||
        (requireBook && header['book'] == null) ||
        (header['line'] == null && header['anchor'] == null)) {
      errors.add(
        ImportRowError(
          1,
          requireBook
              ? 'כותרת הקובץ חייבת לכלול את העמודות "ספר", "כותרת" ו-"שורה" או "טקסט"'
              : 'כותרת הקובץ חייבת לכלול את העמודה "כותרת" ו-"שורה" או "טקסט"',
        ),
      );
      return ParseResult(rows, errors);
    }

    for (final record in records.skip(1)) {
      final cells = record.cells;
      final title = _at(cells, titleCol);
      final lineRaw = _at(cells, header['line']);
      final anchor = _at(cells, header['anchor']);
      final book = _at(cells, header['book']);
      if (title.isEmpty && lineRaw.isEmpty && anchor.isEmpty && book.isEmpty) {
        continue;
      }
      if (title.isEmpty) {
        errors.add(ImportRowError(record.lineNumber, 'חסרה כותרת'));
        continue;
      }
      if (requireBook && book.isEmpty) {
        errors.add(ImportRowError(record.lineNumber, 'חסר שם ספר'));
        continue;
      }
      final levelRaw = _at(cells, header['level']);
      final level = levelRaw.isEmpty ? 1 : _parseIntOrNull(levelRaw);
      if (level == null || level < 1) {
        errors.add(
          ImportRowError(record.lineNumber, 'רמה לא חוקית: "$levelRaw"'),
        );
        continue;
      }
      final lineNumber = _parseIntOrNull(lineRaw);
      if (lineRaw.isNotEmpty && (lineNumber == null || lineNumber < 1)) {
        errors.add(
          ImportRowError(record.lineNumber, 'מספר שורה לא חוקי: "$lineRaw"'),
        );
        continue;
      }
      final structure = _at(cells, header['structure']);
      rows.add(
        ParsedHeading(
          rowNumber: record.lineNumber,
          bookTitle: _nullable(book),
          categoryId: _parseIntOrNull(_at(cells, header['categoryId'])),
          structure: structure.isEmpty ? defaultHeadingStructure : structure,
          structureNamed: structure.isNotEmpty,
          level: level,
          title: title,
          lineNumber: lineNumber,
          anchorText: lineNumber == null ? _nullable(anchor) : null,
        ),
      );
    }
    return ParseResult(rows, errors);
  }

  /// מפענח קובץ גרסאות (עמודות: ראשי, גרסה, [שם], [הערות], [עדיפות],
  /// [מקור_ראשי], [קטגוריית_ראשי]). "מקור_ראשי" ריק/"אישי" — הראשי הוא ספר
  /// אישי; "רשמי" — ספר בספריית אוצריא; "מסד:<מזהה>" — ספר ממסד מצורף. ראשי
  /// שאינו אישי נכתב תמיד ככותרת ספר, ו"קטגוריית_ראשי" מפרקת כפילות כותרת.
  static ParseResult<ParsedBookVersion> parseVersions(String content) {
    final rows = <ParsedBookVersion>[];
    final errors = <ImportRowError>[];
    final records = _parseCsv(content);
    if (records.isEmpty) return ParseResult(rows, errors);

    final header = _indexHeader(records.first.cells, const {
      'primary': ['ראשי', 'ספר_ראשי'],
      'version': ['גרסה', 'ספר_גרסה'],
      'label': ['שם', 'שם_גרסה'],
      'notes': ['הערות'],
      'priority': ['עדיפות'],
      'primarySource': ['מקור_ראשי'],
      'primaryCategory': ['קטגוריית_ראשי'],
      'versionDb': ['מסד_גרסה', 'versionDb'],
    });
    final primaryCol = header['primary'];
    final versionCol = header['version'];
    if (primaryCol == null || versionCol == null) {
      errors.add(
        const ImportRowError(
          1,
          'כותרת הקובץ חייבת לכלול את העמודות "ראשי" ו-"גרסה"',
        ),
      );
      return ParseResult(rows, errors);
    }

    for (final record in records.skip(1)) {
      final cells = record.cells;
      final primary = _at(cells, primaryCol);
      final version = _at(cells, versionCol);
      if (primary.isEmpty && version.isEmpty) continue;
      if (primary.isEmpty || version.isEmpty) {
        errors.add(
          ImportRowError(
            record.lineNumber,
            primary.isEmpty ? 'חסר הספר הראשי' : 'חסר ספר הגרסה',
          ),
        );
        continue;
      }
      final priorityRaw = _at(cells, header['priority']);
      final priority = double.tryParse(priorityRaw);
      if (priorityRaw.isNotEmpty && priority == null) {
        errors.add(
          ImportRowError(record.lineNumber, 'עדיפות לא חוקית: "$priorityRaw"'),
        );
        continue;
      }
      final sourceRaw = _at(cells, header['primarySource']);
      final primarySource = parseVersionPrimarySource(sourceRaw);
      if (primarySource == null) {
        errors.add(
          ImportRowError(
            record.lineNumber,
            'מקור ראשי לא חוקי: "$sourceRaw" (צפוי "אישי", "רשמי" או "מסד:<מזהה>")',
          ),
        );
        continue;
      }
      final versionDbRaw = _at(cells, header['versionDb']);
      final versionDb = parseAttachedSlug(versionDbRaw);
      if (versionDbRaw.isNotEmpty && versionDb == null) {
        errors.add(
          ImportRowError(
            record.lineNumber,
            'מזהה מסד לא חוקי: "$versionDbRaw"',
          ),
        );
        continue;
      }
      rows.add(
        ParsedBookVersion(
          rowNumber: record.lineNumber,
          versionDb: versionDb,
          primary: primary,
          version: version,
          label: _nullable(_at(cells, header['label'])),
          notes: _nullable(_at(cells, header['notes'])),
          priority: priority,
          primarySource: primarySource,
          primaryCategoryPath: primarySource.isUser
              ? null
              : _nullable(_at(cells, header['primaryCategory'])),
        ),
      );
    }
    return ParseResult(rows, errors);
  }

  /// ערך עמודת "מקור_ראשי" בקובץ הגרסאות; null לערך לא מוכר.
  static BookSource? parseVersionPrimarySource(String raw) {
    final value = raw.trim();
    switch (value.toLowerCase()) {
      case '':
      case 'אישי':
      case 'user':
        return BookSource.user;
      case 'רשמי':
      case 'official':
        return BookSource.official;
    }
    final separator = value.indexOf(':');
    if (separator <= 0) return null;
    final prefix = value.substring(0, separator).trim().toLowerCase();
    if (prefix != 'מסד' && prefix != 'db') return null;
    final slug = value.substring(separator + 1).trim();
    return BookSource.isValidSlug(slug) ? BookSource.attached(slug) : null;
  }

  /// slug של מסד מצורף, עם או בלי הקידומת "מסד:"/"db:"; null לערך ריק או לא חוקי.
  static String? parseAttachedSlug(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    final parsed = parseVersionPrimarySource(value);
    if (parsed != null) return parsed.attachedSlug;
    return BookSource.isValidSlug(value) ? value : null;
  }

  /// מפענח קובץ קישורים (עמודות: מקור, ספר_יעד, [מיקום_יעד], סוג,
  /// [יעד_אישי], [ספר_מקור], [מקור_אישי], [קטגוריית_מקור], [קטגוריית_יעד],
  /// [מסד_מקור], [מסד_יעד]).
  static ParseResult<ParsedUserLink> parseLinks(String content) {
    final rows = <ParsedUserLink>[];
    final errors = <ImportRowError>[];
    final records = _parseCsv(content);
    if (records.isEmpty) return ParseResult(rows, errors);

    final header = _indexHeader(records.first.cells, const {
      'source': ['מקור', 'שורה'],
      'targetTitle': ['ספר_יעד', 'יעד'],
      'targetRef': ['מיקום_יעד', 'מיקום'],
      'type': ['סוג'],
      'targetIsUser': ['יעד_אישי'],
      'sourceBook': ['ספר_מקור'],
      'sourceIsUser': ['מקור_אישי'],
      'sourceCategoryId': ['קטגוריית_מקור'],
      'targetCategoryId': ['קטגוריית_יעד'],
      'sourceDb': ['מסד_מקור', 'sourceDb'],
      'targetDb': ['מסד_יעד', 'targetDb'],
    });
    final sourceCol = header['source'];
    final targetCol = header['targetTitle'];
    final typeCol = header['type'];
    if (sourceCol == null || targetCol == null || typeCol == null) {
      errors.add(
        const ImportRowError(
          1,
          'כותרת הקובץ חייבת לכלול את העמודות "מקור", "ספר_יעד" ו-"סוג"',
        ),
      );
      return ParseResult(rows, errors);
    }

    for (final record in records.skip(1)) {
      final cells = record.cells;
      final sourceRaw = _at(cells, sourceCol);
      final targetTitle = _at(cells, targetCol);
      if (sourceRaw.isEmpty && targetTitle.isEmpty) continue;

      final sourceLine = _parseIntOrNull(sourceRaw);
      if (sourceLine == null || sourceLine < 1) {
        errors.add(
          ImportRowError(
            record.lineNumber,
            'מספר שורת מקור לא חוקי: "$sourceRaw"',
          ),
        );
        continue;
      }
      if (targetTitle.isEmpty) {
        errors.add(ImportRowError(record.lineNumber, 'חסר שם ספר יעד'));
        continue;
      }
      final type = _connectionType(_at(cells, typeCol));
      if (type == null) {
        errors.add(
          ImportRowError(
            record.lineNumber,
            'סוג קישור לא מוכר: "${_at(cells, typeCol)}"',
          ),
        );
        continue;
      }
      final sourceDbRaw = _at(cells, header['sourceDb']);
      final targetDbRaw = _at(cells, header['targetDb']);
      final sourceDb = parseAttachedSlug(sourceDbRaw);
      final targetDb = parseAttachedSlug(targetDbRaw);
      if ((sourceDbRaw.isNotEmpty && sourceDb == null) ||
          (targetDbRaw.isNotEmpty && targetDb == null)) {
        errors.add(
          ImportRowError(
            record.lineNumber,
            'מזהה מסד לא חוקי: "${sourceDb == null && sourceDbRaw.isNotEmpty ? sourceDbRaw : targetDbRaw}"',
          ),
        );
        continue;
      }
      rows.add(
        ParsedUserLink(
          sourceBookTitle: _nullable(_at(cells, header['sourceBook'])),
          sourceIsUserBook: _parseSourceIsUser(
            _at(cells, header['sourceIsUser']),
          ),
          sourceCategoryId: _parseIntOrNull(
            _at(cells, header['sourceCategoryId']),
          ),
          sourceLineNumber: sourceLine,
          targetTitle: targetTitle,
          targetRef: _nullable(_at(cells, header['targetRef'])),
          connectionType: type,
          targetIsUserBook: _parseBool(_at(cells, header['targetIsUser'])),
          targetCategoryId: _parseIntOrNull(
            _at(cells, header['targetCategoryId']),
          ),
          sourceDb: sourceDb,
          targetDb: targetDb,
        ),
      );
    }
    return ParseResult(rows, errors);
  }

  /// מפענח קובץ JSON של קישורים — מערך אובייקטים באותה סמנטיקה כמו ה-CSV.
  /// מפתחות גמישים (עברית + aliases): מקור/source, ספר_יעד/targetTitle,
  /// מיקום_יעד/ref, סוג/type, יעד_אישי/isUserBook, ספר_מקור/sourceBook,
  /// קטגוריית_יעד/targetCategoryId.
  static ParseResult<ParsedUserLink> parseLinksJson(String content) {
    final rows = <ParsedUserLink>[];
    final errors = <ImportRowError>[];
    final Object? decoded;
    try {
      decoded = jsonDecode(content);
    } catch (_) {
      errors.add(const ImportRowError(0, 'JSON לא תקין'));
      return ParseResult(rows, errors);
    }
    if (decoded is! List) {
      errors.add(
        const ImportRowError(0, 'הקובץ חייב להיות מערך JSON של קישורים'),
      );
      return ParseResult(rows, errors);
    }

    // ⚠️ native בשם גנרי: ספר הבסיס נגזר משם הקובץ, ובלי הודעה ייעודית
    // המשתמש היה מקבל "מספר שורת מקור לא חוקי" על כל שורה.
    if (decoded.isNotEmpty &&
        decoded.first is Map &&
        (decoded.first as Map).containsKey('line_index_1')) {
      errors.add(
        const ImportRowError(
          0,
          'זהו קובץ בפורמט של אוצריא — שנה את שמו ל-"<שם הספר>_links.json" '
          'כדי שספר הבסיס יזוהה',
        ),
      );
      return ParseResult(rows, errors);
    }

    for (var i = 0; i < decoded.length; i++) {
      final item = decoded[i];
      final n = i + 1;
      if (item is! Map) {
        errors.add(ImportRowError(n, 'פריט אינו אובייקט'));
        continue;
      }
      final sourceLine = _toInt(_pick(item, const ['מקור', 'source', 'line']));
      if (sourceLine == null || sourceLine < 1) {
        errors.add(ImportRowError(n, 'מספר שורת מקור לא חוקי'));
        continue;
      }
      final targetTitle = _str(
        _pick(item, const ['ספר_יעד', 'targetTitle', 'target']),
      );
      if (targetTitle == null) {
        errors.add(ImportRowError(n, 'חסר שם ספר יעד'));
        continue;
      }
      final type = _connectionType(
        _pick(item, const ['סוג', 'type', 'connectionType'])?.toString() ?? '',
      );
      if (type == null) {
        errors.add(ImportRowError(n, 'סוג קישור לא מוכר'));
        continue;
      }
      final srcFlag = _pick(item, const [
        'מקור_אישי',
        'sourceIsUserBook',
        'sourceIsUser',
      ]);
      final sourceDbRaw = _str(_pick(item, const ['מסד_מקור', 'sourceDb']));
      final targetDbRaw = _str(_pick(item, const ['מסד_יעד', 'targetDb']));
      final sourceDb = parseAttachedSlug(sourceDbRaw ?? '');
      final targetDb = parseAttachedSlug(targetDbRaw ?? '');
      if ((sourceDbRaw != null && sourceDb == null) ||
          (targetDbRaw != null && targetDb == null)) {
        errors.add(ImportRowError(n, 'מזהה מסד לא חוקי'));
        continue;
      }
      rows.add(
        ParsedUserLink(
          sourceBookTitle: _str(_pick(item, const ['ספר_מקור', 'sourceBook'])),
          sourceIsUserBook: srcFlag == null ? true : _toBool(srcFlag),
          sourceCategoryId: _toInt(
            _pick(item, const ['קטגוריית_מקור', 'sourceCategoryId']),
          ),
          sourceLineNumber: sourceLine,
          targetTitle: targetTitle,
          targetRef: _str(_pick(item, const ['מיקום_יעד', 'מיקום', 'ref'])),
          connectionType: type,
          targetIsUserBook: _toBool(
            _pick(item, const ['יעד_אישי', 'targetIsUserBook', 'isUserBook']),
          ),
          targetCategoryId: _toInt(
            _pick(item, const ['קטגוריית_יעד', 'targetCategoryId']),
          ),
          sourceDb: sourceDb,
          targetDb: targetDb,
        ),
      );
    }
    return ParseResult(rows, errors);
  }

  /// מפענח קובץ קישורים בפורמט ה-native של אוצריא (`<ספר>_links.json`):
  /// מערך אובייקטים עם line_index_1/2, path_2, heRef_2, "Conection Type".
  /// אינדקסי השורות הם 1-based (כמו במודל [Link]).
  static ParseResult<ParsedNativeLink> parseNativeLinksJson(String content) {
    final rows = <ParsedNativeLink>[];
    final errors = <ImportRowError>[];
    final Object? decoded;
    try {
      decoded = jsonDecode(content);
    } catch (_) {
      errors.add(const ImportRowError(0, 'JSON לא תקין'));
      return ParseResult(rows, errors);
    }
    if (decoded is! List) {
      errors.add(
        const ImportRowError(0, 'הקובץ חייב להיות מערך JSON של קישורים'),
      );
      return ParseResult(rows, errors);
    }

    for (var i = 0; i < decoded.length; i++) {
      final item = decoded[i];
      final n = i + 1;
      if (item is! Map) {
        errors.add(ImportRowError(n, 'פריט אינו אובייקט'));
        continue;
      }
      final sourceLine = _toInt(item['line_index_1']);
      final targetLine = _toInt(item['line_index_2']);
      if (sourceLine == null || sourceLine < 1) {
        errors.add(ImportRowError(n, 'line_index_1 לא חוקי'));
        continue;
      }
      if (targetLine == null || targetLine < 1) {
        errors.add(ImportRowError(n, 'line_index_2 לא חוקי'));
        continue;
      }
      final targetTitle = _str(item['path_2']);
      if (targetTitle == null) {
        errors.add(ImportRowError(n, 'חסר path_2'));
        continue;
      }
      final targetRef = _str(item['heRef_2']);
      final anchorStart = _toInt(item['start']);
      var anchorEnd = _toInt(item['end']);
      final sourceLineEnd = _toInt(item['line_index_1_end']);
      final targetLineEnd = _toInt(item['line_index_2_end']);
      if (anchorStart != null && anchorStart < 0) {
        errors.add(ImportRowError(n, 'start לא חוקי'));
        continue;
      }
      // ⚠️ מנמיכים ולא פוסלים: end<=start הוא עוגן-נקודה, והייבוא אטומי —
      // פסילה הייתה מפילה את כל הקבצים שנבחרו.
      if (anchorStart == null ||
          anchorEnd != null && anchorEnd <= anchorStart) {
        anchorEnd = null;
      }
      if (sourceLineEnd != null && sourceLineEnd < sourceLine) {
        errors.add(ImportRowError(n, 'line_index_1_end לא חוקי'));
        continue;
      }
      if (targetLineEnd != null && targetLineEnd < targetLine) {
        errors.add(ImportRowError(n, 'line_index_2_end לא חוקי'));
        continue;
      }
      final type = _nativeConnectionType(item['Conection Type']);
      if (type == null) {
        errors.add(
          ImportRowError(n, 'סוג קישור לא מוכר: "${item['Conection Type']}"'),
        );
        continue;
      }
      if (type == kInlineLinkerImportType && anchorEnd == null) {
        errors.add(ImportRowError(n, 'ציטוט בטקסט דורש start ו-end גדול ממנו'));
        continue;
      }
      if (type == kInlineLinkerImportType &&
          sourceLineEnd != null &&
          sourceLineEnd != sourceLine) {
        errors.add(ImportRowError(n, 'מקור הציטוט בטקסט חייב להיות בשורה אחת'));
        continue;
      }
      rows.add(
        ParsedNativeLink(
          sourceLineNumber: sourceLine,
          // path_2 הוא נתיב — חילוץ כותרת בדיוק כמו בשאר הקוד (Link.path2).
          targetTitle: getTitleFromPath(targetTitle).trim(),
          targetLineNumber: targetLine,
          targetRef: targetRef,
          anchorStart: anchorStart,
          anchorEnd: anchorEnd,
          anchorLabel: _anchorLabelFromRef(targetRef),
          sourceLineNumberEnd: sourceLineEnd,
          targetLineNumberEnd: targetLineEnd,
          targetRefEnd: _str(item['heRef_2_end']),
          connectionType: type,
        ),
      );
    }
    return ParseResult(rows, errors);
  }

  // ---- עזרי מיפוי ----

  static Object? _pick(Map map, List<String> keys) {
    for (final k in keys) {
      if (map.containsKey(k) && map[k] != null) return map[k];
    }
    return null;
  }

  /// ⚠️ גם `"3.0"`, כמו ב-[Link.fromJson]: כלים שמייצאים דרך pandas כותבים
  /// עמודות מספריות כ-float, ולפעמים כמחרוזת.
  static int? _toInt(Object? v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    final text = v.toString().trim();
    return int.tryParse(text) ?? int.tryParse(text.split('.').first);
  }

  static bool _toBool(Object? v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    return v != null && _parseBool(v.toString());
  }

  static String? _str(Object? v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  /// מחזיר את שם הדור הקנוני התואם, או null אם לא מוכר (התאמה חסרת-גרשיים).
  static String? _canonicalEra(String raw) {
    final normalized = _stripGershayim(raw);
    for (final name in kCanonicalEraNames) {
      if (_stripGershayim(name) == normalized) return name;
    }
    return null;
  }

  /// תווית עברית ([kHebrewConnectionTypes]) או שם אנגלי בכל רישיות
  /// (`super commentary` = `SUPER_COMMENTARY`). null = סוג שאינו קיים ב-DB.
  static String? _connectionType(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final type =
        kHebrewConnectionTypes[trimmed] ?? LinkTypes.normalize(trimmed);
    // LINKER (גם בתווית "אוטומטי") נשמר כמפרש, אחרת לא היה מופיע בפאנל
    // המפרשים של ספר הבסיס.
    if (type == LinkTypes.linker) return LinkTypes.commentary;
    return kImportableConnectionTypes.contains(type) ? type : null;
  }

  /// אות הסימון שבסוף ה-heRef ("...אות ג" → "ג"). הגרשיים נתפסים עם האות,
  /// אחרת `אות י"א` היה נקטע ל-"י".
  static final RegExp _anchorLabelRegex = RegExp(
    '(?:^|[,\\s])אות\\s+([א-ת][א-ת$_gershayim]*)',
  );

  static const String _gershayim = '\'"׳״';

  static String? _anchorLabelFromRef(String? ref) {
    if (ref == null) return null;
    final raw = _anchorLabelRegex.firstMatch(ref)?.group(1);
    if (raw == null) return null;
    final trimmed = raw.replaceAll(RegExp('[$_gershayim]+\$'), '');
    return trimmed.isEmpty ? null : trimmed;
  }

  /// סוג native מוכר (ריק → reference, כמו [Link.fromJson]) או
  /// [kInlineLinkerImportType]; לא מוכר → null.
  static String? _nativeConnectionType(Object? raw) {
    final value = Link.connectionTypeFromJson(raw).trim();
    final normalized = LinkTypes.normalize(value);
    if (normalized == kInlineLinkerImportType ||
        value == kInlineLinkerHebrewLabel) {
      return kInlineLinkerImportType;
    }
    final type =
        LinkTypes.nativeConnectionTypeAliases[normalized] ?? normalized;
    return kNativeConnectionTypes.contains(type) ? type : null;
  }

  static bool _parseBool(String raw) {
    final v = raw.trim().toLowerCase();
    return v == 'כן' || v == 'true' || v == '1' || v == 'yes';
  }

  /// דגל "מקור אישי" עם ברירת מחדל true — עמודה חסרה/ריקה משמעה מקור אישי,
  /// לשמירת תאימות לקבצי קישורים קיימים (שבהם המקור תמיד היה ספר אישי).
  static bool _parseSourceIsUser(String raw) =>
      raw.trim().isEmpty ? true : _parseBool(raw);

  static int? _parseIntOrNull(String raw) {
    final v = raw.trim();
    if (v.isEmpty) return null;
    return int.tryParse(v);
  }

  static String? _nullable(String raw) => raw.isEmpty ? null : raw;

  static String _stripGershayim(String s) => s
      .replaceAll('"', '')
      .replaceAll("'", '')
      .replaceAll('״', '')
      .replaceAll('׳', '')
      .trim();

  // ---- פענוח CSV ----

  static String _at(List<String> cells, int? col) =>
      (col != null && col >= 0 && col < cells.length) ? cells[col] : '';

  /// ממפה שם-עמודה → אינדקס, לפי מילון של מפתח→שמות-נרדפים אפשריים.
  static Map<String, int> _indexHeader(
    List<String> headerCells,
    Map<String, List<String>> spec,
  ) {
    final normalized = [for (final c in headerCells) c.trim()];
    final result = <String, int>{};
    for (final entry in spec.entries) {
      for (var i = 0; i < normalized.length; i++) {
        if (entry.value.contains(normalized[i])) {
          result[entry.key] = i;
          break;
        }
      }
    }
    return result;
  }

  static List<_CsvRecord> _parseCsv(String content) {
    final clean = content.replaceFirst('\uFEFF', '');
    final records = <_CsvRecord>[];
    var lineNumber = 0;
    for (final rawLine in const LineSplitter().convert(clean)) {
      lineNumber++;
      if (rawLine.trim().isEmpty) continue;
      if (rawLine.trimLeft().startsWith('#')) continue;
      records.add(_CsvRecord(lineNumber, _parseLine(rawLine)));
    }
    return records;
  }

  static List<String> _parseLine(String line) {
    final fields = <String>[];
    final buf = StringBuffer();
    var i = 0;
    var atFieldStart = true;
    while (i < line.length) {
      final c = line[i];
      if (atFieldStart && c == '"') {
        i++;
        while (i < line.length) {
          if (line[i] == '"') {
            if (i + 1 < line.length && line[i + 1] == '"') {
              buf.write('"');
              i += 2;
              continue;
            }
            i++;
            break;
          }
          buf.write(line[i]);
          i++;
        }
        while (i < line.length && line[i] != ',') {
          i++;
        }
        atFieldStart = false;
        continue;
      }
      if (c == ',') {
        fields.add(buf.toString().trim());
        buf.clear();
        atFieldStart = true;
        i++;
        continue;
      }
      buf.write(c);
      atFieldStart = false;
      i++;
    }
    fields.add(buf.toString().trim());
    return fields;
  }
}

class _CsvRecord {
  final int lineNumber;
  final List<String> cells;
  const _CsvRecord(this.lineNumber, this.cells);
}
