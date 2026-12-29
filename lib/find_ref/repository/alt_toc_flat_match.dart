import 'package:flutter/foundation.dart';
import 'package:otzaria/find_ref/repository/alt_toc_flat_entry.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show
        hebrewTokenAlternatives,
        parseDafCitationFromDafToken,
        parseVolumeDafCitation;

/// ההתאמות ל-[queryTokens] ב-[index], בסדר הקאש — בדיוק [altTocFlatMatches]
/// על טוקני כל ערך. הסינונים המוקדמים (מסכה, טוקנים לפי טקסט, מספר הדף)
/// הם תנאים הכרחיים שלו, כך שהטוקנים נבנים רק לערכים שעשויים להתאים.
List<int> matchAltTocFlatIndex(
  AltTocFlatIndex index,
  List<String> queryTokens, {
  int? maxRefTokens,
}) {
  List<int> match(List<String> tokens) {
    // הסינון המוקדם משותף לשני הכתיבים.
    List<int>? candidates;
    return altTocFlatMatchesAll(
      (variants) => _matchAltTocFlatIndex(
        index,
        tokens,
        maxRefTokens: maxRefTokens,
        variants: variants,
        candidates: candidates,
        onCandidates: (found) => candidates = found,
      ),
    );
  }

  return index.hasChapterNumbers
      ? altTocFlatMatchChapter(queryTokens, match)
      : match(queryTokens);
}

List<int> _matchAltTocFlatIndex(
  AltTocFlatIndex index,
  List<String> queryTokens, {
  required int? maxRefTokens,
  required bool variants,
  required List<int>? candidates,
  required void Function(List<int>) onCandidates,
}) {
  final dafCitation = parseDafCitationFromDafToken(queryTokens);
  final volumeDaf = parseVolumeDafCitation(queryTokens, dafCitation);
  // אחרי "דף" הכתיבים נבדקים מיקומית; "דף" עצמו חייב להופיע בנתיב.
  final required = dafCitation == null
      ? queryTokens.toSet().toList()
      : {...queryTokens.takeWhile((t) => t != 'דף'), 'דף'}.toList();
  final words = [
    for (final token in required) AltTocQueryWord(token, variants: variants),
  ];
  final queryMask = altTocTokenMask(required);
  final hostTitles = maxRefTokens == null;
  // לכל ספר: ביטי מילות השאילתה ששמו עשוי לספק; null כשאף ספר אינו מספק.
  final titleMasks = hostTitles
      ? _titleQueryMasks(
          index,
          altTocTokenMask(
            words.where((w) => w.canComeFromTitle).map((w) => w.text),
          ),
        )
      : null;
  final hostWords = hostTitles
      ? List<Set<String>?>.filled(index.bookCount, null)
      : null;
  Set<String> hostWordsOf(int book) =>
      hostWords![book] ??= altTocHostTitleWords(
        queryTokens,
        index.bookTitleTokensAt(book),
        variants: variants,
      );
  final dafNumber = dafCitation == null
      ? null
      : hebrewTokenAlternatives(dafCitation.number);
  final dafSlots = dafNumber == null
      ? null
      : Uint8List.fromList([
          for (final token in index.dafTokens)
            dafNumber.contains(token) ? 1 : 0,
        ]);
  bool dafMatches(int i) {
    final slot = index.dafNumberSlotOf(i);
    return slot >= 0 && dafSlots![slot] == 1;
  }

  // לכל טקסט (בעצלתיים): אילו מהטוקנים הנדרשים מופיעים בו. ערך מתאים רק
  // כשהשרשרת שלו מכסה את כולם, או את השאר משם הספר המארח.
  final textBits = required.length > 30
      ? null
      : (Int32List(index.textCount)..fillRange(0, index.textCount, -1));
  final allBits = (1 << required.length) - 1;
  var wordBits = 0;
  for (var k = 0; k < words.length; k++) {
    if (words[k].isWord) wordBits |= 1 << k;
  }

  int bitsOf(int slot) {
    final known = textBits![slot];
    if (known >= 0) return known;
    final tokens = index.textTokensAt(slot);
    var bits = 0;
    for (var k = 0; k < words.length; k++) {
      if (words[k].inTokens(tokens)) bits |= 1 << k;
    }
    return textBits[slot] = bits;
  }

  final titleBits = hostTitles && textBits != null
      ? (Int32List(index.bookCount)..fillRange(0, index.bookCount, -1))
      : null;
  int titleBitsOf(int book) {
    final known = titleBits![book];
    if (known >= 0) return known;
    final named = hostWordsOf(book);
    var bits = 0;
    for (var k = 0; k < required.length; k++) {
      if (named.contains(required[k])) bits |= 1 << k;
    }
    return titleBits[book] = bits;
  }

  // לערכים אחים בסדר הקאש יש אותה מסכת אבות.
  var lastParent = -1;
  var lastParentBits = 0;
  bool coversRequired(int i) {
    var bits = bitsOf(index.textSlotOf(i));
    if (bits != allBits) {
      final parent = index.parentOf(i);
      if (parent != lastParent) {
        lastParent = parent;
        lastParentBits = 0;
        for (var j = parent; j >= 0; j = index.parentOf(j)) {
          lastParentBits |= bitsOf(index.textSlotOf(j));
        }
      }
      bits |= lastParentBits;
    }
    if (bits == allBits) {
      return !variants ||
          altTocExpandedDafMatches(index.refTokensOf(i), queryTokens);
    }
    if (titleBits == null ||
        !altTocHostTitleMayComplete(
          pathCovered: _bitCount(bits),
          pathCoversWord: bits & wordBits != 0,
        )) {
      return false;
    }
    final missing = allBits & ~bits;
    return titleBitsOf(index.bookSlotOf(i)) & missing == missing &&
        altTocExpandedDafMatches(index.refTokensOf(i), queryTokens);
  }

  Set<String> hostTitleWordsOf(int i) =>
      hostTitles ? hostWordsOf(index.bookSlotOf(i)) : const {};

  final masks = index.refMasks;
  final pool =
      candidates ??
      [
        for (var i = 0; i < masks.length; i++)
          if ((masks[i] & queryMask == queryMask ||
                  titleMasks != null &&
                      (masks[i] | titleMasks[index.bookSlotOf(i)]) &
                              queryMask ==
                          queryMask) &&
              (maxRefTokens == null ||
                  index.refTokenCountOf(i) <= maxRefTokens) &&
              (dafSlots == null || dafMatches(i)))
            i,
      ];
  onCandidates(pool);
  return [
    for (final i in pool)
      if ((textBits == null || coversRequired(i)) &&
          // בלי ציון דף הכיסוי הוא בדיוק בדיקת הטוקנים של altTocFlatMatches.
          (textBits != null && dafCitation == null && volumeDaf == null ||
              altTocFlatMatches(
                index.refTokensOf(i),
                queryTokens,
                maxRefTokens: maxRefTokens,
                dafCitation: dafCitation,
                volumeDaf: volumeDaf,
                hostTitleWords: hostTitleWordsOf(i),
                hostTitleTokens: volumeDaf != null && hostTitles
                    ? index.bookTitleTokensAt(index.bookSlotOf(i))
                    : const [],
                variants: variants,
              )))
        i,
  ];
}

