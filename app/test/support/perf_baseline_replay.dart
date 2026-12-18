import 'dart:convert';
import 'dart:typed_data';

import 'package:heracles/services/agent_bridge.dart';
import 'package:heracles/services/perf_baseline_telemetry.dart';

/// 纯 Dart SHA-256（无新增依赖），用于固定回放的输出完整性哈希核对（S01-02）。
String sha256Hex(String input) {
  final bytes = utf8.encode(input);
  const k = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];
  var h0 = 0x6a09e667;
  var h1 = 0xbb67ae85;
  var h2 = 0x3c6ef372;
  var h3 = 0xa54ff53a;
  var h4 = 0x510e527f;
  var h5 = 0x9b05688c;
  var h6 = 0x1f83d9ab;
  var h7 = 0x5be0cd19;

  int rotr(int x, int n) => ((x & 0xffffffff) >>> n) | ((x << (32 - n)) & 0xffffffff);

  final bitLen = bytes.length * 8;
  final padLen = ((bytes.length + 9 + 63) ~/ 64) * 64;
  final padded = Uint8List(padLen);
  padded.setRange(0, bytes.length, bytes);
  padded[bytes.length] = 0x80;
  final bd = ByteData.sublistView(padded);
  bd.setUint32(padLen - 8, (bitLen ~/ 0x100000000) & 0xffffffff, Endian.big);
  bd.setUint32(padLen - 4, bitLen & 0xffffffff, Endian.big);

  final w = Uint32List(64);
  for (var offset = 0; offset < padLen; offset += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = bd.getUint32(offset + i * 4, Endian.big);
    }
    for (var i = 16; i < 64; i++) {
      final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = h0;
    var b = h1;
    var c = h2;
    var d = h3;
    var e = h4;
    var f = h5;
    var g = h6;
    var h = h7;
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final temp1 = (h + s1 + ch + k[i] + w[i]) & 0xffffffff;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }
    h0 = (h0 + a) & 0xffffffff;
    h1 = (h1 + b) & 0xffffffff;
    h2 = (h2 + c) & 0xffffffff;
    h3 = (h3 + d) & 0xffffffff;
    h4 = (h4 + e) & 0xffffffff;
    h5 = (h5 + f) & 0xffffffff;
    h6 = (h6 + g) & 0xffffffff;
    h7 = (h7 + h) & 0xffffffff;
  }

  String hex32(int v) => (v & 0xffffffff).toRadixString(16).padLeft(8, '0');
  return '${hex32(h0)}${hex32(h1)}${hex32(h2)}${hex32(h3)}'
      '${hex32(h4)}${hex32(h5)}${hex32(h6)}${hex32(h7)}';
}

/// 脱敏时间序列中的单条回放事件帧。
class ReplayEventFrame {
  const ReplayEventFrame({
    required this.offsetMs,
    required this.runId,
    required this.sessionId,
    required this.event,
    this.engine = 'main',
    this.switchActiveSessionTo,
    this.stopRunId,
    this.isLateInjection = false,
  });

  final int offsetMs;
  final String runId;
  final String sessionId;
  final AgentEvent event;
  final String engine;
  final String? switchActiveSessionTo;
  final String? stopRunId;
  final bool isLateInjection;
}

/// 单个可重复回放的脱敏测试场景（供 01 基线与 03/10 复测共用）。
class PerfReplayScenario {
  const PerfReplayScenario({
    required this.id,
    required this.name,
    required this.sanitizedInput,
    required this.initialSessionId,
    required this.events,
    this.priorMessageCount = 0,
    this.generatedFiles = const <String, String>{},
    this.autoExtractEnabled = false,
    this.simulatedExtractMs = 0,
  });

  final String id;
  final String name;
  final String sanitizedInput;
  final String initialSessionId;
  final List<ReplayEventFrame> events;
  final int priorMessageCount;
  final Map<String, String> generatedFiles;
  final bool autoExtractEnabled;
  final int simulatedExtractMs;
}

