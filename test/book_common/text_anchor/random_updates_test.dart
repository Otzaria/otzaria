// The same seeds always give the same books. A longer run, with every failure
// written out for a rerun or for a minimal case in anchor_decision_test.dart:
//   ANCHOR_ROUNDS=1500 ANCHOR_SEEDS=1,2,3,4 ANCHOR_OUT=/tmp/anchor \
//     flutter test test/book_common/text_anchor/random_updates_test.dart
import 'random_updates_model.dart';
import 'random_updates_run.dart';

void main() => testRandomUpdates([
  NoteConsumer.new,
  PluginConsumer.new,
  () => LegacyNoteConsumer(seen: true),
  () => LegacyNoteConsumer(seen: false),
]);
