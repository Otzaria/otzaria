part of 'shamor_zachor_data_provider.dart';

/// בניית עץ הקטגוריות: מתוצאת ה-worker, מהמסד (כשה-worker נכשל) וקטגוריית ספרי ה-PDF שבמעקב.
extension _CategoryTreeBuilding on ShamorZachorDataProvider {
  /// מוסיף את ספרי ה-PDF שבמעקב כקטגוריית על משלהם.
  Map<String, BookCategory> _withTrackedPdfBooks(
    Map<String, BookCategory> data,
  ) {
    if (_trackedPdfBooks.isEmpty) return data;
    final books = <String, BookDetails>{};
    for (final entry in _trackedPdfBooks) {
      if (entry['deleted'] == true) continue;
      final pages = entry['pages'] as int;
      final outline = (entry['outline'] as List)
          .map((raw) => BookSection.fromJson((raw as Map).cast()))
          .toList();
      // הכותרת היא מפתח הרשימה; כותרת שחוזרת מקבלת מספר כדי לא לדרוס.
      final title = entry['title'] as String;
      var name = title;
      for (var n = 2; books.containsKey(name); n++) {
        name = '$title ($n)';
      }
      books[name] = BookDetails(
        contentType: DocumentFormat.pdf.extension,
        parts: [BookPart(name: 'ראשי', startPage: 1, endPage: pages)],
        isCustom: true,
        id: entry['key'] as int,
        originalPageCount: pages,
        sections: outline.isNotEmpty ? outline : null,
        categoryPath: ShamorZachorDataProvider.pdfCategoryName,
      );
    }
    if (books.isEmpty) return data;
    return {
      ...data,
      ShamorZachorDataProvider.pdfCategoryName: BookCategory(
        name: ShamorZachorDataProvider.pdfCategoryName,
        contentType: DocumentFormat.pdf.extension,
        books: books,
        defaultStartPage: 1,
        isCustom: true,
        sourceFile: 'pdf',
        schemaVersion: 1,
      ),
    };
  }

  Map<String, BookCategory> _hydrateCategoryTree(
    List<Map<String, dynamic>> categories,
  ) {
    return {
      for (final category in categories)
        category['name'] as String: _hydrateCategory(category),
    };
  }

  BookCategory _hydrateCategory(Map<String, dynamic> json) {
    final booksJson = json['books'] as Map;
    return BookCategory(
      name: json['name'] as String,
      contentType: json['contentType'] as String,
      books: {
        for (final entry in booksJson.entries)
          entry.key as String: _hydrateBookDetails(
            (entry.value as Map).cast<String, dynamic>(),
          ),
      },
      defaultStartPage: json['defaultStartPage'] as int? ?? 1,
      isCustom: json['isCustom'] as bool? ?? false,
      sourceFile: json['sourceFile'] as String? ?? 'db',
      subcategories: (json['subcategories'] as List?)
          ?.map((raw) => _hydrateCategory((raw as Map).cast<String, dynamic>()))
          .toList(),
      parentCategoryName: json['parentCategoryName'] as String?,
      schemaVersion: json['schemaVersion'] as int?,
    );
  }

  BookDetails _hydrateBookDetails(Map<String, dynamic> json) {
    final mishnah = (json['mishnahCatalog'] as Map?)?.cast<String, dynamic>();
    return BookDetails(
      contentType: json['contentType'] as String,
      parts: (json['parts'] as List)
          .map((raw) => BookPart.fromJson((raw as Map).cast<String, dynamic>()))
          .toList(),
      isCustom: json['isCustom'] as bool? ?? false,
      id: json['id'] as int?,
      originalPageCount: json['originalPageCount'] as num?,
      sections: (json['sections'] as List?)
          ?.map(
            (raw) => BookSection.fromJson((raw as Map).cast<String, dynamic>()),
          )
          .toList(),
      categoryPath: json['categoryPath'] as String?,
      mishnahSource: mishnah?['source'] as String?,
      mishnahUnitReferences:
          (mishnah?['references'] as Map?)?.cast<String, String>() ?? const {},
      mishnahSections: (mishnah?['sections'] as List?)
          ?.map(
            (raw) => BookSection.fromJson(
              (raw as Map).cast<String, dynamic>(),
            ),
          )
          .toList(),
    );
  }

