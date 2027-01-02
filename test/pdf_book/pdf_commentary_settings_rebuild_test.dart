// שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את פריטי חלונית המפרשים של
// ה-PDF (כותרות ותוכן); גודל גופן המפרשים עדיין בונה אותם.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/commentary/commentary_content.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/reader_settings_rebuilds.dart';
import '../test_helpers/stub_personal_notes_bloc.dart';

PdfBookTab _tab() {
  final tab = PdfBookTab(
    book: PdfBook(title: 'מכות', path: '/books/מכות.pdf'),
    pageNumber: 1,
  );
  tab.currentTextLineNumber = 10;
  tab.currentTextLineNumberEnd = 20;
  tab.links = [
    for (var i = 10; i <= 12; i++)
      Link(
        heRef: 'רש"י $i',
        index1: i,
        path2: '/books/rashi.txt',
        index2: i,
        connectionType: 'COMMENTARY',
      ),
  ];
  tab.activeCommentators = {'rashi'};
  return tab;
}

void main() {
  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  testWidgets('שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את מפרשי ה-PDF', (
    tester,
  ) async {
    final settings = EmittingSettingsBloc();
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    addTearDown(settings.close);
    addTearDown(notes.close);
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: PdfCommentaryPanel(
              tab: _tab(),
              linksCount: 3,
              linksLoading: false,
              openBookCallback: (_) {},
              fontSize: 16.0,
              displayProfile: TextDisplayProfile.defaults,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(find.byType(CommentaryContent), findsWidgets);

    final rebuilds = countRebuildsUnder('PdfCommentaryPanel');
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
