// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **技能包解析（跨平台 agent 技能）**（2026-11-27，用户目标：
// 「skill 一般是一个 yaml 文件和一个 md 文件。我要的是 Heracles 可以完美装上
//  电脑 agent 的 skill」）。
//
// ## 为什么要这一层
//
// 电脑上的 agent（Claude Code / Agent Skills 生态）技能实际有**三种形态**：
//
// | 形态 | 文件 | 说明 |
// |---|---|---|
// | Claude / Agent Skills 标准 | `SKILL.md`（YAML front-matter + 正文） | 最常见；可带 `scripts/`、`references/` |
// | yaml + md 分离 | `skill.yaml`（元数据）+ `skill.md`（正文） | 用户说的那种；有的生态用 `SKILL.yaml` / `instructions.md` |
// | 纯 yaml（正文内嵌） | `skill.yaml` 里 `instructions:` 多行块 | 少数客户端 |
//
// 本文件把这三种统一成 [SkillEntry]。**只做纯逻辑**：不读盘、不下载、不依赖 Flutter
// ⇒ 能 `dart test`；真正的落盘/解压在宿主（App 的 `skill_installer`）。
//
// ## 不编造
//
// 认不出来就明确说认不出来（[SkillPackageResult.error] 写人话原因 + 缺什么），
// 绝不"猜一个 name 装上"——用户装了却列表里没有，比装不上更糟。

import 'v4_extensions.dart';

/// 一个技能包里的**一个文件**（路径相对包根，统一 `/` 分隔）。
class SkillPackageFile {
  const SkillPackageFile(this.path, this.content);

  /// 相对路径，如 `SKILL.md`、`scripts/run.py`。
  final String path;
  final String content;

  /// 返回文件摘要字符串（路径与字节数）。
  @override
  String toString() => 'SkillPackageFile($path, ${content.length}B)';
}

/// 技能包解析结果（成功失败都明确）。
class SkillPackageResult {
  const SkillPackageResult({
    this.skill,
    this.error,
    this.extraFiles = const <String>[],
    this.format = '',
  });

  final SkillEntry? skill;
  final String? error;

  /// 除主文件外、应一并落盘的文件（脚本/参考资料）。路径相对包根。
  final List<String> extraFiles;

  /// 命中的形态：`skill-md` / `yaml+md` / `yaml-only`（便于日志与 UI 说明）。
  final String format;

  /// 是否成功解析出技能条目。
  bool get ok => skill != null;
}

/// 归一化文件名：小写、去目录、去首尾空白。
String _baseName(String path) {
  final p = path.replaceAll('\\', '/');
  final last = p.substring(p.lastIndexOf('/') + 1);
  return last.trim().toLowerCase();
}

/// 去掉 BOM / 统一换行。
String _normalize(String s) =>
    s.replaceFirst('\uFEFF', '').replaceAll('\r\n', '\n');

/// 极简 YAML 顶层标量解析（够用即可，不引入依赖）。
///
/// 支持：
/// - `key: value`（值可带引号）
/// - 多行块：`key: |` 或 `key: >` 之后缩进的行
/// - `#` 注释行
///
/// 不支持嵌套结构（技能元数据用不到；真需要时再扩，**不假装支持**）。
Map<String, String> parseSimpleYaml(String raw) {
  final text = _normalize(raw);
  final out = <String, String>{};
  String? blockKey;
  final block = StringBuffer();

  void flushBlock() {
    if (blockKey == null) return;
    // 按 YAML 语义去掉块的**公共缩进**（保留块内相对缩进，代码块才不被打散）。
    final lines = block.toString().split('\n');
    var minIndent = 1 << 20;
    for (final l in lines) {
      if (l.trim().isEmpty) continue;
      final indent = l.length - l.trimLeft().length;
      if (indent < minIndent) minIndent = indent;
    }
    final dedented = lines
        .map((l) => l.trim().isEmpty || l.length <= minIndent
            ? l.trim()
            : l.substring(minIndent))
        .join('\n');
    out[blockKey!] = dedented.trim();
    blockKey = null;
    block.clear();
  }

  for (final line in text.split('\n')) {
    if (blockKey != null) {
      // 块内容：缩进行或空行；遇到顶格非空行 ⇒ 块结束
      if (line.trim().isEmpty) {
        block.writeln();
        continue;
      }
      if (line.startsWith(' ') || line.startsWith('\t')) {
        block.writeln(line.trimRight());
        continue;
      }
      flushBlock();
    }
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    if (trimmed.startsWith('- ')) continue; // 列表项：本层不支持，跳过
    final idx = trimmed.indexOf(':');
    if (idx <= 0) continue;
    final key = trimmed.substring(0, idx).trim().toLowerCase();
    var value = trimmed.substring(idx + 1).trim();
    if (value == '|' || value == '>' || value == '|-' || value == '>-') {
      blockKey = key;
      continue;
    }
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1);
    }
    out[key] = value;
  }
  flushBlock();
  return out;
}

