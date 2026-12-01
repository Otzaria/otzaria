import 'package:equatable/equatable.dart';

sealed class TalmudDafEvent extends Equatable {
  const TalmudDafEvent();

  @override
  List<Object?> get props => [];
}

/// פתיחת המסד והגופנים, ומעבר לעמוד ההתחלתי.
class TalmudDafOpened extends TalmudDafEvent {
  const TalmudDafOpened();
}

/// מעבר לעמוד [index] במסכת (מ-0).
class TalmudDafPageRequested extends TalmudDafEvent {
  const TalmudDafPageRequested(this.index);

  final int index;

  @override
  List<Object?> get props => [index];
}

class TalmudDafNextPage extends TalmudDafEvent {
  const TalmudDafNextPage();
}

class TalmudDafPreviousPage extends TalmudDafEvent {
  const TalmudDafPreviousPage();
}
