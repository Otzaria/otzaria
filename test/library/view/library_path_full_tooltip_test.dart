import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/library/view/library_items.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

class _FakeFileSystemData extends FileSystemData {
  @override
  Future<bool> canDeleteUserBookFromLibrary({
    required String title,
    int? categoryId,
    String fileType = 'txt',
    required BookSource source,
  }) async => false;
}

/// issue #7312: בתוצאת חיפוש צרה כל מקטע בנתיב נקטע לכמה אותיות
/// ("תלמ..., רא..."), וריחוף על מקטע חתוך הראה רק את אותו מקטע. הריחוף
/// צריך להראות את כל הנתיב.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FileSystemData original;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    original = FileSystemData.instance;
  });

  setUp(() => FileSystemData.instance = _FakeFileSystemData());
  tearDown(() => FileSystemData.instance = original);

  const segments = [
    'תלמוד בבלי',
    'ראשונים על התלמוד',
    'רבינו חננאל',
    'סדר מועד',
  ];
  const fullPath = 'תלמוד בבלי › ראשונים על התלמוד › רבינו חננאל › סדר מועד';

  testWidgets('ריחוף על מקטע חתוך בנתיב מציג את הנתיב המלא', (tester) async {
    var category = panelCategory(segments.first);
    panelLibrary([category]);
    for (final title in segments.skip(1)) {
      category = panelCategory(title, parent: category);
    }
    final book = TextBook(title: 'פסחים', category: category);

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Material(
            child: Center(
              child: SizedBox(
                width: 200,
                child: LibraryBookRow(
                  book: book,
                  showPath: true,
                  onTap: () {},
                  onShowAuthor: (_) {},
                  onShowDetails: (_) {},
                  onShowCategory: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final row = find.byType(LibraryRowLinks);
    // המצב שדווח: הנתיב נחתך.
    final paragraphs = tester.renderObjectList<RenderParagraph>(
      find.descendant(of: row, matching: find.byType(RichText)),
    );
    expect(paragraphs.where((p) => p.didExceedMaxLines), isNotEmpty);

    // כל קישור חתוך מציג בריחוף את כל הנתיב, ולא רק את המקטע שלו.
    final tooltips = tester
        .widgetList<Tooltip>(
          find.descendant(of: row, matching: find.byType(Tooltip)),
        )
        .map((t) => t.message)
        .toList();
    expect(tooltips, contains(fullPath));
    expect(
      tooltips.toSet().difference({fullPath, 'הצג את התיקייה בעץ'}),
      isEmpty,
    );
  });
}