/// 回放执行后的确定性产出与哈希摘要。
class ReplayExecutionOutcome {
  const ReplayExecutionOutcome({
    required this.scenarioId,
    required this.bodyHash,
    required this.thinkingHash,
    required this.toolOrderHash,
    required this.fileHash,
    required this.combinedHash,
    required this.toolOrder,
    required this.lateAffectedRuns,
    required this.acceptedEventsBySession,
    required this.telemetryReport,
  });

  final String scenarioId;
  final String bodyHash;
  final String thinkingHash;
  final String toolOrderHash;
  final String fileHash;
  final String combinedHash;
  final List<String> toolOrder;
  final List<String> lateAffectedRuns;
  final Map<String, int> acceptedEventsBySession;
  final Map<String, Object?> telemetryReport;
}

/// V3.1 P01 脱敏回放样本集合（覆盖 A/B/C/E/F 场景，不含任何真实密钥、网址或用户隐私）。
class PerfReplayFixtures {
  const PerfReplayFixtures._();

  /// 场景 A：生成单页网页（HTML + CSS + JS），含分析、工具参数、写文件、展开代码和最终回答。
  static PerfReplayScenario scenarioAWebpageGeneration() {
    const htmlContent = '''<!doctype html>
<html lang="zh-CN">
<head><meta charset="utf-8"><title>Sanitized Demo</title><style>body{font-family:sans-serif;margin:24px}</style></head>
<body><main id="app"><h1>Heracles Replay Demo</h1></main><script>document.getElementById('app').dataset.ready='1';</script></body>
</html>''';

    return PerfReplayScenario(
      id: 'A-webpage-gen',
      name: '生成单页网页（HTML/CSS/JS）',
      sanitizedInput: '生成一个脱敏单页展示页面 index.html',
      initialSessionId: 'sess-A',
      generatedFiles: const <String, String>{'index.html': htmlContent},
      events: <ReplayEventFrame>[
        const ReplayEventFrame(
          offsetMs: 0,
          runId: 'run-A1',
          sessionId: 'sess-A',
          event: AgentEvent(
            type: AgentEvent.kStepStarted,
            ts: 1000,
            stepId: 'turn-1',
            title: '分析网页结构',
            index: 1,
          ),
        ),
        const ReplayEventFrame(
          offsetMs: 12,
          runId: 'run-A1',
          sessionId: 'sess-A',
          event: AgentEvent(
            type: AgentEvent.kReasoningDelta,
            ts: 1012,
            stepId: 'turn-1',
            delta: '规划单页 HTML、内联 CSS 与初始化脚本。',
            index: 1,
          ),
        ),
        const ReplayEventFrame(
          offsetMs: 25,
          runId: 'run-A1',
          sessionId: 'sess-A',
          event: AgentEvent(
            type: AgentEvent.kToolStarted,
            ts: 1025,
            index: 1,
            tool: 'write_file',
            args: <String, String>{'path': 'index.html', 'content': htmlContent},
          ),
        ),
        const ReplayEventFrame(
          offsetMs: 40,
          runId: 'run-A1',
          sessionId: 'sess-A',
          event: AgentEvent(
            type: AgentEvent.kToolFinished,
            ts: 1040,
            index: 1,
            tool: 'write_file',
            ok: true,
            durationMs: 15,
            result: '已写入 index.html（${htmlContent.length} 字符）',
          ),
        ),
        const ReplayEventFrame(
          offsetMs: 55,
          runId: 'run-A1',
          sessionId: 'sess-A',
          event: AgentEvent(
            type: AgentEvent.kStepDelta,
            ts: 1055,
            stepId: 'turn-1',
            delta: '已创建单页工程 index.html，包含结构、样式与脚本。',
            index: 1,
          ),
        ),
        const ReplayEventFrame(
          offsetMs: 70,
          runId: 'run-A1',
          sessionId: 'sess-A',
          event: AgentEvent(
            type: AgentEvent.kStepEnded,
            ts: 1070,
            stepId: 'turn-1',
            status: AgentEvent.kStatusOk,
            durationMs: 70,
            summary: '已创建单页工程 index.html，包含结构、样式与脚本。',
            index: 1,
          ),
        ),
      ],
    );
  }

