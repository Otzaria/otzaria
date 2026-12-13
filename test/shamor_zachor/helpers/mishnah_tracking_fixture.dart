import 'dart:async';
import 'dart:convert';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/shamor_zachor/models/book_model.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// Synthetic chapter/line identities. The first chapter has five units,
/// matching the shape requested in #2737; this is not an official DB snapshot.
BookDetails mishnahBookFixture({
  int bookId = 42,
  String bookRef = 'משנה ברכות',
  bool nested = true,
  List<int> unitIds = const [101, 102, 103, 104, 105, 201, 202, 203],
  Map<String, String> referenceOverrides = const {},
}) {
  const letters = ['א', 'ב', 'ג', 'ד', 'ה'];
  final chapters = <BookSection>[];
  final units = <BookSection>[];
  final references = <String, String>{};
  var offset = 0;
  for (var chapterIndex = 0; chapterIndex < 2; chapterIndex++) {
    final chapter = letters[chapterIndex];
    final count = chapterIndex == 0 ? 5 : 3;
    final start = chapterIndex == 0 ? 1 : 7;
    final children = <BookSection>[];
    for (var number = 0; number < count; number++) {
      final id = unitIds[offset++];
      final key = 'mishnah:$id';
      final letter = letters[number];
      references[key] =
          referenceOverrides[key] ?? '$bookRef, $chapter, $letter';
      children.add(
        BookSection(
          id: key,
          title: 'משנה $letter',
          level: 2,
          startPage: start + number + 1,
          endPage: start + number + 1,
        ),
      );
    }
    chapters.add(
      BookSection(
        id: 'chapter:$chapter',
        title: 'פרק $chapter',
        level: 1,
        startPage: start,
        endPage: start + count,
      ),
    );
    units.add(
      BookSection(
        id: 'chapter:$chapter',
        title: 'פרק $chapter',
        level: 1,
        startPage: start,
        endPage: start + count,
        children: children,
      ),
    );
  }
  return BookDetails(
    id: bookId,
    contentType: 'משנה',
    parts: const [],
    sections: nested
        ? [
            BookSection(
              id: 'root',
              title: bookRef,
              level: 0,
              startPage: 0,
              endPage: 10,
              children: chapters,
            ),
          ]
        : chapters,
    categoryPath: 'משנה',
    mishnahSections: units,
    mishnahSource: jsonEncode([bookId, 'Sefaria', bookRef]),
    mishnahUnitReferences: references,
  );
}

class MishnahProgressCache extends MemoryCacheProvider {
  bool failBeforeWrite = false;
  bool failAfterWrite = false;
  bool failFlush = false;
  int progressWrites = 0;
  int flushCalls = 0;
  Completer<void>? _flushEntered;
  Completer<void>? _releaseFlush;

  Future<void> holdFlush() {
    _flushEntered = Completer<void>();
    _releaseFlush = Completer<void>();
    return _flushEntered!.future;
  }

  void releaseFlush() {
    final release = _releaseFlush;
    if (release != null && !release.isCompleted) release.complete();
  }

  @override
  Future<void> setObject<T>(String key, T? value) async {
    if (key == 'sz:progress_by_id') {
      progressWrites++;
      if (failBeforeWrite) throw StateError('before progress write');
    }
    await super.setObject<T>(key, value);
    if (key == 'sz:progress_by_id' && failAfterWrite) {
      throw StateError('after progress write');
    }
  }

  @override
  Future<void> flush() async {
    flushCalls++;
    if (failFlush) throw StateError('progress flush');
    final entered = _flushEntered;
    if (entered != null && !entered.isCompleted) entered.complete();
    await _releaseFlush?.future;
  }

  Map<String, dynamic> get storedBooks => jsonDecode(
    Settings.getValue<String>('sz:progress_by_id', defaultValue: '{}')!,
  ) as Map<String, dynamic>;
}
