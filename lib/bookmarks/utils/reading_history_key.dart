import 'dart:convert';

/// זהות מקום קריאה משותפת להיסטוריה ולגיבויים; שם משמש רק לפני שמירת ID.
String readingHistoryKey({
  required String bookKey,
  required String targetKind,
  String? historySlot,
  String? workspaceId,
  String? workspaceName,
}) {
  final key =
      '$targetKind:$bookKey${historySlot == null ? '' : '#$historySlot'}';
  final workspace = workspaceId?.isNotEmpty == true
      ? ['id', workspaceId]
      : workspaceName?.isNotEmpty == true
      ? ['name', workspaceName]
      : null;
  return workspace == null ? key : '$key@${jsonEncode(workspace)}';
}
