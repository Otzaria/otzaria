import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../../helpers/memory_settings_cache.dart';

class _Store extends HiddenLibraryStore {
  @override
  HiddenLibrarySelection load() => const HiddenLibrarySelection();
}

class _Files extends Fake implements FileSystemData {
  _Files(this.library);
  final Library library;

  @override
  Future<Library> getLibrary({bool sharePendingReaderMetadata = false}) async =>
      library;
}

class _HebrewBooksRepository extends DataRepository {
  late Future<LocalHebrewBooksForTree> stagedBooks;
  final requested = Completer<void>();

  @override
  Future<LocalHebrewBooksForTree> get localHebrewBooksForTree {
    if (!requested.isCompleted) requested.complete();
    return stagedBooks;
  }
}

class _ObservableSettings extends MemorySettingsCache {
  final controller = StreamController<String>.broadcast();

  @override
  Stream<String> get changes => controller.stream;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    await super.setObject(key, value);
    controller.add(key);
  }
}

Library _library(String title) {
  final root = Library(categories: []);
  root.subCategories.add(
    Category(
      title: title,
      description: '',
      shortDescription: '',
      order: 1,
      subCategories: [],
      books: [TextBook(title: '$title ספר')],
      parent: root,
    ),
  );
  return root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DataRepository repo;
  late Library before;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    before = _library('לפני');
    repo = DataRepository()..library = Future.value(before);
  });

  LibraryBloc loaded() {
    final bloc = LibraryBloc(repository: repo, hiddenStore: _Store());
    bloc.emit(LibraryState(library: before, currentCategory: before));
    return bloc;
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  for (final remove in [false, true]) {
    test(
      'שינוי נתיב היברובוקס מסנכרן את העץ בחלון האחר: remove=$remove',
      () async {
        final oldFiles = FileSystemData.instance;
        final oldLibrary =
            DataRepository.instance.cachedLibraryFutureForTesting;
        final folder = Directory.systemTemp.createTempSync('hebrew-books-path');
        addTearDown(() {
          FileSystemData.instance = oldFiles;
          if (oldLibrary != null) {
            DataRepository.instance.library = oldLibrary;
          } else {
            DataRepository.instance.invalidateLibraryCache();
          }
          folder.deleteSync();
        });
        repo = DataRepository.instance..library = Future.value(before);
        final after = _library('אחרי');
        FileSystemData.instance = _Files(after);
        final a = loaded();
        final b = loaded();
        addTearDown(a.close);
        addTearDown(b.close);
        final sourceUpdated = a.stream.firstWhere(
          (state) => identical(state.library, after) && !state.isLoading,
        );
        a.add(
          remove
              ? const RemoveHebrewBooksPath()
              : UpdateHebrewBooksPath(folder.path),
        );
        await sourceUpdated;
        await settle();

        expect(b.state.library!.subCategories.single.title, 'אחרי');
      },
    );
  }

  test('עץ שנבנה מחדש בחלון אחד נבנה מחדש גם בשני, בלי הד חוזר', () async {
    final a = loaded();
    final b = loaded();
    final aStates = <LibraryState>[];
    final sub = a.stream.listen(aStates.add);

    repo.library = Future.value(_library('אחרי'));
    a.add(const HiddenBooksChanged());
    await settle();

    expect(a.state.library!.subCategories.single.title, 'אחרי');
    expect(b.state.library!.subCategories.single.title, 'אחרי');
    // B אינו מודיע הלאה: A בנה את העץ פעם אחת בלבד.
    expect(aStates, hasLength(1));

    await sub.cancel();
    await a.close();
    await b.close();
  });

  test('bloc שנסגר אינו מקבל עוד הודעות', () async {
    final a = loaded();
    final b = loaded();
    await b.close();

    repo.library = Future.value(_library('אחרי'));
    a.add(const HiddenBooksChanged());
    await settle();

    expect(b.state.library, same(before));
    await a.close();
  });
  test('טעינה ראשונית והחלפת ההגדרה בזמן שהסריקה עוד רצה', () async {
    final settings = _ObservableSettings();
    addTearDown(settings.controller.close);
    await Settings.init(cacheProvider: settings);
    await Settings.setValue(SettingsRepository.keyHebrewBooksPath, '/hb');

    final firstScan = Completer<LocalHebrewBooksForTree>();
    repo = _HebrewBooksRepository()
      ..library = Future.value(before)
      ..stagedBooks = firstScan.future;
    final hbRepo = repo as _HebrewBooksRepository;
    final bloc = LibraryBloc(repository: repo, hiddenStore: _Store());
    addTearDown(bloc.close);

    final baseVisible = bloc.stream.firstWhere((state) => !state.isLoading);
    bloc.add(LoadLibrary());
    expect((await baseVisible).library, same(before));
    await hbRepo.requested.future;

    await Settings.setValue(SettingsRepository.keyShowLocalHebrewBooks, false);
    firstScan.complete((
      books: [PdfBook(id: 7, title: 'סריקה קודמת', path: '/hb/7.pdf')],
      mapping: const <int, List<int>>{},
    ));
    await settle();
    expect(bloc.state.library, same(before));

    final newBook = PdfBook(id: 8, title: 'ספר חדש', path: '/hb/8.pdf');
    hbRepo.stagedBooks = Future.value((
      books: [newBook],
      mapping: const <int, List<int>>{},
    ));
    final merged = bloc.stream.firstWhere(
      (state) =>
          state.library?.subCategories.last.books.any(
            (book) => book.id == newBook.id,
          ) ==
          true,
    );
    await Settings.setValue(SettingsRepository.keyShowLocalHebrewBooks, true);
    expect(
      (await merged).library!.subCategories.last.books.single.id,
      newBook.id,
    );
  });

  test('הורדה מרעננת את שני החלונות ושומרת מקום בעץ', () async {
    final newBook = PdfBook(
      id: 8,
      title: 'ספר חדש',
      path: '/hb/8.pdf',
      topics: 'הלכה',
    );
    final category = before.subCategories.single..title = 'הלכה';
    repo = _HebrewBooksRepository()
      ..library = Future.value(before)
      ..stagedBooks = Future.value((
        books: [newBook],
        mapping: const <int, List<int>>{},
      ));
    final a = loaded();
    final b = loaded();
    addTearDown(a.close);
    addTearDown(b.close);
    final switched = b.stream.firstWhere(
      (state) => identical(state.currentCategory, category),
    );
    b.add(NavigateToCategory(category));
    await switched;

    Future<LibraryState> updated(LibraryBloc bloc) => bloc.stream.firstWhere(
      (state) =>
          state.library?.getAllBooks().any((book) => book.id == newBook.id) ==
          true,
    );
    final updates = Future.wait([updated(a), updated(b)]);
    repo.notifyHebrewBooksChanged();
    final states = await updates;
    expect(states.first.currentCategory, same(states.first.library));
    expect(states.last.currentCategory!.path, category.path);
    expect(states.last.currentCategory!.parent, same(states.last.library));
    expect(category.books, hasLength(1));
  });
}
