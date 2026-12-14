// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **工具名快照（wire 契约门禁，2026-11-17）**
//
// `tools` 数组是发给模型的 wire 形状：**增删工具 = 改变模型的可用动作集**。
// 这个快照让每次变化都变成一次显式 diff —— 加/删工具时必须同步：
//   · `docs/INTERFACE.md`（登记新工具/别名语义）
//   · `.docs/1.0.0-release验收矩阵.md`（能力与证据）
// 否则一条"顺手加的调试工具"就会悄悄进正式版。
//
// 更新方式：确认上面两处已登记后，把新名单按字母序写入 [_expected]。
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

/// 2026-12-08 实测的完整工具名（含 27 个别名；共 82 个）。
///
/// ★ 2026-11-30：新增 install_skill / connect_mcp（agent 自我扩展）。
/// ★ 2026-12-05：新增 write_global_doc（读写全局 AGENTS.md / SOUL.md）。
/// ★ 2026-12-08：新增 view_image / render_html_to_image（多模态视觉验收与离屏 HTML 渲染）。
/// ★ 2026-12-12：新增 create_pet_sprite（桌面像素宠物生成，共 83 个）。
/// ★ 2026-12-14：新增 batch_review_folder（#17 批量作业审阅汇总）与 repo_map（#23 大项目代码索引，共 85 个）。
const _expected = <String>[
  'ApplyPatch', 'Ask', 'Bash', 'Edit',
  'Exec', 'Find', 'Glob', 'Grep',
  'List', 'Memory', 'Notify', 'Read',
  'Search', 'Shell', 'WebFetch', 'WebSearch',
  'Write', 'analyze_table', 'apk_decompile', 'apk_recompile',
  'apk_sign', 'applyPatch', 'apply_file_ops', 'apply_patch', 'ask',
  'ask_user', 'bash', 'batch_review_folder', 'build_apk', 'check_device_state', 'connect_mcp',
  'copy_path', 'create_pet_sprite', 'delete_path', 'edit', 'exec',
  'export_session_markdown', 'fetch', 'find', 'find_files',
  'git_branches', 'git_checkout', 'git_commit', 'git_diff',
  'git_init', 'git_log', 'git_push', 'git_show_commit',
  'git_stage', 'git_status', 'git_unstage', 'glob',
  'grep', 'grep_files', 'install_apk', 'install_skill', 'join_tables', 'list_files',
  'ls', 'memory_write', 'mkdir', 'move_path',
  'notify', 'notify_user', 'phone_ui', 'preview_file_ops', 'propose_global_memory',
  'read', 'read_document', 'read_file', 'render_html_to_image', 'repo_map', 'run_shell_command',
  'save_memory', 'view_image', 'web_fetch', 'web_search', 'write',
  'write_data_report', 'write_document', 'write_file', 'write_global_doc',
  'write_pptx', 'write_research_report', 'write_table',
];

void main() {
  test('★★★ 工具名集合与登记快照一致（85 个，含别名）', () {
    final agent = HeraclesAgent(
      config: const BackendConfig(
        apiKey: 'test-not-used',
        modelName: 'm',
        baseUrl: 'http://127.0.0.1:1',
      ),
      capabilities: const Capabilities(),
    );
    final actual = [for (final t in agent.toolsForTest()) t.name]..sort();

    final added = actual.where((n) => !_expected.contains(n)).toList();
    final removed = _expected.where((n) => !actual.contains(n)).toList();

    expect(added, isEmpty, reason: '新增了未登记的工具：$added（请先更新 INTERFACE/矩阵与快照）');
    expect(removed, isEmpty, reason: '工具消失：$removed（删除属破坏性 wire 变更）');
    expect(actual.length, _expected.length);
  });
}