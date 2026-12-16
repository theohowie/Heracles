import 'dart:convert';
import 'dart:io';

import 'package:heracles_backend/sub_agent.dart';
import 'package:path/path.dart' as p;

// Die between preparing the summary and marking the root complete, either
// immediately before appending the chat row or just after flushing it.
Future<void> main(List<String> args) async {
  final store = SubAgentStore(args[0]);
  await store.checkpointSummary(args[1], 'recorded summary');
  final file = File(p.join(args[0], 'chat.jsonl'));
  if (args[3] == 'after') {
    await file.writeAsString(
      '${jsonEncode({'role': 'assistant', 'text': 'recorded summary', 'root_task_id': args[2]})}\n',
      mode: FileMode.append,
      flush: true,
    );
  }
  await File(
    p.join(args[0], 'crash-point'),
  ).writeAsString(args[3], flush: true);
  if (!Process.killPid(pid, ProcessSignal.sigkill)) {
    throw StateError('worker termination failed');
  }
}
