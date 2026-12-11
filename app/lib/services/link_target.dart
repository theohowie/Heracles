// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **链接 / 文件目标的纯逻辑**（2026-12-04）。
//
// 输出流里的「外链」有两类，UI 必须分开处理：
//   · **外部链接**（http/https/mailto）⇒ 交给系统浏览器；
//   · **本地文件**（相对工作区或绝对路径，常写成 `report.md` / `lib/a.dart:12`）
//     ⇒ 打开 App 内预览（在 Android 上 `file://` 没有 FileProvider 是打不开的）。
//
// 这个文件只做**判定与规范化**，不碰 Flutter、不碰 IO —— 因此可以在纯
// Dart 单测里逐条钉边界（工程纪律：能纯函数化的判定不要埋进 widget）。
library;

/// 行号后缀：`lib/a.dart:12` / `lib/a.dart:12:5`。
///
/// 工具结果与模型汇报经常带行号（`grep_files` 就是这样），点开时要落到
/// **文件**而不是一个叫 `a.dart:12` 的路径。
final RegExp _lineSuffix = RegExp(r'^(.*?):(\d+)(?::(\d+))?$');

/// 判断是否是外部链接（要交给系统浏览器，而不是 App 内预览）。
bool isExternalLink(String target) {
  final t = target.trim().toLowerCase();
  return t.startsWith('http://') ||
      t.startsWith('https://') ||
      t.startsWith('mailto:') ||
      t.startsWith('tel:');
}

/// 去掉末尾的 `:行号[:列号]`（只认纯数字，避免把 URL 端口 / Windows 盘符切坏）。
String stripLineSuffix(String target) {
  final s = target.trim();
  final m = _lineSuffix.firstMatch(s);
  if (m == null) return s;
  final base = m.group(1) ?? '';
  if (base.isEmpty) return s;
  // `https://a.com:8080`、`C:` 之类不是行号 —— 不剥。
  if (base.contains('://')) return s;
  if (RegExp(r'^[A-Za-z]$').hasMatch(base)) return s;
  return base;
}

/// 把 Markdown 链接目标 / `file://` 目标规范成文件路径或 URL。
String normalizeLinkTarget(String target) {
  var t = target.trim();
  if (t.startsWith('<') && t.endsWith('>') && t.length >= 2) {
    t = t.substring(1, t.length - 1).trim();
  }
  if (t.toLowerCase().startsWith('file://')) {
    t = t.substring('file://'.length);
    try {
      t = Uri.decodeComponent(t);
    } catch (_) {
      // 不是合法百分号编码 ⇒ 原样用（宁可打不开，也不要瞎改路径）。
    }
  }
  return t;
}

/// 常见「这是一份文件」的扩展名。
///
/// 与 `models/attachment.dart` 的文本类型保持同源，另补上**只能看大小**的
/// 二进制成品（apk / zip / 图片…）—— 用户同样会点它们。
const Set<String> _fileExtensions = <String>{
  // 文本 / 文档
  'txt', 'md', 'markdown', 'mdx', 'rst', 'adoc', 'tex', 'bib', 'log',
  'json', 'jsonl', 'ndjson', 'json5', 'jsonc', 'yaml', 'yml', 'toml',
  'ini', 'cfg', 'conf', 'properties', 'env', 'csv', 'tsv',
  'xml', 'xsl', 'xslt', 'html', 'htm', 'xhtml', 'css', 'scss', 'sass',
  'less', 'svg', 'vue', 'svelte', 'astro', 'diff', 'patch', 'srt', 'vtt',
  // 代码 / 脚本
  'py', 'pyw', 'pyi', 'c', 'cc', 'cpp', 'cxx', 'h', 'hh', 'hpp', 'hxx',
  'java', 'kt', 'kts', 'go', 'php', 'phtml', 'dart', 'js', 'mjs', 'cjs',
  'ts', 'mts', 'cts', 'tsx', 'jsx', 'rs', 'rb', 'erb', 'cs', 'fs', 'fsx',
  'swift', 'm', 'mm', 'scala', 'sc', 'groovy', 'gradle', 'lua', 'r',
  'pl', 'pm', 'sh', 'bash', 'zsh', 'fish', 'ps1', 'psm1', 'psd1', 'bat',
  'cmd', 'sql', 'proto', 'graphql', 'gql', 'prisma', 'tf', 'tfvars', 'hcl',
  'nix', 'zig', 'v', 'nim', 'ex', 'exs', 'erl', 'hrl', 'hs', 'ml', 'mli',
  'clj', 'cljs', 'cljc', 'el', 'lisp', 'asm', 's', 'cmake',
  // 图片 / 成品
  'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'heic', 'ico',
  'pdf', 'docx', 'xlsx', 'pptx', 'doc', 'xls', 'ppt', 'odt', 'ods', 'odp',
  'zip', 'apk', 'aar', 'jar', 'so', 'bin', 'gz', 'tar', '7z',
  'mp3', 'mp4', 'wav', 'ogg', 'webm', 'ttf', 'otf', 'woff', 'woff2',
};