  /// 场景 B：联网读长页（脱敏占位地址 + 尾部关键信息提取）。
  static PerfReplayScenario scenarioBLongWebpageRead() {
    final longBody = '${List<String>.filled(80, 'SECTION-BODY ').join()}TAIL-ANSWER-42';
    return PerfReplayScenario(
      id: 'B-web-read-long',
      name: '联网读取长页',
      sanitizedInput: '读取长文档并提取尾部标记',
      initialSessionId: 'sess-B',
      events: <ReplayEventFrame>[
        const ReplayEventFrame(
          offsetMs: 0,
          runId: 'run-B1',
          sessionId: 'sess-B',
          event: AgentEvent(
            type: AgentEvent.kStepStarted,
            ts: 2000,
            stepId: 'turn-1',
            title: '读取长文档',
            index: 1,
          ),
        ),
        const ReplayEventFrame(
          offsetMs: 20,
          runId: 'run-B1',
          sessionId: 'sess-B',
          event: AgentEvent(
            type: AgentEvent.kToolStarted,
            ts: 2020,
            index: 1,
            tool: 'web_fetch',
            args: <String, String>{'url': 'https://example.invalid/sanitized-long-doc'},
          ),
        ),
        ReplayEventFrame(
          offsetMs: 140,
          runId: 'run-B1',
          sessionId: 'sess-B',
          event: AgentEvent(
            type: AgentEvent.kToolFinished,
            ts: 2140,
            index: 1,
            tool: 'web_fetch',
            ok: true,
            durationMs: 120,
            result: longBody,
          ),
        ),
        const ReplayEventFrame(
          offsetMs: 170,
          runId: 'run-B1',
          sessionId: 'sess-B',
          event: AgentEvent(
            type: AgentEvent.kStepDelta,
            ts: 2170,
            stepId: 'turn-1',
            delta: '尾部答案标记为 TAIL-ANSWER-42。',
            index: 1,
          ),
        ),
        const ReplayEventFrame(
          offsetMs: 190,
          runId: 'run-B1',
          sessionId: 'sess-B',
          event: AgentEvent(
            type: AgentEvent.kStepEnded,
            ts: 2190,
            stepId: 'turn-1',
            status: AgentEvent.kStatusOk,
            durationMs: 190,
            summary: '尾部答案标记为 TAIL-ANSWER-42。',
            index: 1,
          ),
        ),
      ],
    );
  }

  /// 场景 C：长会话（支持 20 / 500 / 1000 条已加载消息 + 中途停止保留末段）。
  static PerfReplayScenario scenarioCLongSession({int priorMessages = 500}) {
    final frames = <ReplayEventFrame>[
      const ReplayEventFrame(
        offsetMs: 0,
        runId: 'run-C1',
        sessionId: 'sess-C',
        event: AgentEvent(
          type: AgentEvent.kStepStarted,
          ts: 3000,
          stepId: 'turn-1',
          title: '长会话流式生成',
          index: 1,
        ),
      ),
    ];
    for (var i = 0; i < 10; i++) {
      frames.add(
        ReplayEventFrame(
          offsetMs: 10 + i * 10,
          runId: 'run-C1',
          sessionId: 'sess-C',
          event: AgentEvent(
            type: AgentEvent.kStepDelta,
            ts: 3010 + i * 10,
            stepId: 'turn-1',
            delta: 'CHUNK-$i: 脱敏长文本片段。\n',
            index: 1,
          ),
        ),
      );
    }
    // 停止后的迟到片段：不应污染已停止的 run-C1 正文，同时应被归因到 run-C1
    frames.add(
      const ReplayEventFrame(
        offsetMs: 130,
        runId: 'run-C1',
        sessionId: 'sess-C',
        stopRunId: 'run-C1',
        isLateInjection: true,
        event: AgentEvent(
          type: AgentEvent.kStepDelta,
          ts: 3130,
          stepId: 'turn-1',
          delta: 'LATE-AFTER-STOP-SHOULD-NOT-COMMIT',
          index: 1,
        ),
      ),
    );
    return PerfReplayScenario(
      id: 'C-long-session-$priorMessages',
      name: '长会话（$priorMessages 条历史 + 停止）',
      sanitizedInput: '在长会话中持续生成并中途停止',
      initialSessionId: 'sess-C',
      priorMessageCount: priorMessages,
      events: frames,
    );
  }

