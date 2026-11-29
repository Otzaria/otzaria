import 'dart:io';

import 'package:flutter/material.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/per_book_display_settings.dart';

import '../../helpers/memory_settings_cache.dart';

class _FakeSettingsBloc extends Fake implements SettingsBloc {
  _FakeSettingsBloc(this.state);

  @override
  final SettingsState state;
}

/// השמירה פר-ספר משווה מול ברירת המחדל האפקטיבית, כולל החרגות התנ"ך. בלעדיה
/// בחירה שסוטה מההחרגה נחשבת "כמו ברירת המחדל" ונעלמת בפתיחה הבאה.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('per_book_display');
    AppPaths.debugOverrideDataRootPath(tempDir.path);
  });

  tearDown(() async {
    AppPaths.debugOverrideDataRootPath(null);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  final book = TextBook(title: 'בראשית', categoryId: 1);

  TextBookLoaded loaded({required bool isTanach}) => TextBookLoaded(
    book: book,
    showLeftPane: false,
    content: const ['שורה א'],
    fontSize: 25,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    linksByLine: const {},
    tableOfContents: const [],
    isTanach: isTanach,
    removeNikud: false,
    visibleIndices: const [0],
    searchText: '',
  );

  /// מריץ את השמירה בתוך עץ ווידג'טים ומחזיר את מה שנכתב לקובץ.
  /// גישת הקבצים חייבת לרוץ ב-[WidgetTester.runAsync] — ה-async המדומה של
  /// testWidgets אינו מקדם I/O אמיתי, וההמתנה נתקעת.
  Future<Map<String, dynamic>?> saveAndRead(
    WidgetTester tester,
    SettingsState settings,
    TextBookLoaded state, {
    bool? removeNikud,
    bool? removePunctuation,
    double? textMaxWidth,
  }) async {
    late BuildContext capturedContext;
    await tester.pumpWidget(
      Provider<SettingsBloc>.value(
        value: _FakeSettingsBloc(settings),
        child: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox();
          },
        ),
      ),
    );

    Map<String, dynamic>? json;
    await tester.runAsync(() async {
      await savePerBookDisplaySettings(
        capturedContext,
        state,
        removeNikud: removeNikud,
        removePunctuation: removePunctuation,
        textMaxWidth: textMaxWidth,
      );
      json = await PerBookSettings.loadSettings(PerBookSettings.bookKey(book));
    });
    return json;
  }

  final tanachOnly = SettingsState.initial().copyWith(
    enablePerBookSettings: true,
    defaultRemoveNikud: true,
    removeNikudFromTanach: false,
  );

  testWidgets('הסתרת ניקוד בתנ"ך במצב "הצג ניקוד בתנ"ך" נשמרת', (tester) async {
    // הברירה האפקטיבית בתנ"ך היא false (פטור), ולכן true הוא override אמיתי.
    final json = await saveAndRead(
      tester,
      tanachOnly,
      loaded(isTanach: true),
      removeNikud: true,
    );

    expect(json?['display']['body.regular.display']['nikud'], 'hide');
    expect(json?['isTanach'], isNull, reason: 'ההחרגה חיה במדיניות, לא בקובץ');
  });

  testWidgets('הצגת ניקוד בתנ"ך שווה לברירה האפקטיבית ואינה נשמרת', (
    tester,
  ) async {
    final json = await saveAndRead(
      tester,
      tanachOnly,
      loaded(isTanach: true),
      removeNikud: false,
    );

    expect(json, isNull);
  });

  testWidgets('בספר שאינו תנ"ך הברירה האפקטיבית היא ההגדרה הגלובלית', (
    tester,
  ) async {
    final json = await saveAndRead(
      tester,
      tanachOnly,
      loaded(isTanach: false),
      removeNikud: true,
    );

    expect(json, isNull, reason: 'true שווה לברירת המחדל בספר שאינו תנ"ך');
  });

  testWidgets('override פיסוק בתנ"ך נשמר כטלאי על חריץ הגוף', (tester) async {
    final settings = SettingsState.initial().copyWith(
      enablePerBookSettings: true,
      defaultRemovePunctuation: true,
    );

    final json = await saveAndRead(
      tester,
      settings,
      loaded(isTanach: true),
      removePunctuation: true,
    );

    expect(json?['display']['body.regular.display']['punctuation'], 'hide');
    expect(json?['isTanach'], isNull);
  });

  testWidgets('רוחב מלא נשמר כ־0 בלי למחוק התאמות אחרות', (tester) async {
    await tester.runAsync(() async {
      await TextBookPerBookSettings.mutate(
        book,
        (_) => TextBookPerBookSettings(
          fontSize: 28,
          activeCommentators: const ['רש״י'],
          pageShapeLeftWidth: 240,
        ),
      );
    });
    final json = await saveAndRead(
      tester,
      tanachOnly.copyWith(textMaxWidth: 700),
      loaded(isTanach: true),
      textMaxWidth: 0,
    );
    expect(json?['textMaxWidth'], 0);
    expect(json?['fontSize'], 28);
    expect(json?['activeCommentators'], ['רש״י']);
    expect(json?['pageShapeLeftWidth'], 240);
  });

  testWidgets('רוחב ששווה לכללי מסיר רק את ההתאמה הזאת', (tester) async {
    await tester.runAsync(() async {
      await TextBookPerBookSettings.mutate(
        book,
        (_) => TextBookPerBookSettings(
          textMaxWidth: 520,
          activeCommentators: const ['רש״י'],
        ),
      );
    });
    final json = await saveAndRead(
      tester,
      tanachOnly.copyWith(textMaxWidth: 700),
      loaded(isTanach: true),
      textMaxWidth: 700,
    );
    expect(json?.containsKey('textMaxWidth'), isFalse);
    expect(json?['activeCommentators'], ['רש״י']);
  });

  testWidgets('שמירת תצוגה ואיפוס השכבה משמרים רוחב שנבחר לספר', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await Settings.setValue<bool>(
        SettingsRepository.keyEnablePerBookSettings,
        true,
      );
    });
    await saveAndRead(
      tester,
      tanachOnly,
      loaded(isTanach: true),
      textMaxWidth: 520,
    );
    final changed = await saveAndRead(
      tester,
      tanachOnly,
      loaded(isTanach: true),
      removeNikud: true,
    );
    expect(changed?['textMaxWidth'], 520);
    expect(changed?['display']['body.regular.display']['nikud'], 'hide');

    Map<String, dynamic>? cleared;
    await tester.runAsync(() async {
      await clearPerBookDisplayLayer(book);
      cleared = await PerBookSettings.loadSettings(
        PerBookSettings.bookKey(book),
      );
    });
    expect(cleared?['textMaxWidth'], 520);
    expect(cleared?.containsKey('display'), isFalse);
  });

  testWidgets('כיבוי השמירה אינו דורס רוחב שנשמר קודם', (tester) async {
    await tester.runAsync(() async {
      await TextBookPerBookSettings.mutate(
        book,
        (_) => TextBookPerBookSettings(textMaxWidth: 520),
      );
    });
    final json = await saveAndRead(
      tester,
      tanachOnly.copyWith(enablePerBookSettings: false),
      loaded(isTanach: true),
      textMaxWidth: 0,
    );
    expect(json?['textMaxWidth'], 520);
  });

  testWidgets('כשההתאמות פר-ספר כבויות לא נשמר דבר', (tester) async {
    final settings = tanachOnly.copyWith(enablePerBookSettings: false);

    final json = await saveAndRead(
      tester,
      settings,
      loaded(isTanach: true),
      removeNikud: true,
    );

    expect(json, isNull);
  });
}
