import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_state.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:path/path.dart' as p;

import 'talmud_daf_test_support.dart';

void main() {
  final source = FakeDafSource({
    'ברכות': ['ב-א', 'ב-ב', 'ג-א'],
  });

  TalmudDafBloc build({
    String tract = 'ברכות',
    String? initialStem,
    TalmudDafSourceOpener? open,
    Future<void> Function()? release,
  }) => TalmudDafBloc(
    tract: tract,
    initialStem: initialStem,
    openSource: open ?? () async => source,
    loadFonts: () async => fakeFonts,
    releaseSource: release,
  );

  blocTest<TalmudDafBloc, TalmudDafState>(
    'opens at the initial page',
    build: () => build(initialStem: 'ב-ב'),
    act: (b) => b.add(const TalmudDafOpened()),
    expect: () => [
      const TalmudDafLoading(),
      isA<TalmudDafReady>()
          .having((s) => s.index, 'index', 1)
          .having((s) => s.current.stem, 'stem', 'ב-ב'),
    ],
  );

  blocTest<TalmudDafBloc, TalmudDafState>(
    'an unknown initial page opens the first page',
    build: () => build(initialStem: 'צ-א'),
    act: (b) => b.add(const TalmudDafOpened()),
    skip: 1,
    expect: () => [isA<TalmudDafReady>().having((s) => s.index, 'index', 0)],
  );

  blocTest<TalmudDafBloc, TalmudDafState>(
    'next and previous stay inside the tractate',
    build: () => build(),
    act: (b) async {
      b.add(const TalmudDafOpened());
      await Future<void>.delayed(Duration.zero);
      b
        ..add(const TalmudDafPreviousPage())
        ..add(const TalmudDafNextPage())
        ..add(const TalmudDafNextPage())
        ..add(const TalmudDafNextPage())
        ..add(const TalmudDafPageRequested(0));
    },
    skip: 2,
    expect: () => [
      for (final i in [1, 2, 0])
        isA<TalmudDafReady>().having((s) => s.index, 'index', i),
    ],
  );

  blocTest<TalmudDafBloc, TalmudDafState>(
    'a tract that is not in the db is missing',
    build: () => build(tract: 'שקלים'),
    act: (b) => b.add(const TalmudDafOpened()),
    expect: () => [const TalmudDafLoading(), const TalmudDafMissing()],
  );

  blocTest<TalmudDafBloc, TalmudDafState>(
    'no db file is missing, a broken db is a failure',
    build: () => build(
      open: () async => throw const TalmudDafMissingDataException('x'),
    ),
    act: (b) => b.add(const TalmudDafOpened()),
    expect: () => [const TalmudDafLoading(), const TalmudDafMissing()],
  );

  blocTest<TalmudDafBloc, TalmudDafState>(
    'a broken db is a failure',
    build: () => build(
      open: () async => throw const TalmudDafInvalidDataException('bad'),
    ),
    act: (b) => b.add(const TalmudDafOpened()),
    expect: () => [const TalmudDafLoading(), isA<TalmudDafFailure>()],
  );

  test('close releases the source', () async {
    var released = 0;
    final bloc = build(release: () async => released++);
    bloc.add(const TalmudDafOpened());
    await Future<void>.delayed(Duration.zero);
    await bloc.close();
    expect(released, 1);
  });

  test('repeated opening acquires only one database lease', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = tempDir();
    final path = p.join(dir.path, 'daf.db');
    writeTestDb(path, {
      'ברכות': ['ב-א'],
    });
    addTearDown(() async {
      await TalmudDafRepository.debugCloseAll();
      dir.deleteSync(recursive: true);
    });
    final otherReader = await TalmudDafRepository.acquire(path);
    final bloc = TalmudDafBloc.forDatabase(dbPath: path, tract: 'ברכות');
    final ready = bloc.stream.firstWhere((state) => state is TalmudDafReady);
    bloc
      ..add(const TalmudDafOpened())
      ..add(const TalmudDafOpened());
    await ready;
    await bloc.close();
    expect(otherReader.isClosed, isFalse);
    await otherReader.release();
    expect(otherReader.isClosed, isTrue);
  });

  test(
    'closed while the db is still opening: the connection is released',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final dir = tempDir();
      final path = p.join(dir.path, 'daf.db');
      writeTestDb(path, {
        'ברכות': ['ב-א'],
      });
      addTearDown(() async {
        await TalmudDafRepository.debugCloseAll();
        try {
          dir.deleteSync(recursive: true);
        } on FileSystemException {
          // Windows: הקובץ עוד פתוח; תיקייה זמנית.
        }
      });
      final bloc = TalmudDafBloc.forDatabase(dbPath: path, tract: 'ברכות')
        ..add(const TalmudDafOpened());
      // לפני שהפתיחה (isolate) הסתיימה
      await bloc.close();
      final r = await TalmudDafRepository.acquire(path);
      final ref = r.pages('ברכות').single;
      await r.release();
      // המשתמש האחרון שחרר: החיבור סגור, ולא נשאר משתמש של ה-bloc
      await expectLater(r.load(ref), throwsStateError);
    },
  );
}
