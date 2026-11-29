import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/text_book/utils/per_book_display_settings.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

import '../../helpers/memory_settings_cache.dart';

const _slot = TextDisplaySlot(
  target: TextTarget.targum,
  view: TextView.pageShape,
  channel: TextChannel.display,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  final book = TextBook(id: 7, title: 'בראשית', categoryId: 1);
  final policy = TextDisplayPolicy(
    general: TextDisplayLayer.empty,
    tanach: TextDisplayLayer({
      TextDisplaySlot.root: const TextDisplayPatch(nikud: MarkVisibility.show),
      TextDisplaySlot.commentaryDisplay: const TextDisplayPatch(
        nikud: MarkVisibility.hide,
      ),
    }),
  );

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    root = await Directory.systemTemp.createTemp('targum-display-');
    AppPaths.debugOverrideDataRootPath(root.path);
    await Settings.setValue(SettingsRepository.keyEnablePerBookSettings, true);
  });

  tearDown(() async {
    await PerBookSettings.settle();
    AppPaths.debugOverrideDataRootPath(null);
    await root.delete(recursive: true);
  });

  Future<void> save(MarkVisibility visibility) => persistPerBookDisplayPatch(
    book: book,
    isTanach: true,
    policy: policy,
    slot: _slot,
    patch: TextDisplayPatch(nikud: visibility),
  );

  test('פתיחה מחדש משחזרת רק את ניקוד התרגום ושומרת שדות אחרים', () async {
    await TextBookPerBookSettings.mutate(
      book,
      (_) => TextBookPerBookSettings(
        activeCommentators: const ['אונקלוס', 'רש"י'],
        pageShapeLeftWidth: 270,
      ),
    );
    await save(MarkVisibility.show);

    final reopened = await TextBookPerBookSettings.load(
      TextBook(id: 7, title: 'בראשית', categoryId: 1),
    );
    expect(reopened, isNotNull);
    expect(reopened!.activeCommentators, ['אונקלוס', 'רש"י']);
    expect(reopened.pageShapeLeftWidth, 270);
    final layer = reopened.effectiveDisplayLayer;
    expect(layer.patches.keys, [_slot]);
    expect(
      layer.patchFor(_slot),
      const TextDisplayPatch(nikud: MarkVisibility.show),
    );
    expect(
      TextDisplayResolver.resolve(
        slot: _slot,
        layers: [layer, ...policy.layersFor(isTanach: true)],
      ).removeNikud,
      isFalse,
    );
    expect(
      TextDisplayResolver.resolve(
        slot: _slot.copyWith(target: TextTarget.commentary),
        layers: [layer, ...policy.layersFor(isTanach: true)],
      ).removeNikud,
      isTrue,
    );
    expect(
      TextDisplayResolver.resolve(
        slot: _slot.copyWith(view: TextView.regular),
        layers: [layer, ...policy.layersFor(isTanach: true)],
      ).removeNikud,
      isTrue,
    );
    expect(
      await TextBookPerBookSettings.load(TextBook(id: 8, title: 'שמות')),
      isNull,
    );
    expect(
      await TextBookPerBookSettings.load(
        TextBook(
          id: 7,
          title: 'בראשית',
          categoryId: 1,
          source: BookSource.attached('another-library'),
        ),
      ),
      isNull,
    );
  });

  test('חזרה לברירת המפרשים מסירה את העקיפה ומחזירה ירושה', () async {
    await save(MarkVisibility.show);
    await save(MarkVisibility.hide);
    final reopened = await TextBookPerBookSettings.load(book);
    expect(reopened?.effectiveDisplayLayer.patchFor(_slot).nikud, isNull);
  });

  test('כששמירת התאמות כבויה השינוי אינו נכתב לספר', () async {
    await Settings.setValue(SettingsRepository.keyEnablePerBookSettings, false);
    await save(MarkVisibility.show);
    expect(await TextBookPerBookSettings.load(book), isNull);
  });
}
