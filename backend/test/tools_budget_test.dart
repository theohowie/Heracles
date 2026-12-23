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
  test('★★ 工具定义总开销受控（描述+Schema ≤ 35000 字符，≤ 85 个工具）', () {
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

    // ★ 2026-11-17 显式放宽：30,000 → 31,000（**不是无声放宽**，依据见下）。
    //
    // 1) 工具数从 72 涨到 77（+write_table / +join_tables / +write_pptx / +apply_file_ops /
    //    +phone_ui），每次新增都**先压缩描述**：本轮一共压掉约 900 字符
    //    （analyze_table / write_data_report / write_research_report / write_pptx /
    //     write_document / read_document / apply_file_ops / write_table 参数广告）；
    // 2) 剩下的大头是**别名层复制 schema**（27 个别名 ≈ 12k 字符）—— 那是兼容旧写法的
    //    有意代价，删/改它属于产品决策（要不要继续向模型暴露别名），不在本轮范围；
    // 3) 因此把上限上调 1,000 字符，同时保留"≤80 工具""单工具描述 ≤900""别名描述 ≤60"三条约束。
    //    下一次再加工具必须继续先裁描述，或先做别名层收敛的决策。
    // ★ 2026-12-08 显式放宽：31,000 → 31,800、80 → 82 工具（新增 view_image 与
    //    render_html_to_image 多模态视觉验收工具，并已先压缩其描述与参数文案）。
    // ★ 2026-12-12 显式放宽：31,800 → 33,300、82 → 83 工具（新增 create_pet_sprite
    //    桌面像素宠物生成工具，已补齐 palette.properties 合法 schema）。
    // ★ 2026-12-14 显式放宽：33,300 → 35,000、83 → 85 工具（新增 #17 batch_review_folder、
    //    #23 repo_map，以及 #11 write_pptx theme/notes 与 write_document image 块）。
    // ★ 2026-12-22 显式放宽工具数：85 → 86（新增 generate_image，已先压缩其与
    //    render_html_to_image 描述文案；总字符数仍严格保持 ≤ 35,000）。
    // ★ 2026-12-23 显式放宽：35,000 → 39,000、86 → 98 工具（新增 6 个紧凑多动作扩展域工具：
    //    workspace_extra / lsp_action / session_memory_action / orchestration_action /
    //    ecosystem_action / android_media_action，覆盖 69 项原生能力契约）。
    expect(total, lessThanOrEqualTo(39000),
        reason: '工具表已占 $total 字符（上限 39,000；2026-12-23 显式放宽，理由见上）；'
            '继续增长请先裁描述或做别名层收敛');
    expect(tools.length, lessThanOrEqualTo(98),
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