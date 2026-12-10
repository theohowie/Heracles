import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/workspace_checkpoint.dart';

void main() {
  test('WorkspaceCheckpointService captures, previews, and restores modified/deleted/created files', () async {
    final ws = await Directory.systemTemp.createTemp('heracles_cp_test_');
    try {
      final svc = const WorkspaceCheckpointService();
      final f1 = File('${ws.path}/a.txt')..writeAsStringSync('v1');
      final f2 = File('${ws.path}/sub/b.txt')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('keep-me');

      final ok = await svc.captureBeforeTurn(
        workspacePath: ws.path,
        sessionId: 'sess-1',
        turnIndex: 0,
        userText: 'edit files',
      );
      expect(ok, isTrue);

      // Simulate AI modifying a.txt, deleting sub/b.txt, and creating c.txt
      f1.writeAsStringSync('broken-v2');
      f2.deleteSync();
      final f3 = File('${ws.path}/c.txt')..writeAsStringSync('unwanted');

      final preview = await svc.previewRestore(
        workspacePath: ws.path,
        sessionId: 'sess-1',
        turnIndex: 0,
      );
      expect(preview, isNotNull);
      expect(preview!.willRestore, 2);
      expect(preview.willDelete, 1);

      final result = await svc.restoreToTurn(
        workspacePath: ws.path,
        sessionId: 'sess-1',
        turnIndex: 0,
      );
      expect(result, isNotNull);
      expect(result!.willRestore, 2);
      expect(result.willDelete, 1);

      expect(f1.readAsStringSync(), 'v1');
      expect(f2.existsSync(), isTrue);
      expect(f2.readAsStringSync(), 'keep-me');
      expect(f3.existsSync(), isFalse);
    } finally {
      await ws.delete(recursive: true);
    }
  });
}
