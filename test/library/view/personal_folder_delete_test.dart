// תיקייה אישית בספרייה: אותה מחיקה שיש לספר אישי (issue #1998).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/library_items.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/migration/sync/file_sync_service.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

Category _category(
  String title, {
  List<Category> subCategories = const [],
  List<Book> books = const [],
}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 999,
    subCategories: List.of(subCategories),
    books: List.of(books),
    parent: null,
  );
  for (final sub in category.subCategories) {
    sub.parent = category;
  }
  return category;
}

Library _library(List<Category> categories) {
  final library = Library(categories: categories);
  for (final sub in library.subCategories) {
    sub.parent = library;
  }
  return library;
}

TextBook _userBook(String title) =>
    TextBook(title: title, source: BookSource.user, categoryId: 7);

TextBook _officialBook(String title) => TextBook(title: title, categoryId: 1);

TextBook _attachedBook(String title) =>
    TextBook(title: title, source: BookSource.attached('beit'), categoryId: 3);

CustomFolder _folder(String path) =>
    CustomFolder(path: path, addedAt: DateTime(2026));

/// עץ במצב רגיל: התיקייה האישית יושבת תחת "ספרים אישיים".
({Library library, Category folder}) _personalTree({
  String folderTitle = 'מסמכים',
}) {
  final folder = _category(folderTitle, books: [_userBook('חידושים')]);
  final library = _library([
    _category('תנ"ך', books: [_officialBook('בראשית')]),
    _category('ספרים אישיים', subCategories: [folder]),
  ]);
  return (library: library, folder: folder);
}

class _FoldersHarness {
  _FoldersHarness(List<CustomFolder> folders) : _folders = List.of(folders) {
    bloc = CustomFoldersBloc(
      addLibraryEvent: libraryEvents.add,
      loadFolders: () => _folders,
      saveFolders: (folders) async {
        saved.add(folders);
        _folders = folders;
      },
      deleteFolderFromDb: (folder) async => deletedFromDb.add(folder),
    )..add(const LoadCustomFolders());
  }

  List<CustomFolder> _folders;
  late final CustomFoldersBloc bloc;
  final saved = <List<CustomFolder>>[];
  final deletedFromDb = <CustomFolder>[];
  final libraryEvents = <LibraryEvent>[];
}

