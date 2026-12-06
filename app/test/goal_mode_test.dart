// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **目标模式状态机**测试（2026-12-01 用户七问）。
//
// 每条测试对应一个提问，避免"实现了但语义不对"：
// ① 完成依据（无证据不认）· ② 没完成怎么办（续轮/预算尽暂停）
// ③ 分步（步骤未全完成不许 DONE）· ⑤ 修改 · ⑥ 暂停 · ⑦ 删除（存储层）

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/goal_service.dart';

void main() {
  SessionGoal goal({
    int used = 0,
    int max = 8,
    List<GoalStep> steps = const [],
    List<String> criteria = const [],
  }) =>
      SessionGoal(
        objective: '把周报写成 docx',
        criteria: criteria,
        steps: steps,
        roundsUsed: used,
        maxRounds: max,
      );

  group('① 完成依据：DONE 必须有证据', () {
    test('有证据 + 步骤全完成 ⇒ done', () {
      final g = goal(steps: const [GoalStep(text: '汇总', done: true)]);
      final r = applyGoalDirective(
        g,
        const GoalDirective(
          status: GoalStatus.done,
          evidence: '/w/周报.docx 已生成，read_document 读到 12 段',
        ),
      );
      expect(r.status, GoalStatus.done);
      expect(r.lastEvidence, contains('周报.docx'));
    });

    test('**无证据**声称 DONE ⇒ 不认，按未完成处理（active + 原因）', () {
      final g = goal(steps: const [GoalStep(text: '汇总', done: true)]);
      final r = applyGoalDirective(
        g,
        const GoalDirective(status: GoalStatus.done, evidence: '   '),
      );
      expect(r.status, GoalStatus.active, reason: '没有证据不许判完成');
      expect(r.blockedReason, contains('没有给出证据'));
      expect(r.roundsUsed, 1);
    });

    test('证据有但**步骤未完** ⇒ 同样不认', () {
      final g = goal(steps: const [
        GoalStep(text: '汇总', done: true),
        GoalStep(text: '排版', done: false),
      ]);
      final r = applyGoalDirective(
        g,
        const GoalDirective(status: GoalStatus.done, evidence: '写了文件'),
      );
      expect(r.status, GoalStatus.active);
      expect(r.blockedReason, contains('步骤未完成'));
    });
  });

  group('② 没完成怎么办：续轮与预算', () {
    test('CONTINUE ⇒ 轮次 +1，仍 active，可自动续轮', () {
      final g = goal(used: 1);
      final r = applyGoalDirective(
        g,
        const GoalDirective(status: GoalStatus.active, evidence: '已写一半'),
      );
      expect(r.status, GoalStatus.active);
      expect(r.roundsUsed, 2);
      expect(r.canAutoContinue, isTrue);
    });

    test('轮次用尽 ⇒ paused（不再烧钱，等用户决定）', () {
      final g = goal(used: 7, max: 8);
      final r = applyGoalDirective(
        g,
        const GoalDirective(status: GoalStatus.active, evidence: '还没做完'),
      );
      expect(r.status, GoalStatus.paused);
      expect(r.blockedReason, contains('预算'));
      expect(r.canAutoContinue, isFalse);
    });

    test('模型没给判定 ⇒ 也算一轮（不会无限白跑）', () {
      final r = applyGoalDirective(goal(used: 2), null);
      expect(r.roundsUsed, 3);
    });

    test('BLOCKED ⇒ paused 且保留原因（不是失败，是需要人）', () {
      final r = applyGoalDirective(
        goal(),
        const GoalDirective(
          status: GoalStatus.paused,
          evidence: '缺 API Key',
          blockedReason: '需要用户提供 Key',
        ),
      );
      expect(r.status, GoalStatus.paused);
      expect(r.blockedReason, contains('Key'));
    });
  });

  group('③ 分步：第一轮要出步骤，进度可回报', () {
    test('判据/步骤能从上轮解析并写回目标', () {
      final text = '''
我先拆一下：
GOAL_CRITERIA: docx 文件存在 | 含 6 个章节 | 数字与源数据一致
GOAL_STEPS: [ ] 收集素材 | [ ] 写正文 | [ ] 生成 docx
GOAL_STATUS: CONTINUE
GOAL_EVIDENCE: 还没开始正文
''';
      final d = parseGoalDirective(text)!;
      expect(d.criteria, hasLength(3));
      expect(d.steps, hasLength(3));
      expect(d.steps.every((s) => !s.done), isTrue);

      final next = applyGoalDirective(goal(), d);
      expect(next.criteria, hasLength(3));
      expect(next.steps, hasLength(3));
    });

    test('[x] / [ ] 进度解析正确（含 markdown 装饰）', () {
      final d = parseGoalDirective('''
**GOAL_STEPS:** [x] 收集素材 | [ ] 写正文
**GOAL_STATUS:** CONTINUE
''')!;
      expect(d.steps.first.done, isTrue);
      expect(d.steps.last.done, isFalse);
    });
  });

  group('④ 自主激活：只注入 active 目标，且注入的是"状态+判据+步骤"', () {
    test('active 的注入文本包含目标/判据/步骤/输出契约', () {
      final g = goal(
        criteria: const ['docx 存在'],
        steps: const [GoalStep(text: '写正文')],
      );
      final p = buildGoalPrompt(g);
      expect(p, contains('把周报写成 docx'));
      expect(p, contains('docx 存在'));
      expect(p, contains('[ ] 写正文'));
      expect(p, contains('GOAL_STATUS:'));
      expect(p, contains('GOAL_EVIDENCE:'));
    });

    test('未定义判据/步骤时会**要求本轮先定义**', () {
      final p = buildGoalPrompt(goal());
      expect(p, contains('尚未定义'));
      expect(p, contains('尚未拆分'));
      expect(p, contains('GOAL_CRITERIA'));
      expect(p, contains('GOAL_STEPS'));
    });

    test('paused 状态标签正确（界面/注入都靠它）', () {
      final p = buildGoalPrompt(goal().copyWith(status: GoalStatus.paused));
      expect(p, contains('已暂停'));
    });
  });

  group('⑤ 中途修改：换目标会重置步骤/轮次、回到 active', () {
    test('withObjective 保留 maxRounds，重置其余', () {
      final g = goal(
        used: 3,
        max: 6,
        steps: const [GoalStep(text: '旧步骤', done: true)],
        criteria: const ['旧判据'],
      ).copyWith(status: GoalStatus.paused);
      final next = g.withObjective('改成 PPT');
      expect(next.objective, '改成 PPT');
      expect(next.status, GoalStatus.active);
      expect(next.roundsUsed, 0);
      expect(next.steps, isEmpty);
      expect(next.criteria, isEmpty);
      expect(next.maxRounds, 6);
    });
  });

  group('⑥ 暂停 / 恢复：状态位控制注入与续轮', () {
    test('paused ⇒ canAutoContinue=false（不注入续跑）', () {
      final g = goal().copyWith(status: GoalStatus.paused);
      expect(g.canAutoContinue, isFalse);
      expect(g.isActive, isFalse);
    });

    test('resume ⇒ active 且继续消耗既有轮次', () {
      final g = goal(used: 2).copyWith(status: GoalStatus.paused);
      final resumed = g.copyWith(status: GoalStatus.active);
      expect(resumed.canAutoContinue, isTrue);
      expect(resumed.roundsUsed, 2);
    });
  });

  group('⑦ 删除 + 持久化（编码/解码）', () {
    test('编码解码往返一致', () {
      final g = goal(
        used: 2,
        max: 5,
        criteria: const ['a', 'b'],
        steps: const [
          GoalStep(text: '第一步', done: true),
          GoalStep(text: '第二步'),
        ],
      ).copyWith(status: GoalStatus.paused, lastEvidence: 'e');
      final back = SessionGoal.decode(g.encode())!;
      expect(back.objective, g.objective);
      expect(back.status, GoalStatus.paused);
      expect(back.criteria, ['a', 'b']);
      expect(back.steps.map((s) => s.done).toList(), [true, false]);
      expect(back.roundsUsed, 2);
      expect(back.maxRounds, 5);
      expect(back.lastEvidence, 'e');
    });

    test('坏数据/空 ⇒ null（当没有目标，不半信半疑）', () {
      expect(SessionGoal.decode(null), isNull);
      expect(SessionGoal.decode(''), isNull);
      expect(SessionGoal.decode('not json'), isNull);
      expect(SessionGoal.decode('{"objective":""}'), isNull);
    });
  });

  test('指令解析：没有 GOAL_STATUS ⇒ null（本轮算未完成，不猜）', () {
    expect(parseGoalDirective('我做了很多事，但没给判定'), isNull);
  });

  test('指令解析：DONE/COMPLETE、BLOCKED/STUCK 都认（宽松但明确）', () {
    expect(parseGoalDirective('GOAL_STATUS: COMPLETE')!.status, GoalStatus.done);
    expect(parseGoalDirective('GOAL_STATUS: STUCK')!.status, GoalStatus.paused);
    expect(parseGoalDirective('GOAL_STATUS: CONTINUE')!.status,
        GoalStatus.active);
  });

  group('历史还原：wire 注入块 → 用户原话（用户报「目标完成后气泡没了」）', () {
    test('目标注入 ⇒ 还原成用户原话（气泡不再消失）', () {
      const wire = '## 当前任务目标（Goal Mode，状态：进行中）\n'
          '目标：写周报\n轮次：1/8\n'
          '完成判据：\n- docx 存在\n\n---\n\n先列出这周提交';
      expect(recoverUserText(wire), '先列出这周提交');
    });

    test('技能注入 ⇒ 还原成 `/技能名 要求`', () {
      const wire = '## 本轮使用技能：weekly-report\n（写周报）\n\n'
          '## 技能：weekly-report\n正文\n\n---\n\n出这一周的';
      expect(recoverUserText(wire), '/weekly-report 出这一周的');
    });

    test('plan 包装 ⇒ 还原成 `/plan 要求`', () {
      const wire = '请先给出完成这件事的计划（用 write_todos 记录），再开始执行。'
          '要求：做登录页';
      expect(recoverUserText(wire), '/plan 做登录页');
      const empty = '请先给出完成这件事的计划（用 write_todos 记录），再开始执行。';
      expect(recoverUserText(empty), '/plan');
    });

    test('普通消息原样返回（不误伤）', () {
      expect(recoverUserText('帮我看下这个 bug'), '帮我看下这个 bug');
      expect(recoverUserText('/goal 写周报'), '/goal 写周报');
    });

    test('还原不出 ⇒ null（老脏数据才跳过）', () {
      expect(recoverUserText('## 当前任务目标（无分隔线）'), isNull);
      expect(recoverUserText('   '), isNull);
    });
  });

  group('目标多步拆分计数（进行中 / 待处理 / 已完成）', () {
    test('active 且有部分完成 ⇒ 第一个未完成计为进行中，其余未完成为待处理', () {
      const g = SessionGoal(
        objective: '发布新版本',
        steps: [
          GoalStep(text: '跑单测', done: true),
          GoalStep(text: '修溢出', done: false),
          GoalStep(text: '打包签名', done: false),
          GoalStep(text: '真机验收', done: false),
        ],
      );
      expect(g.activeStepIndex, 1);
      expect(g.activeSteps, 1);
      expect(g.pendingSteps, 2);
      expect(g.doneSteps, 1);
      expect(goalStepProgressLabel(g), '进行中 1 · 待处理 2 · 已完成 1');
    });

    test('paused ⇒ 无进行中步骤，所有未完成都算待处理', () {
      const g = SessionGoal(
        objective: '发布新版本',
        status: GoalStatus.paused,
        steps: [
          GoalStep(text: '跑单测', done: true),
          GoalStep(text: '修溢出', done: false),
          GoalStep(text: '打包签名', done: false),
        ],
      );
      expect(g.activeStepIndex, -1);
      expect(g.activeSteps, 0);
      expect(g.pendingSteps, 2);
      expect(g.doneSteps, 1);
      expect(goalStepProgressLabel(g), '进行中 0 · 待处理 2 · 已完成 1');
    });

    test('全部完成 ⇒ 进行中 0 · 待处理 0 · 已完成 N', () {
      const g = SessionGoal(
        objective: '发布新版本',
        status: GoalStatus.done,
        steps: [
          GoalStep(text: '跑单测', done: true),
          GoalStep(text: '打包签名', done: true),
        ],
      );
      expect(g.activeStepIndex, -1);
      expect(g.activeSteps, 0);
      expect(g.pendingSteps, 0);
      expect(g.doneSteps, 2);
      expect(goalStepProgressLabel(g), '进行中 0 · 待处理 0 · 已完成 2');
    });

    test('无步骤 ⇒ 返回空串', () {
      const g = SessionGoal(objective: '简单目标');
      expect(goalStepProgressLabel(g), isEmpty);
    });
  });
}
