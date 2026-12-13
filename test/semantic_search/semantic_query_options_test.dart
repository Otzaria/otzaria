import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/models/semantic_feedback_snapshots.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show ResultsOrder;

void main() {
  test('חיפוש שמור ישן ממשיך להשתמש במיון לפי רלוונטיות', () {
    final options = SemanticQueryOptions.fromJson({'query': 'הלכות שבת'});
    expect(options.order, ResultsOrder.relevance);
    expect(options.toJson().containsKey('order'), isFalse);
    expect(options.includeLexical, isTrue);
    expect(options.groupIdenticalText, isTrue);
  });

  test('סדר דורות נשמר בשחזור ובעריכת שאילתה', () {
    final options = SemanticQueryOptions.fromJson({
      'query': 'הלכות שבת',
      'facets': ['/הלכה'],
      'includeLexical': false,
      'groupIdenticalText': false,
      'order': 'generation',
    });
    final edited = options.copyWith(query: 'הלכות יום טוב');
    expect(edited.toJson(), {
      'query': 'הלכות יום טוב',
      'facets': ['/הלכה'],
      'includeLexical': false,
      'groupIdenticalText': false,
      'order': 'generation',
    });
    expect(SemanticQueryOptions.fromJson(edited.toJson()), edited);
    expect(
      buildSemanticParamsSnapshot(edited, pageSize: 30).order,
      'generation',
    );
  });

  test('החלפת סדר משנה את זהות אפשרויות החיפוש', () {
    final generation = SemanticQueryOptions.fromJson({
      'query': 'הלכות שבת',
      'order': 'generation',
    });
    final relevance = SemanticQueryOptions.fromJson({
      'query': 'הלכות שבת',
      'order': 'relevance',
    });
    expect(generation, isNot(relevance));
  });

  test('סדר לא מוכר או מטיפוס שגוי חוזר לברירת המחדל', () {
    for (final order in ['future-order', 1, false, null]) {
      final options = SemanticQueryOptions.fromJson({
        'query': 'הלכות שבת',
        'order': order,
      });
      expect(options.order, ResultsOrder.relevance);
      expect(options.toJson().containsKey('order'), isFalse);
    }
  });
}
