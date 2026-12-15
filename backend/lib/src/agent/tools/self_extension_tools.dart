// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **自我扩展工具**（2026-11-27 用户要求）：
// 「用户也可以在输入框里让 agent 帮忙自己装上 skill 和连接 mcp。只需要发送
//   提示词就可以办到。」
//
// ## 落点：工作区里的 `.heracles/` 约定目录
//
// 内置/用户技能与 MCP 配置都由**宿主**持久化，但 agent 跑在 backend（纯 Dart，
// 碰不到宿主 prefs）。所以这里沿用仓库已确立的"文件约定"路径：
//
// ```
// <工作区>/.heracles/skills/<name>/SKILL.md   ← 技能（SkillsBridge 会合并读取）
// <工作区>/.heracles/mcp.json                 ← MCP 服务器（App 侧合并展示）
// ```
//
// ## 为什么这样是对的（而不是造一套新协议）
//
// ① 技能目录本来就是"全局 + 工作区兼容目录"双读（`SkillsBridge` 已实现），
//    agent 写进工作区目录 = 用户在技能页**当场看得到**；
// ② MCP 配置同理由 App 侧合并 —— 用户点「MCP 服务器」就能看到 agent 连的那个；
// ③ 都是普通文件写入 ⇒ 走已有的写类工具门禁（审批/工作区边界），
//    不需要新开一条绕过审批的通道（那会破坏「工具白名单 + 三态门禁」）。
//
// **红线**：这两个工具只写工作区内的 `.heracles/`，不接受绝对路径；
// 名字必须是安全 slug（防目录穿越）。

import 'dart:convert';

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../guard/guardrails.dart';
import '../../tools/tool_factory.dart';

/// 技能/MCP 约定的目录（相对工作区）。
const String kSelfExtendDir = '.heracles';
const String kSelfExtendSkillsDir = '$kSelfExtendDir/skills';
const String kSelfExtendMcpFile = '$kSelfExtendDir/mcp.json';

/// 安全 slug：小写字母/数字/短横线，1~64 字符。
///
/// 只允许这一种形态 —— 技能名会直接当目录名用，`../` 之类必须挡在入口。
bool isSafeSelfExtendName(String name) =>
    RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$').hasMatch(name);

/// 构造 SKILL.md 全文（front-matter + 正文）。
///
/// 与 `SkillPackage` 的解析口径一致（`---` 成对、`name`/`description` 两个键）。
String buildSkillFile({
  required String name,
  required String description,
  required String body,
}) {
  final desc = description.trim().replaceAll('\n', ' ');
  return '---\nname: $name\ndescription: $desc\n---\n\n${body.trim()}\n';
}