  /// 场景 E：三个并行子任务 + A/B 两会话复用 `turn-1` + 切会话 + 迟到事件注入。
  static PerfReplayScenario scenarioEConcurrentSubAgentsAndSessionSwitch() {
    return const PerfReplayScenario(
      id: 'E-concurrent-subagents-switch',
      name: '三并行子任务 + 切会话 + 迟到事件',
      sanitizedInput: '并行启动三个子任务并在两会话复用 turn-1',
      initialSessionId: 'sess-A',
      events: <ReplayEventFrame>[
        ReplayEventFrame(
          offsetMs: 0,
          runId: 'run-EA',
          sessionId: 'sess-A',
          event: AgentEvent(
            type: AgentEvent.kStepStarted,
            ts: 4000,
            stepId: 'turn-1',
            title: '主调度',
            index: 1,
          ),
        ),
        ReplayEventFrame(
          offsetMs: 5,
          runId: 'run-EA',
          sessionId: 'sess-A',
          event: AgentEvent(
            type: AgentEvent.kSubAgentStarted,
            ts: 4005,
            subagentId: 'sub-1',
            subagentRole: 'researcher',
            subagentTitle: '子任务一',
          ),
        ),
        ReplayEventFrame(
          offsetMs: 8,
          runId: 'run-EA',
          sessionId: 'sess-A',
          event: AgentEvent(
            type: AgentEvent.kSubAgentStarted,
            ts: 4008,
            subagentId: 'sub-2',
            subagentRole: 'coder',
            subagentTitle: '子任务二',
          ),
        ),
        ReplayEventFrame(
          offsetMs: 11,
          runId: 'run-EA',
          sessionId: 'sess-A',
          event: AgentEvent(
            type: AgentEvent.kSubAgentStarted,
            ts: 4011,
            subagentId: 'sub-3',
            subagentRole: 'reviewer',
            subagentTitle: '子任务三',
          ),
        ),
        ReplayEventFrame(
          offsetMs: 20,
          runId: 'run-EA',
          sessionId: 'sess-A',
          event: AgentEvent(
            type: AgentEvent.kStepDelta,
            ts: 4020,
            stepId: 'turn-1',
            delta: 'A会话首段输出',
            index: 1,
          ),
        ),
        // 切到会话 B，并开始同样使用 stepId='turn-1' 的新运行 run-EB
        ReplayEventFrame(
          offsetMs: 30,
          runId: 'run-EB',
          sessionId: 'sess-B',
          switchActiveSessionTo: 'sess-B',
          event: AgentEvent(
            type: AgentEvent.kStepStarted,
            ts: 4030,
            stepId: 'turn-1',
            title: 'B会话任务',
            index: 1,
          ),
        ),
        ReplayEventFrame(
          offsetMs: 35,
          runId: 'run-EB',
          sessionId: 'sess-B',
          event: AgentEvent(
            type: AgentEvent.kStepDelta,
            ts: 4035,
            stepId: 'turn-1',
            delta: 'B会话独立输出',
            index: 1,
          ),
        ),
        // 注入属于 run-EA（sess-A）的迟到事件 —— 必须被识别为 run-EA 受影响，且不能串进 sess-B
        ReplayEventFrame(
          offsetMs: 42,
          runId: 'run-EA',
          sessionId: 'sess-A',
          isLateInjection: true,
          event: AgentEvent(
            type: AgentEvent.kStepDelta,
            ts: 4042,
            stepId: 'turn-1',
            delta: 'A_LATE_DELTA_MUST_NOT_LEAK_TO_B',
            index: 1,
          ),
        ),
        ReplayEventFrame(
          offsetMs: 50,
          runId: 'run-EB',
          sessionId: 'sess-B',
          event: AgentEvent(
            type: AgentEvent.kStepEnded,
            ts: 4050,
            stepId: 'turn-1',
            status: AgentEvent.kStatusOk,
            durationMs: 20,
            summary: 'B会话独立输出',
            index: 1,
          ),
        ),
      ],
    );
  }

