import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/settings/services/backup/backup_import_merge.dart';
import 'package:otzaria/settings/services/backup/backup_merge.dart';
import 'package:otzaria/tools/shamor_zachor/services/pdf_tracking_identity.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/workspaces/workspace.dart';

void main() {
  Bookmark bookmark({
    String ref = 'בראשית א',
    int index = 0,
    String title = 'ספר א',
    String? label,
    bool isSearch = false,
    String? workspaceId,
    String? workspaceName,
  }) => Bookmark.fromJson({
    'ref': ref,
    'index': index,
    'isSearch': isSearch,
    'label': label,
    'workspaceId': ?workspaceId,
    'workspaceName': ?workspaceName,
    'book': {'title': title, 'type': 'TextBook'},
  });

  group('סימניות', () {
    test('סימניה זהה אינה מוכפלת, וחדשה מתווספת בסוף', () {
      final local = [
        bookmark(ref: 'בראשית א'),
        bookmark(ref: 'בראשית ב', index: 1),
      ];
      final incoming = [
        bookmark(ref: 'בראשית ב', index: 1),
        bookmark(ref: 'שמות א', title: 'ספר ב'),
      ];

      final result = BackupImportMerge.mergeBookmarks(local, incoming);

      expect(result.added, 1);
      expect(result.merged.length, 3);
      expect(result.merged.last.ref, 'שמות א');
    });

    test('תיאור שנערך מקומית אינו יוצר כפילות ואינו נדרס', () {
      final local = [bookmark(label: 'התיאור שלי')];
      final incoming = [bookmark(label: 'תיאור אחר')];

      final result = BackupImportMerge.mergeBookmarks(local, incoming);

      expect(result.added, 0);
      expect(result.merged.single.label, 'התיאור שלי');
    });

    test('אותו מיקום בספרים שונים אינו נחשב כפול', () {
      final result = BackupImportMerge.mergeBookmarks(
        [bookmark(title: 'ספר א')],
        [bookmark(title: 'ספר ב')],
      );

      expect(result.added, 1);
    });

    test(
      'סימניה שנבדלת רק ב-ref אינה מתווספת (issue: סריקת באגים 8,9,10)',
      () {
        final result = BackupImportMerge.mergeBookmarks(
          [bookmark(ref: 'בראשית א')],
          [bookmark(ref: 'בראשית א, א')],
        );

        expect(result.added, 0);
        expect(result.merged.single.ref, 'בראשית א');
      },
    );
  });

  group('היסטוריה', () {
    test('המיובאות מפנות את הרשומות המקומיות הישנות בתקרה', () {
      final local = List.generate(
        BackupImportMerge.maxHistory,
        (i) => bookmark(ref: 'מקומי $i', title: 'מקומי $i'),
      );
      final incoming = [bookmark(ref: 'מיובא', title: 'מיובא')];

      final result = BackupImportMerge.mergeHistory(local, incoming);

      expect(result.added, 1);
      expect(result.merged.length, BackupImportMerge.maxHistory);
      expect(result.merged.first.ref, 'מקומי 0');
      expect(result.merged.last.ref, 'מיובא');
      expect(result.merged.any((item) => item.ref == 'מקומי 199'), isFalse);
    });

    test('התקרה נספרת לכל שולחן בנפרד', () {
      final local = [
        for (var i = 0; i < BackupImportMerge.maxHistory; i++)
          bookmark(ref: 'א$i', title: 'א$i', workspaceId: 'a'),
        bookmark(ref: 'ב', title: 'ב', workspaceId: 'b'),
      ];
      final incoming = [
        bookmark(ref: 'מיובא', title: 'מיובא', workspaceId: 'a'),
        bookmark(ref: 'מיובא ב', title: 'מיובא ב', workspaceId: 'b'),
      ];

      final result = BackupImportMerge.mergeHistory(local, incoming);

      expect(result.added, 2);
      expect(result.merged.where((b) => b.workspaceId == 'a'), hasLength(200));
      expect(result.merged.where((b) => b.workspaceId == 'b'), hasLength(2));
      expect(result.merged.any((b) => b.ref == 'א199'), isFalse);
      expect(result.merged.any((b) => b.ref == 'ב'), isTrue);
    });

    test('ייבוא לפי שם שולחן ישן משמר רשומות בשם אחר ובמזהה זהה לשם', () {
      final local = [
        for (var i = 0; i < BackupImportMerge.maxHistory; i++)
          bookmark(title: 'א$i', workspaceName: 'א'),
        bookmark(title: 'ב', workspaceName: 'ב'),
        bookmark(title: 'מזהה א', workspaceId: 'א'),
      ];
      final result = BackupImportMerge.mergeHistory(local, [
        bookmark(title: 'מיובא', workspaceName: 'א'),
      ]);

      expect(
        result.merged.where((b) => b.workspaceName == 'א'),
        hasLength(200),
      );
      expect(
        result.merged.map((b) => b.book.title),
        containsAll(['ב', 'מזהה א']),
      );
      expect(result.merged.any((b) => b.book.title == 'א199'), isFalse);
      expect(result.added, 1);
    });

    test('סימניית חיפוש מזוהה לפי טקסט החיפוש', () {
      final result = BackupImportMerge.mergeHistory(
        [bookmark(ref: 'רש"י', isSearch: true)],
        [
          bookmark(ref: 'רש"י', isSearch: true),
          bookmark(ref: 'רמב"ן', isSearch: true),
        ],
      );

      expect(result.added, 1);
    });

    test(
      'רשומה אחת לכל ספר — המקומית מנצחת (issue: סריקת באגים 8,9,10)',
      () {
        final result = BackupImportMerge.mergeHistory(
          [bookmark(ref: 'בראשית א', index: 0)],
          [bookmark(ref: 'בראשית ה', index: 40)],
        );

        expect(result.added, 0);
        expect(result.merged.single.ref, 'בראשית א');
      },
    );

    test('מתחת לתקרה — המיובאות נוספות', () {
      final result = BackupImportMerge.mergeHistory(
        [bookmark(ref: 'מקומי', title: 'מקומי')],
        [bookmark(ref: 'מיובא', title: 'מיובא')],
      );

      expect(result.added, 1);
      expect(result.merged.length, 2);
    });
  });

  group('שמור וזכור', () {
    String progress(Map<String, Object> books) => json.encode(books);

    test('ספר חדש נוסף, וההתקדמות המקומית מנצחת', () {
      final result = BackupImportMerge.mergeShamorZachor(
        {
          'sz:progress_by_id': progress({
            '1': {'pages': 5},
          }),
        },
        {
          'sz:progress_by_id': progress({
            '1': {'pages': 2},
            '2': {'pages': 7},
          }),
        },
      );

      expect(result.addedBooks, 1);
      final merged =
          json.decode(result.toWrite['sz:progress_by_id'] as String) as Map;
      expect((merged['1'] as Map)['pages'], 5);
      expect((merged['2'] as Map)['pages'], 7);
    });

    test('אין ספר חדש — אין כתיבה כלל', () {
      final local = {
        'sz:progress_by_id': progress({
          '1': {'pages': 5},
        }),
      };
      final result = BackupImportMerge.mergeShamorZachor(local, {
        'sz:progress_by_id': progress({
          '1': {'pages': 2},
        }),
      });

      expect(result.addedBooks, 0);
      expect(result.toWrite, isEmpty);
    });

    test('ספרים במעקב מאוחדים', () {
      final result = BackupImportMerge.mergeShamorZachor(
        {
          'sz:tracked_books': json.encode([1, 2]),
        },
        {
          'sz:tracked_books': json.encode([2, 3]),
        },
      );

      expect(
        json.decode(result.toWrite['sz:tracked_books'] as String),
        [1, 2, 3],
      );
    });

    test('מיזוג שומר על עמודות ותאריכים מקומיים של ספרים רשמיים', () {
      final result = BackupImportMerge.mergeShamorZachor(
        {
          'sz:completion_dates_by_id': json.encode({'1': 'מקומי'}),
        },
        {
          'sz:completion_dates_by_id': json.encode({
            '1': 'מגיבוי',
            '2': 'מגיבוי',
          }),
        },
      );
      expect(result.toWrite, isEmpty);
    });

    test('הסרת PDF גוברת על עותק ישן במיזוג גיבויים', () {
      const identity = 'ext:hb:145';
      final key = PdfTrackingIdentity.keyOf(identity);
      final book = {'identity': identity, 'key': key};
      final old = {
        'sz:tracked_pdf_books': json.encode([book]),
        'sz:progress_by_id': json.encode({
          '$key': {
            '0': {'learn': true},
          },
        }),
        'sz:last_touched:$key': 0,
      };
      final current = {
        'sz:tracked_pdf_books': json.encode([
          {...book, 'deleted': true},
        ]),
        'sz:progress_by_id': '{}',
      };
      final result = BackupImportMerge.mergeShamorZachor(current, old);
      expect(result.toWrite, isEmpty);
      final merged =
          BackupMerge.merge(
                {'shamorZachor': old},
                {'shamorZachor': current},
                olderTimestamp: DateTime(2026, 1, 1),
                newerTimestamp: DateTime(2026, 2, 1),
                now: DateTime(2026, 2, 2),
              )['shamorZachor']
              as Map;
      expect(json.decode(merged['sz:progress_by_id'] as String), isEmpty);
      expect(merged, isNot(contains('sz:last_touched:$key')));
    });

    test('כל נתוני PDF נלקחים מאותו מקור, כולל היעדר התקדמות', () {
      const identity = 'ext:hb:145';
      final key = PdfTrackingIdentity.keyOf(identity);
      final rows = json.encode([
        {'identity': identity, 'key': key},
      ]);
      final local = {'sz:tracked_pdf_books': rows, 'sz:progress_by_id': '{}'};
      final incoming = {
        'sz:tracked_pdf_books': rows,
        'sz:progress_by_id': json.encode({
          '$key': {
            '0': {'learn': true},
          },
        }),
        'sz:completion_dates_by_id': json.encode({'$key': '2026-01-01'}),
        'sz:last_touched:$key': 0,
      };
      expect(
        BackupImportMerge.mergeShamorZachor(local, incoming).toWrite,
        isEmpty,
      );
    });

    test('מפתח אחר נכתב רק אם אינו קיים מקומית', () {
      final result = BackupImportMerge.mergeShamorZachor(
        {'sz:sidebar_visible': false},
        {'sz:sidebar_visible': true, 'sz:other': 'x'},
      );

      expect(result.toWrite.containsKey('sz:sidebar_visible'), isFalse);
      expect(result.toWrite['sz:other'], 'x');
    });
  });

  group('שולחנות עבודה', () {
    Workspace workspace(String id, String name) =>
        Workspace(id: id, name: name, tabs: const []);

    test('שולחן שכבר יובא (אותו מזהה) מדולג — ייבוא חוזר אינו מכפיל', () {
      final toAdd = BackupImportMerge.workspacesToAdd(
        [workspace('a', 'לימוד')],
        [workspace('a', 'לימוד'), workspace('b', 'חברותא')],
      );

      expect(toAdd.length, 1);
      expect(toAdd.single.id, 'b');
    });

    test('שם תפוס מקבל סיומת, והמזהה נשמר', () {
      final toAdd = BackupImportMerge.workspacesToAdd(
        [workspace('a', 'לימוד')],
        [workspace('b', 'לימוד')],
      );

      expect(toAdd.single.id, 'b');
      expect(toAdd.single.name, 'לימוד (ממכשיר אחר)');
    });

    test('שני שולחנות מיובאים באותו שם מקבלים שמות נבדלים', () {
      final toAdd = BackupImportMerge.workspacesToAdd(
        [workspace('a', 'לימוד')],
        [workspace('b', 'לימוד'), workspace('c', 'לימוד')],
      );

      expect(toAdd.map((w) => w.name), [
        'לימוד (ממכשיר אחר)',
        'לימוד (ממכשיר אחר 2)',
      ]);
    });

    test('שולחן מקובע נשאר מקובע, וצד החלונית הפעילה נשמר', () {
      final pinned = Workspace(
        id: 'b',
        name: 'לימוד',
        tabs: const [],
        activePane: kLeftPaneSide,
        isPinned: true,
      );

      final toAdd = BackupImportMerge.workspacesToAdd(
        [workspace('a', 'לימוד')],
        [pinned],
      );

      expect(toAdd.single.isPinned, isTrue);
      expect(toAdd.single.activePane, kLeftPaneSide);
      expect(toAdd.single.name, 'לימוד (ממכשיר אחר)');
    });
  });
}
