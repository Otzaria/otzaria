import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/bloc/attached_libraries_bloc.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/official_attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/external_link_repository.dart';
import 'package:otzaria/attached_libraries/view/attached_libraries_panel.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

import '../helpers/memory_settings_cache.dart';

/// Fake בזיכרון — IO אמיתי בתוך testWidgets נתקע באזור ה-FakeAsync;
/// הלוגיקה האמיתית מכוסה ב-attached_libraries_repository_test.
class _FakeRepository extends AttachedLibrariesRepository {
  _FakeRepository(this.items) : super(copyByDefault: false);

  List<AttachedLibrary> items;
  final removed = <AttachedLibrary>[];
  final placements = <(String, AttachedLibraryPlacement)>[];
  final _controller = StreamController<Set<String>>.broadcast();

  @override
  List<AttachedLibrary> get libraries => items;

  @override
  List<String> get folders => const [r'D:\מסדים'];

  @override
  Stream<Set<String>> get changes => _controller.stream;

  @override
  Future<void> remove(AttachedLibrary library, {bool deleteCopy = true}) async {
    removed.add(library);
    items = [
      for (final other in items)
        if (other.path != library.path) other,
    ];
    _controller.add(const {});
  }

  @override
  Future<void> setPlacement(
    AttachedLibrary library,
    AttachedLibraryPlacement placement,
  ) async {
    placements.add((library.slug, placement));
    items = [
      for (final other in items)
        other.path == library.path
            ? other.copyWith(placement: placement)
            : other,
    ];
    _controller.add({library.slug});
  }
}

AttachedLibrary _library(
  String name, {
  AttachedLibraryMode mode = AttachedLibraryMode.link,
  AttachedLibraryStatus status = AttachedLibraryStatus.ok,
  bool hidden = false,
  String? rootFolder,
  AttachedLibraryPlacement placement = AttachedLibraryPlacement.separateRoot,
}) => AttachedLibrary(
  slug: name,
  displayName: name,
  path: 'C:/dbs/$name.db',
  mode: mode,
  status: status,
  hidden: hidden,
  rootFolder: rootFolder,
  placement: placement,
  bookCount: 12,
  capabilities: const {AttachedLibraryCapability.toc},
  addedAt: DateTime(2026),
);