  /// 场景 F：收尾等待（自动记忆提炼开 / 关对照）。
  static PerfReplayScenario scenarioFMemoryExtractTailWait({
    required bool autoExtractEnabled,
    int simulatedExtractMs = 240,
  }) {
    return PerfReplayScenario(
      id: autoExtractEnabled ? 'F-tail-extract-on' : 'F-tail-extract-off',
      name: autoExtractEnabled ? '收尾等待（自动提炼开）' : '收尾等待（自动提炼关）',
      sanitizedInput: '完成常规问答并观察末字至结束耗时',
      initialSessionId: 'sess-F',
      autoExtractEnabled: autoExtractEnabled,
      simulatedExtractMs: autoExtractEnabled ? simulatedExtractMs : 0,
      events: const <ReplayEventFrame>[
        ReplayEventFrame(
          offsetMs: 0,
          runId: 'run-F1',
          sessionId: 'sess-F',
          event: AgentEvent(
            type: AgentEvent.kStepStarted,
            ts: 5000,
            stepId: 'turn-1',
            title: '常规回答',
            index: 1,
          ),
        ),
        ReplayEventFrame(
          offsetMs: 30,
          runId: 'run-F1',
          sessionId: 'sess-F',
          event: AgentEvent(
            type: AgentEvent.kStepDelta,
            ts: 5030,
            stepId: 'turn-1',
            delta: '这是常规回答的最终正文。',
            index: 1,
          ),
        ),
        ReplayEventFrame(
          offsetMs: 45,
          runId: 'run-F1',
          sessionId: 'sess-F',
          event: AgentEvent(
            type: AgentEvent.kStepEnded,
            ts: 5045,
            stepId: 'turn-1',
            status: AgentEvent.kStatusOk,
            durationMs: 45,
            summary: '这是常规回答的最终正文。',
            index: 1,
          ),
        ),
      ],
    );
  }
}

/// 离线固定回放执行器（确定性哈希 + 迟到事件归因 + 可选 P01 采样）。
class PerfReplayRunner {
  const PerfReplayRunner._();

