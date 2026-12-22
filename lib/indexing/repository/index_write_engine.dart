// The engine calls IndexingRepository makes to write the full-text index
// (work list, change detection, PDFs, empty markers, commits), served by the
// seforim engine's user index (SeforimIndexWriteEngine).
import 'dart:typed_data';

import 'package:otzaria/search/models/search_engine_types.dart';

abstract interface class IndexWriteEngine {
  Future<List<String>> getIndexedFilePaths();
  Future<List<BookStamps>> getBookStamps();
  Future<void> deleteDocumentsByFilePaths({required List<String> filePaths});
  Future<int> addTextBookBytes({
    required String title,
    required String topics,
    required String filePath,
    required List<int> text,
    List<String>? extraFacets,
    required TextStorage textStorage,
    Uint32List? storedLines,
    BigInt? sourceHash,
  });
  Future<int> addPdfBookBytes({
    required String title,
    required String topics,
    required String filePath,
    required List<int> bytes,
    required List<int> ends,
    required List<int> pageIndexes,
    List<String>? extraFacets,
  });
  Future<void> openIndexWriter();
  Future<List<LibraryBookResult>> addLibraryBooks({
    required List<LibraryBookInput> books,
    required IndexingCancellationToken cancel,
  });
  Future<void> addDocumentsBatch({required List<DocumentInput> docs});
  Future<void> commit();
  Future<void> rollback();

  /// Compacts after a final commit (the seforim user index merges on commit).
  Future<void> optimize();
  Future<BigInt> setBookOrder({required List<BookOrderEntry> entries});
}