/// **解析一个技能包**（一组相对路径 → 内容）。
///
/// 识别顺序：
/// 1. 有 `SKILL.md`/`skill.md` ⇒ 先按 Claude/Agent Skills 标准解析；
///    **没有 front-matter 也不拒绝** ⇒ 退化成"纯 md 技能"（见 [plainMdSkill]）；
/// 2. 有 `skill.yaml`/`skill.yml` + 正文 md ⇒ 合并；
/// 3. 只有 yaml 且含 `instructions`/`body`/`prompt` 块 ⇒ yaml-only；
/// 4. 只选了一个别的名字的 `.md` ⇒ 同样按纯 md 技能装；
/// 5. 都不满足 ⇒ 明确报错（列出收到的文件名，便于用户判断选错没）。
SkillPackageResult parseSkillPackage(List<SkillPackageFile> files) {
  if (files.isEmpty) {
    return const SkillPackageResult(error: '技能包是空的：没有收到任何文件');
  }

  String? find(List<String> names) {
    for (final f in files) {
      if (names.contains(_baseName(f.path))) return f.path;
    }
    return null;
  }

  final byPath = {for (final f in files) f.path: f.content};

  // ⚠️ `SKILL.md`（标准形态）与 yaml 配套的 `skill.md` 小写同名 —— 只看小写会混淆。
  //    规则：**只要包里有 yaml，就按 yaml+md 合并**（yaml 是显式元数据，优先级更高）；
  //    没有 yaml 时才把 skill.md 当成标准 SKILL.md 解析。
  final yamlPath = find(const ['skill.yaml', 'skill.yml', 'skill.meta.yaml']);
  // 有 yaml 时，配套正文 md 的常见名字（含 skill.md 本身）。
  final instructionsMd = find(const [
    'skill.md',
    'instructions.md',
    'prompt.md',
    'body.md',
  ]);
  final manifestPath = find(const ['manifest.json', 'skill.json']);
  final skillMd = yamlPath == null ? find(const ['skill.md']) : null;

  // ---- 1) SKILL.md 标准形态（无 yaml 时才走这里）----
  if (skillMd != null) {
    final text = _normalize(byPath[skillMd]!);
    final r = parseSkillMd(text);
    if (r.ok) {
      return SkillPackageResult(
        skill: r.skill,
        format: 'skill-md',
        extraFiles: _extras(files, {skillMd}),
      );
    }
    // ★ 2026-11-27 用户实测：「点击安装技能，选择了一个 skill.md，但是解析失败，
    //   报错 skill.md 缺少 front-matter」。
    //   电脑上很多 agent 技能就是**一个纯 markdown 指令文件**，根本没有 YAML
    //   front-matter；用户也常常只挑了 yaml+md 包里的那半边 md。
    //   ⇒ 一律不拒绝：退化成"纯 md 技能"（文件名/首个标题当 name，全文当正文）。
    return plainMdSkill(skillMd, text, files);
  }

  // ---- 2) yaml + md ----
  if (yamlPath != null && instructionsMd != null) {
    final meta = parseSimpleYaml(byPath[yamlPath]!);
    final body = _normalize(byPath[instructionsMd]!).trim();
    final name = (meta['name'] ?? '').trim();
    if (name.isEmpty) {
      return SkillPackageResult(error: '$yamlPath 缺少 name', format: 'yaml+md');
    }
    if (body.isEmpty) {
      return SkillPackageResult(
        error: '$instructionsMd 正文为空（激活后没有可注入的内容）',
        format: 'yaml+md',
      );
    }
    return SkillPackageResult(
      skill: SkillEntry(
        name: name,
        description: (meta['description'] ?? '').trim(),
        body: body,
        source: 'user',
      ),
      format: 'yaml+md',
      extraFiles: _extras(files, {yamlPath, instructionsMd}),
    );
  }

  // ---- 3) 纯 yaml（正文内嵌）----
  if (yamlPath != null) {
    final meta = parseSimpleYaml(byPath[yamlPath]!);
    final name = (meta['name'] ?? '').trim();
    final body = (meta['instructions'] ?? meta['body'] ?? meta['prompt'] ?? '')
        .trim();
    if (name.isEmpty) {
      return SkillPackageResult(
        error: '$yamlPath 缺少 name',
        format: 'yaml-only',
      );
    }
    if (body.isEmpty) {
      return SkillPackageResult(
        error: '$yamlPath 里没有正文：请同时给 skill.md，或用 instructions: | 块写正文',
        format: 'yaml-only',
      );
    }
    return SkillPackageResult(
      skill: SkillEntry(
        name: name,
        description: (meta['description'] ?? '').trim(),
        body: body,
        source: 'user',
      ),
      format: 'yaml-only',
      extraFiles: _extras(files, {yamlPath}),
    );
  }

  // ---- 4) json 清单（少数生态用 manifest.json 指路）----
  if (manifestPath != null) {
    final m = byPath[manifestPath]!;
    final name = RegExp(r'"name"\s*:\s*"([^"]+)"').firstMatch(m)?.group(1);
    if (name != null && name.trim().isNotEmpty) {
      final mdPath = find(const ['instructions.md', 'prompt.md', 'body.md']);
      final body = mdPath == null ? '' : _normalize(byPath[mdPath]!).trim();
      if (body.isEmpty) {
        return SkillPackageResult(
          error: '$manifestPath 指向的技能没有正文 md',
          format: 'manifest',
        );
      }
      return SkillPackageResult(
        skill: SkillEntry(
          name: name.trim(),
          description:
              RegExp(r'"description"\s*:\s*"([^"]*)"').firstMatch(m)?.group(1) ??
                  '',
          body: body,
          source: 'user',
        ),
        format: 'manifest',
        extraFiles: _extras(files, {manifestPath, if (mdPath != null) mdPath}),
      );
    }
  }

  // ---- 5) 只选了一个别的名字的 .md（无 yaml / manifest）⇒ 纯 md 技能 ----
  //    用户从文件管理器里挑到的技能文件名千差万别（中文名、README.md、
  //    my-prompt.md…），不该因为不叫 SKILL.md 就被拒。
  if (yamlPath == null && manifestPath == null) {
    final mds = files
        .where((f) => _baseName(f.path).endsWith('.md'))
        .toList(growable: false);
    if (mds.length == 1) {
      return plainMdSkill(
        mds.first.path,
        _normalize(byPath[mds.first.path]!),
        files,
      );
    }
  }

  final names = files.map((f) => f.path).take(12).join('、');
  return SkillPackageResult(
    error: '认不出这是技能包：选一个 .md 技能文件，或同时选 skill.yaml + skill.md。'
        '收到的文件：$names',
  );
}

