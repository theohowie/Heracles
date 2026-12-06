// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **目标步骤的三类计数**（2026-12-04 用户要求）。
//
// 用户原话：「目标任务分解成多步，几项进行中，几项待处理，几项已完成」。
// 目标协议（`GOAL_STEPS`）只在 wire 上回报每一步**完成与否**，没有"进行中"状态；
// 所以 UI 口径必须是**派生**的，并且只能有一处定义：
//   · 进行中 = active 状态下**第一项未完成**的步骤（0 或 1 项）；
//   · 待处理 = 未完成步骤 − 进行中的那 1 项；
//   · 已完成 = done == true 的步骤。
// 本文件钉住这个派生口径 + 三处 UI（目标条 / 目标操作面板 / `/goal status`）
// 共用的 `goalStepProgressLabel` 文案，避免各拼一份。

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/goal_service.dart';

SessionGoal _goal({
  GoalStatus status = GoalStatus.active,
  List<GoalStep> steps = const [],
}) =>
    SessionGoal(objective: '把周报写成 docx', status: status, steps: steps);

void main() {
  group('进行中 / 待处理 / 已完成 的派生计数', () {
    test('active + 1 完成 / 2 未完成 ⇒ 进行中 1、待处理 1、已完成 1', () {
      final g = _goal(steps: const [
        GoalStep(text: 'a', done: true),
        GoalStep(text: 'b'),
        GoalStep(text: 'c'),
      ]);
      expect(g.doneSteps, 1);
      expect(g.activeStepIndex, 1, reason: '第一项未完成即进行中');
      expect(g.activeSteps, 1);
      expect(g.pendingSteps, 1);
      expect(g.pendingSteps + g.activeSteps + g.doneSteps, g.steps.length);
    });

    test('已完成项**不必是前缀**：进行中仍取第一项未完成', () {
      final g = _goal(steps: const [
        GoalStep(text: 'a'),
        GoalStep(text: 'b', done: true),
        GoalStep(text: 'c'),
      ]);
      expect(g.activeStepIndex, 0);
      expect(g.pendingSteps, 1, reason: 'c 是待处理，b 已完成');
      expect(g.doneSteps, 1);
    });

    test('暂停 ⇒ 没有进行中；剩余全部待处理（不假装还在跑）', () {
      final g = _goal(status: GoalStatus.paused, steps: const [
        GoalStep(text: 'a', done: true),
        GoalStep(text: 'b'),
        GoalStep(text: 'c'),
      ]);
      expect(g.activeStepIndex, -1);
      expect(g.activeSteps, 0);
      expect(g.pendingSteps, 2);
    });

    test('全部完成 / done ⇒ 三类计数分别为 0 / 0 / N', () {
      final g = _goal(status: GoalStatus.done, steps: const [
        GoalStep(text: 'a', done: true),
        GoalStep(text: 'b', done: true),
      ]);
      expect(g.activeSteps, 0);
      expect(g.pendingSteps, 0);
      expect(g.doneSteps, 2);
    });

    test('没有步骤 ⇒ hasSteps=false，不画计数行', () {
      final g = _goal();
      expect(g.hasSteps, isFalse);
      expect(goalStepProgressLabel(g), isEmpty,
          reason: '没有步骤时不许显示"0 项"这种噪音');
    });
  });

  group('共用文案 goalStepProgressLabel', () {
    test('三处 UI 同一口径：进行中 X · 待处理 Y · 已完成 Z', () {
      final g = _goal(steps: const [
        GoalStep(text: 'a', done: true),
        GoalStep(text: 'b'),
        GoalStep(text: 'c'),
      ]);
      expect(goalStepProgressLabel(g), '进行中 1 · 待处理 1 · 已完成 1');
    });

    test('计数加总必须等于步骤总数（不丢步）', () {
      final g = _goal(steps: const [
        GoalStep(text: 'a', done: true),
        GoalStep(text: 'b', done: true),
        GoalStep(text: 'c'),
      ]);
      final label = goalStepProgressLabel(g);
      expect(label, '进行中 1 · 待处理 0 · 已完成 2');
      expect(g.activeSteps + g.pendingSteps + g.doneSteps, 3);
    });
  });
}
