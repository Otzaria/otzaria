import 'dart:async';

import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

SearchResult exportResult(
  int number, {
  String? filePath,
  String? text,
  TextStatus status = TextStatus.ok,
  bool pdf = false,
}) => SearchResult(
  id: BigInt.from(number),
  title: 'ספר $number',
  reference: 'סימן $number',
  text: text ?? 'תוכן $number',
  segment: BigInt.from(number),
  isPdf: pdf,
  filePath: filePath ?? 'id:$number',
  mergedCount: 1,
  merged: const [],
  textStatus: status,
  continuesToNextLine: false,
);

class ExportTestRepository extends SearchRepository {
  ExportTestRepository(this.onPage);

  final Future<List<SearchResult>> Function(SearchEngineRequest) onPage;
  Future<void> Function(String)? onVerifySnapshot;
  final pages = <SearchEngineRequest>[];
  final cancelled = <int>[];
  final initialRequests = <SearchEngineRequest>[];
  final streams = <StreamController<SearchStreamUpdate>>[];

  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) {
    pages.add(request);
    return onPage(request);
  }

  @override
  Future<void> verifySearchSnapshot(
    String expected, {
    SearchEngineRequest? request,
  }) async => onVerifySnapshot?.call(expected);

  @override
  Future<void> cancelLexicalSearch(int requestId) async {
    cancelled.add(requestId);
  }

  @override
  Stream<SearchStreamUpdate> searchTextsStreamWithCounts(
    SearchEngineRequest request, {
    int chunkSize = 50,
  }) {
    initialRequests.add(request);
    final stream = StreamController<SearchStreamUpdate>();
    streams.add(stream);
    return stream.stream;
  }
}
