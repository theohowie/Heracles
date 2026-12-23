import 'dart:io';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  test('LocalProcessManager starts, lists, reads output, and stops process',
      () async {
    final mgr = LocalProcessManager();
    final cmd = Platform.isWindows ? 'echo heracles-proc-ok' : 'echo heracles-proc-ok';
    final started = await mgr.startProcess(cmd);
    expect(started, isA<CapabilitySuccess>());
    final id = (started as CapabilitySuccess).metadata?['process_id'] as String;

    await Future<void>.delayed(const Duration(milliseconds: 250));
    final listed = await mgr.listProcesses();
    expect((listed as CapabilitySuccess).data, contains(id));

    final out = await mgr.readOutput(id);
    expect((out as CapabilitySuccess).data, contains('heracles-proc-ok'));

    final stopped = await mgr.stopProcess(id);
    expect(stopped, isA<CapabilitySuccess>());
    await mgr.disposeAll();
  });
}
