// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **工作区扩展/测试/检查点/Notebook/符号大纲/工具链**（单工具多动作，覆盖 #1-#6, #14-#20）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../tools/tool_factory.dart';

/// 纯 Dart：提取常见语言的顶层类/函数/方法大纲行。
List<String> extractFileOutline(String content) {
  final re = RegExp(
    r'^\s*(?:export\s+)?(?:abstract\s+)?(?:final\s+)?(?:sealed\s+)?'
    r'(?:class|interface|enum|mixin|extension|struct|def|async\s+def|function|func|fn)\s+([A-Za-z_][A-Za-z0-9_]*)',
  );
  final out = <String>[];
  final lines = content.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final m = re.firstMatch(lines[i]);
    if (m != null) {
      out.add('L${i + 1}: ${lines[i].trim()}');
    }
  }
  return out;
}

/// 纯 Dart：探测本机常用开发工具链。
Future<Map<String, bool>> probeLocalToolchain(List<String> bins) async {
  final out = <String, bool>{};
  for (final bin in bins) {
    try {
      final res = await Process.run(
        Platform.isWindows ? 'where' : 'which',
        <String>[bin],
      );
      out[bin] = res.exitCode == 0;
    } catch (_) {
      out[bin] = false;
    }
  }
  return out;
}