  Future<BookCategory?> _buildRecursiveCategory(
    db_models.Category currentCat,
    Map<int, db_models.Category> allCatsMap,
    Map<int, List<db_models.Book>> booksByCatId,
    String? inheritedContentType, {
    List<String> parentPath = const [],
    required int generation,
  }) async {
    // Determine content type for this category
    // If inherited, use it. If "Bavli/Yerushalmi", force "daf".
    String myContentType = inheritedContentType ?? 'text'; // Default

    if (currentCat.title.contains('בבלי') ||
        currentCat.title.contains('ירושלמי')) {
      myContentType = 'דף';
    } else if (currentCat.title.contains('תנ"ך')) {
      myContentType = 'text'; // Chapters
    }

    // Build the full category path for this category
    final currentPath = [...parentPath, currentCat.title];

    // 1. Get Direct Books
    final directBooks = booksByCatId[currentCat.id] ?? [];
    final Map<String, BookDetails> validBooks = {};

    for (var dbBook in directBooks) {
      // Convert DB Book to BookDetails with the full category path
      final bookDetails = await _convertDbBookToDetails(
        dbBook,
        myContentType,
        currentPath,
        generation: generation,
      );
      if (!_isCurrent(generation)) return null;
      validBooks[dbBook.title] = bookDetails;
    }

    // 2. Get Subcategories
    final childCats =
        allCatsMap.values.where((c) => c.parentId == currentCat.id).toList()
          ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));

    final List<BookCategory> validSubCats = [];

    for (var child in childCats) {
      final sub = await _buildRecursiveCategory(
        child,
        allCatsMap,
        booksByCatId,
        myContentType,
        parentPath: currentPath,
        generation: generation,
      );
      if (!_isCurrent(generation)) return null;
      if (sub != null) {
        validSubCats.add(sub);
      }
    }

    if (validBooks.isEmpty && validSubCats.isEmpty) {
      return null;
    }

    return BookCategory(
      name: currentCat.title,
      contentType: myContentType,
      books: validBooks,
      defaultStartPage: 1, // Logic?
      isCustom: false,
      sourceFile: 'db', // Marker
      subcategories: validSubCats.isNotEmpty ? validSubCats : null,
      parentCategoryName: currentCat.parentId != null
          ? allCatsMap[currentCat.parentId]?.title
          : null,
      schemaVersion: 1,
    );
  }

  Future<BookDetails> _convertDbBookToDetails(
    db_models.Book dbBook,
    String contentType,
    List<String> categoryPath, {
    required int generation,
  }) async {
    final repository = _sqliteDataProvider?.repository;
    bool isCurrentRepository() =>
        _isCurrent(generation) &&
        identical(_sqliteDataProvider?.repository, repository);
    final sections = await getTocForBook(dbBook.id);
    Map<String, dynamic>? mishnah;
    if (repository != null &&
        isCurrentRepository() &&
        dbBook.isBaseBook &&
        !dbBook.isPersonal &&
        (dbBook.heRef?.startsWith('משנה ') ?? false)) {
      final db = await repository.database.database;
      if (isCurrentRepository()) {
        final capabilities = await repository.database.capabilities;
        if (isCurrentRepository()) {
          mishnah = loadMishnahTrackingCatalog(
            db,
            dbBook.toJson(),
            sections,
            capabilities: capabilities,
          );
        }
      }
    }

    List<BookPart> parts = [];

    // Create a default Part based on book metadata
    // Use actual totalLines, but ensure minimum of 1
    int endPage = dbBook.totalLines > 0 ? dbBook.totalLines : 1;

    parts.add(
      BookPart(
        name: "ראשי",
        startPage: 1,
        endPage: endPage,
      ),
    );

    // Use the first category in the path as the main category for progress tracking
    // This is the top-level category from the DB (e.g., "תלמוד בבלי", "תנ"ך")
    final categoryPathString = categoryPath.isNotEmpty
        ? categoryPath.first
        : '';

    return BookDetails(
      // ספר שתוכנו מומר (או PDF) אינו מבוסס-דף, ולכן אסור לו לרשת
      // contentType של "דף" מהקטגוריה. הסיומת עצמה משמשת כסוג.
      contentType: _nonDafContentType(dbBook.fileType) ?? contentType,
      parts: parts,
      isCustom: !dbBook.isBaseBook, // isCustom means "not a base book"
      id: dbBook.id, // העברת ה-ID כ-int ישירות
      originalPageCount: dbBook.totalLines,
      sections: sections.isNotEmpty ? sections : null,
      categoryPath: categoryPathString,
      mishnahSource: mishnah?['source'] as String?,
      mishnahUnitReferences:
          (mishnah?['references'] as Map?)?.cast<String, String>() ?? const {},
      mishnahSections: (mishnah?['sections'] as List?)
          ?.map(
            (raw) => BookSection.fromJson(
              (raw as Map).cast<String, dynamic>(),
            ),
          )
          .toList(),
    );
  }
}

/// סוג התוכן לספר שאינו מבוסס-דף (PDF או פורמט שדורש המרה), או `null`
/// כשהספר הוא טקסט רגיל ויורש את סוג התוכן מהקטגוריה.
String? _nonDafContentType(String? fileType) {
  final format = documentFormatFromFileType(fileType);
  if (format == null) return null;
  return format == DocumentFormat.pdf || format.requiresConversion
      ? format.extension
      : null;
}
