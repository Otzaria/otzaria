import 'dart:typed_data';

import 'package:otzaria/theme/font_models.dart';
import 'package:otzaria/utils/file/sfnt_bytes.dart';

/// גופנים עבריים לזיהוי: U+0590–05FF (עברית) ו-U+FB1D–FB4F (צורות תצוגה).
bool sfntSupportsHebrew(Uint8List data) => sfntCoversAny(
  data,
  (start, end) =>
      end >= start &&
      ((end >= 0x0590 && start <= 0x05FF) ||
          (end >= 0xFB1D && start <= 0xFB4F)),
);

/// הסקריפטים ש-cmap של הגופן מכסה, בשמות של `fonts.listInstalled`.
Set<String> sfntScripts(Uint8List data) {
  final found = <String>{};
  sfntCoversAny(data, (start, end) {
    if (end < start) return false;
    for (final range in _scriptRanges) {
      if (end >= range.start && start <= range.end) found.add(range.name);
    }
    // false תמיד: ממשיכים לעבור על כל הטווחים במקום לעצור בראשון.
    return false;
  });
  return found;
}

const List<({String name, int start, int end})> _scriptRanges = [
  (name: 'latin', start: 0x41, end: 0x5A),
  (name: 'latin', start: 0x61, end: 0x7A),
  (name: 'hebrew', start: 0x0590, end: 0x05FF),
  (name: 'hebrew', start: 0xFB1D, end: 0xFB4F),
  (name: 'arabic', start: 0x0600, end: 0x06FF),
  (name: 'arabic', start: 0x0750, end: 0x077F),
  (name: 'cyrillic', start: 0x0400, end: 0x04FF),
  (name: 'greek', start: 0x0370, end: 0x03FF),
  (name: 'cjk', start: 0x3040, end: 0x30FF),
  (name: 'cjk', start: 0x4E00, end: 0x9FFF),
  (name: 'cjk', start: 0xAC00, end: 0xD7AF),
  (name: 'thai', start: 0x0E00, end: 0x0E7F),
];

/// טעמי המקרא: U+0591–U+05AF. הזיהוי הוא ברמת ה-cmap בלבד — גופן שממפה את
/// הטעמים אך אינו ממקם אותם כראוי (GPOS) ייחשב כאן תומך.
bool sfntSupportsTaamim(Uint8List data) => sfntCoversAny(
  data,
  (start, end) => end >= start && end >= 0x0591 && start <= 0x05AF,
);

/// גליף רווח חסר עלול לשבור פריסה של סמני הערות בלתי נראים.
bool sfntMapsSpace(Uint8List data) => sfntCoversAny(
  data,
  (start, end) => start <= 0x20 && end >= 0x20,
  0,
  0x20,
);

