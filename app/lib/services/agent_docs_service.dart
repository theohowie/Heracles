// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **全局 Agent 档案**（2026-12-04，用户要求）：
//
// > 「Agents.md 和 soul.md 文件应该自动生成在根目录，不受工作区限制，
// >   为任意工作区可以用」
//
// 落地口径：
// · 文件放在 **App 私有根目录**（Kotlin `context.filesDir`），不在任何工作区里
//   —— 换工作区、换会话都还是同一份；默认 App 工作区只是它的子目录
//   （`filesDir/app-workspace`），所以对用户来说是「根目录」这一层。
// · 首次调用 `agent.root` 时原生侧**自动生成模板**（已存在则原样保留）。
// · 注入：所有工作区共用；工作区里如果另有 `AGENTS.md`/`SOUL.md`，作为
//   项目级补充再注入一段（不覆盖全局）。
//
// 为什么读文件必须走**绝对路径**：`DeviceFs` 的契约是绝对 POSIX 路径，
// 传相对路径会被拒绝（`fs.readText` 返回 `路径为空`）。此前
// `local_agent` 里直接读 `'AGENTS.md'` 的代码就踩了这个坑（静默读不到），
// 这次一并修掉。
library;

import 'package:heracles_backend/heracles_backend.dart'
    show
        AgentDocsCapability,
        CapabilityFailure,
        CapabilityResult,
        CapabilitySuccess,
        ContractWorkspace;

import 'device_capabilities.dart';

/// 全局档案的三个绝对路径（原生 `agent.root` 的返回值）。
class AgentDocsPaths {
  const AgentDocsPaths({
    required this.root,
    required this.agentsPath,
    required this.soulPath,
  });

  /// App 私有根目录（所有工作区共用）。
  final String root;

  /// `/data/data/<pkg>/files/AGENTS.md`
  final String agentsPath;

  /// `/data/data/<pkg>/files/SOUL.md`
  final String soulPath;

  /// `/data/data/<pkg>/files/MEMORY.md`
  String get memoryPath {
    final base = root.endsWith('/') ? root.substring(0, root.length - 1) : root;
    return '$base/MEMORY.md';
  }

  static const String kDefaultMemoryTemplate = '# MEMORY.md\n\n'
      '<!-- Your curated long-term memory: durable facts, preferences, and commitments. -->\n\n'
      '## Facts\n\n\n'
      '## Preferences\n\n\n'
      '## Commitments\n\n';

  /// 从原生返回字典解析全局档案路径，缺字段或含错误时返回 null。
  static AgentDocsPaths? fromMap(Map<String, Object?> raw) {
    if (errorOf(raw) != null) return null;
    final root = (raw['root'] as String?)?.trim() ?? '';
    final agents = (raw['agentsPath'] as String?)?.trim() ?? '';
    final soul = (raw['soulPath'] as String?)?.trim() ?? '';
    if (root.isEmpty || agents.isEmpty || soul.isEmpty) return null;
    return AgentDocsPaths(root: root, agentsPath: agents, soulPath: soul);
  }
}

/// 维护全局档案的薄服务（可注入通道，便于 widget/单测）。
class AgentDocsService {
  const AgentDocsService({this.client = const DeviceChannelClient()});

  final DeviceChannelClient client;

  /// 确保全局档案存在并返回路径。失败（老版本原生 / 通道不可用）⇒ null。
  ///
  /// 原生 `agent.root` 本身幂等：文件不存在才写模板，存在则一个字节都不动。
  Future<AgentDocsPaths?> ensure() async {
    try {
      final raw = await client.call('agent.root');
      return AgentDocsPaths.fromMap(raw);
    } catch (_) {
      return null;
    }
  }

  /// 启动路径专用：失败静默（档案是增强项，不该把首帧拖住/弄崩）。
  Future<void> ensureQuietly() async {
    await ensure();
  }

  /// 读一份全局档案；不存在 / 读失败 ⇒ null（**不要**把空串当"文件存在"）。
  Future<String?> readText(String path) async {
    final p = path.trim();
    if (p.isEmpty) return null;
    try {
      final raw = await client.call('fs.readText', <String, Object?>{
        'path': p,
        'offsetLine': 1,
        'maxLines': 0,
      });
      if (errorOf(raw) != null) return null;
      return (raw['text'] as String?) ?? '';
    } catch (_) {
      return null;
    }
  }

  /// 写一份全局档案；成功返回 `null`，失败返回错误信息。
  Future<String?> writeText(String path, String content) async {
    final p = path.trim();
    if (p.isEmpty) return '路径为空';
    try {
      final raw = await client.call('fs.writeText', <String, Object?>{
        'path': p,
        'text': content,
      });
      return errorOf(raw);
    } catch (e) {
      return '写入失败：$e';
    }
  }
}

