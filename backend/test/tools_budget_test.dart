// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **工具表上下文预算门禁（2026-11-17）**
//
// 工具定义（名字 + 描述 + JSON Schema）**每一轮都进上下文**。实测（2026-11-17）：
// 72 个工具、描述合计 11,227 字符、Schema 合计 20,688 字符，总计 31,915 字符。
//
// 其中**别名层**（`Exec/exec/Bash/bash/Shell` 等 27 个别名）为了兼容旧写法复制了
// 正式工具的完整 schema —— 这是有意代价，不是 bug；但它必须**有上限**，
// 否则以后每加一个工具/别名，窗口预算都会被悄悄吃掉。
//
// 本门禁用数字钉住：超过阈值就必须显式决策（裁别名或缩描述），不许无感增长。
import 'dart:convert';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  test('★★ 工具定义总开销受控（描述+Schema ≤ 30000 字符，≤ 80 个工具）', () {
    final agent = HeraclesAgent(
      config: const BackendConfig(
        apiKey: 'test-not-used',
        modelName: 'm',
        baseUrl: 'http://127.0.0.1:1',
      ),
      capabilities: const Capabilities(),
    );
    final tools = agent.toolsForTest();

    var total = 0;
    var maxDesc = 0;
    String? maxDescTool;
    for (final t in tools) {
      total += t.description.length + jsonEncode(t.parameters).length;
      if (t.description.length > maxDesc) {
        maxDesc = t.description.length;
        maxDescTool = t.name;
      }
    }

    expect(total, lessThanOrEqualTo(30000),
        reason: '工具表已占 $total 字符（实测 2026-11-17 为 31,915）；'
            '继续增长会挤压真实上下文预算 —— 裁别名或缩描述后再放宽');
    expect(tools.length, lessThanOrEqualTo(80),
        reason: '工具数量 ${tools.length}（含别名）—— 别名膨胀要有上限');
    expect(maxDesc, lessThanOrEqualTo(900),
        reason: '单个工具描述 $maxDesc 字符（$maxDescTool）过长，模型难以快速判断用途');
  });

  test('★ 别名描述必须短（不许复制正式工具长文案）', () {
    final agent = HeraclesAgent(
      config: const BackendConfig(
        apiKey: 'test-not-used',
        modelName: 'm',
        baseUrl: 'http://127.0.0.1:1',
      ),
      capabilities: const Capabilities(),
    );
    final aliasNames = {for (final v in toolAliases.values) ...v};
    final aliases = agent
        .toolsForTest()
        .where((t) => aliasNames.contains(t.name))
        .toList();
    expect(aliases, isNotEmpty);
    for (final t in aliases) {
      expect(t.description.length, lessThanOrEqualTo(60),
          reason: '别名 `${t.name}` 的描述 ${t.description.length} 字符 —— '
              '复制长文案会白吃每轮上下文');
    }
  });
}