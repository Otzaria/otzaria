import 'package:equatable/equatable.dart';

enum PdfIndexingPhase { extraction, retry }

/// מספר העמודים שהטיפול בהם הסתיים בשלב הנוכחי, כולל עמודים ללא טקסט.
class PdfIndexingProgress extends Equatable {
  const PdfIndexingProgress({
    required this.processed,
    required this.total,
    this.phase = PdfIndexingPhase.extraction,
  });

  final int processed;
  final int total;
  final PdfIndexingPhase phase;

  @override
  List<Object> get props => [processed, total, phase];
}