/// האם ה-cmap של הגופן מכסה טווח שעליו [overlaps] מחזיר true.
/// [base] = היסט תחילת ה-Offset Table של הגופן. ב-TTC ה-offsets בטבלאות
/// מוחלטים (יחסית לקובץ), לכן נשמר על כל ה-data ומקדמים רק את ה-base.
bool sfntCoversAny(
  Uint8List data,
  bool Function(int start, int end) overlaps, [
  int base = 0,
  int? codePoint,
]) {
  // TTC (TrueType Collection): magic "ttcf" at offset 0.
  // numFonts at offset 8; font offsets start at offset 12.
  if (base == 0 && data.length >= 16 && data.sfntTag(0) == 'ttcf') {
    final numFonts = data.sfntU32(8);
    if (numFonts <= 0) return false;
    // FontLoader טוען את ה-face הראשון; רווח ב-face אחר אינו מגן עליו.
    final facesToCheck = codePoint == null ? numFonts : 1;
    for (int i = 0; i < facesToCheck; i++) {
      final offsetPos = 12 + i * 4;
      if (offsetPos + 4 > data.length) break;
      final fontOffset = data.sfntU32(offsetPos);
      if (fontOffset <= 0 || fontOffset >= data.length) continue;
      if (sfntCoversAny(data, overlaps, fontOffset, codePoint)) {
        return true;
      }
    }
    return false;
  }

  // Offset table (ב-base; היסטי הטבלאות מוחלטים בתוך data).
  if (base + 12 > data.length) return false;
  final numTables = data.sfntU16(base + 4);
  if (numTables <= 0) return false;

  // Table records
  int cmapOffset = -1;
  int cmapLength = -1;
  final tableDirOffset = base + 12;
  final recordSize = 16;
  final dirSize = tableDirOffset + numTables * recordSize;
  if (dirSize > data.length) return false;

  for (int i = 0; i < numTables; i++) {
    final rec = tableDirOffset + i * recordSize;
    final tag = data.sfntTag(rec);
    if (tag == 'cmap') {
      cmapOffset = data.sfntU32(rec + 8);
      cmapLength = data.sfntU32(rec + 12);
      break;
    }
  }
  if (cmapOffset < 0 || cmapLength <= 0) return false;
  if (cmapOffset + cmapLength > data.length) return false;

  final cmapEnd = cmapOffset + cmapLength;

  // cmap header
  if (cmapOffset + 4 > data.length) return false;
  final cmapNumTables = data.sfntU16(cmapOffset + 2);
  if (cmapNumTables <= 0) return false;

  // Choose best subtable.
  // Prefer: (platform 0) then (platform 3, enc 10) then (platform 3, enc 1)
  final encodingRecordsOffset = cmapOffset + 4;
  final encodingRecordSize = 8;
  final encDirSize = encodingRecordsOffset + cmapNumTables * encodingRecordSize;
  if (encDirSize > cmapEnd) return false;

  int? bestSubtableOffset;
  int bestRank = 999;
  for (int i = 0; i < cmapNumTables; i++) {
    final rec = encodingRecordsOffset + i * encodingRecordSize;
    final platformId = data.sfntU16(rec);
    final encodingId = data.sfntU16(rec + 2);
    final subOffset = data.sfntU32(rec + 4);
    if (subOffset < 0) continue;
    final abs = cmapOffset + subOffset;
    if (abs < cmapOffset || abs + 2 > cmapEnd) continue;

    int rank = 999;
    if (platformId == 0) {
      rank = 0;
    } else if (platformId == 3 && encodingId == 10) {
      rank = 1;
    } else if (platformId == 3 && encodingId == 1) {
      rank = 2;
    }

    if (rank < bestRank) {
      bestRank = rank;
      bestSubtableOffset = abs;
    }
  }

  if (bestSubtableOffset == null) return false;
  final format = data.sfntU16(bestSubtableOffset);
  if (format < 0) return false;

  if (format == 4) {
    // Format 4 (BMP)
    final length = data.sfntU16(bestSubtableOffset + 2);
    if (length < 16) return false;
    final subtableEnd = bestSubtableOffset + length;
    if (subtableEnd > cmapEnd) return false;

    final segCountX2 = data.sfntU16(bestSubtableOffset + 6);
    if (segCountX2 <= 0 || (segCountX2 % 2) != 0) return false;
    final segCount = segCountX2 ~/ 2;

    final endCodesOffset = bestSubtableOffset + 14;
    final reservedPadOffset = endCodesOffset + segCount * 2;
    final startCodesOffset = reservedPadOffset + 2;
    final idDeltasOffset = startCodesOffset + segCount * 2;
    final idRangeOffsetOffset = idDeltasOffset + segCount * 2;
    if (idRangeOffsetOffset + segCount * 2 > subtableEnd) return false;

    for (int i = 0; i < segCount; i++) {
      final endCode = data.sfntU16(endCodesOffset + i * 2);
      final startCode = data.sfntU16(startCodesOffset + i * 2);
      if (endCode < 0 || startCode < 0) continue;

      // End sentinel often uses 0xFFFF.
      if (endCode == 0xFFFF && startCode == 0xFFFF) continue;
      if (!overlaps(startCode, endCode)) continue;
      if (codePoint == null) return true;
      final delta = data.sfntU16(idDeltasOffset + i * 2);
      final rangePosition = idRangeOffsetOffset + i * 2;
      final rangeOffset = data.sfntU16(rangePosition);
      if (rangeOffset == 0) return ((codePoint + delta) & 0xffff) != 0;
      final glyphPosition =
          rangePosition + rangeOffset + (codePoint - startCode) * 2;
      if (glyphPosition < idRangeOffsetOffset + segCount * 2 ||
          glyphPosition + 2 > subtableEnd) {
        return false;
      }
      final glyph = data.sfntU16(glyphPosition);
      return glyph != 0 && ((glyph + delta) & 0xffff) != 0;
    }
    return false;
  }

  if (format == 12) {
    // Format 12 (full Unicode)
    // u16 format, u16 reserved, u32 length, u32 language, u32 nGroups
    final length = data.sfntU32(bestSubtableOffset + 4);
    if (length < 16) return false;
    final subtableEnd = bestSubtableOffset + length;
    if (subtableEnd > cmapEnd) return false;

    final nGroups = data.sfntU32(bestSubtableOffset + 12);
    if (nGroups <= 0) return false;
    final groupsOffset = bestSubtableOffset + 16;
    const groupSize = 12;
    if (groupsOffset + nGroups * groupSize > subtableEnd) return false;

    for (int i = 0; i < nGroups; i++) {
      final off = groupsOffset + i * groupSize;
      final startChar = data.sfntU32(off);
      final endChar = data.sfntU32(off + 4);
      if (startChar < 0 || endChar < 0) continue;
      if (!overlaps(startChar, endChar)) continue;
      if (codePoint == null) return true;
      return data.sfntU32(off + 8) + codePoint - startChar != 0;
    }
    return false;
  }

  // Unsupported cmap format (0, 6, 10, 13, 14...).
  return false;
}

