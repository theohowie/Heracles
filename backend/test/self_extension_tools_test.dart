// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **自我扩展工具**测试（2026-11-27 用户要求）：
// 「用户也可以在输入框里让 agent 帮忙自己装上 skill 和连接 mcp。
//   只需要发送提示词就可以办到。」
//
// 钉住的契约：
// · `install_skill` 真的写出 `<ws>/.heracles/skills/<name>/SKILL.md`，
//   且 front-matter 能被仓库自己的 `parseSkillPackage` 解析回来；
// · `connect_mcp` 真的写 `<ws>/.heracles/mcp.json`，且**合并**（不覆盖别的服务器）；
// · 非法名字（目录穿越 / 中文 / 大写）一律拒绝，且不落盘；
// · 没有工作区 ⇒ 调用即失败并给出原因（不静默）；
// · 现有 mcp.json 坏了 ⇒ 中止并如实报错（不把用户配置改坏）。

import 'dart:convert';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:heracles_backend/src/agent/skill_package.dart';
import 'package:heracles_backend/src/agent/tools/self_extension_tools.dart';
import 'package:heracles_backend/src/capability/capabilities.dart';
import 'package:heracles_backend/src/tools/tool_factory.dart';
import 'package:test/test.dart';

import 'support/tool_result.dart';

/// 内存工作区：记录写入、读回已写内容（够这两个工具用）。
class _MemWs extends WorkspaceCapability {
  final Map<String, String> files = {};
  final List<String> dirs = [];

  @override
  Future<CapabilityResult> read(String path,
      {int offset = 1, int limit = 0}) async {
    final v = files[path];
    if (v == null) return const CapabilityFailure('not found');
    return CapabilitySuccess(v);
  }

  @override
  Future<CapabilityResult> write(String path, String content) async {
    files[path] = content;
    return const CapabilitySuccess('ok');
  }

  @override
  Future<CapabilityResult> mkdir(String path) async {
    dirs.add(path);
    return const CapabilitySuccess('ok');
  }

  @override
  Future<CapabilityResult> list(String path,
          {bool recursive = false, int maxEntries = 200}) async =>
      const CapabilitySuccess('');

  @override
  Future<CapabilityResult> readBytes(String path,
          {int maxBytes = 20 * 1024 * 1024}) async =>
      const CapabilityFailure('n/a');

  @override
  Future<CapabilityResult> edit(String path, String o, String n) async =>
      const CapabilitySuccess('');

  @override
  Future<CapabilityResult> applyPatch(String path, String patch) async =>
      const CapabilitySuccess('');

  @override
  Future<CapabilityResult> delete(String path, {bool recursive = false}) async =>
      const CapabilitySuccess('');

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<CapabilityResult> findFiles(String pattern,
          {int maxResults = 200}) async =>
      const CapabilitySuccess('');

  @override
  Future<CapabilityResult> grepFiles(String pattern,
          {String pathFilter = '', int maxResults = 200}) async =>
      const CapabilitySuccess('');

  @override
  Future<CapabilityResult> move(String from, String to) async =>
      const CapabilitySuccess('');

  @override
  Future<CapabilityResult> copy(String from, String to) async =>
      const CapabilitySuccess('');
}

/// 假技能能力：记录装了什么，可选强制失败。
class _FakeSkills implements SkillsCapability {
  _FakeSkills({this.failWith});
  final String? failWith;

  /// (name, description, body)
  final List<(String, String, String)> installed = [];