Future<void> _pumpRow(
  WidgetTester tester,
  Category category, {
  CustomFoldersBloc? bloc,
}) async {
  Widget child = MaterialApp(
    navigatorKey: navigatorKey,
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        child: Center(
          child: SizedBox(
            width: 280,
            child: LibraryCategoryRow(category: category, onTap: () {}),
          ),
        ),
      ),
    ),
  );
  if (bloc != null) {
    child = BlocProvider<CustomFoldersBloc>.value(value: bloc, child: child);
  }
  await tester.pumpWidget(child);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  group('תיקייה אישית: מחיקה כמו לספר אישי (issue #1998)', () {
    group('Category.personalSource', () {
      test('תיקייה שכל ספריה אישיים, גם בתת-תיקייה, היא אישית', () {
        final folder = _category(
          'מסמכים',
          books: [_userBook('א')],
          subCategories: [
            _category('שיעורים', books: [_userBook('ב')]),
          ],
        );
        expect(folder.personalSource, BookSource.user);
      });

      test('תיקייה רשמית, מעורבת או ריקה אינה אישית', () {
        expect(
          _category('תנ"ך', books: [_officialBook('בראשית')]).personalSource,
          isNull,
        );
        // מצב מיזוג: תיקייה אישית שהתמזגה לתיקייה רשמית בשם זהה.
        expect(
          _category(
            'הלכה',
            books: [_userBook('חידושים')],
            subCategories: [
              _category('שולחן ערוך', books: [_officialBook('אורח חיים')]),
            ],
          ).personalSource,
          isNull,
        );
        expect(_category('ריקה').personalSource, isNull);
      });

      test('תיקייה ממסד מצורף מסומנת במקור המסד', () {
        final source = _category(
          'בית המדרש',
          books: [_attachedBook('קובץ')],
        ).personalSource;
        expect(source?.isAttached, isTrue);
      });
    });

    group('מחיקה מהספרייה', () {
      tearDown(UiSnack.hide);
      for (final duringDialog in [false, true]) {
        testWidgets(
          duringDialog
              ? 'סריקה שמתחילה בזמן הדיאלוג מונעת הסרה באישור'
              : 'סריקה פעילה משביתה את תפריט ההסרה',
          (tester) async {
            final folder = _folder('/personal/מסמכים');
            final sync = Completer<FileSyncResult>();
            var deletes = 0;
            var saves = 0;
            final bloc = CustomFoldersBloc(
              addLibraryEvent: (_) {},
              loadFolders: () => [folder],
              saveFolders: (_) async => saves++,
              syncFolders: (_, {String? onlyFolderPath}) => sync.future,
              deleteFolderFromDb: (_) async => deletes++,
            )..add(const LoadCustomFolders());
            addTearDown(() async {
              if (!sync.isCompleted) sync.complete(const FileSyncResult());
              UiSnack.hide();
              await tester.pumpAndSettle();
              await tester.runAsync(bloc.close);
            });
            await _pumpRow(tester, _personalTree().folder, bloc: bloc);
            if (duringDialog) {
              await tester.tap(find.byTooltip('אפשרויות נוספות'));
              await tester.pumpAndSettle();
              await tester.tap(find.text('מחק מהספרייה'));
              await tester.pumpAndSettle();
            }
            bloc.add(const RescanCustomFolders());
            await tester.pumpAndSettle();
            if (duringDialog) {
              await tester.tap(find.text('מחק'));
            } else {
              await tester.tap(find.byTooltip('אפשרויות נוספות'));
            }
            await tester.pumpAndSettle();
            expect(find.text('מחק מהספרייה'), findsNothing);
            if (duringDialog) {
              expect(
                find.text(LibraryMessages.folderRemovalBusy),
                findsOneWidget,
              );
            }
            expect(saves, 0);
            expect(deletes, 0);
            UiSnack.hide();
            await tester.pumpAndSettle();
          },
        );
      }

      testWidgets('תור מסד הנתונים משבית את תפריט ההסרה', (tester) async {
        final harness = _FoldersHarness([_folder('/personal/מסמכים')]);
        await _pumpRow(tester, _personalTree().folder, bloc: harness.bloc);
        final busyCount = DatabaseLibraryProvider.operationQueue.busyCount;
        busyCount.value++;
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('אפשרויות נוספות'));
        await tester.pumpAndSettle();
        expect(find.text('מחק מהספרייה'), findsNothing);
        busyCount.value--;
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(harness.bloc.close);
      });

      testWidgets('סיום סריקה אחרת לא מסתיר כשל הסרה מאוחר', (tester) async {
        var folders = [_folder('/personal/מסמכים')];
        final deletion = Completer<void>();
        final sync = Completer<FileSyncResult>();
        final bloc = CustomFoldersBloc(
          addLibraryEvent: (_) {},
          loadFolders: () => folders,
          saveFolders: (saved) async => folders = saved,
          syncFolders: (_, {String? onlyFolderPath}) => sync.future,
          deleteFolderFromDb: (_) => deletion.future,
        )..add(const LoadCustomFolders());
        addTearDown(() async {
          if (!sync.isCompleted) sync.complete(const FileSyncResult());
          if (!deletion.isCompleted) deletion.complete();
          UiSnack.hide();
          await tester.pumpAndSettle();
          await tester.runAsync(bloc.close);
        });
        await _pumpRow(tester, _personalTree().folder, bloc: bloc);
        await tester.tap(find.byTooltip('אפשרויות נוספות'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('מחק מהספרייה'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('מחק'));
        await tester.pumpAndSettle();
        bloc.add(const RescanCustomFolders());
        await tester.pump();
        sync.complete(const FileSyncResult(addedBooks: 1));
        await tester.pumpAndSettle();
        expect(find.text('התיקייה "מסמכים" הוסרה מהספרייה'), findsNothing);
        deletion.completeError(StateError('delete-db-failed'));
        await tester.pumpAndSettle();
        expect(find.textContaining('delete-db-failed'), findsOneWidget);
        expect(find.text('התיקייה "מסמכים" הוסרה מהספרייה'), findsNothing);
        UiSnack.hide();
        await tester.pumpAndSettle();
      });

      testWidgets(
        'תיקייה אישית מוגדרת: "מחק מהספרייה" עם אישור מסיר אותה דרך שירות התיקיות',
        (tester) async {
          final tree = _personalTree();
          final docs = _folder(r'C:\Users\me\מסמכים');
          final other = _folder(r'C:\Users\me\הורדות');
          final harness = _FoldersHarness([docs, other]);
          await _pumpRow(tester, tree.folder, bloc: harness.bloc);

          await tester.tap(find.byTooltip('אפשרויות נוספות'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('מחק מהספרייה'));
          await tester.pumpAndSettle();

          expect(find.text('למחוק את התיקייה?'), findsOneWidget);
          expect(harness.deletedFromDb, isEmpty);

          await tester.tap(find.text('מחק'));
          await tester.pumpAndSettle();

          expect(harness.deletedFromDb, [docs]);
          expect(harness.saved.last, [other]);
          expect(harness.libraryEvents.whereType<RefreshLibrary>(), isNotEmpty);
          UiSnack.hide();
          await tester.pumpAndSettle();
        },
      );

      testWidgets('ביטול בדיאלוג אינו מוחק דבר', (tester) async {
        final tree = _personalTree();
        final harness = _FoldersHarness([_folder(r'C:\Users\me\מסמכים')]);
        await _pumpRow(tester, tree.folder, bloc: harness.bloc);

        await tester.tap(find.byTooltip('אפשרויות נוספות'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('מחק מהספרייה'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('ביטול'));
        await tester.pumpAndSettle();

        expect(harness.deletedFromDb, isEmpty);
        expect(harness.saved, isEmpty);
      });

      testWidgets('אין פעולת מחיקה לתיקייה רשמית', (tester) async {
        final official = _category('תנ"ך', books: [_officialBook('בראשית')]);
        _library([official]);
        await _pumpRow(tester, official);

        expect(find.byTooltip('אפשרויות נוספות'), findsNothing);
      });

      testWidgets(
        'אין פעולת מחיקה לתיקייה אישית שאינה תיקייה מוגדרת אחת בדיוק',
        (tester) async {
          // תת-תיקייה, ותיקייה ממוזגת בשורש — אינן תיקייה שהמשתמש הוסיף.
          final sub = _category('שיעורים', books: [_userBook('ב')]);
          final folder = _category(
            'מסמכים',
            books: [_userBook('א')],
            subCategories: [sub],
          );
          final merged = _category('חידושי תורה', books: [_userBook('ג')]);
          final attachedRoot = _category(
            'בית המדרש',
            books: [_attachedBook('קובץ')],
          );
          final unknown = _category('לא מוגדרת', books: [_userBook('ד')]);
          _library([
            merged,
            _category(
              'ספרים אישיים',
              subCategories: [folder, attachedRoot, unknown],
            ),
          ]);
          final harness = _FoldersHarness([
            _folder(r'C:\a\מסמכים'),
            _folder(r'C:\a\שיעורים'),
            _folder(r'C:\a\חידושי תורה'),
            _folder(r'C:\a\בית המדרש'),
          ]);

          for (final category in [sub, merged, attachedRoot, unknown]) {
            await _pumpRow(tester, category, bloc: harness.bloc);
            expect(
              find.byTooltip('אפשרויות נוספות'),
              findsNothing,
              reason: category.title,
            );
          }

          // שתי תיקיות באותו שם מוצגות כקטגוריה אחת — לא ברור מה למחוק.
          final twins = _FoldersHarness([
            _folder(r'C:\a\מסמכים'),
            _folder(r'D:\b\מסמכים'),
          ]);
          await _pumpRow(tester, folder, bloc: twins.bloc);
          expect(find.byTooltip('אפשרויות נוספות'), findsNothing);
        },
      );

      testWidgets('שורת התיקייה האישית בעץ הספרייה מציעה מחיקה', (
        tester,
      ) async {
        final tree = _personalTree();
        final folders = _FoldersHarness([_folder(r'C:\Users\me\מסמכים')]);
        final panel = await LibraryPanelHarness.pump(
          tester,
          state: LibraryState(library: tree.library),
          options: PanelOptions(folders: folders.bloc),
        );
        await panel.tapRow(tester, 'ספרים אישיים');

        expect(panelRow('מסמכים'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(CategoryActionsMenuButton),
            matching: find.byTooltip('אפשרויות נוספות'),
          ),
          findsOneWidget,
        );
      });
    });
  });
}
