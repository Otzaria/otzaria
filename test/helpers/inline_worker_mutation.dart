import 'package:otzaria/data/repository/base_list_repository.dart';

/// למימושים מדומים בזיכרון: [mutateInWorker] רץ דרך [mutate] של המימוש,
/// כי אין להם isolate כותב.
mixin InlineWorkerMutation<T> on BaseListRepository<T> {
  @override
  Future<R> mutateInWorker<R>(
    (List<T>, R) Function(List<T> current) apply,
  ) async {
    late R result;
    await mutate((current) {
      final List<T> next;
      (next, result) = apply(current);
      return next;
    });
    return result;
  }
}
