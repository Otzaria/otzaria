import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/services/backup/backup_merge.dart';

void main() {
  final olderTs = DateTime(2025, 1, 1);
  final newerTs = DateTime(2025, 6, 1);
  final now = DateTime(2025, 7, 1);

  Map<String, dynamic> merge(
    Map<String, dynamic> older,
    Map<String, dynamic> newer,
  ) => BackupMerge.merge(
    older,
    newer,
    olderTimestamp: olderTs,
    newerTimestamp: newerTs,
    now: now,
  );

  Map<String, dynamic> bookmark(
    String ref, {
    String title = 'ספר',
    int index = 1,
  }) => {
    'ref': ref,
    'index': index,
    'targetKind': 'book',
    'isSearch': false,
    'book': {'title': title},
  };

  group('parseManifestTimestamp', () {
    test('ממיר פורמט קובץ (מקפים במקום נקודתיים)', () {
      final parsed = BackupMerge.parseManifestTimestamp(
        '2026-07-05T12-34-56.789',
      );
      expect(parsed, DateTime(2026, 7, 5, 12, 34, 56, 789));
    });

    test('מחזיר null על קלט לא תקין', () {
      expect(BackupMerge.parseManifestTimestamp('garbage'), isNull);
      expect(BackupMerge.parseManifestTimestamp(null), isNull);
    });
  });

  for (final field in ['workspaceId', 'workspaceName']) {
    test('תקרת הארכיון להיסטוריה נספרת לכל שולחן לפי $field', () {
      Map<String, dynamic> read(String ref, String ws) => {
        ...bookmark(ref, title: ref),
        field: ws,
      };
      final merged = merge(
        {
          'history': [
            for (var i = 0; i < 501; i++) read('א$i', 'a'),
            read('ב', 'b'),
          ],
        },
        {'history': <Object>[]},
      );
      final history = (merged['history'] as List).cast<Map>();
      expect(history.where((m) => m[field] == 'a'), hasLength(500));
      expect(history.where((m) => m[field] == 'b'), hasLength(1));
    });
  }

  test('קבוצות מזוהות לפי id, החדש מנצח ופריטים ישנים נגזמים', () {
    final oldOnly = {'id': 'old', 'name': 'נשמרת', 'items': <Object>[]};
    final updated = {'id': 'same', 'name': 'שם חדש', 'items': <Object>[]};
    final merged = merge(
      {
        'bookmarkGroups': [
          oldOnly,
          {...updated, 'name': 'שם ישן'},
          {'id': 'expired', 'lastSeenAt': '2020-01-01T00:00:00.000'},
        ],
      },
      {
        'bookmarkGroups': [updated],
      },
    );
    expect(merged['bookmarkGroups'], [
      {...updated, 'lastSeenAt': newerTs.toIso8601String()},
      {...oldOnly, 'lastSeenAt': olderTs.toIso8601String()},
    ]);
    expect(merge({}, {}).containsKey('bookmarkGroups'), isFalse);
  });

  group('סימניות', () {
    test('מיזוג היסטוריה משמר תחומים וסינונים של אותה שאילתה', () {
      Map<String, dynamic> search(
        List<String>? scope, {
        List<String>? filter,
      }) => {
        ...bookmark('ממון מזיק'),
        'isSearch': true,
        'searchScopeFacets': ?scope,
        'searchFilterFacets': ?filter,
      };
      final merged = merge(
        {
          'history': [
            search(null),
            search(['/רשבא', '/ריטבא']),
            search(['/רשבא', '/ריטבא'], filter: ['/רשבא']),
          ],
        },
        {
          'history': [
            search(['/ריטבא', '/רשבא']),
            search(['/רשבא', '/ריטבא'], filter: []),
          ],
        },
      );
      final history = (merged['history'] as List).cast<Map>();
      expect(history, hasLength(4));
      expect(
        history.where((item) => item['searchFilterFacets'] != null),
        hasLength(2),
      );
      expect(
        history.singleWhere(
          (item) =>
              item['searchScopeFacets'] != null &&
              item['searchFilterFacets'] == null,
        )['lastSeenAt'],
        newerTs.toIso8601String(),
      );
    });

    test('מיזוג היסטוריה משמר ממדי AND לצד שורש הספרייה', () {
      Map<String, dynamic> search(List<String> filter) => {
        ...bookmark('ממון מזיק'),
        'isSearch': true,
        'searchScopeFacets': ['/'],
        'searchFilterFacets': filter,
      };
      final merged = merge(
        {
          'history': [
            search(['/']),
            search(['/', '/author/מחבר א']),
          ],
        },
        {
          'history': [
            search(['/author/מחבר א', '/']),
            search(['/', '/author/מחבר ב']),
            search(['/', '/era/ראשונים']),
            search(['/', '/base']),
          ],
        },
      );
      final history = (merged['history'] as List).cast<Map>();
      expect(history, hasLength(5));
      expect(
        history.singleWhere(
          (item) =>
              (item['searchFilterFacets'] as List).contains('/author/מחבר א'),
        )['lastSeenAt'],
        newerTs.toIso8601String(),
      );
    });

    test('ref שונה באותו מיקום אינו מכפיל סימנייה בארכיון', () {
      final oldBookmark = Bookmark(
        ref: 'בראשית א, א',
        book: TextBook(id: 7, title: 'בראשית'),
        index: 42,
      );
      final newBookmark = Bookmark(
        ref: 'ספר בראשית פרק א פסוק א',
        book: TextBook(id: 7, title: 'בראשית'),
        index: 42,
      );
      expect(oldBookmark.bookmarkIdentity, newBookmark.bookmarkIdentity);

      final merged = merge(
        {
          'bookmarks': [jsonDecode(jsonEncode(oldBookmark.toJson()))],
        },
        {
          'bookmarks': [jsonDecode(jsonEncode(newBookmark.toJson()))],
        },
      );

      final bookmarks = (merged['bookmarks'] as List).cast<Map>();
      expect(bookmarks, hasLength(1));
      expect(bookmarks.single['ref'], newBookmark.ref);
    });

    test('אותו מיקום בשני שולחנות נשמר פעמיים, ומפתח המיזוג כמו בחי', () {
      final book = TextBook(id: 7, title: 'בראשית');
      final inA = Bookmark(ref: 'א', book: book, index: 1, workspaceId: 'a');
      final inB = Bookmark(ref: 'א', book: book, index: 1, workspaceId: 'b');
      final shared = Bookmark(ref: 'א', book: book, index: 1);
      expect(
        {inA, inB, shared}.map((b) => b.bookmarkIdentity).toSet(),
        hasLength(3),
      );

      List<Map<String, dynamic>> encode(List<Bookmark> items) => [
        for (final b in items)
          Map<String, dynamic>.from(jsonDecode(jsonEncode(b.toJson())) as Map),
      ];
      final merged = merge(
        {
          'bookmarks': encode([inA, shared]),
        },
        {
          'bookmarks': encode([inA, inB]),
        },
      );

      expect(merged['bookmarks'] as List, hasLength(3));
    });

    test('שומר מפתח otzarId של ספר חיצוני דרך סיבוב JSON', () {
      final oldBookmark = Bookmark(
        ref: 'דף ב',
        book: ExternalLibraryBook(
          title: 'ספר חיצוני',
          id: 7,
          link: 'https://example.test/book/7',
          externalLibraryId: 'source-a',
        ),
        index: 1,
      );
      final newBookmark = Bookmark(
        ref: 'דף ג',
        book: ExternalLibraryBook(
          title: 'ספר חיצוני',
          id: 7,
          link: 'https://example.test/book/7',
        ),
        index: 1,
      );
      final olderEntry = jsonDecode(jsonEncode(oldBookmark.toJson()));
      final newerEntry = jsonDecode(jsonEncode(newBookmark.toJson()));

      final merged = merge(
        {
          'bookmarks': [olderEntry],
          'history': [olderEntry],
        },
        {
          'bookmarks': [newerEntry],
          'history': [newerEntry],
        },
      );

      expect(merged['bookmarks'] as List, hasLength(1));
      expect(merged['history'] as List, hasLength(1));
    });

    test('חיפושים ישנים ברשימת הסימניות עדיין מזוהים לפי ref', () {
      final merged = merge(
        {
          'bookmarks': [
            {...bookmark('חיפוש א'), 'isSearch': true},
          ],
        },
        {
          'bookmarks': [
            {...bookmark('חיפוש ב'), 'isSearch': true},
          ],
        },
      );

      expect(merged['bookmarks'] as List, hasLength(2));
    });

    test('פריט ישן-בלבד נשמר עם lastSeenAt; פריט חדש מנצח', () {
      final merged = merge(
        {
          'bookmarks': [bookmark('דף ב'), bookmark('דף ג', index: 2)],
        },
        {
          'bookmarks': [
            {...bookmark('דף ב'), 'label': 'עודכן'},
          ],
        },
      );

      final bookmarks = (merged['bookmarks'] as List).cast<Map>();
      expect(bookmarks, hasLength(2));

      final updated = bookmarks.firstWhere((b) => b['ref'] == 'דף ב');
      expect(updated['label'], 'עודכן');
      expect(updated['lastSeenAt'], newerTs.toIso8601String());

      final oldOnly = bookmarks.firstWhere((b) => b['ref'] == 'דף ג');
      expect(oldOnly['lastSeenAt'], olderTs.toIso8601String());
    });

    test('פריט שחצה את גיל הארכיון נגזם', () {
      final ancient = DateTime(2020, 1, 1).toIso8601String();
      final merged = merge(
        {
          'bookmarks': [
            {...bookmark('עתיק', index: 2), 'lastSeenAt': ancient},
            bookmark('רגיל'),
          ],
        },
        {'bookmarks': const []},
      );

      final refs = (merged['bookmarks'] as List)
          .map((b) => (b as Map)['ref'])
          .toList();
      expect(refs, ['רגיל']);
    });

    test('ספר אישי וספר רשמי עם אותו id אינם מתמזגים', () {
      Map<String, dynamic> entry({required bool isUserBook}) => {
        ...bookmark('דף ב'),
        'book': {'id': 7, 'title': 'ספר', 'isUserBook': isUserBook},
      };
      final merged = merge(
        {
          'bookmarks': [entry(isUserBook: false)],
          'history': [entry(isUserBook: false)],
        },
        {
          'bookmarks': [entry(isUserBook: true)],
          'history': [entry(isUserBook: true)],
        },
      );

      expect(merged['bookmarks'] as List, hasLength(2));
      expect(merged['history'] as List, hasLength(2));
    });

    test('ספר ממסד מצורף אינו מתמזג עם רשמי או אישי בעל אותו id', () {
      Map<String, dynamic> entry(BookSource source) => {
        ...bookmark('דף ב'),
        'book': {
          'id': 7,
          'title': 'ספר',
          'source': source.wireKey,
          'isUserBook': source.isUser,
        },
      };
      final merged = merge(
        {
          'bookmarks': [entry(BookSource.official), entry(BookSource.user)],
        },
        {
          'bookmarks': [
            entry(BookSource.attached('a')),
            entry(BookSource.official),
          ],
        },
      );

      expect(merged['bookmarks'] as List, hasLength(3));
    });
  });

  group('מפתח הספר בארכיון (issue: סריקת באגים 8,9,10)', () {
    test('ספר PDF וספר טקסט עם אותו id אינם מתמזגים', () {
      Map<String, dynamic> entry(String type) => {
        ...bookmark('דף ב'),
        'book': {'id': 7, 'title': 'ספר', 'type': type},
      };
      final merged = merge(
        {
          'bookmarks': [entry('TextBook')],
          'history': [entry('TextBook')],
        },
        {
          'bookmarks': [entry('PdfBook')],
          'history': [entry('PdfBook')],
        },
      );

      expect(merged['bookmarks'] as List, hasLength(2));
      expect(merged['history'] as List, hasLength(2));
    });

    test('שני קובצי PDF ללא id ובכותרת זהה נשמרים לפי הנתיב', () {
      Map<String, dynamic> entry(String path) => {
        ...bookmark('דף ב'),
        'book': {'id': null, 'title': 'ספר', 'type': 'PdfBook', 'path': path},
      };
      final merged = merge(
        {
          'bookmarks': [entry('/books/first.pdf')],
          'history': [entry('/books/first.pdf')],
        },
        {
          'bookmarks': [entry('/books/second.pdf')],
          'history': [entry('/books/second.pdf')],
        },
      );

      expect(merged['bookmarks'] as List, hasLength(2));
      expect(merged['history'] as List, hasLength(2));
    });

    test('מהדורות שונות של אותו ספר אינן מתמזגות', () {
      Map<String, dynamic> entry(String? version) => {
        ...bookmark('דף ב'),
        'book': {
          'id': 7,
          'title': 'ספר',
          'type': 'TextBook',
          'versionTitle': version,
        },
      };
      final merged = merge(
        {
          'bookmarks': [entry(null)],
          'history': [entry(null)],
        },
        {
          'bookmarks': [entry('Warsaw 1861')],
          'history': [entry('Warsaw 1861')],
        },
      );

      expect(merged['bookmarks'] as List, hasLength(2));
      expect(merged['history'] as List, hasLength(2));
    });
  });

  group('הגדרות', () {
    test('החדש מנצח תמיד — ללא איחוד ערכים ישנים', () {
      final merged = merge(
        {
          'settings': {'key-a': 'old', 'key-old-only': 'x'},
        },
        {
          'settings': {'key-a': 'new'},
        },
      );
      expect(merged['settings'], {'key-a': 'new'});
    });

    test('אם חסר בחדש — נלקח מהישן', () {
      final merged = merge(
        {
          'settings': {'key-a': 'old'},
        },
        const {},
      );
      expect(merged['settings'], {'key-a': 'old'});
    });

    test('התאמות פר-ספר מאוחדות לפי שם קובץ, החדש מנצח', () {
      final merged = merge(
        {
          'perBookSettings': {'a.json': '{"fontSize":20.0}', 'b.json': '{}'},
        },
        {
          'perBookSettings': {'a.json': '{"fontSize":31.0}'},
        },
      );
      expect(merged['perBookSettings'], {
        'a.json': '{"fontSize":31.0}',
        'b.json': '{}',
      });
    });

    test('הדיווחים השמורים נלקחים מהחדש, ומהישן כשאין חדש', () {
      final merged = merge(
        {
          'reportQueues': {
            'error_reports_queue': {
              'pending': [
                {'id': 'old'},
              ],
              'sent': [],
            },
          },
        },
        {
          'reportQueues': {
            'error_reports_queue': {
              'pending': [
                {'id': 'new'},
              ],
              'sent': [],
            },
          },
        },
      );
      expect(
        merged['reportQueues']['error_reports_queue']['pending'],
        [
          {'id': 'new'},
        ],
      );

      final fromOlder = merge({
        'reportQueues': {
          'error_reports_queue': {
            'pending': [
              {'id': 'old'},
            ],
            'sent': [],
          },
        },
      }, const {});
      expect(
        fromOlder['reportQueues']['error_reports_queue']['pending'],
        [
          {'id': 'old'},
        ],
      );
    });

    test(
      'archive keeps current app reports outside the legacy queue field',
      () {
        final legacy = {'reportId': 'legacy'};
        final current = {
          'reportId': 'current',
          'schema': 2,
          'attachments': {'errorLog': 'exact payload'},
        };
        final original = <String, dynamic>{
          'version': '2.0',
          'reportQueues': {
            'app_reports_queue': {
              'pending': [legacy, current],
              'sent': [],
            },
          },
        };
        for (final result in [merge({}, original), merge(original, {})]) {
          expect(result['version'], '3.0');
          final queue = result['reportQueues']['app_reports_queue'];
          expect(queue['pending'], [legacy]);
          expect(queue['pendingV2'], [current]);
          final secondMerge = merge(result, {});
          expect(secondMerge['version'], '3.0');
          expect(secondMerge['reportQueues'], result['reportQueues']);
        }
        expect(original['reportQueues']['app_reports_queue']['pending'], [
          legacy,
          current,
        ]);
        final legacyOnly = merge(original, {
          'reportQueues': {
            'app_reports_queue': {
              'pending': [legacy],
              'sent': [current],
            },
          },
        });
        expect(legacyOnly['version'], '2.0');
        expect(legacyOnly['reportQueues']['app_reports_queue']['pending'], [
          legacy,
        ]);
        expect(merge({}, {})['version'], '2.0');
      },
    );

    test('user_books.db נלקח מהחדש, ומהישן כשאין חדש', () {
      final newer = 'sha256:${'b' * 64}';
      final older = 'sha256:${'a' * 64}';
      expect(
        merge({'userBooks': older}, {'userBooks': newer})['userBooks'],
        newer,
      );
      expect(merge({'userBooks': older}, const {})['userBooks'], older);
      expect(merge(const {}, const {}).containsKey('userBooks'), isFalse);
    });

    test('חתימת מקור ההגדרות נשמרת עם הסעיף שנבחר', () {
      expect(
        merge(
          const {},
          {
            'settings': {'key-a': 'new'},
            'settingsSource': 'box',
          },
        )['settingsSource'],
        'box',
      );
      expect(
        merge(
          {
            'settings': {'key-a': 'old'},
            'settingsSource': 'box',
          },
          const {},
        )['settingsSource'],
        'box',
      );
      expect(
        merge(
          {
            'settings': {'key-a': 'old'},
            'settingsSource': 'box',
          },
          {
            'settings': {'key-a': 'new'},
          },
        )['settingsSource'],
        isNull,
      );
    });
  });

  group('הערות אישיות', () {
    Map<String, dynamic> note(
      String id,
      String updatedAt, {
      String content = 'תוכן',
      String bookId = 'ספר',
    }) => {
      'id': id,
      'bookId': bookId,
      'content': content,
      'updatedAt': updatedAt,
    };

    test('איחוד לפי id — updatedAt המאוחר מנצח גם אם הוא בישן', () {
      final merged = merge(
        {
          'notes': [
            {
              'bookId': 'ספר',
              'notes': [
                note('1', '2025-05-01T00:00:00', content: 'גרסה מאוחרת'),
                note('2', '2025-01-01T00:00:00'),
              ],
            },
          ],
        },
        {
          'notes': [
            {
              'bookId': 'ספר',
              'notes': [
                note('1', '2025-02-01T00:00:00', content: 'גרסה מוקדמת'),
              ],
            },
          ],
        },
      );

      final books = (merged['notes'] as List).cast<Map>();
      expect(books, hasLength(1));
      final notes = (books.single['notes'] as List).cast<Map>();
      expect(notes, hasLength(2));
      final note1 = notes.firstWhere((n) => n['id'] == '1');
      expect(note1['content'], 'גרסה מאוחרת');
    });
  });

  group('שמור וזכור', () {
    test('מיזוג פר-ספר: החדש דורס ספר קיים, ספר ישן-בלבד נשמר', () {
      final merged = merge(
        {
          'shamorZachor': {
            'sz:progress_by_id': json.encode({
              'ברכות': {
                '2': {'learn': true, 'review1': true},
              },
              'שבת': {
                '2': {'learn': true},
              },
            }),
          },
        },
        {
          'shamorZachor': {
            'sz:progress_by_id': json.encode({
              // review1 בוטל בכוונה — מיזוג פר-דף היה מחזיר אותו
              'ברכות': {
                '2': {'learn': true},
              },
            }),
          },
        },
      );

      final progress = json.decode(
        (merged['shamorZachor'] as Map)['sz:progress_by_id'] as String,
      ) as Map<String, dynamic>;
      expect(progress.keys, containsAll(['ברכות', 'שבת']));
      expect(progress['ברכות']['2'], {'learn': true});
    });
  });

  test('ארכיון שומר snapshot קבוצות והיקף תואם בלי להחזיר חברות ישנה', () {
    final older = {
      'pluginGroups': [
        {
          'id': 'g',
          'name': 'לימוד',
          'pluginIds': ['a', 'b'],
        },
      ],
      'pluginGroupScope': ['a', 'b'],
    };
    final newer = {
      'pluginGroups': <Object>[],
      'pluginGroupScope': ['a'],
    };
    final merged = merge(older, newer);
    expect(merged['pluginGroups'], isEmpty);
    expect(merged['pluginGroupScope'], ['a']);
    expect(merge(older, {})['pluginGroups'], older['pluginGroups']);
    expect(merge({}, {}).containsKey('pluginGroups'), isFalse);
  });

  test('ארכיון שומר snapshot של קבוצות הכלים מהגיבוי החדש', () {
    final older = {
      'toolGroups': [
        {
          'id': 't',
          'name': 'עזרים',
          'section': 'tools',
          'pluginIds': ['builtin.calendar'],
        },
      ],
    };
    final newer = {'toolGroups': <Object>[]};
    expect(merge(older, newer)['toolGroups'], isEmpty);
    expect(merge(older, {})['toolGroups'], older['toolGroups']);
    expect(merge({}, {}).containsKey('toolGroups'), isFalse);
  });

  group('תוספים', () {
    Map<String, dynamic> plugin(String id, String version) => {
      'installation': {'plugin_id': id, 'version': version},
      'files': {'main.js': 'sha256:abc'},
    };

    test('איחוד לפי plugin_id — רשומת החדש מנצחת בשלמותה', () {
      final merged = merge(
        {
          'plugins': [plugin('a', '1.0'), plugin('b', '1.0')],
        },
        {
          'plugins': [plugin('a', '2.0')],
        },
      );

      final plugins = (merged['plugins'] as List).cast<Map>();
      expect(plugins, hasLength(2));
      final a = plugins.firstWhere(
        (p) => (p['installation'] as Map)['plugin_id'] == 'a',
      );
      expect((a['installation'] as Map)['version'], '2.0');
    });
  });

  group('workspaces + includes', () {
    test('currentWorkspace מהחדש; includes הוא איחוד דגלים', () {
      final merged = merge(
        {
          'includes': {'bookmarks': true, 'notes': false},
          'workspaces': [
            {'id': 'w1', 'name': 'ישן'},
          ],
          'currentWorkspace': 'w1',
        },
        {
          'includes': {'notes': true},
          'workspaces': [
            {'id': 'w2', 'name': 'חדש'},
          ],
          'currentWorkspace': 'w2',
        },
      );

      expect(merged['includes'], {'bookmarks': true, 'notes': true});
      expect((merged['workspaces'] as List), hasLength(2));
      expect(merged['currentWorkspace'], 'w2');
      expect(merged['origin'], 'archive');
    });

    test('הטאבים הפתוחים נלקחים מהחדש בשלמותם, בלי מיזוג רשימות', () {
      final merged = merge(
        {
          'openTabs': {
            'tabs': [
              {'title': 'ספר שנסגר'},
            ],
            'currentTab': 0,
          },
        },
        {
          'openTabs': {
            'tabs': [
              {'title': 'ספר פתוח'},
            ],
            'currentTab': 0,
          },
        },
      );

      final tabs = (merged['openTabs'] as Map)['tabs'] as List;
      expect(tabs, hasLength(1));
      expect((tabs.single as Map)['title'], 'ספר פתוח');
    });
  });
}
