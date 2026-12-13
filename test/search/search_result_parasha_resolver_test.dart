import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/services/search_result_parasha_resolver.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

SearchResult _result(
  int segment, {
  String path = 'id:1',
  String title = 'בראשית',
  bool isPdf = false,
  TextStatus textStatus = TextStatus.ok,
  List<MergedSibling> merged = const [],
  bool continuesToNextLine = false,
}) => SearchResult(
  id: BigInt.from(segment),
  title: title,
  reference: 'בראשית ו',
  text: 'נח מצא חן',
  segment: BigInt.from(segment),
  isPdf: isPdf,
  filePath: path,
  mergedCount: merged.length + 1,
  merged: merged,
  textStatus: textStatus,
  continuesToNextLine: continuesToNextLine,
);

MergedSibling _sibling(int segment, {String path = 'id:1'}) => MergedSibling(
  id: BigInt.from(segment),
  title: 'בראשית',
  reference: 'בראשית ו',
  segment: BigInt.from(segment),
  isPdf: false,
  filePath: path,
);

Map<int, SearchParashaLabel> _entries(Map<int, String> labels) => labels.map(
  (segment, label) => MapEntry(segment, (label: label, lineReference: null)),
);

void main() {
  late SearchResultParashaResolver resolver;
  late int generation;
  late Map<String, Book> books;
  late List<(String, String)> resolutions;
  late List<(BookSource, List<int>)> batches;
  late Map<int, String> labels;

  String reference(
    int segment, {
    String path = 'id:1',
    TextStatus? textStatus = TextStatus.ok,
    String indexedReference = 'בראשית ו',
  }) => resolver.referenceFor(
    path: path,
    title: 'בראשית',
    segment: segment,
    reference: indexedReference,
    textStatus: textStatus,
  );

  setUp(() {
    generation = 1;
    books = {
      'id:1': TextBook(id: 1, title: 'בראשית'),
      'uid:1': TextBook(id: 1, title: 'בראשית', source: BookSource.user),
      'ext:test:1': TextBook(
        id: 1,
        title: 'בראשית',
        source: BookSource.attached('test'),
      ),
    };
    resolutions = [];
    batches = [];
    labels = {0: 'פרשת בראשית', 152: 'פרשת בראשית', 153: 'פרשת נח'};
    resolver = SearchResultParashaResolver(
      resolveBook: (path, {required indexedTitle}) async {
        resolutions.add((path, indexedTitle));
        return (book: books[path], isStale: false);
      },
      loadLabels: (book, indices) async {
        batches.add((book.source, indices.toList()));
        return _entries({
          for (final i in indices)
            if (labels[i] != null) i: labels[i]!,
        });
      },
      catalogGeneration: () => generation,
    );
  });

  tearDown(() => resolver.dispose());

  test('מקטע שחוצה את גבול הפרשה נושא את פרשת שורת הפתיחה', () async {
    final spanning = _result(152, continuesToNextLine: true);
    await resolver.load([spanning, _result(153)]);
    expect(reference(152), 'בראשית ו · פרשת בראשית');
    expect(reference(153), 'בראשית ו · פרשת נח');
    expect(spanning.reference, 'בראשית ו');
    expect(spanning.segment, BigInt.from(152));
    expect(spanning.continuesToNextLine, isTrue);
  });

  test('תוצאות ואחיות מאוחדות נטענות פעם אחת לכל ספר ומיקום', () async {
    await resolver.load([
      _result(152, merged: [_sibling(153), _sibling(153)]),
      _result(153),
      _result(0),
    ]);
    expect(resolutions, [('id:1', 'בראשית')]);
    expect(batches, hasLength(1));
    expect(batches.single.$1, BookSource.official);
    expect(batches.single.$2, [152, 153, 0]);
    expect(reference(153), 'בראשית ו · פרשת נח');
  });

  test('זהויות רשמית אישית ומצורפת באותו שם נשארות מופרדות', () async {
    await resolver.load([
      _result(153),
      _result(153, path: 'uid:1'),
      _result(153, path: 'ext:test:1'),
    ]);
    expect(batches.map((batch) => batch.$1.wireKey), ['o', 'u', 'd:test']);
    expect(resolutions.map((resolution) => resolution.$1), [
      'id:1',
      'uid:1',
      'ext:test:1',
    ]);
  });

  test('בנייה חוזרת אינה קוראת שוב מסד או זהות', () async {
    await resolver.load([_result(153)]);
    await resolver.load([_result(153)]);
    for (var i = 0; i < 30; i++) {
      expect(reference(153), 'בראשית ו · פרשת נח');
    }
    expect(batches, hasLength(1));
    expect(resolutions, hasLength(1));
  });

  test('טעינת המשך קוראת רק את השורות החדשות', () async {
    await resolver.load([_result(152)]);
    await resolver.load([_result(152), _result(153)]);
    expect(batches.map((batch) => batch.$2), [
      [152],
      [153],
    ]);
    expect(resolutions, hasLength(1));
  });

  test('אין שאילתות עבור PDF שורות שליליות או רשימה ריקה', () async {
    await resolver.load([_result(153, isPdf: true), _result(-1)]);
    await resolver.load([]);
    expect(batches, isEmpty);
    expect(resolutions, isEmpty);
  });

  test('תוצאה מיושנת או לא זמינה אינה מקבלת פרשה גם מהמטמון', () async {
    final stale = _result(153, textStatus: TextStatus.stale);
    final unavailable = _result(152, textStatus: TextStatus.unavailable);
    await resolver.load([stale, unavailable]);
    expect(resolutions, isEmpty);
    expect(batches, isEmpty);

    await resolver.load([_result(153), _result(152), stale, unavailable]);
    expect(reference(153), 'בראשית ו · פרשת נח');
    expect(reference(152), 'בראשית ו · פרשת בראשית');
    expect(reference(153, textStatus: stale.textStatus), stale.reference);
    expect(
      reference(152, textStatus: unavailable.textStatus),
      unavailable.reference,
    );
  });

  test('אחות צריכה הפניה תואמת לשורה שלה, גם כשהפרשה כבר במטמון', () async {
    resolver.dispose();
    resolver = SearchResultParashaResolver(
      resolveBook: (path, {required indexedTitle}) async =>
          (book: books[path], isStale: false),
      loadLabels: (book, indices) async => {
        152: (label: 'פרשת בראשית', lineReference: null),
        153: (label: 'פרשת נח', lineReference: 'בראשית, ו, ט'),
      },
      catalogGeneration: () => generation,
    );
    await resolver.load([
      _result(152, merged: [_sibling(153)]),
    ]);
    expect(
      reference(153, textStatus: null, indexedReference: 'בראשית ו:ט'),
      'בראשית ו:ט · פרשת נח',
    );
    expect(
      reference(153, textStatus: null, indexedReference: 'בראשית ו:ח'),
      'בראשית ו:ח',
    );
    expect(
      reference(153, textStatus: null, indexedReference: 'בראשית, פרק ו'),
      'בראשית, פרק ו',
    );
    expect(reference(152, textStatus: null), 'בראשית ו');
  });

  test('מיקום ללא פרשה נשמר כתשובה שלילית בלי לשנות מראה מקום', () async {
    await resolver.load([_result(999)]);
    await resolver.load([_result(999)]);
    expect(reference(999), 'בראשית ו');
    expect(batches, hasLength(1));
  });

  test('ספר שנעלם או תוצאת אינדקס מיושנת אינם נפתרים לפי הכותרת', () async {
    resolver.dispose();
    resolver = SearchResultParashaResolver(
      resolveBook: (path, {required indexedTitle}) async =>
          (book: books['id:1'], isStale: true),
      loadLabels: (book, indices) async {
        fail('אין לקרוא פרשות לזהות שהתיישנה');
      },
      catalogGeneration: () => generation,
    );
    await resolver.load([_result(153)]);
    expect(reference(153), 'בראשית ו');
  });

  test('שינוי הכותרת באותו מפתח אינו משתמש במטמון הספר הקודם', () async {
    await resolver.load([_result(153)]);
    await resolver.load([_result(153, title: 'כותרת אחרת')]);
    expect(resolutions, [
      ('id:1', 'בראשית'),
      ('id:1', 'כותרת אחרת'),
    ]);
  });

  test('דור חדש מסתיר תווית ישנה בלי לבטל את הצורך ברענון', () async {
    await resolver.load([_result(153)]);
    generation++;
    labels[153] = 'פרשת שמות';
    expect(resolver.isCatalogCurrent, isFalse);
    expect(reference(153), 'בראשית ו');
    expect(resolver.isCatalogCurrent, isFalse);
    await resolver.load([_result(153)]);
    expect(reference(153), 'בראשית ו · פרשת שמות');
    expect(batches, hasLength(2));
    expect(resolutions, hasLength(2));
  });

  test('החלפת קטלוג בזמן פתרון זהות מונעת קריאה עם ספר ישן', () async {
    final pending = Completer<IndexedBookResolution>();
    resolver.dispose();
    resolver = SearchResultParashaResolver(
      resolveBook: (path, {required indexedTitle}) => pending.future,
      loadLabels: (book, indices) async {
        fail('הספר נפתר בדור שכבר הוחלף');
      },
      catalogGeneration: () => generation,
    );
    final loading = resolver.load([_result(153)]);
    generation++;
    pending.complete((book: books['id:1'], isStale: false));
    expect(await loading, isFalse);
    expect(reference(153), 'בראשית ו');
  });

  test('החלפת קטלוג בזמן קריאת פרשות אינה מפרסמת תוצאה ישנה', () async {
    final pending = Completer<Map<int, SearchParashaLabel>>();
    final started = Completer<void>();
    resolver.dispose();
    resolver = SearchResultParashaResolver(
      resolveBook: (path, {required indexedTitle}) async =>
          (book: books['id:1'], isStale: false),
      loadLabels: (book, indices) {
        started.complete();
        return pending.future;
      },
      catalogGeneration: () => generation,
    );
    final loading = resolver.load([_result(153)]);
    await started.future;
    generation++;
    pending.complete(_entries({153: 'פרשת נח'}));
    expect(await loading, isFalse);
    expect(reference(153), 'בראשית ו');
  });

  test('בקשה חדשה גוברת על קריאה ישנה שמסתיימת מאוחר', () async {
    final first = Completer<Map<int, SearchParashaLabel>>();
    final started = Completer<void>();
    resolver.dispose();
    resolver = SearchResultParashaResolver(
      resolveBook: (path, {required indexedTitle}) async =>
          (book: books['id:1'], isStale: false),
      loadLabels: (book, indices) {
        if (indices.single == 152) {
          started.complete();
          return first.future;
        }
        return Future.value(_entries({153: 'פרשת נח'}));
      },
      catalogGeneration: () => generation,
    );
    final old = resolver.load([_result(152)]);
    await started.future;
    await resolver.load([_result(153)]);
    first.complete(_entries({152: 'פרשת בראשית'}));
    expect(await old, isFalse);
    expect(reference(152), 'בראשית ו');
    expect(reference(153), 'בראשית ו · פרשת נח');
  });

  test('ביטול מפורש וסגירה מטפלים גם בשגיאה שמגיעה באיחור', () async {
    for (final close in [false, true]) {
      final pending = Completer<Map<int, SearchParashaLabel>>();
      final started = Completer<void>();
      resolver.dispose();
      resolver = SearchResultParashaResolver(
        resolveBook: (path, {required indexedTitle}) async =>
            (book: books['id:1'], isStale: false),
        loadLabels: (book, indices) {
          started.complete();
          return pending.future;
        },
        catalogGeneration: () => generation,
      );
      final loading = resolver.load([_result(153)]);
      await started.future;
      if (close) {
        resolver.dispose();
      } else {
        resolver.cancelPending();
      }
      pending.completeError(StateError('late read failure'));
      expect(await loading, isFalse);
      expect(reference(153), 'בראשית ו');
    }
  });

  test('עומס ושגיאות אינם נשמרים כחוסר פרשות', () async {
    var calls = 0;
    resolver.dispose();
    resolver = SearchResultParashaResolver(
      resolveBook: (path, {required indexedTitle}) async =>
          (book: books['id:1'], isStale: false),
      loadLabels: (book, indices) async {
        calls++;
        if (calls == 1) throw const DbReadWorkerBusy('test');
        if (calls == 2) throw StateError('temporary read failure');
        return _entries({153: 'פרשת נח'});
      },
      catalogGeneration: () => generation,
    );
    expect(await resolver.load([_result(153)]), isFalse);
    expect(await resolver.load([_result(153)]), isFalse);
    expect(await resolver.load([_result(153)]), isTrue);
    expect(reference(153), 'בראשית ו · פרשת נח');
    expect(calls, 3);
  });

  test('רשימה חדשה משחררת מטמון מיקומים וספרים שכבר אינם מוצגים', () async {
    await resolver.load([_result(153)]);
    await resolver.load([]);
    await resolver.load([_result(153)]);
    expect(batches, hasLength(2));
    expect(resolutions, hasLength(2));
  });

  test('מסמך אישי מומר שומר מזהה מקור ונתיב בזמן פתרון הפרשה', () async {
    books['uid:1'] = DocxBook(
      id: 1,
      title: 'בראשית',
      path: '/books/personal.docx',
      source: BookSource.user,
    );
    await resolver.load([_result(153, path: 'uid:1')]);
    expect(batches.single.$1, BookSource.user);
    expect(reference(153, path: 'uid:1'), 'בראשית ו · פרשת נח');
  });

  test('ללא מראה מקום מציג רק פרשה, ו-PDF נשאר ללא העשרה', () async {
    await resolver.load([_result(153)]);
    expect(
      resolver.referenceFor(
        path: 'id:1',
        title: 'בראשית',
        segment: 153,
        reference: '',
        textStatus: TextStatus.ok,
      ),
      'פרשת נח',
    );
    expect(
      resolver.referenceFor(
        path: 'id:1',
        title: 'בראשית',
        segment: 153,
        reference: 'עמוד א',
        textStatus: TextStatus.ok,
        isPdf: true,
      ),
      'עמוד א',
    );
  });
}
