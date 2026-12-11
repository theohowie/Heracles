// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **技能安装器**（2026-11-27，用户目标：
// 「用户自己找的一个 skill，怎么安装进 Heracles？skill 一般是一个 yaml 文件和一个
//  md 文件。我要的是 Heracles 可以完美装上电脑 agent 的 skill」）。
//
// ## 做什么
//
// 用户从手机文件管理器选一个/多个文件（或一个 zip 技能包）⇒
// 1. 读出内容（zip 先解包）；
// 2. 用 backend 的 `parseSkillPackage` 判定形态并校验；
// 3. 落盘到 `<workspace>/.heracles/skills/<slug>/`，**连同脚本/参考资料一起**；
// 4. 返回人话结果（装了什么、哪条失败为什么）。
//
// ## 为什么在 Dart 里做（不走 Kotlin 通道）
//
// 宿主那份 `SkillsBridge.install` 只接受 https / 绝对路径且只写单个 SKILL.md ——
// 手机用户选来的是 `content://`（选择器已复制成 app 私有 cache 的绝对路径），
// 而 yaml+md 是**两个文件**、zip 还要解包。这些都需要"多文件语义"，
// 放在这里一份实现即可（Kotlin 那份继续服务 URL 安装）。
//
// ## 不假装
//
// 解析失败 ⇒ 不落盘、原样返回错误原因；部分文件失败 ⇒ 逐条列出，不整体谎报成功。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:heracles_backend/heracles_backend.dart';

/// 一个待安装的来源文件（picker 给的绝对路径）。
class SkillSourceFile {
  const SkillSourceFile({required this.path, required this.name});

  final String path;
  final String name;
}

/// 安装结果（成功/失败都明确，带人话说明）。
class SkillInstallOutcome {
  const SkillInstallOutcome({
    required this.ok,
    required this.message,
    this.installedName,
    this.installedDir,
    this.format = '',
    this.extraFiles = const <String>[],
    this.errors = const <String>[],
  });

  final bool ok;
  final String message;
  final String? installedName;
  final String? installedDir;

  /// 命中形态：`skill-md` / `yaml+md` / `yaml-only` / `manifest`。
  final String format;

  /// 一并落盘的文件（脚本/参考资料）。
  final List<String> extraFiles;
  final List<String> errors;
}

/// 纯逻辑：技能目录名（slug）。
///
/// 技能名可能含中文/空格/`..` —— 直接用会把目录跳出技能根（目录穿越）。
/// 规则与宿主 `SkillsBridge.slugFor` 保持一致：`[a-z0-9-_]`，其余折叠成 `-`；
/// 全非 ASCII ⇒ 用内容哈希兜底（避免所有中文技能挤进同一个目录）。
String skillDirSlug(String name, {String fallbackSeed = ''}) {
  final s = name
      .toLowerCase()
      .split('')
      .map((c) =>
          (c.codeUnitAt(0) < 128 &&
                  (RegExp(r'[a-z0-9\-_]').hasMatch(c)))
              ? c
              : '-')
      .join()
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
  if (s.isNotEmpty) return s.length > 48 ? s.substring(0, 48) : s;
  final seed = fallbackSeed.isEmpty ? name : fallbackSeed;
  return 'skill-${seed.hashCode.toUnsigned(32).toRadixString(16)}';
}