  @override
  Future<CapabilityResult> installSkill({
    required String name,
    required String description,
    required String body,
  }) async {
    if (failWith != null) return CapabilityFailure(failWith!);
    installed.add((name, description, body));
    return CapabilitySuccess(
      '已装上「$name」',
      metadata: <String, Object?>{'path': '/global/skills/$name/SKILL.md'},
    );
  }
}
void main() {
  late _MemWs ws;
  late List<Tool> tools;

  setUp(() {
    ws = _MemWs();
    final caps = Capabilities(workspace: ws);
    tools = buildSelfExtensionTools(ToolFactory(caps), caps);
  });

  Tool byName(String name) => tools.firstWhere((t) => t.name == name);

  /// 调工具并取「给模型看的文本」（工具结果是 AgentToolResult）。
  Future<String> call(Tool t, Map<String, dynamic> args) async =>
      textOf(await t.executable!(args));

  test('① 三个工具都在，且有 schema 与描述', () {
    expect(tools.map((t) => t.name).toList(),
        ['install_skill', 'connect_mcp', 'write_global_doc']);
    for (final t in tools) {
      expect(t.description.trim(), isNotEmpty);
      expect(t.parameters['type'], 'object');
    }
  });

  test('② 没有工作区/能力 ⇒ 调用即失败并说明原因（不静默）', () async {
    const empty = Capabilities();
    final off = buildSelfExtensionTools(const ToolFactory(empty), empty);
    expect(off, hasLength(3));
    for (final t in off) {
      final r = await call(t, {'name': 'x', 'file': 'AGENTS.md', 'content': 'y'});
      expect(r, contains('不支持'),
          reason: '${t.name}: 没有能力必须如实说，不能假装成功');
    }
  });

  // ★ 2026-11-30（用户裁定「技能是全局的」）：宿主给了 skills 能力时，
  //   install_skill **必须走它**（写全局目录），不许偷懒写工作区。
  test('②b install_skill 优先用 SkillsCapability（写全局目录）', () async {
    final fake = _FakeSkills();
    final caps = Capabilities(workspace: ws, skills: fake);
    final tools2 = buildSelfExtensionTools(ToolFactory(caps), caps);
    final t = tools2.firstWhere((x) => x.name == 'install_skill');

    final r = await call(t, {
      'name': 'weekly-report',
      'description': '周报',
      'body': '**何时用**：周一。\n**工作流**：1. 汇总 2. 写',
    });
    expect(r, contains('已安装技能'));
    expect(r, contains('全局生效'), reason: '成功文案要说明是全局生效');
    expect(fake.installed, hasLength(1));
    expect(fake.installed.single.$1, 'weekly-report');
    expect(fake.installed.single.$3, contains('何时用'));
    // 关键：**没有**往工作区写（否则技能页会出现重名两条）
    expect(ws.files, isEmpty);
  });

  test('②c install_skill：能力失败时如实返回失败（不假装成功）', () async {
    final fake = _FakeSkills(failWith: '宿主没给全局目录');
    final caps = Capabilities(workspace: ws, skills: fake);
    final t = buildSelfExtensionTools(ToolFactory(caps), caps)
        .firstWhere((x) => x.name == 'install_skill');
    final r = await call(t, {
      'name': 'x',
      'description': 'd',
      'body': '**工作流**：1234567890 1234567890',
    });
    expect(r, contains('宿主没给全局目录'));
    expect(ws.files, isEmpty);
  });

  test('③ install_skill：真的写出 SKILL.md，且能被 parseSkillPackage 解析',
      () async {
    final t = byName('install_skill');
    final r = await call(t, {
      'name': 'weekly-report',
      'description': '每周一生成周报',
      'body': '## 技能：weekly-report\n\n**何时用**：周一早上。\n'
          '**工作流**：1. 汇总 2. 写文档\n**红线**：不要编数据。',
    });

    expect(r, contains('已安装技能'));
    final path = '$kSelfExtendSkillsDir/weekly-report/SKILL.md';
    expect(ws.files.containsKey(path), isTrue,
        reason: '技能必须落在 <ws>/.heracles/skills/<name>/SKILL.md');
    expect(ws.dirs, contains('$kSelfExtendSkillsDir/weekly-report'));

    // front-matter 合法：仓库自己的解析器能读回来
    final pkg = parseSkillPackage([
      SkillPackageFile('weekly-report/SKILL.md', ws.files[path]!),
    ]);
    expect(pkg.ok, isTrue, reason: '写出的 SKILL.md 必须能解析：${pkg.error}');
    expect(pkg.skill!.name, 'weekly-report');
    expect(pkg.skill!.description, contains('周报'));
  });

  test('④ install_skill：非法名字（目录穿越 / 中文 / 大写）一律拒绝且不落盘',
      () async {
    final t = byName('install_skill');
    for (final bad in ['../evil', 'a/b', '中文技能', '-lead', 'a b']) {
      final r = await call(t, {
        'name': bad,
        'description': 'x',
        'body': '## 技能\n\n**工作流**：1. a 2. b 3. c 4. d',
      });
      expect(r, contains('不合法'), reason: '$bad 必须被拒绝');
    }
    expect(ws.files, isEmpty, reason: '被拒绝的输入不许落盘');
  });

  test('④b 大写名字会被规范成小写（不是拒绝，是归一化）', () async {
    final r = await call(byName('install_skill'), {
      'name': 'Weekly-Report',
      'description': '周报',
      'body': '## 技能\\n\\n**工作流**：1. 汇总 2. 写文档 3. 交付',
    });
    expect(r, contains('已安装技能'));
    expect(ws.files.keys.single,
        endsWith('weekly-report/SKILL.md'));
  });

  test('⑤ connect_mcp：写 mcp.json，且**合并**不覆盖已有服务器', () async {
    final t = byName('connect_mcp');
    final r1 = await call(t, {
      'name': 'alpha',
      'url': 'https://a.example/mcp',
    });
    expect(r1, contains('已写入'));

    final r2 = await call(t, {
      'name': 'beta',
      'url': 'https://b.example/mcp',
    });
    expect(r2, contains('已写入'));

    final doc =
        jsonDecode(ws.files[kSelfExtendMcpFile]!) as Map<String, Object?>;
    final servers = (doc['servers'] as Map).cast<String, Object?>();
    expect(servers.keys.toSet(), {'alpha', 'beta'},
        reason: '第二个服务器不能把第一个冲掉');
    expect((servers['alpha'] as Map)['url'], 'https://a.example/mcp');
    // transport 由参数推断（2026-11-30 简化：少一个可填错的字段）
    expect((servers['alpha'] as Map)['transport'], 'http');
  });

  test('⑥ connect_mcp：url 与 command 必须**二选一**（推断 transport）', () async {
    final t = byName('connect_mcp');
    // 都不给
    expect(await call(t, {'name': 'x'}), contains('url'));
    // 都给
    expect(
        await call(t, {
          'name': 'x',
          'url': 'https://a.example/mcp',
          'command': 'npx server',
        }),
        contains('只能给一个'));
    expect(ws.files, isEmpty);

    // 只给 command ⇒ stdio
    final r = await call(t, {'name': 'y', 'command': 'npx server'});
    expect(r, contains('已写入'));
    final doc =
        jsonDecode(ws.files[kSelfExtendMcpFile]!) as Map<String, Object?>;
    final servers = (doc['servers'] as Map).cast<String, Object?>();
    expect((servers['y'] as Map)['transport'], 'stdio');
  });

  test('⑦ connect_mcp：现有 mcp.json 坏掉 ⇒ 中止（不改坏用户配置）', () async {
    ws.files[kSelfExtendMcpFile] = '{ this is not json';
    final t = byName('connect_mcp');
    final r = await call(t, {
      'name': 'alpha',
      'url': 'https://a.example/mcp',
    });
    expect(r, contains('JSON'));
    expect(ws.files[kSelfExtendMcpFile], '{ this is not json',
        reason: '坏配置必须保持原样（不许被覆盖成半截）');
  });

  test('⑧ 名字防护函数本身的边界', () {
    for (final ok in ['a', 'weekly-report', 'x1', 'a-b-c']) {
      expect(isSafeSelfExtendName(ok), isTrue, reason: ok);
    }
    for (final bad in ['', '-a', 'A', 'a b', 'a/b', '..', 'a.b']) {
      expect(isSafeSelfExtendName(bad), isFalse, reason: bad);
    }
  });

  test('⑨ 写出的 SKILL.md 结构：front-matter 成对、name/description 齐全', () {
    final file = buildSkillFile(
      name: 'demo',
      description: '一句话说明\n第二行应被压成一行',
      body: '## 技能：demo\n正文',
    );
    expect(file.startsWith('---\n'), isTrue);
    expect(file.contains('\nname: demo\n'), isTrue);
    expect(file.contains('description: 一句话说明 第二行应被压成一行'), isTrue,
        reason: 'description 必须是单行（front-matter 不是 YAML 多行）');
    expect(file.endsWith('\n'), isTrue);
  });

  group('⑩ write_global_doc（全局 AGENTS.md / SOUL.md）', () {
    test('未注入 agentDocs 能力时明确失败，不静默写工作区', () async {
      final caps = Capabilities(workspace: ws);
      final t = buildSelfExtensionTools(ToolFactory(caps), caps)
          .firstWhere((x) => x.name == 'write_global_doc');
      final r = await call(t, {
        'file': 'AGENTS.md',
        'content': '- 永远先跑测试',
      });
      expect(r, contains('不支持写入全局'));
      expect(ws.files, isEmpty);
    });

    test('支持 MEMORY.md、AGENTS.md 与 SOUL.md（大小写归一，默认追加，replace=true 覆盖）',
        () async {
      final fake = _FakeAgentDocs();
      final caps = Capabilities(workspace: ws, agentDocs: fake);
      final t = buildSelfExtensionTools(ToolFactory(caps), caps)
          .firstWhere((x) => x.name == 'write_global_doc');

      final r0 = await call(t, {
        'file': 'memory.md',
        'content': '- 偏好简洁回答',
      });
      expect(r0, contains('MEMORY.md'));
      expect(fake.calls.last, ('MEMORY.md', '- 偏好简洁回答', false));

      final r1 = await call(t, {
        'file': 'agents.md',
        'content': '- 新规则',
      });
      expect(r1, contains('AGENTS.md'));
      expect(fake.calls.last, ('AGENTS.md', '- 新规则', false));

      final r2 = await call(t, {
        'file': 'SOUL.md',
        'content': '# SOUL\n简明',
        'replace': true,
      });
      expect(r2, contains('SOUL.md'));
      expect(fake.calls.last, ('SOUL.md', '# SOUL\n简明', true));
      expect(ws.files, isEmpty);
    });

    test('拒绝其它文件名、空内容或疑似密钥', () async {
      final fake = _FakeAgentDocs();
      final caps = Capabilities(workspace: ws, agentDocs: fake);
      final t = buildSelfExtensionTools(ToolFactory(caps), caps)
          .firstWhere((x) => x.name == 'write_global_doc');

      expect(
        await call(t, {'file': 'README.md', 'content': 'hi'}),
        contains('只支持全局 MEMORY.md、AGENTS.md 或 SOUL.md'),
      );
      expect(
        await call(t, {'file': 'AGENTS.md', 'content': '   '}),
        contains('不能为空'),
      );
      expect(
        await call(t, {'file': 'MEMORY.md', 'content': 'token=sk-1234567890abcdef'}),
        contains('密钥'),
      );
      expect(fake.calls, isEmpty);
    });
  });
}

class _FakeAgentDocs implements AgentDocsCapability {
  final List<(String, String, bool)> calls = [];

  @override
  Future<CapabilityResult> writeGlobalDoc({
    required String name,
    required String content,
    bool replace = false,
  }) async {
    calls.add((name, content, replace));
    return CapabilitySuccess('已更新全局 $name');
  }
}