List<Tool> buildExtendedTools(ToolFactory f, Capabilities caps) {
  final ws = caps.workspace;
  final wse = caps.workspaceExtra;
  final lsp = caps.lsp;
  final sm = caps.sessionMemory;
  final orch = caps.orchestration;
  final eco = caps.ecosystem;
  final am = caps.androidMedia;

  return [
    // 1. workspace_extra (#1-#6, #14-#20)
    f.build(
      name: 'workspace_extra',
      description: '检查点/大纲/批量改/测试/工具链/Notebook。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'action': {
            'type': 'string',
            'enum': [
              'list_changed_files',
              'diff_summary',
              'checkpoint_list',
              'revert_turn',
              'revert_file',
              'file_outline',
              'read_symbol',
              'bulk_replace',
              'read_notebook',
              'edit_notebook',
              'check_toolchain',
              'run_tests',
              'get_coverage',
              'install_package',
              'sandbox_snapshot',
              'sandbox_rollback',
            ],
          },
          'path': {'type': 'string'},
          'target': {'type': 'string'},
          'query': {'type': 'string'},
          'replacement': {'type': 'string'},
          'index': {'type': 'integer'},
        },
        'required': ['action'],
      },
      isAvailable: () => true,
      unavailableReason: '不可用',
      run: (args) async {
        final action = requireString(args, 'action').trim().toLowerCase();
        switch (action) {
          case 'check_toolchain':
            final bins = const ['git', 'node', 'npm', 'python3', 'dart', 'flutter', 'java', 'go', 'cargo', 'ffmpeg'];
            final res = await probeLocalToolchain(bins);
            return CapabilitySuccess(
              res.entries.map((e) => '${e.key}: ${e.value ? 'ok' : 'missing'}').join('\n'),
              metadata: res,
            );
          case 'file_outline':
            if (ws == null) return const CapabilityFailure('无工作区能力');
            final path = (optionalString(args, 'path') ?? '').trim();
            final r = await ws.read(path);
            if (r is CapabilityFailure) return r;
            final outline = extractFileOutline((r as CapabilitySuccess).data);
            return CapabilitySuccess(
              outline.isEmpty ? '未识别到顶层符号' : outline.join('\n'),
            );
          case 'read_symbol':
            if (ws == null) return const CapabilityFailure('无工作区能力');
            final path = (optionalString(args, 'path') ?? '').trim();
            final q = (optionalString(args, 'query') ?? '').trim();
            final r = await ws.read(path);
            if (r is CapabilityFailure) return r;
            final lines = (r as CapabilitySuccess).data.split('\n');
            final idx = lines.indexWhere((l) => l.contains(q));
            if (idx < 0) return CapabilityFailure('未找到符号：$q');
            final end = (idx + 30).clamp(0, lines.length);
            return CapabilitySuccess(lines.sublist(idx, end).join('\n'));
          case 'read_notebook':
            if (ws == null) return const CapabilityFailure('无工作区能力');
            final path = (optionalString(args, 'path') ?? '').trim();
            final r = await ws.read(path);
            if (r is CapabilityFailure) return r;
            try {
              final nb = jsonDecode((r as CapabilitySuccess).data) as Map<String, dynamic>;
              final cells = (nb['cells'] as List?) ?? const [];
              final out = <String>[];
              for (var i = 0; i < cells.length; i++) {
                final c = cells[i] as Map;
                final src = c['source'] is List ? (c['source'] as List).join('') : '${c['source']}';
                out.add('[#$i ${c['cell_type']}]\n$src');
              }
              return CapabilitySuccess(out.join('\n---\n'));
            } catch (e) {
              return CapabilityFailure('解析 Notebook 失败：$e');
            }
          case 'list_changed_files':
            return wse?.listChangedFiles() ?? const CapabilityFailure('未挂载工作区检查点能力');
          case 'diff_summary':
            return wse?.diffSummary() ?? const CapabilityFailure('未挂载工作区检查点能力');
          case 'checkpoint_list':
            return wse?.listCheckpoints() ?? const CapabilityFailure('未挂载工作区检查点能力');
          case 'revert_turn':
            return wse?.revertTurn(optionalString(args, 'target') ?? '') ??
                const CapabilityFailure('未挂载工作区检查点能力');
          case 'revert_file':
            return wse?.revertFile(optionalString(args, 'path') ?? '') ??
                const CapabilityFailure('未挂载工作区检查点能力');
          case 'run_tests':
            return wse?.runTests(target: optionalString(args, 'target')) ??
                const CapabilityFailure('未挂载结构化测试能力');
          case 'get_coverage':
            return wse?.getCoverage() ?? const CapabilityFailure('未挂载覆盖率能力');
          case 'install_package':
            return wse?.installPackage(
                  optionalString(args, 'target') ?? '',
                  optionalString(args, 'query') ?? '',
                ) ??
                const CapabilityFailure('未挂载包安装能力');
          case 'sandbox_snapshot':
            return wse?.sandboxSnapshot(optionalString(args, 'target') ?? '') ??
                const CapabilityFailure('未挂载沙箱快照能力');
          case 'sandbox_rollback':
            return wse?.sandboxRollback(optionalString(args, 'target') ?? '') ??
                const CapabilityFailure('未挂载沙箱回滚能力');
          case 'bulk_replace':
            return const CapabilityFailure('bulk_replace 请使用 apply_file_ops 或 edit 预览确认后执行');
          case 'edit_notebook':
            return const CapabilityFailure('edit_notebook 需配合宿主 Notebook 保存能力');
          default:
            return CapabilityFailure('未知 workspace_extra action：$action');
        }
      },
    ),

    // 2. lsp_action (#7-#13)
    f.build(
      name: 'lsp_action',
      description: 'LSP 诊断/跳转/引用/重命名。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'action': {
            'type': 'string',
            'enum': ['diagnostics', 'definition', 'references', 'hover', 'symbols', 'rename', 'code_action'],
          },
          'path': {'type': 'string'},
          'line': {'type': 'integer'},
          'column': {'type': 'integer'},
          'new_name': {'type': 'string'},
        },
        'required': ['action'],
      },
      isAvailable: () => lsp != null,
      unavailableReason: '当前环境未挂载 LSP 语言服务器',
      run: (args) async {
        final action = requireString(args, 'action').trim().toLowerCase();
        final path = optionalString(args, 'path') ?? '';
        final line = optionalInt(args, 'line') ?? 1;
        final col = optionalInt(args, 'column') ?? 1;
        return switch (action) {
          'diagnostics' => lsp!.diagnostics(path: path.isEmpty ? null : path),
          'definition' => lsp!.definition(path, line, col),
          'references' => lsp!.references(path, line, col),
          'hover' => lsp!.hover(path, line, col),
          'symbols' => lsp!.symbols(path),
          'rename' => lsp!.rename(path, line, col, optionalString(args, 'new_name') ?? ''),
          'code_action' => lsp!.codeAction(path, line, col),
          _ => CapabilityFailure('未知 lsp_action：$action'),
        };
      },
    ),

    // 3. session_memory_action (#37-#43)
    f.build(
      name: 'session_memory_action',
      description: '历史会话/记忆/Artifact 管理。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'action': {
            'type': 'string',
            'enum': [
              'search_sessions',
              'read_transcript',
              'list_sessions',
              'rename_session',
              'archive_session',
              'fork_session',
              'compact_now',
              'list_memories',
              'delete_memory',
              'artifact_upsert',
            ],
          },
          'id': {'type': 'string'},
          'text': {'type': 'string'},
          'name': {'type': 'string'},
        },
        'required': ['action'],
      },
      isAvailable: () => sm != null,
      unavailableReason: '当前环境未挂载会话/记忆管理能力',
      run: (args) async {
        final action = requireString(args, 'action').trim().toLowerCase();
        final id = optionalString(args, 'id') ?? '';
        final text = optionalString(args, 'text') ?? '';
        final name = optionalString(args, 'name') ?? '';
        return switch (action) {
          'search_sessions' => sm!.searchSessions(text),
          'read_transcript' => sm!.readTranscript(id),
          'list_sessions' => sm!.listSessions(),
          'rename_session' => sm!.renameSession(id, text),
          'archive_session' => sm!.archiveSession(id),
          'fork_session' => sm!.forkSession(id),
          'compact_now' => sm!.compactNow(),
          'list_memories' => sm!.listMemories(),
          'delete_memory' => sm!.deleteMemory(id),
          'artifact_upsert' => sm!.upsertArtifact(name, text),
          _ => CapabilityFailure('未知 session_memory_action：$action'),
        };
      },
    ),

    // 4. orchestration_action (#44-#52)
    f.build(
      name: 'orchestration_action',
      description: '子代理/工作流/定时调度。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'action': {
            'type': 'string',
            'enum': [
              'define_subagent',
              'list_subagents',
              'subagent_status',
              'send_to_subagent',
              'kill_subagent',
              'run_workflow',
              'swarm_status',
              'schedule_once',
              'automation_list',
              'automation_create',
              'automation_toggle',
              'automation_delete',
              'cancel_schedule',
            ],
          },
          'id': {'type': 'string'},
          'name': {'type': 'string'},
          'text': {'type': 'string'},
          'cron': {'type': 'string'},
          'enabled': {'type': 'boolean'},
          'delay_seconds': {'type': 'integer'},
        },
        'required': ['action'],
      },
      isAvailable: () => orch != null,
      unavailableReason: '当前环境未挂载编排与调度能力',
      run: (args) async {
        final action = requireString(args, 'action').trim().toLowerCase();
        final id = optionalString(args, 'id') ?? '';
        final name = optionalString(args, 'name') ?? '';
        final text = optionalString(args, 'text') ?? '';
        return switch (action) {
          'define_subagent' => orch!.defineSubagent(name, id, text),
          'list_subagents' => orch!.listSubagents(),
          'subagent_status' => orch!.subagentStatus(id),
          'send_to_subagent' => orch!.sendToSubagent(id, text),
          'kill_subagent' => orch!.killSubagent(id),
          'run_workflow' => orch!.runWorkflow(text),
          'swarm_status' => orch!.swarmStatus(),
          'schedule_once' => orch!.scheduleOnce(optionalInt(args, 'delay_seconds') ?? 60, text),
          'automation_list' => orch!.automationList(),
          'automation_create' => orch!.automationCreate(optionalString(args, 'cron') ?? '', text, name.isEmpty ? null : name),
          'automation_toggle' => orch!.automationToggle(id, optionalBool(args, 'enabled') ?? true),
          'automation_delete' => orch!.automationDelete(id),
          'cancel_schedule' => orch!.cancelSchedule(id),
          _ => CapabilityFailure('未知 orchestration_action：$action'),
        };
      },
    ),

    // 5. ecosystem_action (#53-#57)
    f.build(
      name: 'ecosystem_action',
      description: '技能/MCP/市场/账号查询。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'action': {
            'type': 'string',
            'enum': [
              'search_marketplace',
              'list_skills',
              'toggle_skill',
              'remove_skill',
              'list_mcp_servers',
              'disconnect_mcp',
              'list_mcp_resources',
              'read_mcp_resource',
              'list_accounts',
            ],
          },
          'name': {'type': 'string'},
          'query': {'type': 'string'},
          'uri': {'type': 'string'},
          'enabled': {'type': 'boolean'},
        },
        'required': ['action'],
      },
      isAvailable: () => eco != null,
      unavailableReason: '当前环境未挂载生态管理能力',
      run: (args) async {
        final action = requireString(args, 'action').trim().toLowerCase();
        final name = optionalString(args, 'name') ?? '';
        final query = optionalString(args, 'query') ?? '';
        final uri = optionalString(args, 'uri') ?? '';
        return switch (action) {
          'search_marketplace' => eco!.searchMarketplace(query),
          'list_skills' => eco!.listSkills(),
          'toggle_skill' => eco!.toggleSkill(name, optionalBool(args, 'enabled') ?? true),
          'remove_skill' => eco!.removeSkill(name),
          'list_mcp_servers' => eco!.listMcpServers(),
          'disconnect_mcp' => eco!.disconnectMcp(name),
          'list_mcp_resources' => eco!.listMcpResources(name),
          'read_mcp_resource' => eco!.readMcpResource(name, uri),
          'list_accounts' => eco!.listConnectedAccounts(),
          _ => CapabilityFailure('未知 ecosystem_action：$action'),
        };
      },
    ),

    // 6. android_media_action (#58-#69)
    f.build(
      name: 'android_media_action',
      description: 'logcat/分享/剪贴板/TTS/OCR/抽帧。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'action': {
            'type': 'string',
            'enum': [
              'read_logcat',
              'share_file',
              'open_url',
              'open_file',
              'clipboard_read',
              'clipboard_write',
              'list_apps',
              'pick_media',
              'pick_file',
              'tts_speak',
              'extract_video_frame',
              'transcribe_audio',
              'ocr_image',
            ],
          },
          'path': {'type': 'string'},
          'output_path': {'type': 'string'},
          'text': {'type': 'string'},
          'url': {'type': 'string'},
          'tag': {'type': 'string'},
        },
        'required': ['action'],
      },
      isAvailable: () => am != null,
      unavailableReason: '当前环境未挂载 Android/媒体扩展能力',
      run: (args) async {
        final action = requireString(args, 'action').trim().toLowerCase();
        final path = optionalString(args, 'path') ?? '';
        final out = optionalString(args, 'output_path') ?? '';
        final text = optionalString(args, 'text') ?? '';
        final url = optionalString(args, 'url') ?? '';
        final tag = optionalString(args, 'tag');
        return switch (action) {
          'read_logcat' => am!.readLogcat(tag: tag),
          'share_file' => am!.shareFile(path),
          'open_url' => am!.openUrl(url),
          'open_file' => am!.openFile(path),
          'clipboard_read' => am!.clipboardRead(),
          'clipboard_write' => am!.clipboardWrite(text),
          'list_apps' => am!.listInstalledApps(),
          'pick_media' => am!.pickMedia(),
          'pick_file' => am!.pickFile(),
          'tts_speak' => am!.ttsSpeak(text),
          'extract_video_frame' => am!.extractVideoFrame(path, out),
          'transcribe_audio' => am!.transcribeAudio(path),
          'ocr_image' => am!.ocrImage(path),
          _ => CapabilityFailure('未知 android_media_action：$action'),
        };
      },
    ),
  ];
}