/// **读一个 zip 包里的条目**（只用 `dart:io` 的 zlib，不引第三方依赖）。
///
/// 支持两种压缩方法：0 = stored、8 = deflate（zip 的绝大多数情况）。
/// 目录项（以 `/` 结尾）跳过。
///
/// 失败 ⇒ 抛 [FormatException]（调用方转成人话）。
Map<String, String> readZipEntries(Uint8List bytes) {
  final out = <String, String>{};
  // 找 End Of Central Directory（EOCD）：签名 0x06054b50，从尾部往前扫。
  int? eocd;
  final minStart = bytes.length - 65557;
  for (var i = bytes.length - 22;
      i >= (minStart < 0 ? 0 : minStart);
      i--) {
    if (bytes[i] == 0x50 &&
        bytes[i + 1] == 0x4b &&
        bytes[i + 2] == 0x05 &&
        bytes[i + 3] == 0x06) {
      eocd = i;
      break;
    }
  }
  if (eocd == null) {
    throw const FormatException('不是有效的 zip 文件（找不到目录区）');
  }
  final count = _u16(bytes, eocd + 10);
  var offset = _u32(bytes, eocd + 16);

  for (var n = 0; n < count; n++) {
    if (_u32(bytes, offset) != 0x02014b50) {
      throw const FormatException('zip 目录项损坏');
    }
    final method = _u16(bytes, offset + 10);
    final compSize = _u32(bytes, offset + 20);
    final nameLen = _u16(bytes, offset + 28);
    final extraLen = _u16(bytes, offset + 30);
    final commentLen = _u16(bytes, offset + 32);
    final localOffset = _u32(bytes, offset + 42);
    final name = utf8.decode(
      bytes.sublist(offset + 46, offset + 46 + nameLen),
      allowMalformed: true,
    );
    offset += 46 + nameLen + extraLen + commentLen;

    if (name.endsWith('/')) continue; // 目录项

    // 本地文件头：长度可能不同（数据描述符），按本地头算数据起点。
    if (_u32(bytes, localOffset) != 0x04034b50) {
      throw FormatException('zip 本地文件头损坏：$name');
    }
    final lNameLen = _u16(bytes, localOffset + 26);
    final lExtraLen = _u16(bytes, localOffset + 28);
    final dataStart = localOffset + 30 + lNameLen + lExtraLen;
    final data = bytes.sublist(dataStart, dataStart + compSize);

    switch (method) {
      case 0:
        out[name] = utf8.decode(data, allowMalformed: true);
      case 8:
        // ⚠️ zip 里的 deflate 是 **raw deflate**（没有 zlib 头）
        //   ⇒ 必须 raw: true，否则解出来是乱码或抛异常。
        out[name] = utf8.decode(
          ZLibDecoder(raw: true).convert(data),
          allowMalformed: true,
        );
      default:
        throw FormatException('zip 里的 $name 用了不支持的压缩方式（$method）');
    }
  }
  return out;
}

/// 从字节数组指定偏移处以小端序读取 16 位无符号整数。
int _u16(Uint8List b, int i) => b[i] | (b[i + 1] << 8);

/// 从字节数组指定偏移处以小端序读取 32 位无符号整数。
int _u32(Uint8List b, int i) =>
    b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24);

/// **技能安装器**（真机路径：picker 给的绝对路径 → 解析 → 落盘）。
class SkillInstaller {
  const SkillInstaller();

  /// 安装用户选中的文件（一个 zip / 一个 SKILL.md / skill.yaml + skill.md 两个都选）。
  ///
  /// [skillsRoot] = **全局技能目录**的绝对路径（App 私有 filesDir 下的 skills）。
  /// 2026-11-27 用户裁定：技能是**全局**的 —— 装一次，所有工作区共用；
  /// 不绑工作区、也不需要先选工作区。
  Future<SkillInstallOutcome> install({
    required String skillsRoot,
    required List<SkillSourceFile> files,
  }) async {
    if (skillsRoot.trim().isEmpty) {
      return const SkillInstallOutcome(
        ok: false,
        message: '拿不到技能目录（宿主未返回全局技能路径）',
      );
    }
    if (files.isEmpty) {
      return const SkillInstallOutcome(ok: false, message: '没有选择任何文件');
    }

    // ---- 1) 读内容（zip 解包 / 文本直读）----
    final packageFiles = <SkillPackageFile>[];
    final readErrors = <String>[];
    for (final f in files) {
      final lower = f.name.toLowerCase();
      try {
        if (lower.endsWith('.zip')) {
          final bytes = await File(f.path).readAsBytes();
          final entries = readZipEntries(bytes);
          if (entries.isEmpty) {
            readErrors.add('${f.name}: zip 里没有文件');
            continue;
          }
          packageFiles.addAll(entries.entries
              .map((e) => SkillPackageFile(e.key, e.value)));
        } else {
          // 技能正文/元数据都是 UTF-8 文本
          final text = await File(f.path).readAsString();
          packageFiles.add(SkillPackageFile(f.name, text));
        }
      } catch (e) {
        readErrors.add('${f.name}: 读取失败（${_short(e)}）');
      }
    }

    if (packageFiles.isEmpty) {
      return SkillInstallOutcome(
        ok: false,
        message: '一个文件都没读出来',
        errors: readErrors,
      );
    }
    // ---- 2) 解析 + 落盘（抽成独立方法：内容直装 / 文件安装共用同一实现）----
    return installPackage(
      skillsRoot: skillsRoot,
      packageFiles: packageFiles,
      readErrors: readErrors,
    );
  }