/// 这串文本看起来是不是一个**可打开的文件**（不是命令、不是普通名词）。
///
/// 规则刻意保守：带 `/` 的路径要求最后一段有扩展名；裸文件名必须在
/// [_fileExtensions] 里 —— 「用 `flutter test` 跑」不会被做成链接。
bool looksLikeFileTarget(String target) {
  var s = target.trim();
  if (s.isEmpty) return false;
  if (s.length > 500) return false;
  if (isExternalLink(s)) return false;
  s = stripLineSuffix(s);
  if (s.isEmpty) return false;
  // 空白 / 明显是命令或参数
  if (RegExp(r'\s').hasMatch(s)) return false;
  if (s.startsWith('-')) return false;
  if (s.contains('://')) return false;

  final normalized = s.replaceAll('\\', '/');
  final hasSlash = normalized.contains('/');
  var last = normalized;
  if (hasSlash) {
    final parts = normalized.split('/');
    last = parts.isEmpty ? '' : parts.last;
    if (last.isEmpty) return false; // 目录：不预览
  }
  final dot = last.lastIndexOf('.');
  if (dot <= 0 || dot == last.length - 1) return false;
  final ext = last.substring(dot + 1).toLowerCase();
  if (!_fileExtensions.contains(ext)) return false;
  // `1.2.3` 这类版本号的最后一段是 `3` —— 已被扩展名表挡掉；再挡一层纯数字。
  if (RegExp(r'^\d+$').hasMatch(ext)) return false;
  return true;
}

/// 把「相对工作区」的文件目标拼成绝对路径（Android/POSIX）。
///
/// 不做 `..` 解析：Android 上的路径语义由执行面决定，App 侧只做展示；
/// 越界与否由 `fs.*` 的绝对路径校验兜底。
String joinWorkspacePath(String workspace, String target) {
  final t = target.trim().replaceAll('\\', '/');
  if (t.startsWith('/')) return t;
  var base = workspace.trim().replaceAll('\\', '/');
  while (base.endsWith('/') && base.length > 1) {
    base = base.substring(0, base.length - 1);
  }
  var rel = t;
  while (rel.startsWith('./')) {
    rel = rel.substring(2);
  }
  if (base.isEmpty) return rel;
  return '$base/$rel';
}

/// 去掉链接末尾的标点（`见 https://a.com。` 里的句号不属于 URL）。
String trimTrailingUrlPunctuation(String url) {
  var s = url;
  const trailing = '.,;:!?、。，；：！？）】」』\'"';
  while (s.isNotEmpty && trailing.contains(s[s.length - 1])) {
    s = s.substring(0, s.length - 1);
  }
  // 半角右括号：剥掉后如果左括号比右括号多，说明这个 `)` 是**成对的**、
  // 属于 URL 本身（如维基的 `Foo_(bar)`），不能剥。
  while (s.endsWith(')')) {
    final without = s.substring(0, s.length - 1);
    final opens = '('.allMatches(without).length;
    final closes = ')'.allMatches(without).length;
    if (opens > closes) break;
    s = without;
  }
  return s;
}

// ============================================================================
// 行内解析：粗体 / 行内代码 / Markdown 链接 / 裸 URL
// ============================================================================

