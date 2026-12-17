import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../helpers/memory_settings_cache.dart';

Category _category(String title, {Category? parent}) => Category(
  title: title,
  description: '',
  shortDescription: '',
  order: 0,
  subCategories: [],
  books: [],
  parent: parent,
);

void main() {
  group('ניווט בספרייה משמר את שאילתת החיפוש', () {
    const query = 'רמבם';
    late Library library;
    late Category halacha;
    late Category nested;
    late LibraryBloc bloc;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await Settings.init(cacheProvider: MemorySettingsCache());
      library = Library(categories: []);
      halacha = _category('הלכה', parent: library);
      nested = _category('משנה תורה', parent: halacha);
      halacha.subCategories.add(nested);
      library.subCategories.add(halacha);
      bloc = LibraryBloc();
      bloc.emit(
        LibraryState(
          library: library,
          currentCategory: nested,
          isLoading: false,
          searchQuery: query,
          searchResults: const <Book>[],
        ),
      );
    });

    tearDown(() async => bloc.close());

    test('NavigateToCategory מאפס תוצאות בלבד — השאילתה נשמרת', () async {
      bloc.add(NavigateToCategory(halacha));
      await bloc.stream.firstWhere((s) => s.currentCategory == halacha);

      expect(
        bloc.state.searchQuery,
        query,
        reason:
            'לחצני "חזור"/"בית" במצב "אין תוצאות" מסתמכים על כך שה-SearchBooks '
            'שאחרי הניווט ירוץ עם אותו טקסט בתיקיית היעד',
      );
      expect(bloc.state.searchResults, isNull);
    });

    test('NavigateUp מאפס תוצאות בלבד — השאילתה נשמרת', () async {
      bloc.add(NavigateUp());
      await bloc.stream.firstWhere((s) => s.currentCategory == halacha);

      expect(bloc.state.searchQuery, query);
      expect(bloc.state.searchResults, isNull);
    });

    test('רק UpdateSearchQuery ריק מאפס את השאילתה', () async {
      bloc.add(const UpdateSearchQuery(''));
      await bloc.stream.firstWhere((s) => s.searchQuery == '');

      expect(
        bloc.state.searchQuery,
        isEmpty,
        reason:
            'ניקוי תיבת החיפוש הוא מה שמאפס את החיפוש — לכן ניווט מהמצב הריק '
            'אינו מנקה אותה',
      );
    });
  });
}
