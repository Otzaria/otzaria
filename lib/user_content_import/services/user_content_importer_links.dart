part of 'user_content_importer.dart';

Future<void> _ingestLinks(
  ImportedFile file,
  UserContentRepository repo,
  List<UserLinkRecord> out,
  List<String> errors, {
  required String? bookTitleFromFile,
  required UserLinkRefResolver resolveRef,
  required UserLinkSourceChecker sourceExists,
  required AttachedLinkBooks attached,
}) async {
  final fileName = file.name;
  final ParseResult<ParsedUserLink> parsed;
  try {
    final content = file.content;
    parsed = fileName.toLowerCase().endsWith('.json')
        ? UserImportParser.parseLinksJson(content)
        : UserImportParser.parseLinks(content);
  } catch (e, stackTrace) {
    debugPrint('⚠️ [UserContentImporter] $fileName: $e\n$stackTrace');
    errors.add(SettingsMessages.customFolderFileImportFailed(fileName));
    return;
  }
  for (final err in parsed.errors) {
    errors.add('$fileName ${err.message} (שורה ${err.lineNumber})');
  }
  // אלפי שורות חוזרות על אותו ספר ואותה כתובת; כל חיפוש נעשה פעם אחת.
  final foundCache = <(String, int?, bool), bool>{};
  final refCache = <(String, int?, bool, String?, String), int?>{};
  Future<bool> cachedFound(
    String title,
    int? categoryId,
    bool isUserBook,
  ) async {
    final key = (title, categoryId, isUserBook);
    final cached = foundCache[key];
    if (cached != null) return cached;
    // אישי מאומת מול user_books.db הנתון; רשמי מול seforim.db דרך
    // [sourceExists] — כדי לחסום כותרת שגויה שתיצור קישור מת.
    final found = isUserBook
        ? await repo.bookIdByTitle(title, categoryId: categoryId) != null
        : await sourceExists(
            title: title,
            categoryId: categoryId,
            isUserBook: false,
          );
    return foundCache[key] = found;
  }

  /// ה-slug של הצד: המפורש, או כשהספר חסר במקור שסומן — המסד הגלוי הראשון
  /// שמכיל אותו. '' = הצד אינו במסד מצורף; null = הספר לא נמצא.
  Future<String?> attachedSide(
    String title,
    String? explicitDb,
    Future<bool> Function() foundElsewhere,
  ) async {
    if (explicitDb != null) {
      return (await attached.locate(title, slug: explicitDb))?.slug;
    }
    if (attached.isEmpty || await foundElsewhere()) return '';
    return (await attached.locate(title))?.slug;
  }

  Future<int?> cachedResolveRef({
    required String targetTitle,
    required int? targetCategoryId,
    required bool targetIsUserBook,
    required String? targetDb,
    required String ref,
  }) async {
    final key = (
      targetTitle,
      targetCategoryId,
      targetIsUserBook,
      targetDb,
      ref,
    );
    if (refCache.containsKey(key)) return refCache[key];
    return refCache[key] = targetDb != null
        ? await attached.resolveRef(targetDb, targetTitle, ref)
        : await resolveRef(
            targetTitle: targetTitle,
            targetCategoryId: targetCategoryId,
            targetIsUserBook: targetIsUserBook,
            ref: ref,
          );
  }

  for (final row in parsed.rows) {
    final sourceTitle = bookTitleFromFile ?? row.sourceBookTitle;
    if (sourceTitle == null || sourceTitle.isEmpty) {
      errors.add('$fileName: חסר ספר מקור (עמודת "ספר_מקור")');
      continue;
    }
    final sourceDb = await attachedSide(
      sourceTitle,
      row.sourceDb,
      () =>
          cachedFound(sourceTitle, row.sourceCategoryId, row.sourceIsUserBook),
    );
    final sourceFound = sourceDb == null
        ? false
        : sourceDb.isNotEmpty ||
              await cachedFound(
                sourceTitle,
                row.sourceCategoryId,
                row.sourceIsUserBook,
              );
    if (!sourceFound) {
      errors.add('$fileName: ספר המקור "$sourceTitle" לא נמצא');
      continue;
    }
    // יעד שלא נמצא בלי מסד מפורש נשמר כרגיל (כמו בלי מסדים מצורפים).
    final targetDb =
        await attachedSide(
          row.targetTitle,
          row.targetDb,
          () => cachedFound(
            row.targetTitle,
            row.targetCategoryId,
            row.targetIsUserBook,
          ),
        ) ??
        (row.targetDb == null ? '' : null);
    if (targetDb == null) {
      errors.add('$fileName: ספר היעד "${row.targetTitle}" לא נמצא');
      continue;
    }
    final record = await _resolveRecord(
      sourceTitle,
      row,
      cachedResolveRef,
      fileName,
      errors,
      sourceDb: sourceDb.isEmpty ? null : sourceDb,
      targetDb: targetDb.isEmpty ? null : targetDb,
    );
    if (record != null) out.add(record);
  }
}

