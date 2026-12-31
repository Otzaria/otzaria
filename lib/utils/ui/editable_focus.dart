import 'package:flutter/material.dart';

/// האם [node], וברירת המחדל הפוקוס הראשי, יושב בשדה טקסט. צומת הפוקוס של TextField נקשר
/// לווידג'ט Focus פנימי — בדיקת `context.widget` לבדה מחזירה false גם
/// כשמקלידים בשדה, ואז Backspace סווג כ"מחוץ לשדה" ומחק את כל
/// החיפוש (issue #1061) — לכן נבדק גם EditableText כאב-קדמון.
bool isEditableTextFocusTarget([FocusNode? node]) {
  final focusContext = (node ?? FocusManager.instance.primaryFocus)?.context;
  if (focusContext == null) return false;
  final focusedWidget = focusContext.widget;
  if (focusedWidget is EditableText || focusedWidget is TextField) return true;
  return focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// מחזיר את הפוקוס מחלונית שנסגרת אל [node], אם הוא עדיין יעד תקין. לא אל שדה
/// טקסט, שהיה פותח מקלדת וירטואלית.
bool restoreFocusTo(FocusNode? node) {
  if (node == null ||
      !(node.context?.mounted ?? false) ||
      !node.canRequestFocus ||
      isEditableTextFocusTarget(node)) {
    return false;
  }
  node.requestFocus();
  return true;
}
