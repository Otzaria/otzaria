import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_library_books_filter.dart';
import 'package:otzaria/plugins/models/plugin_search_field_action.dart';
import 'package:otzaria/plugins/models/plugin_ui_area.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_condition_evaluator.dart';
import 'package:otzaria/plugins/services/plugin_external_search_service.dart';
import 'package:otzaria/plugins/services/plugin_find_ref_service.dart';
import 'package:otzaria/plugins/services/plugin_in_book_search_service.dart';
import 'package:otzaria/plugins/services/plugin_library_books_registry.dart';
import 'package:otzaria/plugins/services/plugin_search_dialog_registry.dart';
import 'package:otzaria/plugins/services/plugin_search_field_actions_registry.dart';
import 'package:otzaria/plugins/services/plugin_search_field_session_service.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';
import 'package:otzaria/plugins/services/plugin_ui_area_access.dart';

import '../ui_area_test_support.dart';

class _KvRepository extends MemoryUiAreaRepository {
  @override
  Future<String?> getKV(String pluginId, String namespace, String key) async =>
      null;
}

class _Binding implements PluginSearchFieldBinding {
  final applied = <String>[];
  @override
  PluginSearchField get field => PluginSearchField.fullText;
  @override
  TextEditingValue currentValue = TextEditingValue.empty;
  @override
  void applyPluginText(TextEditingValue value) => applied.add(value.text);
  @override
  void submit() {}
}

