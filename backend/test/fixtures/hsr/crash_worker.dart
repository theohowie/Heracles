import 'dart:convert';
import 'dart:io';

import 'package:heracles_backend/sub_agent.dart';
import 'package:path/path.dart' as p;

// Run only from hsr_crash_test. Die after the external write has reached disk,
// before the runtime can mark its journal entry as successful.
Future<void> main(List<String> args) async {
  final directory = args.single;
  final store = SubAgentStore(directory);
  final (root, child) = await store.transaction((r) {
    final parent = r.createRoot(
      session: 'chat',
      objective: 'goal',
      provider: 'p',
      model: 'm',
      allowedTools: ['write_file'],
    );
    r.bindRoot(parent, directory, 'provider');
    final id = r.spawnDelegatedTask(
      parentAgentId: parent,
      objective: 'save',
      profile: 'coder',
      allowedTools: ['write_file'],
      contextSummary: '',
    );
    r.transition(id, AgentStatus.running);
    final step = r.recordStep(id, 'assistant', 'save');
    const params = {'path': 'output.txt', 'content': 'once'};
    final approval = r.requestApproval(id, 'write_file', params, 'save');
    r.resolveApproval('chat', approval, approved: true);
    r.beginTool(
      id,
      step,
      'call1',
      'write_file',
      params,
      sideEffect: true,
      approvalId: approval,
    );
    return (parent, id);
  });
  await File(
    p.join(directory, 'output.txt'),
  ).writeAsString('once', mode: FileMode.append, flush: true);
  await File(
    p.join(directory, 'checkpoint.json'),
  ).writeAsString(jsonEncode([root, child]), flush: true);
  if (!Process.killPid(pid, ProcessSignal.sigkill)) {
    throw StateError('worker termination failed');
  }
}
