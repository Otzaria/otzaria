// שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את חלונית הקישורים: כותרת,
// הפניה, תוכן, "אין תוכן" והודעת שגיאה. גודל גופן המפרשים עדיין בונה אותם.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/commentary/links_list_view.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/reader_settings_rebuilds.dart';

class _FixedLink extends Link {
  _FixedLink(String title, this._content)
    : super(
        heRef: '$title, א',
        index1: 1,
        path2: title,
        index2: 1,
        connectionType: 'reference',
      );

  final Future<String> Function() _content;

  @override
  Future<String> get content => _content();

  @override
  Future<String> get displayReference => Future.value(fallbackDisplayReference);
}

void main() {
  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  setUp(() {
    Link.clearContentCache();
    BookNotesRepository.instance
      ..clear()
      ..debugIsDatabaseBook = (title, {categoryId, fileType}) async => false;
  });

  tearDown(() {
    BookNotesRepository.instance
      ..debugIsDatabaseBook = null
      ..clear();
    Link.clearContentCache();
  });

  testWidgets('שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את הקישורים', (
    tester,
  ) async {
    final links = [
      _FixedLink('ספר עם תוכן', () async => 'תוכן הקישור'),
      _FixedLink('ספר ריק', () async => ''),
      _FixedLink('ספר שנכשל', () => Future.error(StateError('נכשל'))),
    ];
    final settings = EmittingSettingsBloc();
    addTearDown(settings.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: LinksListView(
              displayProfile: const TextDisplayProfile(
                anchorMarkers: MarkVisibility.hide,
              ),
              links: links,
              chipSourceLinks: links,
              openBookTitle: 'ספר מקור',
              selectedLinkTypes: const {},
              onSelectedLinkTypesChanged: (_) {},
              openBookCallback: (_) {},
              fontSize: 16,
            ),
          ),
        ),
      ),
    );
    // מיון הקישורים לפי דורות מחכה לקריאה אמיתית
    await tester.runAsync(() => Future.delayed(const Duration(seconds: 1)));
    await settle(tester);
    for (final title in ['ספר עם תוכן', 'ספר ריק', 'ספר שנכשל']) {
      await tester.tap(find.textContaining(title).first);
      await settle(tester);
    }
    expect(find.text('אין תוכן זמין'), findsOneWidget);
    expect(find.textContaining('שגיאה בטעינת התוכן'), findsOneWidget);

    final rebuilds = countRebuildsUnder('LinksListView');
    await saveSettingsNoReaderShows(tester, settings);
    expect(rebuilds(), 0);

    final grown = await saveSetting(
      tester,
      settings,
      rebuilds,
      (s) => s.copyWith(commentatorsFontSize: s.commentatorsFontSize + 2),
    );
    expect(grown, greaterThan(0));
  });
}
