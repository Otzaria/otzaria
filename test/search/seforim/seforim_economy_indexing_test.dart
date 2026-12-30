import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/seforim/seforim_index_writer.dart';
import 'package:otzaria_search/seforim_db.dart' as sdb;

class _Store implements UserIndexStore {
  final economyCalls = <bool>[];
  @override
  Future<List<sdb.UserDocumentInfo>> documents() async => const [];
  @override
  Future<int> updateUserDocuments({
    List<sdb.UserDocument> put = const [],
    List<String> delete = const [],
    bool merge = true,
    bool economy = false,
  }) async {
    economyCalls.add(economy);
    return 0;
  }

  @override
  Future<void> startMerge() async {}
}

void main() {
  test('economy indexing reaches the user index commit', () async {
    final store = _Store();
    var economy = false;
    final writer = SeforimIndexWriteEngine(
      store,
      libraryKeys: () => const [],
      onLibraryBookChanged: () {},
      economy: () => economy,
      metadataFingerprint: ({required title, required topics, extraFacets}) =>
          BigInt.one,
    );
    Future<void> commitOne(String key) async {
      await writer.addDocumentsBatch(
        docs: [
          DocumentInput(
            filePath: key,
            title: 't',
            reference: '',
            isPdf: false,
            topics: '',
            text: 'x',
            ordinal: 0,
            segment: BigInt.zero,
          ),
        ],
      );
      await writer.commit();
    }

    await commitOne('c:/a.txt');
    economy = true;
    await commitOne('c:/b.txt');
    expect(store.economyCalls, [false, true]);
  });
}
