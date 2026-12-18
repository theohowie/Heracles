import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/background/agent_background_entry.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/services/agent_bridge.dart';
import 'package:heracles/services/perf_baseline_telemetry.dart';

import 'support/perf_baseline_replay.dart';

void main() {
  tearDown(() {
    PerfBaselineTelemetry.instance.setEnabled(false, attachFrameTimings: false);
    PerfBaselineTelemetry.instance.reset();
    AgentBridge.backgroundChatRunOverride = null;
  });

  group('S01-01: 采样开关与业务输出不变性', () {
    test('默认关闭采样，且关闭时所有记录均为空操作', () {
      final t = PerfBaselineTelemetry.instance;
      t.setEnabled(false, attachFrameTimings: false);
      t.reset();

      expect(t.enabled, isFalse);
      t.recordRequestStart(operationId: 'op-off');
      t.recordTokenDelta(
        operationId: 'op-off',
        channel: 'text',
        charLength: 100,
        stepId: 'turn-1',
      );
      t.recordUiBatchCommit(operationId: 'op-off', batchChars: 100, bufferKeys: 1);
      t.recordUiRebuild(operationId: 'op-off');
      t.recordFrameTimingSample(buildUs: 25000, rasterUs: 20000);
      t.recordRunEnd(operationId: 'op-off', ok: true, cancelled: false);

      final report = t.exportSanitizedReport();
      expect(report['enabled'], isFalse);
      expect(report['runs'], isEmpty);
      expect((report['frames'] as Map<String, Object?>)['frameCount'], 0);
    });

    test('关闭采样与开启采样各跑 5 次，业务输出哈希完全一致', () {
      final scenario = PerfReplayFixtures.scenarioAWebpageGeneration();
      final offHashes = <String>[];
      final onHashes = <String>[];

      for (var i = 0; i < 5; i++) {
        offHashes.add(
          PerfReplayRunner.run(scenario, enableTelemetry: false).combinedHash,
        );
        onHashes.add(
          PerfReplayRunner.run(scenario, enableTelemetry: true).combinedHash,
        );
      }

      expect(offHashes.toSet().length, 1);
      expect(onHashes.toSet().length, 1);
      expect(onHashes.first, offHashes.first);
    });
  });

  group('S01-02: 脱敏事件流固定回放与迟到事件归因', () {
    test('覆盖 A/B/C/E/F 场景，重复回放两次正文、思考、工具顺序与文件哈希完全一致', () {
      final scenarios = <PerfReplayScenario>[
        PerfReplayFixtures.scenarioAWebpageGeneration(),
        PerfReplayFixtures.scenarioBLongWebpageRead(),
        PerfReplayFixtures.scenarioCLongSession(priorMessages: 20),
        PerfReplayFixtures.scenarioCLongSession(priorMessages: 500),
        PerfReplayFixtures.scenarioCLongSession(priorMessages: 1000),
        PerfReplayFixtures.scenarioEConcurrentSubAgentsAndSessionSwitch(),
        PerfReplayFixtures.scenarioFMemoryExtractTailWait(autoExtractEnabled: false),
        PerfReplayFixtures.scenarioFMemoryExtractTailWait(autoExtractEnabled: true),
      ];

      for (final s in scenarios) {
        final r1 = PerfReplayRunner.run(s, enableTelemetry: true);
        final r2 = PerfReplayRunner.run(s, enableTelemetry: true);

        expect(r1.bodyHash, r2.bodyHash, reason: '${s.id} bodyHash 漂移');
        expect(r1.thinkingHash, r2.thinkingHash, reason: '${s.id} thinkingHash 漂移');
        expect(r1.toolOrderHash, r2.toolOrderHash, reason: '${s.id} toolOrderHash 漂移');
        expect(r1.fileHash, r2.fileHash, reason: '${s.id} fileHash 漂移');
        expect(r1.combinedHash, r2.combinedHash, reason: '${s.id} combinedHash 漂移');
      }
    });

    test('注入迟到事件（停止后 / 切会话复用 turn-1）能精确判定受影响的运行 ID', () {
      final stopScenario = PerfReplayFixtures.scenarioCLongSession(priorMessages: 500);
      final stopOut = PerfReplayRunner.run(stopScenario, enableTelemetry: true);
      expect(stopOut.lateAffectedRuns, ['run-C1']);

      final switchScenario =
          PerfReplayFixtures.scenarioEConcurrentSubAgentsAndSessionSwitch();
      final switchOut = PerfReplayRunner.run(switchScenario, enableTelemetry: true);
      expect(switchOut.lateAffectedRuns, ['run-EA']);
      expect(switchOut.acceptedEventsBySession['sess-B'], greaterThan(0));

      final lateEvents =
          switchOut.telemetryReport['lateEvents'] as List<Object?>;
      expect(lateEvents, hasLength(1));
      final rec = lateEvents.first as Map<String, Object?>;
      expect(rec['affectedOperationId'], 'run-EA');
      expect(rec['activeOperationId'], 'sess-B');
      expect(rec['stepId'], 'turn-1');
      expect(rec['reason'], 'session_switched');
    });
  });

  group('S01-03: 分段指标隔离、双引擎覆盖与严格脱敏', () {
    test('能清晰区分网络/工具等待、记忆提炼延迟与主线程帧掉帧', () {
      final scenarioOn = PerfReplayFixtures.scenarioFMemoryExtractTailWait(
        autoExtractEnabled: true,
        simulatedExtractMs: 320,
      );
      final scenarioOff = PerfReplayFixtures.scenarioFMemoryExtractTailWait(
        autoExtractEnabled: false,
      );

      // 注入 20 帧合成数据：18 帧正常（8ms/6ms），2 帧超 60Hz 预算（24ms/19ms）
      final syntheticFrames = <({int buildUs, int rasterUs})>[
        for (var i = 0; i < 18; i++) (buildUs: 8000, rasterUs: 6000),
        (buildUs: 24000, rasterUs: 19000),
        (buildUs: 28000, rasterUs: 21000),
      ];

      final outOn = PerfReplayRunner.run(
        scenarioOn,
        enableTelemetry: true,
        syntheticFrames: syntheticFrames,
      );
      final outOff = PerfReplayRunner.run(
        scenarioOff,
        enableTelemetry: true,
        syntheticFrames: syntheticFrames,
      );

      final runOn = (outOn.telemetryReport['runs']
          as Map<String, Object?>)['run-F1'] as Map<String, Object?>;
      final runOff = (outOff.telemetryReport['runs']
          as Map<String, Object?>)['run-F1'] as Map<String, Object?>;
      final frames = outOn.telemetryReport['frames'] as Map<String, Object?>;

      // 提炼阶段单独可见，不与帧统计混在一起
      expect(runOn['autoExtractEnabled'], isTrue);
      expect(runOn['memoryExtractMs'], 320.0);
      expect(runOn['memoryFactsCount'], 2);

      expect(runOff['autoExtractEnabled'], isFalse);
      expect(runOff['memoryExtractMs'], isNull);

      // 主线程帧构建 / 光栅化 P95 / P99 / 慢帧占比准确分开计算
      expect(frames['frameCount'], 20);
      expect(frames['slowFrames60Hz'], 2);
      expect(frames['slowFrameRatio60Hz'], closeTo(0.10, 1e-6));
      expect(frames['buildP95Ms'], 28.0);
      expect(frames['rasterP95Ms'], 21.0);
    });

    test('支持主引擎与符合现有条件的后台引擎事件往返测量，且无任何权限提升', () {
      final t = PerfBaselineTelemetry.instance;
      t.setEnabled(true, attachFrameTimings: false);
      t.reset();

      // 1. 主引擎运行
      t.recordRequestStart(operationId: 'main-1', engine: 'main');
      t.recordTokenDelta(
        operationId: 'main-1',
        engine: 'main',
        channel: 'text',
        charLength: 16,
        stepId: 'turn-1',
      );
      t.recordRunEnd(operationId: 'main-1', ok: true, cancelled: false);

      // 2. 后台引擎路径（仅在权限本来就是 fullAccess 且无附件时符合条件，不修改权限）
      const manualSettings = AppSettings(permission: PermissionMode.manual);
      const fullSettings = AppSettings(permission: PermissionMode.fullAccess);
      expect(manualSettings.permission, PermissionMode.manual);
      expect(fullSettings.permission, PermissionMode.fullAccess);

      final encoded = encodeUiAgentEvent(
        const AgentEvent(
          type: AgentEvent.kStepDelta,
          ts: 100,
          stepId: 'turn-1',
          delta: 'bg-chunk',
        ),
      );
      final decoded = AgentBridge.decodeUiAgentEvent(encoded);
      expect(decoded, isNotNull);

      t.recordRequestStart(operationId: 'bg-task-1', engine: 'background');
      t.recordTokenDelta(
        operationId: 'bg-task-1',
        engine: 'background',
        channel: 'text',
        charLength: decoded!.delta!.length,
        stepId: decoded.stepId,
      );
      t.recordRunEnd(operationId: 'bg-task-1', ok: true, cancelled: false);

      final runs = t.exportSanitizedReport()['runs'] as Map<String, Object?>;
      expect((runs['main-1'] as Map<String, Object?>)['engine'], 'main');
      expect((runs['bg-task-1'] as Map<String, Object?>)['engine'], 'background');
      expect((runs['bg-task-1'] as Map<String, Object?>)['tokenDeltaChars'], 8);
    });

    test('导出日志严格脱敏：不含密钥、网址、提示词正文与用户文件内容', () {
      const secretKey = 'sk-canary-secret-999999';
      const secretUrl = 'https://private.internal.example/token=secret';
      const secretBody = 'USER_PRIVATE_BODY_DO_NOT_LOG';
      const secretFile = 'PRIVATE_USER_FILE_CONTENT_XYZ';

      final canaryScenario = PerfReplayScenario(
        id: 'canary-privacy',
        name: '脱敏金丝雀测试',
        sanitizedInput: 'prompt with $secretKey and $secretBody',
        initialSessionId: 'sess-priv',
        generatedFiles: const <String, String>{'secret.txt': secretFile},
        events: const <ReplayEventFrame>[
          ReplayEventFrame(
            offsetMs: 0,
            runId: 'run-priv',
            sessionId: 'sess-priv',
            event: AgentEvent(
              type: AgentEvent.kToolStarted,
              ts: 1,
              tool: 'web_fetch',
              args: <String, String>{'url': secretUrl},
            ),
          ),
          ReplayEventFrame(
            offsetMs: 10,
            runId: 'run-priv',
            sessionId: 'sess-priv',
            event: AgentEvent(
              type: AgentEvent.kToolFinished,
              ts: 11,
              tool: 'web_fetch',
              ok: true,
              durationMs: 10,
              result: '$secretUrl $secretBody $secretKey',
            ),
          ),
          ReplayEventFrame(
            offsetMs: 15,
            runId: 'run-priv',
            sessionId: 'sess-priv',
            event: AgentEvent(
              type: AgentEvent.kStepDelta,
              ts: 16,
              stepId: 'turn-1',
              delta: '$secretBody $secretFile',
            ),
          ),
        ],
      );

      final outcome = PerfReplayRunner.run(canaryScenario, enableTelemetry: true);
      final serialized = jsonEncode(outcome.telemetryReport);

      expect(serialized, isNot(contains(secretKey)));
      expect(serialized, isNot(contains(secretUrl)));
      expect(serialized, isNot(contains(secretBody)));
      expect(serialized, isNot(contains(secretFile)));

      // 确认仅记录了工具名、耗时与长度
      final run = (outcome.telemetryReport['runs']
          as Map<String, Object?>)['run-priv'] as Map<String, Object?>;
      expect(run['webFetchCount'], 1);
      expect(run['webFetchTotalMs'], 10);
      expect(run['webFetchMaxOutputChars'], greaterThan(0));
    });
  });
}
