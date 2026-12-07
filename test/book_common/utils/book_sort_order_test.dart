import 'package:otzaria/book_common/utils/commentators_menu.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';

void main() {
  const titles = ['לא ידוע א', 'מאוחר', 'מוקדם ב', 'לא ידוע ב', 'מוקדם א'];
  const years = {'מאוחר': 1800, 'מוקדם ב': 1204, 'מוקדם א': 1204};
  List<String> sorted(BookSortOrder order) => orderBooks(
    titles,
    order: order,
    titleOf: (title) => title,
    deathYearOf: (title) => years[title],
  );

  test('chronology is stable for equal years and unknown years', () {
    expect(sorted(BookSortOrder.chronological), [
      'מוקדם ב',
      'מוקדם א',
      'מאוחר',
      'לא ידוע א',
      'לא ידוע ב',
    ]);
    expect(titles.first, 'לא ידוע א');
  });
  test('catalog order is unchanged and alphabetical order is explicit', () {
    expect(sorted(BookSortOrder.catalog), titles);
    expect(sorted(BookSortOrder.alphabetical), [...titles]..sort());
    expect(BookSortOrder.fromName('newer-unknown-mode'), BookSortOrder.catalog);
  });

  test('chronology overrides base position and preserves note anchors', () {
    final groups = buildCommentatorGroups(
      {
        'ראשונים': ['מוקדם ב', 'מאוחר', 'מוקדם א', 'לא ידוע'],
        'אחרונים': ['הערות על מוקדם ב', 'אחרון'],
      },
      ['מוקדם ב', 'מאוחר', 'מוקדם א', 'לא ידוע', 'הערות על מוקדם ב', 'אחרון'],
      baseCommentators: ['מאוחר'],
      deathYears: {...years, 'אחרון': 1700},
    );
    final rishonim = groups.singleWhere((group) => group.title == 'ראשונים');
    expect(rishonim.commentators.first, 'מאוחר');
    final ordered = orderCommentatorGroups(groups, BookSortOrder.chronological);
    expect(
      ordered.singleWhere((group) => group.title == 'ראשונים').commentators,
      ['מוקדם ב', 'הערות על מוקדם ב', 'מוקדם א', 'מאוחר', 'לא ידוע'],
    );
    expect(
      ordered.singleWhere((group) => group.title == 'אחרונים').commentators,
      ['אחרון'],
    );
    expect(rishonim.commentators.first, 'מאוחר');
    expect(orderCommentatorGroups(groups, BookSortOrder.catalog), same(groups));
  });

  test(
    'paragraph menu orders only available choices without rewriting selection',
    () {
      final groups = buildCommentatorGroups(
        {
          'ראשונים': ['מאוחר', 'מוקדם א', 'מוקדם ב'],
        },
        ['מאוחר', 'מוקדם א', 'מוקדם ב'],
        deathYears: years,
      );
      var selected = ['בחירה מפסקה אחרת'];
      final entries = buildCommentatorsContextMenuChildren(
        getActiveCommentators: () => selected,
        availableCommentators: ['מאוחר', 'מוקדם ב'],
        commentatorGroups: groups,
        sortOrder: BookSortOrder.chronological,
        onCommentatorsChanged: (value, {required isAdding}) => selected = value,
      );
      expect(
        entries
            .where((entry) => years.containsKey(entry.label))
            .map((entry) => entry.label),
        ['מוקדם ב', 'מאוחר'],
      );
      expect(selected, ['בחירה מפסקה אחרת']);
      entries.firstWhere((entry) => entry.label == 'מוקדם ב').onTap!();
      expect(selected, ['בחירה מפסקה אחרת', 'מוקדם ב']);
    },
  );

  test('an orphan note remains visible in its era and unknown order', () {
    final groups = buildCommentatorGroups(
      {
        'אחרונים': ['הערות על חסר', 'ידוע', 'לא ידוע'],
      },
      ['הערות על חסר', 'ידוע', 'לא ידוע'],
      deathYears: {'ידוע': 1600},
    );
    final ordered = orderCommentatorGroups(groups, BookSortOrder.chronological);
    final acharonim = ordered.singleWhere((group) => group.title == 'אחרונים');
    expect(acharonim.commentators, ['ידוע', 'הערות על חסר', 'לא ידוע']);
  });
}
