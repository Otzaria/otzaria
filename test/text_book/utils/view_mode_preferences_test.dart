import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/services/plugin_settings_access_policy.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/view_mode_preferences.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_preferences.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';

import '../../helpers/memory_settings_cache.dart';

TextBook _book(String title, {int? id, String? folder}) =>
    TextBook(title: title, id: id, categoryPath: folder);

const _zeraim = 'תלמוד בבלי, סדר זרעים';
const _moed = 'תלמוד בבלי, סדר מועד';

Future<void> _groups(Map<String, String> groups) async {
  await Settings.setValue<String>(
    TalmudDafAvailability.groupsSettingsKey,
    jsonEncode(groups),
  );
  TalmudDafAvailability.invalidate();
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    TalmudDafAvailability.invalidate();
  });

  test('בחירה בספר אחד חלה על כל ספרי קבוצת המהדורות', () async {
    await _groups({'1:ברכות': 'shas', '2:שבת': 'shas'});
    final berakhot = _book('ברכות', id: 1, folder: _zeraim);
    final shabbat = _book('שבת', id: 2, folder: _moed);
    ViewModePreferences.rememberKind(berakhot, ReaderViewKind.fixedPage);
    await _settle();
    expect(ViewModePreferences.fixedPageOf(shabbat), isTrue);
    expect(ViewModePreferences.columnsOf(shabbat), isFalse);
    // ספר אחר באותה תיקייה, בלי קבוצה, אינו מושפע.
    expect(
      ViewModePreferences.kindOf(_book('פאה', id: 3, folder: _zeraim)),
      isNull,
    );
  });

  test('ספר בלי מזהה (מקישור) נמצא בקבוצה לפי שמו', () async {
    await _groups({'1:ברכות': 'shas', '2:שבת': 'shas'});
    ViewModePreferences.rememberKind(
      _book('ברכות', id: 1, folder: _zeraim),
      ReaderViewKind.columns,
    );
    await _settle();
    expect(ViewModePreferences.scopeOf(_book('שבת')), 'group:shas');
    expect(ViewModePreferences.columnsOf(_book('שבת')), isTrue);
  });

  test('בלי קבוצת מהדורות הבחירה חלה על תיקיית הספר', () async {
    await Settings.setValue<bool>(SettingsRepository.keySplitedView, true);
    ViewModePreferences.rememberPosition(
      _book('פאה', folder: _zeraim),
      beside: false,
    );
    await _settle();
    expect(
      ViewModePreferences.splitViewOf(_book('כלאים', folder: _zeraim)),
      isFalse,
    );
    expect(
      ViewModePreferences.splitViewOf(_book('שבת', folder: _moed)),
      isTrue,
    );
  });

  test('פיצול יעדי המפרשים שומר את קבוצת התצוגה בתיקייה כללית', () async {
    const folder = 'ספרים אישיים, מאגר א, תנ״ך';
    final direct = _book('ספר א', folder: 'אוצריא, $folder');
    final branch = _book('ספר ב', folder: '$folder, הלכה');
    final ascii = _book('ספר ג', folder: 'אוצריא, $folder, הלכה, שו"ת');

    ViewModePreferences.rememberPosition(direct, beside: false);
    ViewModePreferences.rememberKind(direct, ReaderViewKind.columns);
    await _settle();

    expect(
      Settings.getValue<String>('reader-view-mode:position:folder:$folder'),
      'below',
    );
    for (final book in [branch, ascii]) {
      expect(ViewModePreferences.positionOf(book), isFalse);
      expect(ViewModePreferences.kindOf(book), ReaderViewKind.columns);
      expect(ViewModePreferences.scopeOf(book), 'folder:$folder');
    }

    ViewModePreferences.rememberPosition(branch, beside: true);
    await _settle();
    expect(ViewModePreferences.positionOf(direct), isTrue);
    expect(
      ViewModePreferences.scopeOf(
        _book('ספר ד', folder: 'אוצריא, הלכה, תלמוד'),
      ),
      'folder:הלכה, תלמוד',
    );
  });

  test('מיקום המפרשים אינו מבטל את סוג התצוגה של הקבוצה', () async {
    final peah = _book('פאה', folder: _zeraim);
    ViewModePreferences.rememberKind(peah, ReaderViewKind.columns);
    ViewModePreferences.rememberPosition(peah, beside: false);
    await _settle();
    expect(ViewModePreferences.kindOf(peah), ReaderViewKind.columns);
    // חזרה לטקסט משתמשת במיקום שנבחר לקבוצה.
    ViewModePreferences.rememberKind(peah, ReaderViewKind.text);
    await _settle();
    expect(ViewModePreferences.columnsOf(peah), isFalse);
    expect(ViewModePreferences.splitViewOf(peah), isFalse);
  });

  test(
    'הקבוצה גוברת על בחירה ישנה של הספר, שנשארת כשאין בחירה לקבוצה',
    () async {
      final book = _book('ברכות', id: 1, folder: _zeraim);
      await FixedPagePreferences.save(book, false);
      await PageShapeSettingsManager.saveViewModePreference('ברכות', true);
      expect(ViewModePreferences.fixedPageOf(book), isFalse);
      expect(ViewModePreferences.columnsOf(book), isTrue);
      ViewModePreferences.rememberKind(
        _book('פאה', folder: _zeraim),
        ReaderViewKind.fixedPage,
      );
      await _settle();
      expect(ViewModePreferences.fixedPageOf(book), isTrue);
      expect(ViewModePreferences.columnsOf(book), isFalse);
    },
  );

  test('ספר בלי קבוצה ובלי תיקייה: הבחירה לספר בלבד, בלי שינוי כללי', () async {
    await Settings.setValue<bool>(SettingsRepository.keySplitedView, true);
    final book = _book('ספר מקישור');
    expect(ViewModePreferences.scopeOf(book), isNull);
    ViewModePreferences.rememberPosition(book, beside: false);
    ViewModePreferences.rememberKind(book, ReaderViewKind.columns);
    await _settle();
    expect(Settings.getValue<bool>(SettingsRepository.keySplitedView), isTrue);
    expect(ViewModePreferences.columnsOf(book), isTrue);
    expect(ViewModePreferences.splitViewOf(book), isFalse);
    expect(ViewModePreferences.splitViewOf(_book('ספר אחר')), isTrue);
  });

  test('ספרים ללא תיקייה בעלי שם זהה שומרים מיקום נפרד', () async {
    final a = _book('ספר', id: 1);
    final b = _book('ספר', id: 2);
    ViewModePreferences.rememberPosition(a, beside: false);
    await _settle();
    expect(ViewModePreferences.positionOf(a), isFalse);
    expect(ViewModePreferences.positionOf(b), isNull);
  });

  test('בחירת צורת הדף שומרת את חלופת הטורים הישנה', () async {
    final book = _book('ברכות', folder: _zeraim);
    await PageShapeSettingsManager.saveViewModePreference(book.title, true);
    ViewModePreferences.rememberKind(book, ReaderViewKind.fixedPage);
    await _settle();
    expect(ViewModePreferences.columnsOf(book), isFalse);
    expect(ViewModePreferences.fallbackColumnsOf(book), isTrue);
  });

  test('ספרים בעלי אותה כותרת ללא תיקייה שומרים סוג תצוגה נפרד', () async {
    final first = _book('אותה כותרת', id: 17);
    final second = _book('אותה כותרת', id: 18);
    await PageShapeSettingsManager.saveViewModePreference(first.title, true);

    ViewModePreferences.rememberKind(first, ReaderViewKind.text);
    await _settle();
    expect(ViewModePreferences.columnsOf(first), isFalse);
    expect(ViewModePreferences.columnsOf(second), isTrue);

    ViewModePreferences.rememberKind(second, ReaderViewKind.fixedPage);
    await _settle();
    expect(ViewModePreferences.fixedPageOf(second), isTrue);
    expect(ViewModePreferences.fixedPageOf(first), isFalse);
    expect(ViewModePreferences.columnsOf(first), isFalse);

    ViewModePreferences.rememberKind(first, ReaderViewKind.columns);
    ViewModePreferences.rememberKind(first, ReaderViewKind.fixedPage);
    await _settle();
    expect(ViewModePreferences.fallbackColumnsOf(first), isTrue);
  });

  test('לשונית חדשה נפתחת בתצוגה ובמיקום שנבחרו לתיקייה', () async {
    final peah = _book('פאה', folder: _zeraim);
    ViewModePreferences.rememberKind(peah, ReaderViewKind.columns);
    ViewModePreferences.rememberPosition(peah, beside: false);
    await _settle();
    final tab = TextBookTab(book: _book('כלאים', folder: _zeraim), index: 0);
    addTearDown(tab.dispose);
    final initial = tab.bloc.state as TextBookInitial;
    expect(initial.showPageShapeView, isTrue);
    expect(initial.resolveFixedPageDefault, isFalse);
    expect(initial.splitedView, isFalse);
  });

  test('גיבוי ותוספים', () {
    expect(
      BackupService.nonPortableSettingsKeys,
      isNot(contains(SettingsRepository.keySplitedView)),
    );
    expect(
      BackupService.nonPortableSettingsKeys,
      contains(TalmudDafAvailability.groupsSettingsKey),
    );
    expect(
      PluginSettingsAccessPolicy.blockedPrefixes,
      contains(ViewModePreferences.prefix),
    );
  });
}
