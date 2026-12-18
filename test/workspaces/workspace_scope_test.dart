import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

void main() {
  test('שיוך ישן מכבד מזהה קיים ומגן על שמות לא מוכרים או כפולים', () {
    final scope = WorkspaceScope.fromState(
      WorkspaceState(
        activeWorkspaceId: 'a',
        workspaces: [
          Workspace(id: 'a', name: 'פעיל', tabs: []),
          Workspace(id: 'b', name: 'אחר', tabs: []),
          Workspace(id: 'c', name: 'כפול', tabs: []),
          Workspace(id: 'd', name: 'כפול', tabs: []),
        ],
      ),
    );

    for (final (id, name, visible, clearable) in [
      ('a', 'אחר', true, true),
      ('b', 'פעיל', false, false),
      ('gone', 'פעיל', true, false),
      (null, 'פעיל', true, true),
      ('', 'אחר', false, false),
      (null, 'כפול', true, false),
      (null, 'שם קודם', true, false),
      (null, null, true, true),
      ('', '', true, true),
    ]) {
      expect(
        scope.isVisible(id, legacyName: name),
        visible,
        reason: '$id/$name',
      );
      expect(
        scope.ownsOrShares(id, legacyName: name),
        clearable,
        reason: '$id/$name',
      );
    }
  });
}