  static ReplayExecutionOutcome run(
    PerfReplayScenario scenario, {
    bool enableTelemetry = false,
    List<({int buildUs, int rasterUs})> syntheticFrames = const [],
  }) {
    final telemetry = PerfBaselineTelemetry.instance;
    final prevEnabled = telemetry.enabled;
    telemetry.reset();
    telemetry.setEnabled(enableTelemetry, attachFrameTimings: false);

    try {
      var activeSession = scenario.initialSessionId;
      final stoppedRuns = <String>{};
      final startedRuns = <String>{};
      final activeSubAgents = <String>{};

      final bodyBySession = <String, StringBuffer>{};
      final thinkingBySession = <String, StringBuffer>{};
      final toolOrder = <String>[];
      final lateAffectedRuns = <String>[];
      final acceptedBySession = <String, int>{};

      for (final frame in scenario.events) {
        if (frame.switchActiveSessionTo != null) {
          activeSession = frame.switchActiveSessionTo!;
        }
        if (frame.stopRunId != null) {
          stoppedRuns.add(frame.stopRunId!);
        }

        if (!startedRuns.contains(frame.runId) && !frame.isLateInjection) {
          startedRuns.add(frame.runId);
          telemetry.recordRequestStart(
            operationId: frame.runId,
            engine: frame.engine,
            autoExtractEnabled: scenario.autoExtractEnabled,
          );
        }

        final isStopped = stoppedRuns.contains(frame.runId);
        final isWrongSession = frame.sessionId != activeSession;
        if (isStopped || isWrongSession) {
          lateAffectedRuns.add(frame.runId);
          telemetry.recordLateEvent(
            affectedOperationId: frame.runId,
            activeOperationId: activeSession,
            eventType: frame.event.type,
            stepId: frame.event.stepId,
            reason: isStopped ? 'after_stop' : 'session_switched',
          );
          continue;
        }

        acceptedBySession[frame.sessionId] =
            (acceptedBySession[frame.sessionId] ?? 0) + 1;
        final ev = frame.event;
        switch (ev.type) {
          case AgentEvent.kReasoningDelta:
            final delta = ev.delta ?? '';
            (thinkingBySession[frame.sessionId] ??= StringBuffer()).write(delta);
            telemetry.recordTokenDelta(
              operationId: frame.runId,
              engine: frame.engine,
              channel: 'reasoning',
              charLength: delta.length,
              stepId: ev.stepId,
            );
            telemetry.recordUiBatchCommit(
              operationId: frame.runId,
              batchChars: delta.length,
              bufferKeys: 1,
            );
          case AgentEvent.kStepDelta:
            final delta = ev.delta ?? '';
            (bodyBySession[frame.sessionId] ??= StringBuffer()).write(delta);
            telemetry.recordTokenDelta(
              operationId: frame.runId,
              engine: frame.engine,
              channel: 'text',
              charLength: delta.length,
              stepId: ev.stepId,
            );
            telemetry.recordUiBatchCommit(
              operationId: frame.runId,
              batchChars: delta.length,
              bufferKeys: 1,
            );
          case AgentEvent.kToolStarted:
            toolOrder.add('start:${frame.sessionId}:${ev.tool ?? ''}');
          case AgentEvent.kToolFinished:
            toolOrder.add('end:${frame.sessionId}:${ev.tool ?? ''}:${ev.ok == true}');
            telemetry.recordToolFinished(
              operationId: frame.runId,
              toolName: ev.tool ?? '',
              durationMs: ev.durationMs ?? 0,
              outputChars: (ev.result ?? '').length,
              isError: ev.ok == false,
            );
          case AgentEvent.kSubAgentStarted:
            if (ev.subagentId != null) {
              activeSubAgents.add(ev.subagentId!);
              telemetry.recordActiveSubAgents(
                operationId: frame.runId,
                activeCount: activeSubAgents.length,
              );
            }
          case AgentEvent.kSubAgentFinished:
            if (ev.subagentId != null) {
              activeSubAgents.remove(ev.subagentId);
              telemetry.recordActiveSubAgents(
                operationId: frame.runId,
                activeCount: activeSubAgents.length,
              );
            }
          default:
            break;
        }
      }

      for (final f in syntheticFrames) {
        telemetry.recordFrameTimingSample(buildUs: f.buildUs, rasterUs: f.rasterUs);
      }

      for (final runId in startedRuns) {
        if (scenario.autoExtractEnabled && scenario.simulatedExtractMs > 0) {
          telemetry.recordMemoryExtractStage(
            operationId: runId,
            stage: 'memory_extract_start',
          );
          telemetry.recordMemoryExtractStage(
            operationId: runId,
            stage: 'memory_extract_end',
            durationMs: scenario.simulatedExtractMs,
            factsCount: 2,
          );
        }
        telemetry.recordRunEnd(
          operationId: runId,
          ok: !stoppedRuns.contains(runId),
          cancelled: stoppedRuns.contains(runId),
        );
      }

      String canonicalMap(Map<String, StringBuffer> map) {
        final keys = map.keys.toList()..sort();
        return keys.map((k) => '$k=${map[k]!}').join('\n---\n');
      }

      String canonicalFiles(Map<String, String> files) {
        final keys = files.keys.toList()..sort();
        return keys.map((k) => '$k:${files[k]!}').join('\n===\n');
      }

      final bodyHash = sha256Hex(canonicalMap(bodyBySession));
      final thinkingHash = sha256Hex(canonicalMap(thinkingBySession));
      final toolOrderHash = sha256Hex(toolOrder.join('|'));
      final fileHash = sha256Hex(canonicalFiles(scenario.generatedFiles));
      final combinedHash = sha256Hex(
        '$bodyHash|$thinkingHash|$toolOrderHash|$fileHash',
      );

      return ReplayExecutionOutcome(
        scenarioId: scenario.id,
        bodyHash: bodyHash,
        thinkingHash: thinkingHash,
        toolOrderHash: toolOrderHash,
        fileHash: fileHash,
        combinedHash: combinedHash,
        toolOrder: List<String>.unmodifiable(toolOrder),
        lateAffectedRuns: List<String>.unmodifiable(lateAffectedRuns),
        acceptedEventsBySession: Map<String, int>.unmodifiable(acceptedBySession),
        telemetryReport: telemetry.exportSanitizedReport(),
      );
    } finally {
      telemetry.setEnabled(prevEnabled, attachFrameTimings: false);
    }
  }
}