  /// 从**内存里的技能文件**安装（2026-11-30）。
  ///
  /// [files] 的路径是包内相对路径（`SKILL.md` / `skill.yaml` + `skill.md` / zip 内的条目）。
  /// 与 [install] 共用同一套「解析 → slug → 写盘」实现，避免两份真相。
  Future<SkillInstallOutcome> installContent({
    required String skillsRoot,
    required List<SkillPackageFile> files,
  }) =>
      installPackage(
        skillsRoot: skillsRoot,
        packageFiles: files,
        readErrors: <String>[],
      );

  /// 「解析 → 定目录名 → 写 SKILL.md + 附带文件」。
  Future<SkillInstallOutcome> installPackage({
    required String skillsRoot,
    required List<SkillPackageFile> packageFiles,
    required List<String> readErrors,
  }) async {
    if (skillsRoot.trim().isEmpty) {
      return const SkillInstallOutcome(
        ok: false,
        message: '拿不到技能目录（宿主未返回全局技能路径）',
      );
    }
    if (packageFiles.isEmpty) {
      return SkillInstallOutcome(
        ok: false,
        message: '没有可安装的技能文件',
        errors: readErrors,
      );
    }
    // ---- 2) 解析（形态判定 + 校验，全在 backend 纯逻辑里）----
    final parsed = parseSkillPackage(packageFiles);
    if (!parsed.ok) {
      return SkillInstallOutcome(
        ok: false,
        message: parsed.error ?? '认不出这是技能包',
        format: parsed.format,
        errors: readErrors,
      );
    }
    final skill = parsed.skill!;

    // ---- 3) 落盘 ----
    final slug = skillDirSlug(skill.name, fallbackSeed: skill.body);
    final dir = Directory('$skillsRoot/$slug');
    try {
      await dir.create(recursive: true);
      // 主文件：统一写 SKILL.md（标准形态，宿主扫描器只认它）。
      await File('${dir.path}/SKILL.md').writeAsString(_toSkillMd(skill));
      // 附带文件：脚本/参考资料原样保留（相对路径），防止目录穿越。
      for (final extra in parsed.extraFiles) {
        final safe = _safeRelative(extra);
        if (safe == null) {
          readErrors.add('$extra: 跳过（非法路径）');
          continue;
        }
        final target = File('${dir.path}/$safe');
        final content = packageFiles
            .firstWhere((p) => p.path == extra,
                orElse: () => const SkillPackageFile('', ''))
            .content;
        await target.create(recursive: true);
        await target.writeAsString(content);
      }
    } catch (e) {
      return SkillInstallOutcome(
        ok: false,
        message: '写入技能目录失败（${_short(e)}）',
        format: parsed.format,
        errors: readErrors,
      );
    }

    return SkillInstallOutcome(
      ok: true,
      message: '已装上「${skill.name}」',
      installedName: skill.name,
      installedDir: dir.path,
      format: parsed.format,
      extraFiles: parsed.extraFiles,
      errors: readErrors,
    );
  }
  /// 统一成标准 `SKILL.md`（front-matter + 正文），无论来源是哪种形态。
  String _toSkillMd(SkillEntry s) {
    // front-matter 是逐行极简解析的：name/description 里的换行会把结构打散。
    // ★ 2026-11-27：纯 md 技能的 name 可能来自 `# 标题`（含中文/空格/冒号），
    //   这里把控制字符压平，保证写出的 SKILL.md 反过来能被 parseSkillMd 认。
    String oneLine(String v) =>
        v.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    final buf = StringBuffer()
      ..writeln('---')
      ..writeln('name: ${oneLine(s.name)}')
      ..writeln('description: ${oneLine(s.description)}')
      ..writeln('---')
      ..writeln()
      ..writeln(s.body.trim());
    return buf.toString();
  }

  /// 归类相对路径；返回 null = 非法（绝对路径 / 目录穿越）。
  String? _safeRelative(String p) {
    final norm = p.replaceAll('\\', '/').trim();
    if (norm.isEmpty) return null;
    if (norm.startsWith('/')) return null;
    final parts = norm.split('/');
    if (parts.any((x) => x == '..' || x.isEmpty)) return null;
    return parts.join('/');
  }

  /// 截取异常文本的简短摘要用于错误提示。
  String _short(Object e) {
    final s = e.toString();
    final i = s.indexOf(':');
    return (i > 0 && i < 80) ? s.substring(0, i) : s.substring(0, s.length > 80 ? 80 : s.length);
  }
}