/// **纯 md 技能**（没有 front-matter、也没有 yaml 元数据）。
///
/// 2026-11-27 用户实测踩到：选单个 `skill.md` 被报「缺少 front-matter」。
/// 电脑上大量 agent 技能就是一份 markdown 指令，没有元数据头 —— 它们必须能装。
///
/// name 的取法（不猜内容，只用能看见的信息）：
/// · 文件名去掉 `.md`（`weekly-report.md` ⇒ `weekly-report`）；
/// · 通用名（skill / prompt / instructions / readme…）⇒ 取正文第一个 `# 标题`；
/// · 再没有 ⇒ `skill`。
///
/// body = **全文**（trim 后）；description 留空（不编造一句话说明）。
/// 空文件 ⇒ 明确报错（装了个没内容的技能比装不上更糟）。
SkillPackageResult plainMdSkill(
  String path,
  String rawText,
  List<SkillPackageFile> files,
) {
  final text = rawText.trim();
  if (text.isEmpty) {
    return SkillPackageResult(error: '$path 是空的（没有可注入的内容）');
  }
  final base = _baseName(path);
  final stem = base.endsWith('.md') ? base.substring(0, base.length - 3) : base;
  var name = stem;
  if (const {
    'skill',
    'prompt',
    'instructions',
    'body',
    'readme',
    'index',
  }.contains(stem)) {
    for (final line in text.split('\n')) {
      final t = line.trim();
      if (t.isEmpty) continue;
      if (t.startsWith('#')) {
        final title = t.replaceAll(RegExp(r'^#+\s*'), '').trim();
        if (title.isNotEmpty) name = title;
      }
      break; // 只看第一个非空行
    }
  }
  if (name.trim().isEmpty) name = 'skill';
  return SkillPackageResult(
    skill: SkillEntry(
      name: name.trim(),
      description: '',
      body: text,
      source: 'user',
    ),
    format: 'md-plain',
    extraFiles: _extras(files, {path}),
  );
}

/// 除主文件外要保留的文件（脚本、参考资料等）。
List<String> _extras(List<SkillPackageFile> files, Set<String> primary) => [
      for (final f in files)
        if (!primary.contains(f.path)) f.path,
    ];