/// מזהה סגנון גופן (serif / sans-serif) מטבלת OS/2.
/// מסתמך על sFamilyClass, ונופל ל-PANOSE כגיבוי. אצל גופנים עבריים
/// רבים השדות ריקים — ואז מוחזר [FontCategory.unknown].
FontCategory sfntCategory(Uint8List data, [int base = 0]) {
  // TTC: נבדק את הגופן הראשון בלבד לצורך הסיווג.
  if (base == 0 && data.length >= 16 && data.sfntTag(0) == 'ttcf') {
    final numFonts = data.sfntU32(8);
    for (int i = 0; i < numFonts; i++) {
      final offsetPos = 12 + i * 4;
      if (offsetPos + 4 > data.length) break;
      final fontOffset = data.sfntU32(offsetPos);
      if (fontOffset <= 0 || fontOffset >= data.length) continue;
      final cat = sfntCategory(data, fontOffset);
      if (cat != FontCategory.unknown) return cat;
    }
    return FontCategory.unknown;
  }

  // Offset table (ב-base; היסטי הטבלאות מוחלטים בתוך data).
  if (base + 12 > data.length) return FontCategory.unknown;
  final numTables = data.sfntU16(base + 4);
  if (numTables <= 0) return FontCategory.unknown;

  final tableDirOffset = base + 12;
  const recordSize = 16;
  if (tableDirOffset + numTables * recordSize > data.length) {
    return FontCategory.unknown;
  }

  int os2Offset = -1;
  for (int i = 0; i < numTables; i++) {
    final rec = tableDirOffset + i * recordSize;
    if (data.sfntTag(rec) == 'OS/2') {
      os2Offset = data.sfntU32(rec + 8);
      break;
    }
  }
  if (os2Offset < 0 || os2Offset + 42 > data.length) {
    return FontCategory.unknown;
  }

  // sFamilyClass (int16 @ 30) — הבייט הגבוה הוא מזהה המחלקה.
  final familyClass = data.sfntU16(os2Offset + 30);
  if (familyClass >= 0) {
    final classId = (familyClass >> 8) & 0xFF;
    switch (classId) {
      case 1: // Oldstyle Serifs
      case 2: // Transitional Serifs
      case 3: // Modern Serifs
      case 4: // Clarendon Serifs
      case 5: // Slab Serifs
      case 7: // Freeform Serifs
        return FontCategory.serif;
      case 8: // Sans Serif
        return FontCategory.sansSerif;
    }
  }

  // גיבוי: PANOSE (@ 32). bFamilyType==2 (Latin Text) → bSerifStyle מבחין.
  final familyType = data[os2Offset + 32];
  final serifStyle = data[os2Offset + 33];
  if (familyType == 2) {
    if (serifStyle >= 2 && serifStyle <= 10) return FontCategory.serif;
    if (serifStyle >= 11 && serifStyle <= 13) return FontCategory.sansSerif;
  }

  return FontCategory.unknown;
}