/// 一段行内文本的类型。
enum InlineKind {
  /// 普通文字。
  text,

  /// `**粗体**`。
  bold,

  /// `` `代码` ``。
  code,

  /// 可点击的链接（`[名](目标)` / 裸 URL / 看起来是文件的 `` `路径` ``）。
  link,
}

/// `parseMarkdownInline` 的输出单元。
class InlineToken {
  const InlineToken(this.kind, this.text, {this.target, this.asCode = false});

  final InlineKind kind;
  final String text;

  /// 可点击时非空：URL 原样；文件目标已去掉 `file://`（行号在打开时再剥）。
  final String? target;

  /// 点击的是**行内代码**（样式仍按等宽，不是普通链接蓝）。
  final bool asCode;

  /// 当前行内单元是否包含可点击的非空目标。
  bool get tappable => target != null && target!.trim().isNotEmpty;
}

/// 行内代码的点击目标：URL 或「看起来是文件」的路径；否则返回 null。
String? _targetForCode(String inner) {
  final t = inner.trim();
  if (t.isEmpty) return null;
  if (isExternalLink(t)) return t;
  if (looksLikeFileTarget(t)) return normalizeLinkTarget(t);
  return null;
}

/// 把一行 Markdown 拆成渲染单元。
///
/// 覆盖的语法与 [MarkdownLite] 的历史行为一致（粗体 / 行内代码），并新增：
/// · `[名](目标)` 与裸 `https://…` ⇒ [InlineKind.link]；
/// · 形如文件路径的**行内代码** ⇒ 也可点击（用户要的「点生成的文件名」）。
///
/// 不做嵌套语法（粗体里再套链接）—— 那是完整 Markdown 渲染器的活，
/// 模型的实际输出不需要；宁可少认，不要错渲染。
List<InlineToken> parseMarkdownInline(String line) {
  final out = <InlineToken>[];
  final buf = StringBuffer();

  void flush() {
    if (buf.isEmpty) return;
    out.add(InlineToken(InlineKind.text, buf.toString()));
    buf.clear();
  }

  var i = 0;
  while (i < line.length) {
    // ---- 行内代码 ----
    if (line[i] == '`') {
      final end = line.indexOf('`', i + 1);
      if (end > i + 1) {
        final inner = line.substring(i + 1, end);
        flush();
        final target = _targetForCode(inner);
        if (target == null) {
          out.add(InlineToken(InlineKind.code, inner));
        } else {
          out.add(InlineToken(
            InlineKind.link,
            inner,
            target: target,
            asCode: true,
          ));
        }
        i = end + 1;
        continue;
      }
    }

    // ---- Markdown 链接 ----
    if (line[i] == '[') {
      final mid = line.indexOf('](', i + 1);
      if (mid > i) {
        final end = line.indexOf(')', mid + 2);
        if (end > mid + 2) {
          final label = line.substring(i + 1, mid);
          final rawTarget = line.substring(mid + 2, end).trim();
          if (rawTarget.isNotEmpty) {
            flush();
            out.add(InlineToken(
              InlineKind.link,
              label.isEmpty ? rawTarget : label,
              target: normalizeLinkTarget(rawTarget),
            ));
            i = end + 1;
            continue;
          }
        }
      }
    }

    // ---- 粗体 ----
    if (line.startsWith('**', i)) {
      final end = line.indexOf('**', i + 2);
      if (end > i + 2) {
        flush();
        out.add(InlineToken(InlineKind.bold, line.substring(i + 2, end)));
        i = end + 2;
        continue;
      }
    }

    // ---- 裸 URL ----
    if (line[i] == 'h' &&
        (line.startsWith('http://', i) || line.startsWith('https://', i))) {
      final m = RegExp(r'^https?://[^\s]+').firstMatch(line.substring(i));
      if (m != null) {
        final url = trimTrailingUrlPunctuation(m.group(0)!);
        if (url.length > 'https://'.length) {
          flush();
          out.add(InlineToken(InlineKind.link, url, target: url));
          i += url.length;
          continue;
        }
      }
    }

    buf.write(line[i]);
    i++;
  }
  flush();
  return out;
}
