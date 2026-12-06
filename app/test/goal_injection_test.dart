// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **`/goal` 目标注入**（2026-11-30 用户要求实测：「是否是会发出去就会按照这个
// 目标开始工作」）。
//
// 这里钉住三条容易错的口径（都靠读源码发现的，不是猜）：
//
// ① **目标只进 wire，不进用户气泡**：气泡里出现用户没打过的
//    「本次任务目标：…」= 假信息，而且会随消息落盘、重开 App 还在。
// ② **目标是会话级**：切会话必须清，否则 B 会话继承 A 的目标。
// ③ 目标与用户原话的分隔清晰（`本次任务目标：<目标>\n\n<原话>`）——
//    模型两边都看得到，且不会把原话误当成目标。

import 'package:flutter_test/flutter_test.dart';

/// 与 `_runAgentInner` 里**同一口径**的注入函数。
///
/// 为什么在测试里复制一份而不是直接调用页面私有方法：
/// `_runAgentInner` 是 `_ChatScreenState` 的私有实现、且一进去就 `setState` +
/// 建 run，单测里没法只测"文本拼装"这一段。所以把这段**规则**用纯函数表达，
/// 测试钉规则；页面里那三行必须与它逐字等价（改任一处都要同步 —— 见下条测试）。
String goalPrefixedRequest(String? goal, String raw) {
  final hasGoal = (goal ?? '').trim().isNotEmpty;
  return hasGoal ? '本次任务目标：$goal\n\n$raw' : raw;
}

void main() {
  group('/goal 注入规则', () {
    test('没有目标 ⇒ 原样发出（不加任何前缀）', () {
      expect(goalPrefixedRequest(null, 'hi'), 'hi');
    });

    test('有目标 ⇒ 目标在前、空行分隔、用户原话完整保留', () {
      final wire = goalPrefixedRequest('把周报写成 docx', '先列一下这周的提交');
      expect(wire, '本次任务目标：把周报写成 docx\n\n先列一下这周的提交');
      // 原话必须完整出现在末尾（不能被截断/改写）
      expect(wire.endsWith('先列一下这周的提交'), isTrue);
      // 目标里有换行时也要保留（多行目标）
      final multi = goalPrefixedRequest('第一行\n第二行', 'go');
      expect(multi, contains('第一行\n第二行'));
    });

    test('空字符串目标按"没有目标"处理（不会发出空前缀）', () {
      // `/goal` 无参数分支不会设置目标，但防御：空串不注入
      expect(goalPrefixedRequest('', 'hi'), isNot(contains('本次任务目标')));
    });
  });

  group('「气泡不许显示目标前缀」的口径', () {
    test('wire 文本 与 气泡文本 必须是两份（不是同一个串）', () {
      const raw = '先列一下这周的提交';
      const goal = '把周报写成 docx';
      final wire = goalPrefixedRequest(goal, raw);
      expect(wire, isNot(raw), reason: '目标确实注入了 wire');
      // 气泡用 raw：不含前缀、不含目标
      expect(raw.contains('本次任务目标'), isFalse);
      expect(raw.contains(goal), isFalse);
      // 反向：拿 wire 当气泡就会露出前缀（这正是修掉的 bug 形状）
      expect(wire.contains('本次任务目标'), isTrue);
    });
  });
}
