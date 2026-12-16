// Opt-in local inference. Never read credentials or grant workspace tools.
import 'dart:convert';
import 'dart:io';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:heracles_backend/sub_agent.dart';

Future<void> main(List<String> args) async {
  if (args.length != 2 ||
      int.tryParse(args.first) == null ||
      args.last.isEmpty) {
    stderr.writeln('Usage: dart run tool/hsr_local_check.dart PORT MODEL');
    exitCode = 64;
    return;
  }
  final port = int.parse(args.first);
  if (port < 1 || port > 65535) throw ArgumentError('Invalid port');
  final config = BackendConfig(
    apiKey: 'local-only',
    modelName: args.last,
    baseUrl: 'http://127.0.0.1:$port/v1',
    temperature: 0,
    maxOutputTokens: 768,
  );
  final dir = await Directory.systemTemp.createTemp('hsr-inference-');
  final store = SubAgentStore(dir.path);
  const sid = 'local-check';
  const goal = '分别计算 17 加 25 和 9 乘 8，汇总时列出两项结果。';
  final errors = <String>[], published = <String>[], trees = <String>[];
  final timer = Stopwatch()..start();
  final session = DelegationSession(
    store: store,
    sid: sid,
    goal: goal,
    config: config,
    registry: ToolRegistry([]),
    append: (tree, text) async {
      trees.add(tree);
      published.add(text);
      stdout.writeln(jsonEncode({'summary': text, 'root_task_id': tree}));
    },
    onError: (e, _) {
      errors.add(e.toString());
      stderr.writeln(e);
    },
  );
  final agent = HeraclesAgent(
    capabilities: const Capabilities(),
    config: config,
    options: RunOptions(
      maxTurns: 3,
      maxToolCalls: 4,
      enablePlan: false,
      enableSubAgents: true,
      approvalMode: ApprovalMode.manual,
      delegationHandler: session.handle,
    ),
  );
  try {
    const request =
        '请在同一轮调用两次 delegate_task，将两道算术题分别委派给两个 researcher。'
        '第一个任务目标是“计算 17 + 25”，第二个是“计算 9 × 8”。'
        '每个任务的 allowed_tools 传空数组，context_summary 说明只需要算式和结果。'
        '请直接调用工具，不要自己作答。';
    final events = await agent.run(request).toList();
    final failure = events.whereType<HeraclesFailed>().firstOrNull;
    final first = events.whereType<HeraclesFinished>().firstOrNull;
    if (failure != null || first == null) {
      stderr.writeln(
        '派发失败 ${failure?.reason ?? "未收到完成事件"}。请检查服务日志、工具调用支持和上下文容量（建议每个并发槽至少 32768 tokens）。',
      );
      exitCode = 1;
      return;
    }
    stdout.writeln(
      jsonEncode({
        'dispatch': first.finalText,
        'elapsed_ms': timer.elapsedMilliseconds,
      }),
    );
    final runtime = session.current;
    if (runtime == null || !session.dispatched) {
      throw StateError('No model-initiated delegation');
    }
    await session.afterTurn();
    while (!session.finished && timer.elapsed < const Duration(minutes: 4)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final rows = (await store.dashboard(sid))['agents'] as List;
    final children = rows.where((a) => a['depth'] == 1).toList();
    final root = await store.getAgent(runtime.root);
    final messages = await store.getMessages(runtime.root);
    final results = {
      for (final m in messages.where((m) => m['message_type'] == 'result'))
        m['from_agent_id']: jsonDecode(m['content'] as String) as Map,
    };
    bool hasAnswer(String text, String number) =>
        RegExp('(?<![0-9])$number(?![0-9])').hasMatch(text);
    bool correct(String number) => children.any((a) {
      final result = results[a['id']];
      if (result == null || result['status'] != 'completed') return false;
      final evidence = result['evidence'] as List;
      return evidence.isNotEmpty &&
          hasAnswer(result['summary'] as String, number);
    });
    stdout.writeln(
      jsonEncode({
        'elapsed_ms': timer.elapsedMilliseconds,
        'states': [
          for (final a in rows)
            {
              'depth': a['depth'],
              'objective': a['objective'],
              'status': a['status'],
              'steps': a['steps'],
              'result': a['result_summary'],
              'tokens': a['token_used'],
            },
        ],
      }),
    );
    final answers = ['42', '72'];
    if (!session.finished ||
        errors.isNotEmpty ||
        rows.length != 3 ||
        children.length != 2 ||
        children.any((a) => a['parent_agent_id'] != runtime.root) ||
        rows.any((a) => a['status'] != 'COMPLETED') ||
        published.length != 1 ||
        trees.single != root['task_id'] ||
        root['result_summary'] != published.single ||
        !answers.every((v) => correct(v) && hasAnswer(published.single, v))) {
      throw StateError(
        'Expected two completed workers and a single summary containing both answers',
      );
    }
  } finally {
    await session.current?.close();
    await dir.delete(recursive: true);
  }
}