/// 全局 Agent 档案能力（`AGENTS.md` / `SOUL.md`）的宿主实现。
///
/// 走 `agent.root` + `fs.readText` / `fs.writeText`（App 私有根目录），
/// 不受当前工作区沙箱限制，让模型可以直接更新所有工作区共用的全局档案。
class DeviceAgentDocsCapability implements AgentDocsCapability {
  const DeviceAgentDocsCapability({
    this.service = const AgentDocsService(),
  });

  final AgentDocsService service;

  /// 写入或追加指定的全局档案（`AGENTS.md` / `SOUL.md` / `MEMORY.md`）。
  @override
  Future<CapabilityResult> writeGlobalDoc({
    required String name,
    required String content,
    bool replace = false,
  }) async {
    final normalized = switch (name.trim().toUpperCase()) {
      'AGENTS.MD' => 'AGENTS.md',
      'SOUL.MD' => 'SOUL.md',
      'MEMORY.MD' => 'MEMORY.md',
      _ => null,
    };
    if (normalized == null) {
      return const CapabilityFailure('只支持全局 AGENTS.md、SOUL.md 或 MEMORY.md');
    }
    final paths = await service.ensure();
    if (paths == null) {
      return CapabilityFailure(
        '宿主没有返回全局档案目录，无法写入全局 $normalized（请确认 App 版本支持全局档案）。',
      );
    }
    final targetPath = switch (normalized) {
      'AGENTS.md' => paths.agentsPath,
      'SOUL.md' => paths.soulPath,
      _ => paths.memoryPath,
    };

    final String nextContent;
    if (!replace) {
      var existing = await service.readText(targetPath);
      if (existing == null) {
        if (normalized == 'MEMORY.md') {
          existing = AgentDocsPaths.kDefaultMemoryTemplate;
        } else {
          return CapabilityFailure(
            '读取现有全局 $normalized 失败，已中止追加以免丢失原内容。',
          );
        }
      }
      final trimmedExisting = existing.trimRight();
      final trimmedAddition = content.trim();
      nextContent = trimmedExisting.isEmpty
          ? '$trimmedAddition\n'
          : '$trimmedExisting\n\n$trimmedAddition\n';
    } else {
      nextContent = content.endsWith('\n') ? content : '$content\n';
    }

    final err = await service.writeText(targetPath, nextContent);
    if (err != null) {
      return CapabilityFailure('写入全局 $normalized 失败：$err');
    }
    return CapabilitySuccess(
      '已更新全局 $normalized（$targetPath）。所有工作区立即共用。',
      metadata: <String, Object?>{'path': targetPath, 'file': normalized},
    );
  }
}

/// 把**全局** `AGENTS.md` 渲染成 system prompt 段（纯函数，便于单测）。
///
/// 与工作区宪法区分标题：模型要能同时看到「所有工作区共用的约定」和
/// 「当前项目自己的说明」，冲突时以**更具体的工作区/用户当前指令**为准。
String buildGlobalAgentsNote(String rawText) {
  final text = rawText.trim();
  if (text.isEmpty) return '';
  final cap = ContractWorkspace.constitutionMaxChars;
  final body = text.length <= cap
      ? text
      : '${text.substring(0, cap)}\n\n……（原文共 ${text.length} 字符，'
          '已截断到前 $cap 字符）';
  return '## 全局约定（来自 `AGENTS.md`，所有工作区共用）\n\n'
      '$body\n\n'
      '（以上是用户给**所有工作区**写的全局 `AGENTS.md`。需要写入或修改全局 '
      '`AGENTS.md` 时请调用 `write_global_doc`（`file="AGENTS.md"`），'
      '不要在工作区新建或修改局部 `AGENTS.md`，除非用户明确要求只针对当前工作区；'
      '若工作区里另有 `AGENTS.md`，冲突时以工作区/用户当前指令为准。）';
}

/// 把**全局** `SOUL.md` 渲染成 system prompt 段（纯函数）。
///
/// 全局自我档案是跨工作区的长期人格/偏好；需要更新全局 `SOUL.md` 时应走
/// `write_global_doc`，而不是用 `write_file` 在工作区里新建局部 `SOUL.md`。
String buildGlobalSoulNote(String rawText) {
  final text = rawText.trim();
  if (text.isEmpty) return '';
  final cap = ContractWorkspace.constitutionMaxChars;
  final body = text.length <= cap
      ? text
      : '${text.substring(0, cap)}\n\n……（原文共 ${text.length} 字符，'
          '已截断到前 $cap 字符）';
  return '## 全局自我档案（`SOUL.md`，所有工作区共用）\n\n'
      '$body\n\n'
      '（以上是**你**在所有工作区共用的全局 `SOUL.md`。需要写入或修改全局 '
      '`SOUL.md` 时请调用 `write_global_doc`（`file="SOUL.md"`），'
      '不要在工作区新建或修改局部 `SOUL.md`，除非用户明确要求只针对当前工作区。）';
}