/// בקובץ native, שם הקובץ מזהה את ספר המקור ו-path_2 את ספר היעד.
/// אינדקסי השורות נבדקים מול totalLines של כל ספר. מחזיר אם נמצא בו ספר
/// דו-משמעי.
Future<bool> _ingestNativeLinks(
  ImportedFile file,
  List<UserLinkRecord> out,
  List<String> errors, {
  required String baseTitle,
  required bool skipIfAmbiguous,
  required UserLinkBookLocator locateBook,
  required AttachedLinkBooks attached,
}) async {
  final fileName = file.name;
  final ParseResult<ParsedNativeLink> parsed;
  try {
    parsed = UserImportParser.parseNativeLinksJson(file.content);
  } catch (e, stackTrace) {
    debugPrint('⚠️ [UserContentImporter] $fileName: $e\n$stackTrace');
    errors.add(SettingsMessages.customFolderFileImportFailed(fileName));
    return false;
  }
  for (final err in parsed.errors) {
    errors.add('$fileName ${err.message} (שורה ${err.lineNumber})');
  }

  // התאמה מדויקת קודמת לכתיב קרוב, גם אם היא במסד מצורף.
  Future<_LocatedLinkBook?> locate(String title) async {
    final found = await locateBook(title);
    if (found?.title != title) {
      final inAttached = await attached.locate(title);
      if (inAttached != null) {
        return (
          title: title,
          isUserBook: false,
          categoryId: null,
          totalLines: inAttached.totalLines > 0 ? inAttached.totalLines : null,
          isDependentOnly: inAttached.isDependentOnly,
          db: inAttached.slug,
        );
      }
      if (found != null && await attached.hasLooseTitle(title)) {
        throw AmbiguousUserLinkBookException(title, normalized: true);
      }
    } else if (await attached.locate(
          title,
          requireKnownAbsence: !skipIfAmbiguous,
        ) !=
        null) {
      // ב-native אין סימון מסד שמכריע בהתנגשות עם ספר אישי או רשמי.
      throw AmbiguousUserLinkBookException(title);
    }
    if (found == null) return null;
    return (
      title: found.title,
      isUserBook: found.isUserBook,
      categoryId: found.categoryId,
      totalLines: found.totalLines,
      isDependentOnly: found.isDependentOnly,
      db: null,
    );
  }

  String ambiguity(AmbiguousUserLinkBookException e) => e.normalized
      ? e.details
      : 'קיים ביותר ממקור אחד (אישי, רשמי או מסד מצורף)';

  final _LocatedLinkBook? source;
  try {
    source = await locate(baseTitle);
  } on AmbiguousUserLinkBookException catch (e) {
    errors.add('$fileName: ספר הבסיס "$baseTitle" ${ambiguity(e)}');
    return true;
  } on UnavailableUserLinkCatalogException catch (e) {
    errors.add('$fileName: ${e.message}');
    return false;
  }
  if (source == null) {
    errors.add('$fileName: ספר הבסיס "$baseTitle" לא נמצא בספרייה');
    return false;
  }

  final targetCache = <String, _LocatedLinkBook?>{};
  final ambiguousTargets = <String>{};
  for (final row in parsed.rows) {
    if (ambiguousTargets.contains(row.targetTitle)) continue;
    if (!targetCache.containsKey(row.targetTitle)) {
      try {
        targetCache[row.targetTitle] = await locate(row.targetTitle);
      } on AmbiguousUserLinkBookException catch (e) {
        errors.add('$fileName: ספר היעד "${row.targetTitle}" ${ambiguity(e)}');
        if (skipIfAmbiguous) return true;
        ambiguousTargets.add(row.targetTitle);
        continue;
      } on UnavailableUserLinkCatalogException catch (e) {
        errors.add('$fileName: ${e.message}');
        return false;
      }
    }
    final target = targetCache[row.targetTitle];
    if (target == null) {
      errors.add('$fileName: ספר היעד "${row.targetTitle}" לא נמצא בספרייה');
      continue;
    }
    final sourceLines = source.totalLines;
    final targetLines = target.totalLines;
    if (sourceLines != null && row.sourceLineNumber > sourceLines) {
      errors.add(
        '$fileName: שורה ${row.sourceLineNumber} חורגת מגבולות '
        '"$baseTitle" ($sourceLines שורות)',
      );
      continue;
    }
    if (targetLines != null && row.targetLineNumber > targetLines) {
      errors.add(
        '$fileName: שורה ${row.targetLineNumber} חורגת מגבולות '
        '"${row.targetTitle}" ($targetLines שורות)',
      );
      continue;
    }
    if (sourceLines != null &&
        row.sourceLineNumberEnd != null &&
        row.sourceLineNumberEnd! > sourceLines) {
      errors.add(
        '$fileName: שורת-סיום ${row.sourceLineNumberEnd} חורגת מגבולות '
        '"$baseTitle" ($sourceLines שורות)',
      );
      continue;
    }
    if (targetLines != null &&
        row.targetLineNumberEnd != null &&
        row.targetLineNumberEnd! > targetLines) {
      errors.add(
        '$fileName: שורת-סיום ${row.targetLineNumberEnd} חורגת מגבולות '
        '"${row.targetTitle}" ($targetLines שורות)',
      );
      continue;
    }
    // צמד קבצים דו-כיווני של הכלי מייצר גם רשומת מפרש→בסיס; מנרמלים אותה
    // לכיוון הקנוני (בסיס→מפרש) כך שהיא מתלכדת עם הרשומה מהקובץ של הבסיס.
    // ציטוט בטקסט נשמר כ-LINKER: מוצג בגוף הטקסט ונפתח ישר בספר היעד.
    final connectionType = switch (row.connectionType) {
      LinkTypes.linker => LinkTypes.commentary,
      kInlineLinkerImportType => LinkTypes.linker,
      final type => type,
    };
    final flip =
        LinkTypes.isDependentTextLink(connectionType) &&
        source.isUserBook &&
        !target.isUserBook &&
        !target.isDependentOnly;
    out.add(
      flip
          ? UserLinkRecord(
              sourceTitle: target.title,
              sourceCategoryId: target.categoryId,
              sourceIsUserBook: target.isUserBook,
              sourceDb: target.db,
              sourceLineIndex: row.targetLineNumber - 1,
              targetTitle: source.title,
              targetCategoryId: source.categoryId,
              targetIsUserBook: source.isUserBook,
              targetDb: source.db,
              targetLineIndex: row.sourceLineNumber - 1,
              sourceLineIndexEnd: row.targetLineNumberEnd == null
                  ? null
                  : row.targetLineNumberEnd! - 1,
              targetLineIndexEnd: row.sourceLineNumberEnd == null
                  ? null
                  : row.sourceLineNumberEnd! - 1,
              connectionType: connectionType,
            )
          : UserLinkRecord(
              sourceTitle: source.title,
              sourceCategoryId: source.categoryId,
              sourceIsUserBook: source.isUserBook,
              sourceDb: source.db,
              sourceLineIndex: row.sourceLineNumber - 1,
              targetTitle: target.title,
              targetCategoryId: target.categoryId,
              targetIsUserBook: target.isUserBook,
              targetDb: target.db,
              targetRef: row.targetRef,
              targetLineIndex: row.targetLineNumber - 1,
              anchorStart: row.anchorStart,
              anchorEnd: row.anchorEnd,
              anchorLabel: row.anchorLabel,
              sourceLineIndexEnd: row.sourceLineNumberEnd == null
                  ? null
                  : row.sourceLineNumberEnd! - 1,
              targetLineIndexEnd: row.targetLineNumberEnd == null
                  ? null
                  : row.targetLineNumberEnd! - 1,
              targetRefEnd: row.targetRefEnd,
              connectionType: connectionType,
            ),
    );
  }
  return ambiguousTargets.isNotEmpty;
}

