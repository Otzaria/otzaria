import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_state.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:path/path.dart' as p;

import 'integrated_page_test_support.dart';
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
    'a library update is shown as updating, not as missing data',
    build: () => build(
      open: () async => throw const TalmudDafLibraryUpdatingException('x'),
    ),
    act: (b) => b.add(const TalmudDafOpened()),
    expect: () => [const TalmudDafLoading(), const TalmudDafUpdating()],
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

  test('the selected edition and volume keep their own square font', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final fixture = IntegratedPageFixture();
    addTearDown(fixture.close);
    addTearDown(TalmudDafRepository.debugCloseAll);
    const edition = 'frank';
    const volume = 'הלכות תשובה';
    fixture.edition(
      edition,
      fonts: {'FrankRuehlCLM-Medium.ttf': 'test digest'},
    );
    fixture.page(edition: edition, volume: 'כרך שני');

    final original = await TalmudDafRepository.acquire(fixture.path);
    addTearDown(original.release);

    Future<TalmudDafReady> openAt(String edition, String volume) async {
      final bloc = TalmudDafBloc.forDatabase(
        dbPath: fixture.path,
        tract: jsonEncode([edition, volume]),
      );
      final result = bloc.stream.firstWhere(
        (state) => state is! TalmudDafLoading,
      );
      bloc.add(const TalmudDafOpened());
      try {
        final state = await result;
        expect(state, isA<TalmudDafReady>());
        return state as TalmudDafReady;
      } finally {
        await bloc.close();
      }
    }

    final states = await Future.wait([
      openAt('rambam', volume),
      openAt(edition, volume),
      openAt(edition, 'כרך שני'),
    ]);
    expect(states.map((state) => state.fonts.fonts.square), [
      TalmudDafFontLoader.squareFamily,
      TalmudDafFontLoader.frankRuehlFamily,
      TalmudDafFontLoader.frankRuehlFamily,
    ]);
    expect(
      states.map((state) => state.fonts.fonts.rashi),
      everyElement(TalmudDafFontLoader.rashiFamily),
    );

    await TalmudDafRepository.withLibraryReadHold(() async {
      fixture.db.execute(
        'UPDATE fixed_page_edition SET recipeJson=json_remove(recipeJson, ?) '
        'WHERE id=?',
        [r'$.recipe.fonts', edition],
      );
    });
    expect(original.isClosed, isTrue);
    final reopened = await openAt(edition, volume);
    expect(reopened.fonts.fonts.square, TalmudDafFontLoader.squareFamily);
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
    final bloc = TalmudDafBloc.forDatabase(
      dbPath: path,
      tract: testTract('ברכות'),
    );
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
      final bloc = TalmudDafBloc.forDatabase(
        dbPath: path,
        tract: testTract('ברכות'),
      )..add(const TalmudDafOpened());
      // לפני שהפתיחה (isolate) הסתיימה
      await bloc.close();
      final r = await TalmudDafRepository.acquire(path);
      final ref = r.pages(testTract('ברכות')).single;
      await r.release();
      // המשתמש האחרון שחרר: החיבור סגור, ולא נשאר משתמש של ה-bloc
      await expectLater(r.load(ref), throwsStateError);
    },
  );
}
