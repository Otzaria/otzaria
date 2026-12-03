import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/services/indexing_diagnostics.dart';

/// מצב זמין בלבד: יצירת ספק לצורך דיווח תתחיל בעצמה טעינת אינדקס.
Map<String, Object?> collectIndexReportSnapshot({
  bool includeActiveElapsed = true,
}) {
  final provider = TantivyDataProvider.instanceIfCreated;
  return {
    'providerCreated': provider != null,
    if (provider != null)
      'index': provider.collectDiagnostics(
        includeActiveElapsed: includeActiveElapsed,
      ),
    'work': IndexingDiagnostics.instance.collect(),
  };
}