/// בונה רשומת קישור עם אינדקס-שורה ביעד. "מיקום_יעד" מספרי = אינדקס שורה
/// ישיר (1-based); אחרת זו כתובת טקסטואלית שנפתרת לשורה דרך [resolveRef].
/// מחזיר null (ומוסיף שגיאה) אם חסרה כתובת או שהכתובת לא נפתרה.
Future<UserLinkRecord?> _resolveRecord(
  String sourceTitle,
  ParsedUserLink row,
  Future<int?> Function({
    required String targetTitle,
    required int? targetCategoryId,
    required bool targetIsUserBook,
    required String? targetDb,
    required String ref,
  })
  resolveRef,
  String fileName,
  List<String> errors, {
  String? sourceDb,
  String? targetDb,
}) async {
  final ref = row.targetRef?.trim();
  if (ref == null || ref.isEmpty) {
    errors.add('$fileName: חסר מיקום_יעד לקישור אל "${row.targetTitle}"');
    return null;
  }
  final numeric = int.tryParse(ref);
  final int targetLineIndex;
  if (numeric != null) {
    if (numeric < 1) {
      errors.add('$fileName: מיקום_יעד לא חוקי: "$ref"');
      return null;
    }
    targetLineIndex = numeric - 1;
  } else {
    final resolved = await resolveRef(
      targetTitle: row.targetTitle,
      targetCategoryId: row.targetCategoryId,
      targetIsUserBook: row.targetIsUserBook,
      targetDb: targetDb,
      ref: ref,
    );
    if (resolved == null) {
      errors.add('$fileName: לא נמצא המיקום "$ref" בספר "${row.targetTitle}"');
      return null;
    }
    targetLineIndex = resolved;
  }
  // קישור תלוי-טקסט (פירוש/תרגום) נשמר בכיוון הקנוני של seforim.db —
  // הבסיס הוא המקור. בפורמט ה-CSV עמודת המקור היא המפרש, לכן הופכים:
  // כך המפרש מוצג בפאנל המפרשים של הבסיס, והבסיס כ'מקור' בפאנל הקישורים.
  if (LinkTypes.isDependentTextLink(row.connectionType)) {
    return UserLinkRecord(
      sourceTitle: row.targetTitle,
      sourceCategoryId: targetDb == null ? row.targetCategoryId : null,
      sourceIsUserBook: targetDb == null && row.targetIsUserBook,
      sourceDb: targetDb,
      sourceLineIndex: targetLineIndex,
      targetTitle: sourceTitle,
      targetCategoryId: sourceDb == null ? row.sourceCategoryId : null,
      targetIsUserBook: sourceDb == null && row.sourceIsUserBook,
      targetDb: sourceDb,
      targetLineIndex: row.sourceLineNumber - 1,
      connectionType: row.connectionType,
    );
  }
  return UserLinkRecord(
    sourceTitle: sourceTitle,
    sourceCategoryId: sourceDb == null ? row.sourceCategoryId : null,
    sourceIsUserBook: sourceDb == null && row.sourceIsUserBook,
    sourceDb: sourceDb,
    sourceLineIndex: row.sourceLineNumber - 1,
    targetTitle: row.targetTitle,
    targetCategoryId: targetDb == null ? row.targetCategoryId : null,
    targetIsUserBook: targetDb == null && row.targetIsUserBook,
    targetDb: targetDb,
    // כתובת טקסטואלית נשמרת להצגה; מספרית מיותרת (heRef נופל לכותרת היעד).
    targetRef: numeric != null ? null : ref,
    targetLineIndex: targetLineIndex,
    connectionType: row.connectionType,
  );
}