class _RecordingSingleFilePicker extends FilePickerPlatform {
  int singlePicks = 0;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    singlePicks++;
    expect(type, FileType.custom);
    expect(allowedExtensions, ['db', 'zst', 'part-000', 'json']);
    return null;
  }

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) {
    throw StateError('Attached DB imports must use a single-file dialog');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<LibraryEvent> libraryEvents;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    // Opening the panel fetches official offers; no network in tests.
    OfficialAttachedLibraries.catalogForTesting = const [];
  });
  tearDownAll(() => OfficialAttachedLibraries.catalogForTesting = null);

  setUp(() => libraryEvents = []);

  Future<AttachedLibrariesBloc> pumpPanel(
    WidgetTester tester,
    _FakeRepository repository,
  ) async {
    final bloc = AttachedLibrariesBloc(
      addLibraryEvent: libraryEvents.add,
      repository: repository,
    );
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<AttachedLibrariesBloc>.value(
            value: bloc,
            child: const SingleChildScrollView(
              child: AttachedLibrariesPanel(supportsLinking: true),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return bloc;
  }

  testWidgets('מציג מסדים עם מצב, מספר ספרים ויכולות, ותיקיית מסדים', (
    tester,
  ) async {
    await pumpPanel(
      tester,
      _FakeRepository([
        _library('ראשון'),
        _library('נשלף', status: AttachedLibraryStatus.unreachable),
        _library('מוסתר', hidden: true),
      ]),
    );

    expect(find.text('מסדי ספרים אישיים'), findsOneWidget);
    expect(find.text('3 מסדים'), findsOneWidget);
    expect(find.text('ראשון  •  12 ספרים'), findsOneWidget);
    expect(find.text('מוסתר  •  12 ספרים  •  מוסתר'), findsOneWidget);
    expect(find.text('זמין'), findsNWidgets(2));
    expect(find.text('לא זמין'), findsOneWidget);
    expect(find.text('תוכן עניינים'), findsNWidgets(2));
    expect(find.text('תיקיית מסדים'), findsOneWidget);
    expect(find.text('הוסף קובץ מסד'), findsOneWidget);
    expect(find.text('הוסף תיקיית מסדים'), findsOneWidget);
    // מסד לא נגיש אינו מציע בחירת מיקום בעץ.
    expect(find.text('בנפרד ב׳ספרים אישיים׳'), findsNWidgets(2));
  });

  // issue #8333: הצ׳יפ "מזהה כפול" לבדו לא אמר מה קרה ומה לעשות.
  testWidgets('מסד כפול: הצ׳יפ מסביר לאיזה מסד יש המזהה ואיך לתקן', (
    tester,
  ) async {
    AttachedLibrary withId(AttachedLibrary library) => AttachedLibrary(
      slug: 'mylib-1',
      displayName: library.displayName,
      path: library.path,
      mode: library.mode,
      status: library.status,
      problem: library.status == AttachedLibraryStatus.duplicateSlug
          ? AttachedLibraryProblem.duplicateSlug
          : null,
      bookCount: library.bookCount,
      addedAt: library.addedAt,
    );
    await pumpPanel(
      tester,
      _FakeRepository([
        // מסד לא זמין עם אותו מזהה אינו המחזיק במזהה.
        withId(_library('ישן', status: AttachedLibraryStatus.unreachable)),
        withId(_library('מיר')),
        withId(
          _library('לא רשמי', status: AttachedLibraryStatus.duplicateSlug),
        ),
      ]),
    );

    final chip = tester.widget<MetaChip>(
      find.widgetWithText(MetaChip, 'מזהה כפול'),
    );
    expect(chip.tooltip, contains('"מיר"'));
    expect(chip.tooltip, isNot(contains('mylib-1')));
    expect(chip.tooltip, contains('מזהה חדש'));
  });

  group('attached DB placement labels explain the result (issue #2387)', () {
    const separate = 'בנפרד ב׳ספרים אישיים׳';
    const merge = 'מיזוג לעץ הספרייה הכללי';

    testWidgets('תוויות הבורר אומרות לאן הולכים הספרים, בלי שורת הסבר', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repository = _FakeRepository([
        _library('ראשון'),
        _library('שני', placement: AttachedLibraryPlacement.mergeIntoLibrary),
      ]);
      await pumpPanel(tester, repository);

      expect(find.text('בנפרד'), findsNothing);
      expect(find.text('ממוזג'), findsNothing);
      expect(find.text(separate), findsNWidgets(2));
      expect(find.text(merge), findsNWidgets(2));
      // כמו שאר השורות בכרטיס — בלי שורת הסבר נוספת מתחת לכותרת.
      expect(find.textContaining('ספרים אישיים/'), findsNothing);
      expect(find.textContaining('ההגדרה למסד זה בלבד'), findsNothing);

      // לחיצה על מקטע עדיין משנה את המיקום.
      await tester.tap(find.text(merge).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.placements, [
        ('ראשון', AttachedLibraryPlacement.mergeIntoLibrary),
      ]);
    });

    testWidgets('בחלון רחב הבורר לצד הכותרת, כמו בשורות שמעליו', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpPanel(tester, _FakeRepository([_library('ראשון')]));

      final title = tester.getRect(find.textContaining('ראשון').first);
      final control = tester.getRect(
        find.byType(AppSegmentedControl<AttachedLibraryPlacement>),
      );
      expect(control.top, lessThan(title.bottom));
    });

    testWidgets('מסד שמצהיר על תיקייה נשאר בשורה בלי בורר מיקום', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(700, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpPanel(
        tester,
        _FakeRepository([_library('ראשון', rootFolder: 'תיקייה עליונה')]),
      );

      expect(
        find.ancestor(
          of: find.textContaining('ראשון').first,
          matching: find.byType(ListTile),
        ),
        findsOneWidget,
      );
      expect(
        find.byType(AppSegmentedControl<AttachedLibraryPlacement>),
        findsNothing,
      );
    });

    // בטלפון התוויות המלאות לא נכנסות בשתי שורות: הקצרות, והמלאות בריחוף —
    // ולא תווית מלאה חתוכה ב-ellipsis.
    testWidgets('בחלון צר הבורר מתחת לכותרת, ותוויותיו לא נחתכות', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpPanel(tester, _FakeRepository([_library('ראשון')]));

      expect(tester.takeException(), isNull);
      final labels = tester.renderObjectList<RenderParagraph>(
        find.descendant(
          of: find.descendant(
            of: find.byType(SegmentedButton<AttachedLibraryPlacement>),
            matching: find.byType(Text),
          ),
          matching: find.byType(RichText),
        ),
      );
      expect(labels, hasLength(2));
      for (final p in labels) {
        expect(
          p.didExceedMaxLines,
          isFalse,
          reason: '"${p.text.toPlainText()}" נחתך',
        );
      }
      expect(find.text('בנפרד'), findsOneWidget);
      expect(find.text('ממוזג'), findsOneWidget);
      expect(find.byTooltip(separate), findsOneWidget);
      expect(find.byTooltip(merge), findsOneWidget);
      final title = tester.getRect(find.textContaining('ראשון').first);
      final control = tester.getRect(
        find.byType(AppSegmentedControl<AttachedLibraryPlacement>),
      );
      expect(control.top, greaterThanOrEqualTo(title.bottom));
    });
  });

  testWidgets('אייקון מסד הספרים: רגיל למצורף ולמוסתר, מלא למצורף פעיל', (
    tester,
  ) async {
    await pumpPanel(
      tester,
      _FakeRepository([_library('ראשון'), _library('מוסתר', hidden: true)]),
    );

    // שורת "צירוף מסד" + המסד המוסתר: רגיל. המסד הפעיל: מלא.
    expect(
      find.byIcon(OtzariaIcons.library_database_24_regular),
      findsNWidgets(2),
    );
    expect(
      find.byIcon(OtzariaIcons.library_database_24_filled),
      findsOneWidget,
    );
  });

  group('מצבים זמניים בכרטיס', () {
    final previousRepository = AttachedLibrariesRepository.instance;
    tearDown(() {
      AttachedLibrariesRepository.instance = previousRepository;
      ExternalLinkRepository.instance.tooLargeSlugs.value = const {};
    });

    testWidgets('קריאה שעדיין רצה מוצגת "נטען", וקובץ חסר "לא זמין"', (
      tester,
    ) async {
      final repository = _FakeRepository([
        _library('dbA', status: AttachedLibraryStatus.unreachable),
        _library('dbB', status: AttachedLibraryStatus.unreachable),
      ]);
      AttachedLibrariesRepository.instance = repository;
      repository.setLoading('C:/dbs/dbA.db', loading: true);
      await pumpPanel(tester, repository);
      expect(find.text('נטען'), findsOneWidget);
      expect(find.text('לא זמין'), findsOneWidget);

      repository.setLoading('C:/dbs/dbA.db', loading: false);
      await tester.pump();
      expect(find.text('נטען'), findsNothing);
      expect(find.text('לא זמין'), findsNWidgets(2));
    });

    testWidgets('מסד תקין שקריאתו רצה אינו מוצג "נטען"', (tester) async {
      final repository = _FakeRepository([_library('dbA')]);
      AttachedLibrariesRepository.instance = repository;
      repository.setLoading('C:/dbs/dbA.db', loading: true);
      await pumpPanel(tester, repository);
      expect(find.text('זמין'), findsOneWidget);
      expect(find.text('נטען'), findsNothing);
    });

    testWidgets('מסד שעבר את תקרת הקישורים מציג הודעה בשורה שלו', (
      tester,
    ) async {
      final repository = _FakeRepository([_library('dbA'), _library('dbB')]);
      AttachedLibrariesRepository.instance = repository;
      await pumpPanel(tester, repository);
      const message = 'הקישורים החיצוניים לא נטענו — יותר מדי שורות';
      expect(find.text(message), findsNothing);

      ExternalLinkRepository.instance.tooLargeSlugs.value = {'dbB'};
      await tester.pump();
      expect(find.text(message), findsOneWidget);
    });

    testWidgets('אינדקס קישורים בבנייה או שנקטע מציג הודעה בשורת המסד', (
      tester,
    ) async {
      final repository = _FakeRepository([_library('dbA'), _library('dbB')]);
      AttachedLibrariesRepository.instance = repository;
      await pumpPanel(tester, repository);
      final links = ExternalLinkRepository.instance;
      addTearDown(() {
        links.buildingSlugs.value = const {};
        links.incompleteSlugs.value = const {};
      });
      const building = 'בונה אינדקס קישורים — המפרשים של המסד יופיעו בסיום';
      const incomplete =
          'אינדקס הקישורים לא הושלם — המפרשים של המסד אינם מוצגים';
      const retry = 'בנה אינדקס מחדש';
      expect(find.text(building), findsNothing);
      expect(find.text(incomplete), findsNothing);

      links.incompleteSlugs.value = {'dbB'};
      await tester.pump();
      expect(find.text(incomplete), findsOneWidget);
      expect(find.text(retry), findsOneWidget);

      // בנייה פעילה גוברת: ההודעה הראשונה בלבד, בלי כפתור ניסיון חוזר.
      links.buildingSlugs.value = {'dbB'};
      await tester.pump();
      expect(find.text(building), findsOneWidget);
      expect(find.text(incomplete), findsNothing);
      expect(find.text(retry), findsNothing);
    });

    testWidgets('מסד שאינו תקין אינו מציג צ׳יפ וכפתור של אינדקס לא שלם', (
      tester,
    ) async {
      final repository = _FakeRepository([
        _library('dbA', status: AttachedLibraryStatus.invalid),
      ]);
      AttachedLibrariesRepository.instance = repository;
      await pumpPanel(tester, repository);
      final links = ExternalLinkRepository.instance;
      addTearDown(() => links.incompleteSlugs.value = const {});

      links.incompleteSlugs.value = {'dbA'};
      await tester.pump();
      expect(
        find.text('אינדקס הקישורים לא הושלם — המפרשים של המסד אינם מוצגים'),
        findsNothing,
      );
      expect(find.text('בנה אינדקס מחדש'), findsNothing);
    });

    // בשולחן העבודה לכפתור אין שוליים שקופים, והרקע שלו נצמד לשורת התגיות.
    for (final textScale in [1.0, 1.5]) {
      testWidgets(
        'כפתור "בנה אינדקס מחדש" מרוחק מהתגיות (issue #2976, הגדלה $textScale)',
        (tester) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.windows;
          try {
            tester.platformDispatcher.textScaleFactorTestValue = textScale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            final repository = _FakeRepository([_library('dbA')]);
            AttachedLibrariesRepository.instance = repository;
            await pumpPanel(tester, repository);
            final links = ExternalLinkRepository.instance;
            addTearDown(() => links.incompleteSlugs.value = const {});
            links.incompleteSlugs.value = {'dbA'};
            await tester.pump();

            final button = tester.getRect(
              find
                  .descendant(
                    of: find.ancestor(
                      of: find.text('בנה אינדקס מחדש'),
                      matching: find.byType(FilledButton),
                    ),
                    matching: find.byType(Material),
                  )
                  .first,
            );
            final tagsBottom = find
                .byType(MetaChip)
                .evaluate()
                .map(
                  (chip) => tester.getRect(find.byWidget(chip.widget)).bottom,
                )
                .reduce(max);
            expect(button.top - tagsBottom, greaterThanOrEqualTo(4));
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );
    }
  });

  testWidgets('בלי קישור (מובייל) — אין הוספת תיקייה', (tester) async {
    final bloc = AttachedLibrariesBloc(
      addLibraryEvent: libraryEvents.add,
      repository: _FakeRepository(const []),
    );
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<AttachedLibrariesBloc>.value(
            value: bloc,
            child: const SingleChildScrollView(
              child: AttachedLibrariesPanel(supportsLinking: false),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('לא צורפו מסדים'), findsOneWidget);
    expect(find.text('הוסף תיקיית מסדים'), findsNothing);
    // במובייל הקובץ מועתק לתוכנה — "ייבא", לא "הוסף".
    expect(find.text('ייבא קובץ מסד'), findsOneWidget);
    expect(find.text('הוסף קובץ מסד'), findsNothing);
  });

  testWidgets('יבוא מסד פותח בורר של קובץ אחד בלבד', (tester) async {
    final previousPicker = FilePickerPlatform.instance;
    final picker = _RecordingSingleFilePicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previousPicker);

    await pumpPanel(tester, _FakeRepository(const []));
    await tester.tap(find.text('הוסף קובץ מסד'));
    await tester.pump();

    expect(picker.singlePicks, 1);
  }, skip: Platform.isMacOS || Platform.isWindows);

  testWidgets('הסרת מסד מקושר: אזהרה שהקובץ לא יימחק, ורענון הספרייה', (
    tester,
  ) async {
    final repository = _FakeRepository([_library('ראשון')]);
    await pumpPanel(tester, repository);

    await tester.tap(find.byTooltip('אפשרויות').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('הסר מסד'));
    await tester.pumpAndSettle();

    expect(
      find.text('המסד "ראשון" יוסר מהספרייה. הקובץ עצמו לא יימחק.'),
      findsOneWidget,
    );
    await tester.tap(find.text('הסר'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(repository.removed.single.displayName, 'ראשון');
    expect(find.text('ראשון  •  12 ספרים'), findsNothing);
    expect(
      libraryEvents.whereType<RefreshLibrary>().map((e) => e.source),
      contains(RefreshSource.attachedLibraries),
    );
  });

  testWidgets('הסרת עותק מזהירה שהעותק יימחק; ביטול לא מסיר', (
    tester,
  ) async {
    final repository = _FakeRepository([
      _library('עותק', mode: AttachedLibraryMode.copy),
    ]);
    await pumpPanel(tester, repository);

    await tester.tap(find.byTooltip('אפשרויות').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('הסר מסד'));
    await tester.pumpAndSettle();

    expect(
      find.text('המסד "עותק" יוסר מהספרייה, והעותק שלו בתוכנה יימחק.'),
      findsOneWidget,
    );
    expect(find.text('שים לב שלא ניתן לבטל פעולה זו'), findsOneWidget);
    await tester.tap(find.text('ביטול'));
    await tester.pumpAndSettle();

    expect(repository.removed, isEmpty);
  });
}