void main() {
  const id = 'plugin';
  late _KvRepository repo;
  late PluginUiAreaAccess access;

  Future<void> block(PluginUiArea area, {String plugin = id}) =>
      access.setAllowed(repo, plugin, area, allowed: false);
  Future<void> allow(PluginUiArea area) =>
      access.setAllowed(repo, id, area, allowed: true);

  setUp(() {
    repo = _KvRepository();
    access = PluginUiAreaAccess.forTesting();
    addTearDown(access.dispose);
  });

  group('הבחירה', () {
    test('בלי בחירה שמורה הכול פתוח', () async {
      await access.load(repo);
      for (final area in PluginUiArea.values) {
        expect(access.allows(id, area), isTrue);
      }
    });

    test('נשמרת לכל תוסף בנפרד ונטענת מחדש אחרי הפעלה', () async {
      await block(PluginUiArea.searchDialog);
      await block(PluginUiArea.contextMenus, plugin: 'other');

      final restarted = PluginUiAreaAccess.forTesting();
      await restarted.load(repo);
      expect(restarted.blockedAreas(id), {PluginUiArea.searchDialog});
      expect(restarted.blockedAreas('other'), {PluginUiArea.contextMenus});
    });

    test('מודיעה רק על שינוי, וטעינה חוזרת זהה שקטה', () async {
      var notified = 0;
      access.addListener(() => notified++);
      await block(PluginUiArea.searchDialog);
      await block(PluginUiArea.searchDialog);
      await access.load(repo);
      expect(notified, 1);
      await allow(PluginUiArea.searchDialog);
      expect(notified, 2);
      expect(repo.blocked[id], isEmpty);
    });

    test('בחירה באמצע טעינה אינה נדרסת בנתונים שנקראו לפניה', () async {
      repo.duringRead = () => block(PluginUiArea.libraryLookup);
      await access.load(repo);
      expect(access.allows(id, PluginUiArea.libraryLookup), isFalse);
    });

    test('כשל בשמירה אינו משנה את מה שנאכף', () async {
      await expectLater(
        access.setAllowed(
          _FailingRepository(),
          id,
          PluginUiArea.contextMenus,
          allowed: false,
        ),
        throwsStateError,
      );
      expect(access.allows(id, PluginUiArea.contextMenus), isTrue);
    });

    test('אזור לא מוכר מגרסה חדשה נשאר שמור ואינו מפריע', () async {
      repo.blocked[id] = {'futureArea', 'contextMenus'};
      await access.load(repo);
      expect(access.blockedAreas(id), {PluginUiArea.contextMenus});
      expect(repo.blocked[id], contains('futureArea'));
    });
  });

  group('סרגל ותפריטים', () {
    late PluginToolbarRegistry toolbar;
    late ContextMenuRegistry menu;

    setUp(() {
      toolbar = PluginToolbarRegistry.forTesting(areaAccess: access);
      menu = ContextMenuRegistry.forTesting(areaAccess: access);
      addTearDown(toolbar.dispose);
      addTearDown(menu.dispose);
    });

    Map<String, dynamic> item(String itemId, {String? placement}) => {
      'id': itemId,
      'title': itemId,
      'icon': 'apps_24_regular',
      'placement': ?placement,
    };
    List<String> shown() => [for (final (_, i) in toolbar.getAll()) i.id];

    test('כל אזור מסתיר רק את שלו, והרכיב חוזר בלי רישום מחדש', () async {
      toolbar.registerPayload(id, item('bar'));
      toolbar.registerPayload(id, item('more', placement: 'overflow'));
      toolbar.registerPayload('other', item('theirs'));
      var notified = 0;
      toolbar.addListener(() => notified++);

      await block(PluginUiArea.readerToolbars);
      expect(shown(), ['more', 'theirs']);
      await block(PluginUiArea.overflowMenus);
      expect(shown(), ['theirs']);
      await allow(PluginUiArea.readerToolbars);
      expect(shown(), ['bar', 'theirs']);
      expect(notified, 3);
    });

    test('רישום דינמי, רישום חוזר ומופע נוסף אינם עוקפים חסימה', () async {
      await block(PluginUiArea.readerToolbars);
      await block(PluginUiArea.contextMenus);
      // הרישום מצליח כרגיל: החסימה היא בחירה של המשתמש ולא שגיאה של התוסף.
      toolbar.registerPayload(id, item('bar'), instanceId: 'one');
      toolbar.registerPayload(id, item('bar'), instanceId: 'one');
      toolbar.registerPayload(id, item('bar'), instanceId: 'two');
      menu.registerPayload(id, {'id': 'm', 'title': 'מ'}, instanceId: 'one');
      expect(shown(), isEmpty);
      expect(menu.getAll(), isEmpty);
      expect(toolbar.registeredAreas(id), {PluginUiArea.readerToolbars});
    });

    test('מעבר לתפריט "עוד" בעדכון נחסם לפי המקום החדש', () async {
      toolbar.registerPayload(id, item('bar'));
      await block(PluginUiArea.overflowMenus);
      // המופע החי מעביר את הפריט לתפריט: העותק מהמניפסט אינו חוזר לסרגל.
      toolbar.registerPayload(
        id,
        item('bar', placement: 'overflow'),
        instanceId: 'live',
      );
      expect(shown(), isEmpty);
      toolbar.removeInstance((pluginId: id, instanceId: 'live'));
      expect(shown(), ['bar']);
    });

    test('קיצור מקלדת לפריט תפריט אינו תלוי באזור התפריטים', () async {
      menu.registerPayload(id, {'id': 'm', 'title': 'מ'});
      await block(PluginUiArea.contextMenus);
      expect(menu.getAll(), isEmpty);
      expect(menu.findVisibleItem(id, 'm')?.item.id, 'm');
    });
  });

  group('חלון החיפוש', () {
    late PluginSearchDialogRegistry dialog;

    setUp(() {
      dialog = PluginSearchDialogRegistry.forTesting(areaAccess: access);
      addTearDown(dialog.dispose);
      for (final row in allAreasStartup['searchDialogItems'] as List) {
        dialog.registerPayload(id, Map<String, dynamic>.from(row as Map));
      }
    });
    List<String> shown() => [for (final (_, i) in dialog.getAll()) i.id];

    test('חסימת מקורות חיצוניים מסתירה רק את השורה שמפעילה אותם', () async {
      await block(PluginUiArea.externalSearch);
      expect(shown(), ['open']);
      await allow(PluginUiArea.externalSearch);
      expect(shown(), ['open', 'source']);
    });

    test('חסימת חלון החיפוש מסתירה את כל השורות', () async {
      await block(PluginUiArea.searchDialog);
      expect(shown(), isEmpty);
    });

    test('בחירה שמורה של שורה חסומה אינה נמסרת, וחוזרת עם האזור', () async {
      const saved = {'$id/open': true, '$id/source': true, 'other/x': true};
      expect(dialog.withoutBlockedAreas(saved), saved);
      await block(PluginUiArea.externalSearch);
      expect(dialog.withoutBlockedAreas(saved), {
        '$id/open': true,
        'other/x': true,
      });
      await allow(PluginUiArea.externalSearch);
      expect(dialog.withoutBlockedAreas(saved), saved);
    });
  });

  group('שדות חיפוש', () {
    test('כפתור חסום מוסתר ואינו תופס מקום במכסת השדה', () async {
      final actions = PluginSearchFieldActionsRegistry.forTesting(
        areaAccess: access,
      );
      addTearDown(actions.dispose);
      for (final plugin in [id, 'b', 'c', 'd']) {
        actions.registerPayload(plugin, {'id': 'a', 'title': 'א'});
      }
      List<String> owners() => [
        for (final (owner, _) in actions.actionsFor(PluginSearchField.inBook))
          owner,
      ];
      expect(owners(), [id, 'b', 'c']);
      await block(PluginUiArea.searchFields);
      expect(owners(), ['b', 'c', 'd']);
      for (final plugin in ['b', 'c', 'd']) {
        await block(PluginUiArea.searchFields, plugin: plugin);
      }
      expect(actions.hasActionsFor(PluginSearchField.inBook), isFalse);
    });

    test('סשן פתוח נסגר, והתוסף אינו יכול עוד לכתוב לשדה', () async {
      final topics = <String>[];
      final sessions = PluginSearchFieldSessionService.forTesting(
        (
          _,
          topic,
          payload, {
          preferBackground = false,
          instanceId,
          viewId,
          windowKeys,
        }) async => topics.add(topic),
        areaAccess: access,
      );
      addTearDown(sessions.dispose);
      final binding = _Binding();
      await sessions.press(binding: binding, pluginId: id, actionId: 'mic');
      final session = sessions.sessionFor(binding, id, 'mic')!;
      sessions.setFieldText(id, session.id, 'שלום');
      expect(binding.applied, ['שלום']);

      await block(PluginUiArea.searchFields);
      expect(sessions.hasSessionFor(id), isFalse);
      expect(topics.last, PluginSearchFieldSessionService.endedTopic);
      expect(
        () => sessions.setFieldText(id, session.id, 'עוד'),
        throwsA(isA<PluginSearchFieldSessionException>()),
      );
    });
  });

  group('מקורות חיצוניים', () {
    test('חסימה מכשילה חיפוש פעיל, מונעת חדש, והספק חוזר איתה', () async {
      final requests = <String>[];
      final service = PluginExternalSearchService.forTesting(
        (_, _, payload, {preferBackground = false}) async =>
            requests.add(payload['requestId'] as String),
        areaAccess: access,
      )..register('ext', id);

      final active = service.search(provider: 'ext', query: 'א');
      final failed = expectLater(active, throwsStateError);
      await block(PluginUiArea.externalSearch);
      await failed;
      expect(service.respond(id, requests.single), isFalse);
      expect(service.hasProvider('ext'), isFalse);
      await expectLater(
        service.search(provider: 'ext', query: 'ב'),
        throwsStateError,
      );
      // רישום חוזר מהתוסף אינו פותח את החסימה.
      service.register('ext', id);
      expect(service.hasProvider('ext'), isFalse);
      expect(requests, hasLength(1));

      await allow(PluginUiArea.externalSearch);
      expect(service.hasProvider('ext'), isTrue);
    });

    test('חיפוש בתוך ספר נחסם באותו אזור', () async {
      final service = PluginInBookSearchService.forTesting(
        (_, _, _, {preferBackground = false}) async {},
        areaAccess: access,
      )..register('ext', id);
      final failed = expectLater(
        service.search(provider: 'ext', externalId: 1, query: 'א'),
        throwsStateError,
      );
      expect(service.isProviderBlocked('ext'), isFalse);
      await block(PluginUiArea.externalSearch);
      await failed;
      expect(service.hasProvider('ext'), isFalse);
      expect(service.isProviderBlocked('ext'), isTrue);
      expect(service.isProviderBlocked('unknown'), isFalse);
    });
  });

  group('איתור ספרים ומקורות', () {
    late PluginLibraryBooksRegistry books;

    setUp(() {
      books = PluginLibraryBooksRegistry.forTesting(
        dispatch: (_, _, _, {viewId, windowKeys}) async {},
        conditions: PluginConditionEvaluator.forTesting(),
        repository: repo,
        areaAccess: access,
      );
      addTearDown(books.dispose);
      books.registerPayload(id, {
        'id': 'books',
        'provider': 'ext',
        'title': 'ספרים',
        'referenceSearch': true,
      });
    });

    test('חסימה מסירה את הספק ומאפסת סינון שלו', () async {
      expect(books.referenceProviders, hasLength(1));
      books.cycleSource(id);
      expect(books.searchesExtraBooksOnly, isTrue);
      var notified = 0;
      books.addListener(() => notified++);

      await block(PluginUiArea.libraryLookup);
      expect(books.referenceProviders, isEmpty);
      expect(books.sourceFilter.value, PluginLibraryBooksFilter.all);
      books.cycleSource(id);
      expect(books.sourceFilter.value, PluginLibraryBooksFilter.all);
      expect(notified, 1);

      // שינוי באזור אחר אינו מריץ מחדש את החיפוש המוצג בספרייה.
      await block(PluginUiArea.contextMenus);
      expect(notified, 1);
      // התוסף עדיין הבעלים, ולכן שליחת ספרים אינה מחזירה לו שגיאה.
      expect(books.isOwner(id, 'ext'), isTrue);

      await allow(PluginUiArea.libraryLookup);
      expect(books.referenceProviders, hasLength(1));
    });

    test('בקשת איתור מקור פעילה מסתיימת, ותוצאה ישנה אינה נפתחת', () async {
      final service = PluginFindRefService.forTesting(
        dispatch: (_, _, _) async {},
        providers: () => books.referenceProviders,
      );
      const hit = PluginFindRefHit(
        pluginId: id,
        provider: 'ext',
        providerTitle: 'ספרים',
        query: 'א',
        reference: 'א',
        choiceIndex: 0,
      );
      expect(service.offers(hit), isTrue);
      await block(PluginUiArea.libraryLookup);
      expect(service.offers(hit), isFalse);
      expect(service.hasProviders, isFalse);
      await expectLater(service.open(hit), throwsStateError);
    });
  });
}

class _FailingRepository extends MemoryUiAreaRepository {
  @override
  Future<void> setUiAreaBlocked(
    String pluginId,
    String area, {
    required bool blocked,
  }) async => throw StateError('disk');
}
