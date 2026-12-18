import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  group('S09-01 (C02): 学习提炼开关隔离、项目不串偏好、拒绝不生效与撤销', () {
    test('关闭提炼后请求数为 0；项目甲偏好不进乙；拒绝提议不生效；暂停学习不影响手动定制', () {
      final learning = SelfLearningEngine(
        proactiveSuggestionsEnabled: true,
        extraModelExtractEnabled: false,
      );
      expect(learning.shouldInvokeExtractModel, isFalse);

      // 模拟伪客户端：关闭时调用数为 0
      var extractModelCalls = 0;
      if (learning.shouldInvokeExtractModel) extractModelCalls++;
      expect(extractModelCalls, 0);

      // 开启后才允许提炼
      learning.extraModelExtractEnabled = true;
      if (learning.shouldInvokeExtractModel) extractModelCalls++;
      expect(extractModelCalls, 1);

      // 项目甲规则获批，绝不进入项目乙
      learning.proposeRule(
        ruleId: 'r-proj-a',
        workspaceId: 'ws-A',
        scope: LearningRuleScope.workspace,
        content: '偏好使用简洁中文注释',
        source: 'user_feedback',
      );
      learning.resolveProposal('r-proj-a', approve: true);
      expect(learning.activeRulesForWorkspace('ws-A'), hasLength(1));
      expect(learning.activeRulesForWorkspace('ws-B'), isEmpty);

      // 跨项目全局提议被拒绝 -> 不生效
      learning.proposeRule(
        ruleId: 'r-global-denied',
        workspaceId: 'ws-A',
        scope: LearningRuleScope.global,
        content: '全局规则',
        source: 'auto',
      );
      learning.resolveProposal('r-global-denied', approve: false);
      expect(learning.isRejected('r-global-denied'), isTrue);
      expect(learning.activeRulesForWorkspace('ws-B'), isEmpty);

      // 撤销项目甲规则 -> 不再生效
      learning.undoRule('r-proj-a');
      expect(learning.activeRulesForWorkspace('ws-A'), isEmpty);

      // 暂停学习时仍可手动定制（互不阻断）
      learning.learningPaused = true;
      expect(learning.shouldInvokeExtractModel, isFalse);
      expect(
        CustomizationIntentClassifier.classify('给我做一个长期报价工具'),
        CustomizationIntent.longTermCustomization,
      );
    });
  });

  group('S09-02 (C03): 诊断-动作-验证、同轮最多自动恢复 1 次、零重复外发与扣费', () {
    test('注入副本丢失/撤权/缺原生配置/插件损坏/结果未知，全部按规则隔离且未验证不报成功', () {
      final repair = SelfRepairEngine();

      // 1. 临时副本丢失 -> 本地重新生成并验证通过；同轮第二次被限流
      var regenCalls = 0;
      final r1 = repair.handleFault(
        runId: 'run-1',
        faultCode: 'temp_missing',
        targetRef: 'op-1',
        regenerateLocalArtifact: () {
          regenCalls++;
          return true;
        },
        verifyFixed: () => true,
      );
      expect(r1.status, RepairStatus.verified);
      expect(r1.verified, isTrue);
      expect(r1.externalSendTriggered, isFalse);
      expect(regenCalls, 1);

      final r1Dup = repair.handleFault(
        runId: 'run-1',
        faultCode: 'temp_missing',
        targetRef: 'op-1',
        regenerateLocalArtifact: () {
          regenCalls++;
          return true;
        },
        verifyFixed: () => true,
      );
      expect(r1Dup.status, RepairStatus.rateLimited);
      expect(regenCalls, 1);

      // 未通过验证绝不报成功
      final rUnverified = repair.handleFault(
        runId: 'run-2',
        faultCode: 'temp_missing',
        targetRef: 'op-2',
        regenerateLocalArtifact: () => true,
        verifyFixed: () => false,
      );
      expect(rUnverified.status, RepairStatus.failed);
      expect(rUnverified.verified, isFalse);

      // 2. 缺原生配置 -> 只能提示升级
      final rUpgrade = repair.handleFault(
        runId: 'run-1',
        faultCode: 'uri_config_error',
        targetRef: 'shared_out',
      );
      expect(rUpgrade.status, RepairStatus.requiresUpgrade);
      expect(rUpgrade.externalSendTriggered, isFalse);

      // 3. 撤权 -> 要求重新授权
      final rPerm = repair.handleFault(
        runId: 'run-1',
        faultCode: 'permission_revoked',
        targetRef: 'saf://1',
      );
      expect(rPerm.status, RepairStatus.requiresUserConfirm);

      // 4. 插件损坏 -> 隔离保护
      final rPlugin = repair.handleFault(
        runId: 'run-1',
        faultCode: 'plugin_corrupted',
        targetRef: 'ext.bad',
      );
      expect(rPlugin.status, RepairStatus.verified);

      // 5. 发送结果未知 -> 严禁自动重发或扣费
      final rUnknown = repair.handleFault(
        runId: 'run-1',
        faultCode: 'send_result_unknown',
        targetRef: 'msg-9',
      );
      expect(rUnknown.status, RepairStatus.requiresUserConfirm);
      expect(rUnknown.externalSendTriggered, isFalse);
    });
  });

  group('S09-03 & S09-04 (C04 / X05): 重复建议防打扰、网页大图 2,000,000/2,000,001 精确边界与事件去重', () {
    test('X05：2,000,000 不提示、2,000,001 提示；重复图片只计一次；外部与越界路径不误报；事件去重与停用防触发', () {
      final checker = ImageAssetSizeChecker();
      final sizes = <String, int>{
        '/ws/site/img/exact_2m.png': 2000000,
        '/ws/site/img/over_2m.png': 2000001,
        '/outside/secret.png': 9999999,
      };

      final refs = <String>[
        'img/exact_2m.png',
        'img/over_2m.png',
        './img/over_2m.png', // 同一本地图片重复引用 -> 只计一次
        'https://cdn.example.invalid/huge.png', // 外部 URL -> 不误报
        '../../outside/secret.png', // 目录外越界 -> 不误报
      ];

      final w1 = checker.onGenerationCompletedEvent(
        eventId: 'gen-ev-1',
        authorizedRoot: '/ws/site',
        referencedSources: refs,
        sizeOfLocalFile: (p) => sizes[p],
      );
      expect(w1, isNotNull);
      expect(w1, hasLength(1));
      expect(w1!.single.normalizedPath, '/ws/site/img/over_2m.png');
      expect(w1.single.bytes, 2000001);
      expect(checker.checkRunCount, 1);

      // 重复完成事件只检查一次
      final wDup = checker.onGenerationCompletedEvent(
        eventId: 'gen-ev-1',
        authorizedRoot: '/ws/site',
        referencedSources: refs,
        sizeOfLocalFile: (p) => sizes[p],
      );
      expect(wDup, isNull);
      expect(checker.checkRunCount, 1);

      // 停用后旧 pending 事件不再触发
      checker.enabled = false;
      final wDisabled = checker.onGenerationCompletedEvent(
        eventId: 'gen-ev-2-pending',
        authorizedRoot: '/ws/site',
        referencedSources: refs,
        sizeOfLocalFile: (p) => sizes[p],
      );
      expect(wDisabled, isNull);
      expect(checker.checkRunCount, 1);

      // C04 建议器：被拒后不再打扰
      final advisor = SelfEvolutionAdvisor(minRepeatsToPropose: 3);
      expect(advisor.observeBehavior(behaviorKey: 'export_quote', allowed: true), isNull);
      expect(advisor.observeBehavior(behaviorKey: 'export_quote', allowed: true), isNull);
      expect(advisor.observeBehavior(behaviorKey: 'export_quote', allowed: true), isNotNull);
      advisor.rejectSuggestion('export_quote');
      expect(advisor.observeBehavior(behaviorKey: 'export_quote', allowed: true), isNull);
    });
  });
}
