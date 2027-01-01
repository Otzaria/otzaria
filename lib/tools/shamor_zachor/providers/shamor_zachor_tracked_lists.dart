part of 'shamor_zachor_data_provider.dart';

/// רשימות המעקב: קריאה ושמירה בהגדרות, והתאמת קובץ PDF לרשומה שבמעקב.
extension _TrackedLists on ShamorZachorDataProvider {
  Future<Map<String, dynamic>?> _trackedPdfEntryOf(PdfBook book) async {
    try {
      final external = book.externalLibraryId;
      if (external == null || external.isEmpty || book.source.isAttached) {
        final size = await File(book.path).length();
        if (!_trackedPdfBooks.any((e) => e['size'] == size)) return null;
      }
      final identity = await PdfTrackingIdentity.of(book);
      final entry = _trackedPdfBooks.firstWhereOrNull(
        (e) => e['identity'] == identity && e['deleted'] != true,
      );
      if (entry != null) _pdfPathByIdentity[identity] = book.path;
      return entry;
    } on FileSystemException {
      return null;
    }
  }

  /// טוען את רשימות המעקב מההגדרות. סינכרוני: מי שמשנה רשימה טוען, משנה
  /// ושומר בלי await ביניהם, וכך רענון מקביל אינו מאבד את השינוי.
  void _loadTrackedBooksList() {
    try {
      _trackedPdfBooks = [
        for (final raw in jsonDecode(
          Settings.getValue<String>(
                ShamorZachorDataProvider._trackedPdfBooksKey,
              ) ??
              '[]',
        ) as List)
          if (raw is Map &&
              raw['key'] is int &&
              !PdfTrackingIdentity.isLegacyKey(raw['key'] as int))
            raw.cast<String, dynamic>(),
      ];
    } catch (e) {
      ShamorZachorDataProvider._logger.warning(
        'Failed to load tracked PDF books list',
        e,
      );
      _trackedPdfBooks = [];
    }
    try {
      final jsonString = Settings.getValue<String>(
        ShamorZachorDataProvider._trackedBooksKey,
      );

      if (jsonString == null || jsonString.isEmpty) {
        _trackedBookIds = {};
        return;
      }

      final List<dynamic> decoded = jsonDecode(jsonString);
      _trackedBookIds = decoded.map((e) => e as int).toSet();
    } catch (e) {
      ShamorZachorDataProvider._logger.warning(
        'Failed to load tracked books list',
        e,
      );
      _trackedBookIds = {};
    }
  }

  /// Save tracked books lists to Hive
  Future<void> _saveTrackedBooksList() async {
    _invalidateCatalog();
    try {
      await Future.wait([
        Settings.setValue<String>(
          ShamorZachorDataProvider._trackedBooksKey,
          jsonEncode(_trackedBookIds.toList()),
        ),
        Settings.setValue<String>(
          ShamorZachorDataProvider._trackedPdfBooksKey,
          jsonEncode(_trackedPdfBooks),
        ),
      ]);
    } catch (e) {
      ShamorZachorDataProvider._logger.warning(
        'Failed to save tracked books list',
        e,
      );
    }
  }

  /// Add a book ID to the tracked books list
  Future<void> _addToTrackedBooksList(int bookId) async {
    _loadTrackedBooksList();
    _trackedBookIds.add(bookId);
    await _saveTrackedBooksList();
  }
}
