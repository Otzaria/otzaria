import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_context_menu_item.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_condition_evaluator.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

void main() {
  group('ContextMenuRegistry', () {
    late ContextMenuRegistry registry;

    setUp(() => registry = ContextMenuRegistry.forTesting());

    test('parses nested items and a color row', () {
      registry.registerPayload('marker', {
        'id': 'marker-menu',
        'type': 'submenu',
        'title': 'Marker',
        'children': [
          {
            'id': 'marker-colors',
            'type': 'color-row',
            'title': 'Color',
            'onColorClickEvent': 'marker.colorSelected',
            'colors': [
              {
                'id': 'yellow',
                'color': '#FFEB3B',
                'label': 'Yellow',
                'selected': true,
              },
              {'id': 'blue', 'color': '#2196F380', 'label': 'Blue'},
              {
                'id': 'remove',
                'color': '#00000000',
                'label': 'Remove',
                'icon': 'eraser_24_regular',
              },
            ],
          },
        ],
      });

      final item = registry.getAll().single.$2;
      expect(item.type, 'submenu');
      expect(item.children.single.type, 'color-row');
      expect(item.children.single.colors, hasLength(3));
      expect(item.children.single.colors.first.selected, isTrue);
      expect(item.children.single.colors.last.icon, 'eraser_24_regular');
      expect(item.children.single.onColorClickEvent, 'marker.colorSelected');
    });

    test('מקבל את ההקשר reader-highlight (לחיצה על הדגשה ללא בחירה)', () {
      registry.registerPayload('marker', {
        'id': 'marker-remove-highlight',
        'title': 'הסר סימון',
        'contexts': ['reader-highlight'],
      });

      final item = registry.getAll().single.$2;
      expect(item.contexts, ['reader-highlight']);
    });

    test('מקבל reader-book ומוריש אותו לפריטי משנה ללא שינוי ברירת המחדל', () {
      final item = registry.registerPayload('corrections', {
        'id': 'book-menu',
        'title': 'פעולות בספר',
        'type': 'submenu',
        'contexts': ['reader-book'],
        'children': [
          {'id': 'correct-book', 'title': 'העבר את הספר לתיקון'},
        ],
      });
      expect(item.contexts, ['reader-book']);
      expect(item.children.single.contexts, ['reader-book']);
      final legacy = registry.registerPayload('legacy', {
        'id': 'selection',
        'title': 'פעולה על סימון',
      });
      expect(legacy.contexts, [
        'reader-selection',
        'reader-page-shape-selection',
      ]);
    });

    test('מקבל library-book רק כשהוא נבחר במפורש (issue #4466)', () {
      final item = registry.registerPayload('plan', {
        'id': 'add-to-plan',
        'title': 'הוסף לתוכנית הלימוד',
        'contexts': ['library-book'],
      });
      expect(item.contexts, ['library-book']);
      final legacy = registry.registerPayload('legacy', {
        'id': 'selection',
        'title': 'פעולה על סימון',
      });
      expect(legacy.contexts, isNot(contains('library-book')));
      expect(
        () => registry.registerPayload('plan', {
          'id': 'category',
          'title': 'קטגוריה',
          'contexts': ['library-category'],
        }),
        throwsA(isA<PluginContextMenuException>()),
      );
    });

    test('מקבל את הקשרי המפרש רק כשהם נבחרים במפורש', () {
      final item = registry.registerPayload('lookup', {
        'id': 'commentary',
        'title': 'חפש במאגר',
        'type': 'submenu',
        'contexts': ['reader-commentary', 'reader-commentary-selection'],
        'children': [
          {
            'id': 'search',
            'title': 'חפש',
            'contexts': ['reader-commentary-selection'],
          },
          {'id': 'locate', 'title': 'אתר'},
        ],
      });
      expect(item.contexts, [
        'reader-commentary',
        'reader-commentary-selection',
      ]);
      expect(item.children.first.contexts, ['reader-commentary-selection']);
      expect(item.children.last.contexts, [
        'reader-commentary',
        'reader-commentary-selection',
      ]);
      final legacy = registry.registerPayload('legacy', {
        'id': 'selection',
        'title': 'פעולה על סימון',
      });
      expect(legacy.contexts, isNot(contains('reader-commentary-selection')));
    });

    test('מקבל את הקשרי ה-PDF', () {
      final item = registry.registerPayload('lookup', {
        'id': 'pdf',
        'title': 'חפש במאגר',
        'contexts': ['reader-pdf', 'reader-pdf-selection'],
      });
      expect(item.contexts, ['reader-pdf', 'reader-pdf-selection']);
    });

    group('action — פעולת host דקלרטיבית', () {
      Map<String, dynamic> actionItem({
        Map<String, dynamic> extra = const {},
      }) => {
        'id': 'save-book',
        'title': 'שמור לרשימה',
        'action': {
          'type': 'storage.set',
          'args': {
            'key': 'savedBooks',
            'value': {r'$selection': 'id'},
          },
        },
        ...extra,
      };

      test('פריט עם action תקין נרשם ונשמר ב-toJson', () {
        registry.registerPayload('marker', actionItem());

        final item = registry.getAll().single.$2;
        expect(item.action, actionItem()['action']);
        expect(item.toJson()['action'], actionItem()['action']);
      });

      test('action מותר גם על ילד של submenu', () {
        registry.registerPayload('marker', {
          'id': 'menu',
          'type': 'submenu',
          'title': 'רשימות',
          'children': [actionItem()],
        });

        expect(
          registry.getAll().single.$2.children.single.action,
          actionItem()['action'],
        );
      });

      test('action על submenu עצמו נדחה', () {
        expect(
          () => registry.registerPayload('marker', {
            'id': 'menu',
            'type': 'submenu',
            'title': 'רשימות',
            'children': [
              {'id': 'child', 'title': 'ילד'},
            ],
            'action': actionItem()['action'],
          }),
          throwsA(isA<PluginContextMenuException>()),
        );
      });

      test('שילוב action עם onClickEvent או openPlugin נדחה', () {
        expect(
          () => registry.registerPayload(
            'marker',
            actionItem(extra: {'onClickEvent': 'my.event'}),
          ),
          throwsA(isA<PluginContextMenuException>()),
        );
        expect(
          () => registry.registerPayload(
            'marker',
            actionItem(extra: {'openPlugin': true}),
          ),
          throwsA(isA<PluginContextMenuException>()),
        );
      });

      test('תבנית פגומה נדחית ברישום', () {
        expect(
          () => registry.registerPayload('marker', {
            'id': 'bad',
            'title': 'פגום',
            'action': {
              'type': 'storage.get',
              'args': {'key': 'k'},
            },
          }),
          throwsA(isA<PluginContextMenuException>()),
        );
      });

      test(r'localService.post עם $storage נרשם; $book אינו זמין כאן', () {
        registry.registerPayload('marker', {
          'id': 'search',
          'title': 'חיפוש בשירות',
          'action': {
            'type': 'localService.post',
            'args': {
              'port': {r'$storage': 'servicePort'},
              'path': '/text/search',
              'body': {
                'text': {r'$selection': 'selectedText'},
              },
            },
          },
        });
        expect(
          registry.findItem('marker', 'search')?.action,
          containsPair('type', 'localService.post'),
        );

        expect(
          () => registry.registerPayload('marker', {
            'id': 'book',
            'title': 'ספר',
            'action': {
              'type': 'localService.post',
              'args': {
                'port': 39700,
                'path': '/x',
                'body': {
                  'id': {r'$book': 'id'},
                },
              },
            },
          }),
          throwsA(isA<PluginContextMenuException>()),
        );
      });
    });

    test('updates an existing item without changing its id', () {
      registry.registerPayload('marker', {
        'id': 'marker-colors',
        'type': 'color-row',
        'title': 'Color',
        'colors': [
          {'id': 'yellow', 'color': '#FFEB3B', 'label': 'Yellow'},
        ],
      });

      final updated = registry.update('marker', 'marker-colors', {
        'title': 'Choose color',
        'colors': [
          {'id': 'green', 'color': '#4CAF50', 'label': 'Green'},
        ],
      });

      expect(updated.id, 'marker-colors');
      expect(updated.title, 'Choose color');
      expect(updated.colors.single.id, 'green');
      expect(registry.getAll(), hasLength(1));
    });

    test('findItem מוצא פריט עליון ופריט בתת-תפריט', () {
      registry.registerPayload('marker', {
        'id': 'menu',
        'type': 'submenu',
        'title': 'Menu',
        'children': [
          {'id': 'child-action', 'title': 'Child'},
        ],
      });
      registry.registerPayload('marker', {'id': 'top-action', 'title': 'Top'});

      expect(registry.findItem('marker', 'top-action')?.label, 'Top');
      expect(registry.findItem('marker', 'child-action')?.label, 'Child');
      expect(registry.findItem('marker', 'missing'), isNull);
      expect(registry.findItem('other', 'top-action'), isNull);
    });

    test('findItem מוצא גם פריט בעומק שני', () {
      registry.registerPayload('marker', {
        'id': 'root',
        'type': 'submenu',
        'title': 'Root',
        'children': [
          {
            'id': 'nested',
            'type': 'submenu',
            'title': 'Nested',
            'children': [
              {'id': 'target', 'title': 'Target'},
            ],
          },
        ],
      });

      expect(registry.findItem('marker', 'target')?.label, 'Target');
      expect(registry.isItemVisible('marker', 'target'), isTrue);
    });

    test('keeps plugin ownership isolated', () {
      const item = PluginContextMenuItem(id: 'same-id', label: 'Item');
      registry.register('first', item);
      registry.register('second', item);

      registry.removeAll('first');

      expect(registry.getAll().single.$1, 'second');
    });

    test('allows at most two top-level items per plugin', () {
      registry.register(
        'marker',
        const PluginContextMenuItem(id: 'first', label: 'First'),
      );
      registry.register(
        'marker',
        const PluginContextMenuItem(id: 'second', label: 'Second'),
      );

      expect(
        () => registry.register(
          'marker',
          const PluginContextMenuItem(id: 'third', label: 'Third'),
        ),
        throwsA(
          isA<PluginContextMenuException>().having(
            (error) => error.code,
            'code',
            'error.invalid_params',
          ),
        ),
      );
      expect(registry.getAll(), hasLength(2));
    });

    test('can replace an existing item when the two-item limit is full', () {
      registry.register(
        'marker',
        const PluginContextMenuItem(id: 'first', label: 'First'),
      );
      registry.register(
        'marker',
        const PluginContextMenuItem(id: 'second', label: 'Second'),
      );

      registry.register(
        'marker',
        const PluginContextMenuItem(id: 'first', label: 'Updated'),
      );

      expect(registry.getAll(), hasLength(2));
      expect(registry.getAll().first.$2.label, 'Updated');
    });

    test('rejects invalid colors and unsupported contexts', () {
      expect(
        () => registry.registerPayload('marker', {
          'id': 'colors',
          'type': 'color-row',
          'title': 'Color',
          'colors': [
            {'id': 'bad', 'color': 'red', 'label': 'Bad'},
          ],
        }),
        throwsA(
          isA<PluginContextMenuException>().having(
            (error) => error.code,
            'code',
            'error.invalid_params',
          ),
        ),
      );
      expect(
        () => registry.registerPayload('marker', {
          'id': 'item',
          'title': 'Item',
          'contexts': ['library'],
        }),
        throwsA(
          isA<PluginContextMenuException>().having(
            (error) => error.code,
            'code',
            'error.unsupported_context',
          ),
        ),
      );
    });

    test('accepts the dedicated page-shape selection context', () {
      registry.registerPayload('marker', {
        'id': 'page-shape-colors',
        'type': 'color-row',
        'title': 'Colors',
        'contexts': ['reader-page-shape-selection'],
        'colors': [
          {'id': 'yellow', 'color': '#FFEB3B', 'label': 'Yellow'},
        ],
      });

      expect(registry.getAll().single.$2.contexts, [
        'reader-page-shape-selection',
      ]);
    });

    test('accepts multiple contexts and makes children inherit them', () {
      registry.registerPayload('marker', {
        'id': 'marker-menu',
        'type': 'submenu',
        'title': 'Marker',
        'contexts': ['reader-selection', 'reader-page-shape-selection'],
        'children': [
          {'id': 'inherited', 'title': 'Inherited'},
          {
            'id': 'page-only',
            'title': 'Page only',
            'contexts': ['reader-page-shape-selection'],
          },
        ],
      });

      final item = registry.getAll().single.$2;
      expect(item.contexts, hasLength(2));
      expect(item.children.first.contexts, item.contexts);
      expect(item.children.last.contexts, ['reader-page-shape-selection']);
    });

    test('rejects empty or duplicate contexts', () {
      for (final contexts in [
        <String>[],
        ['reader-selection', 'reader-selection'],
      ]) {
        expect(
          () => registry.registerPayload('marker', {
            'id': 'invalid-contexts',
            'title': 'Invalid',
            'contexts': contexts,
          }),
          throwsA(isA<PluginContextMenuException>()),
        );
      }
    });

    test('rejects a child context outside its parent contexts', () {
      expect(
        () => registry.registerPayload('marker', {
          'id': 'menu',
          'type': 'submenu',
          'title': 'Menu',
          'contexts': ['reader-selection'],
          'children': [
            {
              'id': 'page-only',
              'title': 'Page only',
              'contexts': ['reader-page-shape-selection'],
            },
          ],
        }),
        throwsA(
          isA<PluginContextMenuException>().having(
            (error) => error.code,
            'code',
            'error.unsupported_context',
          ),
        ),
      );
    });

    test('parses showWhen.selectionContainsAny', () {
      final item = registry.registerPayload('dict', {
        'id': 'lookup',
        'title': 'Lookup',
        'showWhen': {
          'selectionContainsAny': ['רש"י', 'תוספות'],
        },
      });

      expect(item.showWhenContainsAny, ['רש"י', 'תוספות']);
      expect(item.isVisibleForSelection('דברי רש"י כאן'), isTrue);
      expect(item.isVisibleForSelection('טקסט אחר'), isFalse);
      expect(item.toJson()['showWhen'], {
        'selectionContainsAny': ['רש"י', 'תוספות'],
      });
    });

    test('rejects invalid showWhen payloads', () {
      Matcher throwsInvalidParams() => throwsA(
        isA<PluginContextMenuException>().having(
          (error) => error.code,
          'code',
          'error.invalid_params',
        ),
      );

      expect(
        () => registry.registerPayload('dict', {
          'id': 'bad1',
          'title': 'Bad',
          'showWhen': 'not-a-map',
        }),
        throwsInvalidParams(),
      );
      expect(
        () => registry.registerPayload('dict', {
          'id': 'bad2',
          'title': 'Bad',
          'showWhen': {'selectionContainsAny': []},
        }),
        throwsInvalidParams(),
      );
      expect(
        () => registry.registerPayload('dict', {
          'id': 'bad3',
          'title': 'Bad',
          'showWhen': {'selectionContainsAny': List.filled(51, 'מ')},
        }),
        throwsInvalidParams(),
      );
    });

    group('separatorBefore', () {
      Matcher throwsInvalidParams() => throwsA(
        isA<PluginContextMenuException>().having(
          (error) => error.code,
          'code',
          'error.invalid_params',
        ),
      );

      test('defaults to true and survives toJson only when false', () {
        registry.registerPayload('a', {'id': 'one', 'title': 'One'});
        registry.registerPayload('b', {
          'id': 'two',
          'title': 'Two',
          'separatorBefore': false,
        });

        final items = {for (final r in registry.getAll()) r.$1: r.$2};
        expect(items['a']!.separatorBefore, isTrue);
        expect(items['a']!.toJson().containsKey('separatorBefore'), isFalse);
        expect(items['b']!.separatorBefore, isFalse);
        expect(items['b']!.toJson()['separatorBefore'], isFalse);
      });

      test('a non-boolean value is rejected', () {
        expect(
          () => registry.registerPayload('a', {
            'id': 'bad',
            'title': 'Bad',
            'separatorBefore': 'no',
          }),
          throwsInvalidParams(),
        );
      });

      test('a child item cannot carry it', () {
        expect(
          () => registry.registerPayload('a', {
            'id': 'menu',
            'type': 'submenu',
            'title': 'Menu',
            'children': [
              {'id': 'child', 'title': 'Child', 'separatorBefore': false},
            ],
          }),
          throwsInvalidParams(),
        );
      });
    });

    group('newTab', () {
      test('נקרא יחד עם openPlugin ונשמר ב-toJson', () {
        registry.registerPayload('marker', {
          'id': 'open-new',
          'title': 'פתח',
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
            'newTab': true,
          }),
          throwsA(isA<PluginContextMenuException>()),
        );
      });

      test('ערך שאינו בוליאני נדחה', () {
        expect(
          () => registry.registerPayload('marker', {
            'id': 'bad',
            'title': 'פתח',
            'openPlugin': true,
            'newTab': 'yes',
          }),
          throwsA(isA<PluginContextMenuException>()),
        );
      });
    });

    group('bookTypes ו-bookSources', () {
      test('נשמרים, מנורמלים ועוברים הלוך-חזור בעדכון', () {
        final item = registry.registerPayload('word', {
          'id': 'send',
          'title': 'שלח',
          'bookTypes': ['DOCX', ' docm'],
          'bookSources': ['user'],
        });
        expect(item.bookFilter.types, ['docx', 'docm']);
        expect(item.bookFilter.sources, ['user']);
        expect(item.toJson()['bookTypes'], ['docx', 'docm']);
        final updated = registry.update('word', 'send', {'title': 'אחר'});
        expect(updated.bookFilter.types, ['docx', 'docm']);
        expect(updated.bookFilter.sources, ['user']);
        expect(
          registry.update('word', 'send', {'bookTypes': []}).bookFilter.types,
          isEmpty,
        );
      });

      test('findVisibleItem מחזיר את הפריט ואת השורש שמסנן אותו', () {
        registry.registerPayload('word', {
          'id': 'menu',
          'type': 'submenu',
          'title': 'תפריט',
          'bookTypes': ['docx'],
          'children': [
            {'id': 'export', 'title': 'ייצוא'},
          ],
        });
        final resolved = registry.findVisibleItem('word', 'export')!;
        expect(resolved.item.id, 'export');
        expect(resolved.root.id, 'menu');
        expect(registry.findVisibleItem('word', 'menu')?.root.id, 'menu');
        expect(registry.findVisibleItem('word', 'missing'), isNull);
        expect(registry.findVisibleItem('other', 'export'), isNull);
        // הילד עצמו אינו נושא מסנן — הבדיקה חייבת להיעשות על השורש.
        expect(
          registry
              .findItem('word', 'export')!
              .bookFilter
              .allows(PluginFilterBook(type: 'text')),
          isTrue,
        );
        expect(
          resolved.root.bookFilter.allows(PluginFilterBook(type: 'text')),
          isFalse,
        );
        expect(
          resolved.root.bookFilter.allows(PluginFilterBook(type: 'docx')),
          isTrue,
        );
      });

      for (final (field, restricted) in [
        ('bookTypes', ['docx']),
        ('bookSources', ['library']),
      ]) {
        for (final child in [false, true]) {
          test('$field מתעדכן ברישום החי גם מעל startup — ילד: $child', () {
            Map<String, dynamic> payload(String origin) => {
              'id': 'menu',
              'title': 'פעולה',
              field: restricted,
              if (child) ...{
                'type': 'submenu',
                'children': [
                  {'id': 'act', 'title': 'פעולה', 'param': origin},
                ],
              } else
                'param': origin,
            };
            registry.registerPayload('p', payload('startup'));
            registry.registerPayload('p', payload('live'), instanceId: 'live');
            final target = child ? 'act' : 'menu';

            registry.update('p', 'menu', {field: []}, instanceId: 'live');
            final cleared = registry.findVisibleItem('p', target)!;
            expect(cleared.item.param, 'live');
            expect(
              cleared.root.bookFilter.allows(
                PluginFilterBook(type: 'text', source: 'user'),
              ),
              isTrue,
            );

            registry.update('p', 'menu', {field: []});
            registry.update('p', 'menu', {
              field: restricted,
            }, instanceId: 'live');
            final narrowed = registry.findVisibleItem('p', target)!;
            expect(narrowed.item.param, 'live');
            expect(
              narrowed.root.bookFilter.allows(
                PluginFilterBook(type: 'text', source: 'user'),
              ),
              isFalse,
            );

            registry.removeInstance((pluginId: 'p', instanceId: 'live'));
            final fallback = registry.findVisibleItem('p', target)!;
            expect(fallback.item.param, 'startup');
            expect(
              fallback.root.bookFilter.allows(
                PluginFilterBook(type: 'text', source: 'user'),
              ),
              isTrue,
            );
          });
        }
      }

      test('when בוחר את הפריט ואת מסנן השורש מאותו רישום גלוי', () {
        Object? dark = false;
        final evaluator = PluginConditionEvaluator.forTesting(
          settingReader: (_) => dark,
        );
        final filtered = ContextMenuRegistry.forTesting(evaluator: evaluator);
        addTearDown(evaluator.dispose);
        addTearDown(filtered.dispose);
        for (final (instanceId, value, source) in [
          ('plugin', false, 'library'),
          ('live', true, 'user'),
        ]) {
          filtered.registerPayload('p', {
            'id': 'menu',
            'type': 'submenu',
            'title': 'פעולות',
            'bookSources': [source],
            'when': {
              'setting': {
                'key': SettingsRepository.keyDarkMode,
                'equals': value,
              },
            },
            'children': [
              {'id': 'act', 'title': 'פעולה', 'param': instanceId},
            ],
          }, instanceId: instanceId);
        }

        var resolved = filtered.findVisibleItem('p', 'act')!;
        expect(resolved.item.param, 'plugin');
        expect(resolved.root.bookFilter.sources, ['library']);
        dark = true;
        resolved = filtered.findVisibleItem('p', 'act')!;
        expect(resolved.item.param, 'live');
        expect(resolved.root.bookFilter.sources, ['user']);
        dark = null;
        expect(filtered.getAll(), isEmpty);
        expect(filtered.findVisibleItem('p', 'act'), isNull);
      });

      test('ילד שהוסר ברישום החי אינו נשלף מהעותק הדקלרטיבי', () {
        for (final (instanceId, childId) in [
          ('plugin', 'removed'),
          ('live', 'current'),
        ]) {
          registry.registerPayload('p', {
            'id': 'menu',
            'type': 'submenu',
            'title': 'פעולות',
            'children': [
              {'id': childId, 'title': 'פעולה'},
            ],
          }, instanceId: instanceId);
        }
        expect(registry.findVisibleItem('p', 'removed'), isNull);
        expect(registry.findVisibleItem('p', 'current')?.item.id, 'current');
      });

      test('ערך לא מוכר, או מסנן על ילד — נדחה', () {
        expect(
          () => registry.registerPayload('word', {
            'id': 'send',
            'title': 'שלח',
            'bookTypes': ['word'],
          }),
          throwsA(isA<PluginContextMenuException>()),
        );
        expect(
          () => registry.registerPayload('word', {
            'id': 'send',
            'title': 'שלח',
            'bookSources': ['official'],
          }),
          throwsA(isA<PluginContextMenuException>()),
        );
        expect(
          () => registry.registerPayload('word', {
            'id': 'menu',
            'type': 'submenu',
            'title': 'תפריט',
            'children': [
              {
                'id': 'child',
                'title': 'ילד',
                'bookTypes': ['pdf'],
              },
            ],
          }),
          throwsA(isA<PluginContextMenuException>()),
        );
      });
    });
  });
}