/// 构建智能体自我扩展工具集（安装技能、连接 MCP、更新全局档案）。
List<Tool> buildSelfExtensionTools(ToolFactory f, Capabilities caps) {
  final ws = caps.workspace;
  return [
    // ---------------------------------------------------------------- 装技能
    f.build(
      name: 'install_skill',
      description: '装一个可复用技能（同名覆盖）。',
      parameters: {
        'type': 'object',
        'properties': {
          'name': {
            'type': 'string',
            'description': '技能名（a-z0-9-）。',
          },
          'description': {
            'type': 'string',
            'description': '何时用（一句话）。',
          },
          'body': {
            'type': 'string',
            'description': '正文 markdown：何时用/工作流/红线。',
          },
        },
        'required': ['name', 'description', 'body'],
      },
      isAvailable: () => caps.skills != null || ws != null,
      unavailableReason: '当前环境不支持安装技能（既没有技能能力，也没有文件访问）',
      run: (args) async {
        final name = requireString(args, 'name').trim().toLowerCase();
        final description = requireString(args, 'description');
        final body = requireString(args, 'body');
        if (!isSafeSelfExtendName(name)) {
          return const CapabilityFailure(
            '技能名不合法：只能用 a-z、0-9、短横线，且不能以短横线开头',
          );
        }
        if (body.trim().length < 20) {
          return const CapabilityFailure('技能正文太短：至少写出工作流或红线');
        }
        // ★ 2026-11-30（用户裁定「技能是全局的」）：**优先写全局目录**。
        //   宿主提供 skills 能力时由它落盘（App 私有 filesDir/skills）——
        //   装一次所有工作区共用，技能页只有一条。
        final skills = caps.skills;
        if (skills != null) {
          final r = await skills.installSkill(
            name: name,
            description: description,
            body: body,
          );
          if (r is CapabilityFailure) return r;
          var where = '';
          if (r is CapabilitySuccess) {
            final p = r.metadata?['path'];
            if (p is String && p.isNotEmpty) where = '（$p）';
          }
          return CapabilitySuccess(
            '已安装技能 `$name`$where。'
            '全局生效（所有工作区共用）；用户在「Skill 技能」页可以启停它。',
          );
        }
        // 兜底：宿主没有技能能力（CLI / 测试）⇒ 写工作区约定目录。
        // 这是**兼容路径**，不是主路径：技能页会把工作区目录当"旧位置"只读合并。
        if (ws == null) {
          return const CapabilityFailure('当前环境装不了技能（没有技能能力也没有工作区）');
        }
        final dir = '$kSelfExtendSkillsDir/$name';
        final mk = await ws.mkdir(dir);
        if (mk is CapabilityFailure) return mk;
        final file = buildSkillFile(
          name: name,
          description: description,
          body: body,
        );
        final w = await ws.write('$dir/SKILL.md', file);
        if (w is CapabilityFailure) return w;
        return CapabilitySuccess(
          '已安装技能 `$name`（$kSelfExtendSkillsDir/$name/SKILL.md）。'
          '注意：本次写入的是**当前工作区**的兼容目录（宿主未提供全局技能能力）。',
        );
      },
    ),

    // ---------------------------------------------------------------- 连 MCP
    f.build(
      name: 'connect_mcp',
      description: '写入 MCP 服务器（同名覆盖）。',
      parameters: {
        'type': 'object',
        'properties': {
          'name': {
            'type': 'string',
            'description': '服务器名（a-z0-9-），同名覆盖。',
          },
          'url': {
            'type': 'string',
            'description': 'http 地址（与 command 二选一）。',
          },
          'command': {
            'type': 'string',
            'description': 'stdio 命令（手机通常不可用）。',
          },
        },
        'required': ['name'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境不支持文件访问，无法写 MCP 配置',
      run: (args) async {
        final name = requireString(args, 'name').trim().toLowerCase();
        if (!isSafeSelfExtendName(name)) {
          return const CapabilityFailure(
            '服务器名不合法：只能用 a-z、0-9、短横线，且不能以短横线开头',
          );
        }
        // 传输方式**由参数推断**（少一个可填错的字段）：
        // 给 url ⇒ http；给 command ⇒ stdio；两个都给/都不给 ⇒ 明确拒绝。
        final url = (optionalString(args, 'url') ?? '').trim();
        final command = (optionalString(args, 'command') ?? '').trim();
        if (url.isEmpty && command.isEmpty) {
          return const CapabilityFailure('要给 url（http）或 command（stdio）');
        }
        if (url.isNotEmpty && command.isNotEmpty) {
          return const CapabilityFailure('url 与 command 只能给一个');
        }
        final transport = url.isNotEmpty ? 'http' : 'stdio';

        // 读旧配置（不存在 = 空），解析失败就明确报错，别静默覆盖用户配置
        final existing = <String, Object?>{};
        final read = await ws!.read(kSelfExtendMcpFile);
        if (read is CapabilitySuccess && read.data.trim().isNotEmpty) {
          final decoded = _tryDecodeJson(read.data);
          if (decoded == null) {
            return const CapabilityFailure(
              '现有 .heracles/mcp.json 不是合法 JSON，已中止（不改坏用户配置）',
            );
          }
          existing.addAll(decoded);
        }
        final servers =
            (existing['servers'] as Map?)?.cast<String, Object?>() ??
                <String, Object?>{};
        servers[name] = {
          'transport': transport,
          if (transport == 'http') 'url': url,
          if (transport == 'stdio') 'command': command,
        };
        existing['servers'] = servers;

        final mk = await ws.mkdir(kSelfExtendDir);
        if (mk is CapabilityFailure) return mk;
        final w = await ws.write(
          kSelfExtendMcpFile,
          _encodeJson(existing),
        );
        if (w is CapabilityFailure) return w;
        return CapabilitySuccess(
          '已写入 MCP 服务器 `$name`（$kSelfExtendMcpFile）。'
          '打开「设置 → 智能体 → MCP 服务器」可看到它并测试连接。',
        );
      },
    ),

    // ---------------------------------------------------------------- 全局档案
    f.build(
      name: 'write_global_doc',
      description:
          '实时更新全局档案：MEMORY.md（用户事实/偏好/长期记忆）、AGENTS.md（用户的强约束与工作流规范）或 SOUL.md（语气/性格/人设要求）。发现相关信号时主动调用，无需等用户显式要求。',
      parameters: {
        'type': 'object',
        'properties': {
          'file': {
            'type': 'string',
            'enum': ['MEMORY.md', 'AGENTS.md', 'SOUL.md'],
            'description': '目标档案：MEMORY.md=全局记忆；AGENTS.md=全局约定；SOUL.md=灵魂人设',
          },
          'content': {
            'type': 'string',
            'description': '简洁的 Markdown 内容（建议条目化，不含密钥/敏感令牌）',
          },
          'replace': {
            'type': 'boolean',
            'description': 'false=追加；true=覆盖整理',
            'default': false,
          },
        },
        'required': ['file', 'content'],
      },
      isAvailable: () => caps.agentDocs != null,
      unavailableReason: '当前环境不支持写入全局 MEMORY.md / AGENTS.md / SOUL.md（宿主未注入 agentDocs 能力）',
      run: (args) async {
        final rawFile = requireString(args, 'file').trim();
        final normalized = switch (rawFile.toUpperCase()) {
          'MEMORY.MD' => 'MEMORY.md',
          'AGENTS.MD' => 'AGENTS.md',
          'SOUL.MD' => 'SOUL.md',
          _ => null,
        };
        if (normalized == null) {
          return const CapabilityFailure(
            '只支持全局 MEMORY.md、AGENTS.md 或 SOUL.md（不要传路径或其它文件名）',
          );
        }
        final content = requireString(args, 'content');
        if (content.trim().isEmpty) {
          return const CapabilityFailure('写入内容不能为空');
        }
        if (Guardrails.secretPattern.hasMatch(content)) {
          return const CapabilityFailure(
            '内容包含疑似密钥/令牌，已拒绝写入全局档案',
          );
        }
        final replace = optionalBool(args, 'replace') ?? false;
        return caps.agentDocs!.writeGlobalDoc(
          name: normalized,
          content: content,
          replace: replace,
        );
      },
    ),
  ];
}

// ---- 极简 JSON（避免为两个字段引依赖；只支持本工具写出去的对象/字符串）----

/// 尝试将原始字符串解析为 JSON 对象，失败或非对象时返回 null。
Map<String, Object?>? _tryDecodeJson(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, Object?>) return decoded;
    if (decoded is Map) return decoded.cast<String, Object?>();
    return null;
  } catch (_) {
    return null;
  }
}

/// 将对象序列化为带两空格缩进的 JSON 字符串。
String _encodeJson(Map<String, Object?> value) =>
    const JsonEncoder.withIndent('  ').convert(value);