Int64List? _titleQueryMasks(AltTocFlatIndex index, int wordMask) {
  if (wordMask == 0) return null;
  final titles = index.bookTitleMasks;
  final masks = Int64List(titles.length);
  var any = false;
  for (var b = 0; b < titles.length; b++) {
    masks[b] = titles[b] & wordMask;
    if (masks[b] != 0) any = true;
  }
  return any ? masks : null;
}

int _bitCount(int bits) {
  var count = 0;
  for (var b = bits; b != 0; b &= b - 1) {
    count++;
  }
  return count;
}

/// [qualifyAltTocReference] של [AltTocFlatIndex.referenceOf] בשרשור אחד
/// לערך: נתיבי האבות נשמרים, גם עם שם הספר.
class AltTocQualifiedReferences {
  AltTocQualifiedReferences(this.index);

  final AltTocFlatIndex index;
  final Map<int, String> _paths = {};
  final Map<int, String> _prefixes = {};

  String _pathOf(int i) {
    final cached = _paths[i];
    if (cached != null) return cached;
    final parent = index.parentOf(i);
    final parentPath = parent < 0 ? '' : _pathOf(parent);
    final text = index.textOf(i);
    return _paths[i] = parentPath.isEmpty ? text : '$parentPath $text';
  }

  String of(int i) {
    final title = index.bookOf(i).title;
    final parent = index.parentOf(i);
    final text = index.textOf(i);
    if (parent < 0 || text.isEmpty || title.isEmpty) {
      final parentPath = parent < 0 ? '' : _pathOf(parent);
      final reference = text.isEmpty
          ? parentPath
          : parentPath.isEmpty
          ? text
          : '$parentPath $text';
      return qualifyAltTocReference(title, reference);
    }
    final prefix = _prefixes[parent];
    if (prefix != null) return '$prefix $text';
    final parentPath = _pathOf(parent);
    if (parentPath.isEmpty) return qualifyAltTocReference(title, text);
    final startsWithTitle = _startsWithTitle(parentPath, text, title);
    final qualified = startsWithTitle ? parentPath : '$title $parentPath';
    // כשנתיב ההורה אינו קצר משם הספר, ההכרעה אינה תלויה בטקסט של הילד.
    if (parentPath.length >= title.length) _prefixes[parent] = qualified;
    return '$qualified $text';
  }

  /// האם "$parentPath $text" הוא [title] או מתחיל ב-"$title " — אז
  /// [qualifyAltTocReference] לא מצרף את שם הספר.
  static bool _startsWithTitle(String parentPath, String text, String title) {
    final length = parentPath.length + 1 + text.length;
    if (length < title.length) return false;
    int unitAt(int i) => i < parentPath.length
        ? parentPath.codeUnitAt(i)
        : i == parentPath.length
        ? 0x20
        : text.codeUnitAt(i - parentPath.length - 1);
    if (length > title.length && unitAt(title.length) != 0x20) return false;
    for (var i = 0; i < title.length; i++) {
      if (unitAt(i) != title.codeUnitAt(i)) return false;
    }
    return true;
  }
}
