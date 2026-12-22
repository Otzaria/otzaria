import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/models/plugin_toolbar_item.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';

void main() {
  group('PluginToolbarRegistry', () {
    late PluginToolbarRegistry registry;

    setUp(() => registry = PluginToolbarRegistry.forTesting());

    test('parses a button with defaults', () {
      registry.registerPayload('marker', {
        'id': 'mark',
        'title': 'Mark section',
        'icon': 'bookmark_24_regular',
        'param': {'mode': 'quick'},
      });

      final item = registry.getAll().single.$2;
      expect(item.type, 'button');
      expect(item.title, 'Mark section');
      expect(item.icon, 'bookmark_24_regular');
      expect(item.contexts, ['reader-text', 'reader-pdf']);
      expect(item.param, {'mode': 'quick'});
    });

    test('parses a menu with children inheriting contexts', () {
      registry.registerPayload('marker', {
        'id': 'menu',
        'type': 'menu',
        'title': 'Marker',
        'icon': 'highlight_24_regular',
        'contexts': ['reader-text'],
        'children': [
          {'id': 'add', 'title': 'Add'},
          {
            'id': 'clear',
            'title': 'Clear',
            'icon': 'eraser_24_regular',
            'onClickEvent': 'marker.clear',
          },
        ],
      });

      final item = registry.getAll().single.$2;
      expect(item.type, 'menu');
      expect(item.children, hasLength(2));
      expect(item.children.first.contexts, ['reader-text']);
      expect(item.children.last.onClickEvent, 'marker.clear');
    });

    test('parses a split item and rejects one without children', () {
      registry.registerPayload('marker', {
        'id': 'split',
        'type': 'split',
        'title': 'Open edition',
        'icon': 'book_24_regular',
        'children': [
          {'id': 'other', 'title': 'Other edition'},
        ],
      });

      final item = registry.getAll().single.$2;
      expect(item.type, 'split');
      expect(item.children.single.id, 'other');

      expect(
        () => registry.registerPayload('marker', {
          'id': 'lonely-split',
          'type': 'split',
          'title': 'No children',
          'icon': 'book_24_regular',
        }),
        throwsA(isA<PluginToolbarException>()),
      );
    });

    test('order תקין נשמר, ודורש placement overflow ופריט עליון', () {
      registry.registerPayload('marker', {
        'id': 'before-print',
        'title': 'Before print',
        'icon': 'bookmark_24_regular',
        'placement': 'overflow',
        'order': 55,
      });
      expect(registry.getAll().single.$2.order, 55);

      // ללא order — ברירת המחדל ממקמת אחרי כל הפריטים המובנים.
      registry.removeAll('marker');
      registry.registerPayload('marker', {
        'id': 'no-order',
        'title': 'No order',
        'icon': 'bookmark_24_regular',
        'placement': 'overflow',
      });
      expect(registry.getAll().single.$2.order, PluginToolbarItem.defaultOrder);

      for (final invalid in [
        {'placement': 'primary', 'order': 55}, // order בלי overflow
        {'placement': 'overflow', 'order': -1},
        {'placement': 'overflow', 'order': 10001},
        {'placement': 'overflow', 'order': 'first'},
      ]) {
        expect(
          () => registry.registerPayload('other', {
            'id': 'bad-order',
            'title': 'Bad',
            'icon': 'bookmark_24_regular',
            ...invalid,
          }),
          throwsA(isA<PluginToolbarException>()),
          reason: 'payload $invalid היה אמור להידחות',
        );
      }

      expect(
        () => registry.registerPayload('other', {
          'id': 'menu-with-child-order',
          'type': 'menu',
          'title': 'Menu',
          'icon': 'bookmark_24_regular',
          'placement': 'overflow',
          'children': [
            {'id': 'child', 'title': 'Child', 'order': 5},
          ],
        }),
        throwsA(isA<PluginToolbarException>()),
        reason: 'order על ילד היה אמור להידחות',
      );
    });

    test('requires an icon on a top-level item but not on children', () {
      expect(
        () => registry.registerPayload('marker', {
          'id': 'no-icon',
          'title': 'No icon',
        }),
        throwsA(
          isA<PluginToolbarException>().having(
            (error) => error.code,
            'code',
            'error.invalid_params',
          ),
        ),
      );

      registry.registerPayload('marker', {
        'id': 'menu',
        'type': 'menu',
        'title': 'Menu',
        'icon': 'apps_24_regular',
        'children': [
          {'id': 'child', 'title': 'Child'},
        ],
      });
      expect(registry.getAll().single.$2.children.single.icon, isNull);
    });

    test('rejects a menu without children and nested menus', () {
      expect(
        () => registry.registerPayload('marker', {
          'id': 'empty-menu',
          'type': 'menu',
          'title': 'Empty',
          'icon': 'apps_24_regular',
        }),
        throwsA(isA<PluginToolbarException>()),
      );
      expect(
        () => registry.registerPayload('marker', {
          'id': 'nested',
          'type': 'menu',
          'title': 'Nested',
          'icon': 'apps_24_regular',
          'children': [
            {
              'id': 'inner',
              'type': 'menu',
              'title': 'Inner',
              'children': [
                {'id': 'leaf', 'title': 'Leaf'},
              ],
            },
          ],
        }),
        throwsA(isA<PluginToolbarException>()),
      );
    });

    test('rejects duplicate child ids', () {
      expect(
        () => registry.registerPayload('marker', {
          'id': 'menu',
          'type': 'menu',
          'title': 'Menu',
          'icon': 'apps_24_regular',
          'children': [
            {'id': 'same', 'title': 'First'},
            {'id': 'same', 'title': 'Second'},
          ],
        }),
        throwsA(
          isA<PluginToolbarException>().having(
            (error) => error.code,
            'code',
            'error.invalid_params',
          ),
        ),
      );
    });

    test('rejects children on a plain button', () {
      expect(
        () => registry.registerPayload('marker', {
          'id': 'button',
          'title': 'Button',
          'icon': 'apps_24_regular',
          'children': [
            {'id': 'child', 'title': 'Child'},
          ],
        }),
        throwsA(isA<PluginToolbarException>()),
      );
    });

    test('rejects unsupported contexts and child context outside parent', () {
      expect(
        () => registry.registerPayload('marker', {
          'id': 'bad-context',
          'title': 'Bad',
          'icon': 'apps_24_regular',
          'contexts': ['reader-selection'],
        }),
        throwsA(
          isA<PluginToolbarException>().having(
            (error) => error.code,
            'code',
            'error.unsupported_context',
          ),
        ),
      );
      expect(
        () => registry.registerPayload('marker', {
          'id': 'menu',
          'type': 'menu',
          'title': 'Menu',
          'icon': 'apps_24_regular',
          'contexts': ['reader-text'],
          'children': [
            {
              'id': 'pdf-only',
              'title': 'PDF only',
              'contexts': ['reader-pdf'],
            },
          ],
        }),
        throwsA(
          isA<PluginToolbarException>().having(
            (error) => error.code,
            'code',
            'error.unsupported_context',
          ),
        ),
      );
    });

    test('allows at most two top-level items per plugin', () {
      const first = PluginToolbarItem(
        id: 'first',
        title: 'First',
        icon: 'apps_24_regular',
      );
      registry.register('marker', first);
      registry.register(
        'marker',
        const PluginToolbarItem(
          id: 'second',
          title: 'Second',
          icon: 'apps_24_regular',
        ),
      );

      expect(
        () => registry.register(
          'marker',
          const PluginToolbarItem(
            id: 'third',
            title: 'Third',
            icon: 'apps_24_regular',
          ),
        ),
        throwsA(isA<PluginToolbarException>()),
      );
      // רישום חוזר של id קיים מחליף ולא נחסם
      registry.register('marker', first);
      expect(registry.getAll(), hasLength(2));
    });

    test('updates an existing item without changing its id', () {
      registry.registerPayload('marker', {
        'id': 'mark',
        'title': 'Mark',
        'icon': 'bookmark_24_regular',
      });

      final updated = registry.update('marker', 'mark', {
        'title': 'Mark again',
      });

      expect(updated.id, 'mark');
      expect(updated.title, 'Mark again');
      expect(updated.icon, 'bookmark_24_regular');
      expect(registry.getAll(), hasLength(1));
    });

    test('update of a missing item throws not_found', () {
      expect(
        () => registry.update('marker', 'missing', {'title': 'X'}),
        throwsA(
          isA<PluginToolbarException>().having(
            (error) => error.code,
            'code',
            'error.not_found',
          ),
        ),
      );
    });

    test('keeps plugin ownership isolated', () {
      const item = PluginToolbarItem(
        id: 'same-id',
        title: 'Item',
        icon: 'apps_24_regular',
      );
      registry.register('first', item);
      registry.register('second', item);

      registry.removeAll('first');

      expect(registry.getAll().single.$1, 'second');
    });

    group('סדר יציב בסגירה ופתיחה של מופע (issue #4720)', () {
      const a = PluginToolbarItem(id: 'a', title: 'A', icon: 'apps_24_regular');
      const b = PluginToolbarItem(id: 'b', title: 'B', icon: 'apps_24_regular');
      List<String> order() => [
        for (final record in registry.getAll()) '${record.$1}/${record.$2.id}',
      ];

      test('פקד של מופע שנסגר ונפתח חוזר למקומו', () {
        registry.register('alpha', a, instanceId: 'tab-1');
        registry.register('beta', b, instanceId: 'tab-2');
        expect(order(), ['alpha/a', 'beta/b']);

        registry.removeInstance((pluginId: 'alpha', instanceId: 'tab-1'));
        expect(order(), ['beta/b']);
        registry.register('alpha', a, instanceId: 'tab-3');
        expect(order(), ['alpha/a', 'beta/b']);

        // פקד חדש נוסף בסוף בלי להזיז את הקיימים.
        registry.register('gamma', a, instanceId: 'tab-4');
        expect(order(), ['alpha/a', 'beta/b', 'gamma/a']);
      });

      test('המקום נשמר גם כשלא נבנה סרגל בין הסגירה לפתיחה', () {
        registry.register('alpha', a, instanceId: 'tab-1');
        registry.register('beta', b, instanceId: 'tab-2');
        registry.removeInstance((pluginId: 'alpha', instanceId: 'tab-1'));
        registry.register('alpha', a, instanceId: 'tab-3');

        expect(order(), ['alpha/a', 'beta/b']);
      });

      test('פקד דקלרטיבי שהוסר והוחזר חוזר למקומו', () {
        registry.replaceManagedItems('alpha', managedIds: {'a'}, items: [a]);
        registry.replaceManagedItems('beta', managedIds: {'b'}, items: [b]);
        registry.replaceManagedItems(
          'alpha',
          managedIds: {'a'},
          items: const [],
        );
        registry.replaceManagedItems('alpha', managedIds: {'a'}, items: [a]);

        expect(order(), ['alpha/a', 'beta/b']);
      });

      test('רישום שנדחה לא קובע מקום לפריט', () {
        registry.register('alpha', a, instanceId: 'one');
        registry.register('alpha', b, instanceId: 'one');
        expect(
          () => registry.register(
            'alpha',
            const PluginToolbarItem(
              id: 'rejected',
              title: 'Rejected',
              icon: 'apps_24_regular',
            ),
            instanceId: 'one',
          ),
          throwsA(isA<PluginToolbarException>()),
        );

        registry.register('beta', b, instanceId: 'two');
        registry.remove('alpha', 'a', instanceId: 'one');
        registry.remove('alpha', 'b', instanceId: 'one');
        registry.register(
          'alpha',
          const PluginToolbarItem(
            id: 'rejected',
            title: 'Accepted later',
            icon: 'apps_24_regular',
          ),
          instanceId: 'one',
        );

        expect(order(), ['beta/b', 'alpha/rejected']);
      });
    });

    test('מחליף ומסתיר קבוצת פקדים בהתראה אטומית אחת', () {
      const managedIds = {'default', 'editions'};
      registry.replaceManagedItems(
        'marker',
        managedIds: managedIds,
        items: const [
          PluginToolbarItem(
            id: 'default',
            title: 'Old default',
            icon: 'apps_24_regular',
          ),
          PluginToolbarItem(
            id: 'editions',
            title: 'Old editions',
            icon: 'apps_24_regular',
          ),
        ],
      );
      final snapshots = <List<String>>[];
      registry.addListener(() {
        snapshots.add([
          for (final record in registry.getAll()) record.$2.title,
        ]);
      });

      registry.replaceManagedItems(
        'marker',
        managedIds: managedIds,
        items: const [
          PluginToolbarItem(
            id: 'default',
            title: 'New default',
            icon: 'apps_24_regular',
          ),
          PluginToolbarItem(
            id: 'editions',
            title: 'New editions',
            icon: 'apps_24_regular',
          ),
        ],
      );

      expect(snapshots, [
        ['New default', 'New editions'],
      ]);

      registry.replaceManagedItems(
        'marker',
        managedIds: managedIds,
        items: const [],
      );
      expect(snapshots.last, isEmpty);
      expect(snapshots, hasLength(2));
    });

    group('newTab', () {
      test('נקרא יחד עם openPlugin ונשמר ב-toJson', () {
        registry.registerPayload('marker', {
          'id': 'open-new',
          'title': 'פתח',
          'icon': 'bookmark_24_regular',
          'openPlugin': true,
          'newTab': true,
        });

        final item = registry.getAll().single.$2;
        expect(item.newTab, isTrue);
        expect(item.toJson()['newTab'], isTrue);
      });

      test('ברירת המחדל היא false ואינו מופיע ב-toJson', () {
        registry.registerPayload('marker', {
          'id': 'plain',
          'title': 'פתח',
          'icon': 'bookmark_24_regular',
          'openPlugin': true,
        });

        final item = registry.getAll().single.$2;
        expect(item.newTab, isFalse);
        expect(item.toJson().containsKey('newTab'), isFalse);
      });

      test('בלי openPlugin נדחה', () {
        expect(
          () => registry.registerPayload('marker', {
            'id': 'bad',
            'title': 'פתח',
            'icon': 'bookmark_24_regular',
            'newTab': true,
          }),
          throwsA(isA<PluginToolbarException>()),
        );
      });

      test('ערך שאינו בוליאני נדחה', () {
        expect(
          () => registry.registerPayload('marker', {
            'id': 'bad',
            'title': 'פתח',
            'icon': 'bookmark_24_regular',
            'openPlugin': true,
            'newTab': 'yes',
          }),
          throwsA(isA<PluginToolbarException>()),
        );
      });
    });

    group('bookTypes', () {
      Map<String, dynamic> button(Object? bookTypes) => {
        'id': 'edit',
        'title': 'Edit',
        'icon': 'document_edit_24_regular',
        'bookTypes': ?bookTypes,
      };

      test('חסר = כל ספר, ואינו נכתב ב-toJson', () {
        final item = registry.registerPayload('word', button(null));
        expect(item.bookFilter.types, isEmpty);
        expect(item.toJson().containsKey('bookTypes'), isFalse);
        expect(item.bookFilter.allows(PluginFilterBook(type: 'text')), isTrue);
        expect(item.bookFilter.allows(null), isTrue);
      });

      test('מנורמל (רווחים ואותיות גדולות) ונשמר ב-toJson', () {
        final item = registry.registerPayload(
          'word',
          button([' DOCX', 'docm']),
        );
        expect(item.bookFilter.types, ['docx', 'docm']);
        expect(item.toJson()['bookTypes'], ['docx', 'docm']);
        expect(item.bookFilter.allows(PluginFilterBook(type: 'docx')), isTrue);
        expect(item.bookFilter.allows(PluginFilterBook(type: 'text')), isFalse);
        expect(item.bookFilter.allows(null), isFalse);
      });

      test('עדכון שומר את המסנן, ו-[] מבטל אותו', () {
        registry.registerPayload('word', button(['docx']));
        final retitled = registry.update('word', 'edit', {'title': 'Other'});
        expect(retitled.bookFilter.types, ['docx']);
        final cleared = registry.update('word', 'edit', {'bookTypes': []});
        expect(cleared.bookFilter.types, isEmpty);
        expect(
          cleared.bookFilter.allows(PluginFilterBook(type: 'pdf')),
          isTrue,
        );
      });

      test('ערך לא מוכר, כפול או לא-מחרוזת נדחה', () {
        for (final invalid in <Object>[
          ['word'],
          ['docx', 'DOCX'],
          [1],
          'docx',
          List.filled(PluginBookFilter.maxValues + 1, 'pdf'),
        ]) {
          expect(
            () => registry.registerPayload('word', button(invalid)),
            throwsA(isA<PluginToolbarException>()),
            reason: '$invalid',
          );
        }
      });

      test('על ילד נדחה — המסנן הוא של הפקד העליון', () {
        expect(
          () => registry.registerPayload('word', {
            'id': 'menu',
            'type': 'menu',
            'title': 'Menu',
            'icon': 'apps_24_regular',
            'children': [
              {
                'id': 'child',
                'title': 'Child',
                'bookTypes': ['pdf'],
              },
            ],
          }),
          throwsA(isA<PluginToolbarException>()),
        );
      });

      test('כל סוג ש-PluginBookIdentity.typeOf מחזיר מתקבל', () {
        expect(
          PluginBookIdentity.knownTypes,
          containsAll(['text', 'pdf', 'external', 'docx', 'docm']),
        );
        final item = registry.registerPayload(
          'word',
          button(PluginBookIdentity.knownTypes.toList()),
        );
        expect(
          item.bookFilter.types,
          hasLength(PluginBookIdentity.knownTypes.length),
        );
      });
    });

    test('bookUids ו-bookCategories נשמרים בעדכון ומתבטלים ברשימה ריקה', () {
      registry.registerPayload('word', {
        'id': 'edit',
        'title': 'Edit',
        'icon': 'document_edit_24_regular',
        'bookUids': ['id:5'],
        'bookCategories': ['תנ"ך, תורה'],
      });
      final retitled = registry.update('word', 'edit', {'title': 'New'});
      expect(retitled.bookFilter.toJson(), {
        'bookUids': ['id:5'],
        'bookCategories': ['/תנ"ך/תורה'],
      });
      final cleared = registry.update('word', 'edit', {
        'bookUids': <String>[],
        'bookCategories': <String>[],
      });
      expect(cleared.bookFilter.isEmpty, isTrue);
    });

    group('bookSources', () {
      Map<String, dynamic> button({Object? types, Object? sources}) => {
        'id': 'mine',
        'title': 'Mine',
        'icon': 'person_24_regular',
        'bookTypes': ?types,
        'bookSources': ?sources,
      };

      test('נשמר ב-toJson ומסנן לפי מקור', () {
        final item = registry.registerPayload(
          'notes',
          button(sources: ['User']),
        );
        expect(item.bookFilter.sources, ['user']);
        expect(item.toJson()['bookSources'], ['user']);
        expect(
          item.bookFilter.allows(PluginFilterBook(source: 'user')),
          isTrue,
        );
        expect(
          item.bookFilter.allows(PluginFilterBook(source: 'library')),
          isFalse,
        );
        expect(item.bookFilter.allows(null), isFalse);
      });

      test('מצטבר עם bookTypes (AND)', () {
        final item = registry.registerPayload(
          'notes',
          button(types: ['text'], sources: ['library']),
        );
        expect(
          item.bookFilter.allows(
            PluginFilterBook(type: 'text', source: 'library'),
          ),
          isTrue,
        );
        expect(
          item.bookFilter.allows(
            PluginFilterBook(type: 'text', source: 'user'),
          ),
          isFalse,
        );
        expect(
          item.bookFilter.allows(
            PluginFilterBook(type: 'pdf', source: 'library'),
          ),
          isFalse,
        );
      });

      test('ערך לא מוכר, כפול, או על ילד — נדחה', () {
        for (final invalid in <Object>[
          ['official'],
          ['user', 'user'],
          'user',
        ]) {
          expect(
            () => registry.registerPayload('notes', button(sources: invalid)),
            throwsA(isA<PluginToolbarException>()),
            reason: '$invalid',
          );
        }
        expect(
          () => registry.registerPayload('notes', {
            'id': 'menu',
            'type': 'menu',
            'title': 'Menu',
            'icon': 'apps_24_regular',
            'children': [
              {
                'id': 'child',
                'title': 'Child',
                'bookSources': ['user'],
              },
            ],
          }),
          throwsA(isA<PluginToolbarException>()),
        );
      });

      test('כל מקור ש-PluginBookIdentity.sourceOf מחזיר מוכר', () {
        expect(PluginBookIdentity.knownSources, {
          'library',
          'user',
          'attached',
          'external',
        });
      });
    });
  });
}
