import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/find_ref/bloc/find_ref_bloc.dart';
import 'package:otzaria/find_ref/bloc/find_ref_state.dart';
import 'package:otzaria/find_ref/find_ref_deep_link.dart';
import 'package:otzaria/find_ref/find_ref_preference_store.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  Future<BuildContext> contextFor(
    WidgetTester tester, {
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    late BuildContext context;
    await tester.pumpWidget(
      SettingsTextScope(
        language: language,
        child: Builder(
          builder: (value) {
            context = value;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    return context;
  }

  testWidgets('בחירה מלאה עוברת לאיתור פעם אחת בלי לשנות את הלוח', (
    tester,
  ) async {
    final context = await contextFor(tester);
    const source = '  שו״ת רַעֲק״א\n חלק א סימן קכ״ג, סעיף 12 & עוד? #מקור ';
    const expected = 'שו״ת רעק״א חלק א סימן קכ״ג, סעיף 12 & עוד? #מקור';
    final repository = _Repository();
    final bloc = FindRefBloc(findRefRepository: repository);
    final controller = TextEditingController(text: 'שאילתה קודמת');
    addTearDown(bloc.close);
    addTearDown(controller.dispose);
    final openCalls = <bool>[];
    final platformCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          platformCalls.add(call.method);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    final entry = buildReaderFindReferenceEntry(
      context: context,
      selection: ReaderMenuSelection(source),
      handleDeepLink: (url) async {
        final action = ExternalUriRouter.parseUri(Uri.parse(url));
        expect(action, isA<RunDetectionAction>());
        runDetectionDeepLink(
          (action as RunDetectionAction).query,
          controller: controller,
          bloc: bloc,
          openDialog: ({required closeIfOpen}) => openCalls.add(closeIfOpen),
        );
        return true;
      },
    );
    expect(entry.label, 'אתר מראה מקום');
    expect(entry.enabled, isTrue);
    entry.onTap!();
    await tester.pump(const Duration(milliseconds: 400));

    expect(controller.text, expected);
    expect(
      controller.selection,
      TextSelection.collapsed(offset: expected.length),
    );
    expect(repository.queries, [expected]);
    expect(openCalls, [false], reason: 'דיאלוג איתור פתוח נשאר פתוח');
    expect((bloc.state as FindRefSuccess).refs, hasLength(2));
    expect(
      platformCalls.where((call) => call.startsWith('Clipboard.')),
      isEmpty,
    );
    controller.text += ' המשך';
    expect(
      controller.text,
      '$expected המשך',
      reason: 'השאילתה נשארת ניתנת לעריכה',
    );
  });

  for (final selected in <String?>[null, '', ' \n\t ', 'ְּ']) {
    testWidgets('בחירה ריקה אינה מפעילה איתור: $selected', (tester) async {
      final context = await contextFor(tester);
      var calls = 0;
      final entry = buildReaderFindReferenceEntry(
        context: context,
        selection: ReaderMenuSelection(selected),
        handleDeepLink: (_) async {
          calls++;
          return true;
        },
      );
      expect(entry.enabled, isFalse);
      expect(entry.onTap, isNull);
      expect(calls, 0);
    });
  }

  testWidgets('מקור ללא סוגריים וסמן הערה משתמשים בניקוי הבחירה הקיים', (
    tester,
  ) async {
    final context = await contextFor(tester);
    String? uri;
    final entry = buildReaderFindReferenceEntry(
      context: context,
      selection: ReaderMenuSelection(
        'בראשית א א3963',
        sourceLines: const [
          'בראשית א א<sup class="footnote-marker">3963</sup>',
        ],
        lineStart: 0,
        lineEnd: 0,
      ),
      handleDeepLink: (value) async {
        uri = value;
        return true;
      },
    );
    entry.onTap!();
    expect(
      (ExternalUriRouter.parseUri(Uri.parse(uri!)) as RunDetectionAction).query,
      'בראשית א א',
    );
  });

  testWidgets('תווית הפעולה מתורגמת לפי כרום הממשק', (tester) async {
    final context = await contextFor(
      tester,
      language: SettingsLanguage.english,
    );
    final entry = buildReaderFindReferenceEntry(
      context: context,
      selection: ReaderMenuSelection('בראשית א א'),
    );
    expect(entry.label, 'Locate reference');
  });
}

class _Repository implements FindRefRepository {
  final queries = <String>[];
  @override
  bool get respectHiddenLibrary => false;
  @override
  Stream<void> get userBooksChanges => const Stream.empty();
  @override
  void cancelPendingSearch() {}
  @override
  Future<List<DbReferenceResult>> findRefs(
    String ref, {
    bool includePersonalBooks = false,
    FindRefPreferences? preferences,
  }) async {
    queries.add(ref);
    return const [
      DbReferenceResult(title: 'מועמד א', reference: 'הפניה א', segment: 12),
      DbReferenceResult(title: 'מועמד ב', reference: 'הפניה ב', segment: 24),
    ];
  }

  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
