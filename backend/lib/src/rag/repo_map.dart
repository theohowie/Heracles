// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **大项目代码索引 / Repo-Map（#23）** —— 纯 Dart 轻量多语言符号提取器，
// 为 Agent 生成紧凑的项目全局结构地图（类 / 接口 / 函数 / 方法 + 行号），
// 避免在 >200 文件项目中盲目 grep 浪费 Token。
library;

/// 单个源码符号条目。
class RepoSymbol {
  const RepoSymbol({
    required this.kind,
    required this.name,
    required this.line,
  });

  final String kind;
  final String name;
  final int line;
}

/// 单个源码文件的符号清单。
class RepoFileMap {
  const RepoFileMap({
    required this.path,
    required this.symbols,
  });

  final String path;
  final List<RepoSymbol> symbols;
}

/// 多语言轻量 Repo-Map 符号提取与预算裁剪渲染器。
class RepoMapBuilder {
  const RepoMapBuilder._();

  static const Set<String> supportedExtensions = <String>{
    '.dart',
    '.kt',
    '.kts',
    '.java',
    '.py',
    '.js',
    '.jsx',
    '.ts',
    '.tsx',
    '.go',
    '.rs',
  };

  static bool isSupportedCodeFile(String path) {
    final lower = path.trim().toLowerCase();
    return supportedExtensions.any(lower.endsWith);
  }

  static final RegExp _dartClassRe = RegExp(
    r'^\s*(?:abstract\s+|sealed\s+|base\s+|final\s+|interface\s+)*(class|mixin|enum|extension)\s+([A-Za-z_][A-Za-z0-9_]*)',
  );
  static final RegExp _dartFuncRe = RegExp(
    r'^(?:[A-Za-z0-9_<>,\?\s]+\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*\([^)]*\)\s*(?:async\s*)?(?:\{|=>)',
  );
  static final RegExp _ktClassRe = RegExp(
    r'^\s*(?:public\s+|private\s+|internal\s+|data\s+|sealed\s+|open\s+|abstract\s+)*(class|interface|object|enum\s+class)\s+([A-Za-z_][A-Za-z0-9_]*)',
  );
  static final RegExp _ktFunRe = RegExp(
    r'^\s*(?:public\s+|private\s+|internal\s+|protected\s+|override\s+|suspend\s+)*fun\s+(?:<[^>]+>\s*)?([A-Za-z_][A-Za-z0-9_.]*)\s*\(',
  );
  static final RegExp _pyDefRe = RegExp(
    r'^\s*(?:async\s+)?(class|def)\s+([A-Za-z_][A-Za-z0-9_]*)',
  );
  static final RegExp _jsClassRe = RegExp(
    r'^\s*(?:export\s+(?:default\s+)?)?(?:abstract\s+)?(class|interface|type|enum)\s+([A-Za-z_][A-Za-z0-9_]*)',
  );
  static final RegExp _jsFuncRe = RegExp(
    r'^\s*(?:export\s+(?:default\s+)?)?(?:async\s+)?function\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(',
  );
  static final RegExp _goRe = RegExp(
    r'^\s*(?:(type)\s+([A-Za-z_][A-Za-z0-9_]*)\s+(?:struct|interface)|(func)\s+(?:\([^)]*\)\s*)?([A-Za-z_][A-Za-z0-9_]*)\s*\()',
  );
  static final RegExp _rsRe = RegExp(
    r'^\s*(?:pub(?:\([^)]*\))?\s+)?(?:async\s+)?(struct|enum|trait|impl|fn)\s+([A-Za-z_][A-Za-z0-9_]*)',
  );

  static const Set<String> _dartSkipNames = <String>{
    'if', 'for', 'while', 'switch', 'catch', 'return', 'else', 'try', 'super',
  };

  /// 从单个源码文件中提取关键符号（按出现顺序，最多 [maxSymbols] 条）。
  static List<RepoSymbol> extractSymbols(
    String path,
    String content, {
    int maxSymbols = 40,
  }) {
    final lower = path.trim().toLowerCase();
    final lines = content.split('\n');
    final out = <RepoSymbol>[];

    for (var i = 0; i < lines.length; i++) {
      if (out.length >= maxSymbols) break;
      final line = lines[i];
      final trimmed = line.trimLeft();
      if (trimmed.isEmpty ||
          trimmed.startsWith('//') ||
          trimmed.startsWith('#') ||
          trimmed.startsWith('/*') ||
          trimmed.startsWith('*')) {
        continue;
      }

      if (lower.endsWith('.dart')) {
        final cm = _dartClassRe.firstMatch(line);
        if (cm != null) {
          out.add(RepoSymbol(kind: cm.group(1)!, name: cm.group(2)!, line: i + 1));
          continue;
        }
        if (!line.startsWith(' ') && !line.startsWith('\t')) {
          final fm = _dartFuncRe.firstMatch(line);
          if (fm != null) {
            final name = fm.group(1)!;
            if (!_dartSkipNames.contains(name)) {
              out.add(RepoSymbol(kind: 'func', name: name, line: i + 1));
            }
          }
        }
      } else if (lower.endsWith('.kt') || lower.endsWith('.kts')) {
        final cm = _ktClassRe.firstMatch(line);
        if (cm != null) {
          out.add(RepoSymbol(kind: cm.group(1)!, name: cm.group(2)!, line: i + 1));
          continue;
        }
        final fm = _ktFunRe.firstMatch(line);
        if (fm != null) {
          out.add(RepoSymbol(kind: 'fun', name: fm.group(1)!, line: i + 1));
        }
      } else if (lower.endsWith('.py')) {
        final m = _pyDefRe.firstMatch(line);
        if (m != null) {
          out.add(RepoSymbol(kind: m.group(1)!, name: m.group(2)!, line: i + 1));
        }
      } else if (lower.endsWith('.js') ||
          lower.endsWith('.jsx') ||
          lower.endsWith('.ts') ||
          lower.endsWith('.tsx')) {
        final cm = _jsClassRe.firstMatch(line);
        if (cm != null) {
          out.add(RepoSymbol(kind: cm.group(1)!, name: cm.group(2)!, line: i + 1));
          continue;
        }
        final fm = _jsFuncRe.firstMatch(line);
        if (fm != null) {
          out.add(RepoSymbol(kind: 'function', name: fm.group(1)!, line: i + 1));
        }
      } else if (lower.endsWith('.go')) {
        final m = _goRe.firstMatch(line);
        if (m != null) {
          final kind = m.group(1) ?? m.group(3) ?? 'sym';
          final name = m.group(2) ?? m.group(4) ?? '';
          if (name.isNotEmpty) {
            out.add(RepoSymbol(kind: kind, name: name, line: i + 1));
          }
        }
      } else if (lower.endsWith('.rs')) {
        final m = _rsRe.firstMatch(line);
        if (m != null) {
          out.add(RepoSymbol(kind: m.group(1)!, name: m.group(2)!, line: i + 1));
        }
      } else if (lower.endsWith('.java')) {
        final cm = _ktClassRe.firstMatch(line);
        if (cm != null) {
          out.add(RepoSymbol(kind: cm.group(1)!, name: cm.group(2)!, line: i + 1));
        }
      }
    }
    return out;
  }

  /// 将文件符号清单渲染为带预算上限的紧凑 Repo-Map 文本。
  static String render(
    List<RepoFileMap> files, {
    int maxChars = 6000,
  }) {
    if (files.isEmpty) return '（未索引到源码符号）';
    final buf = StringBuffer();
    var renderedFiles = 0;
    for (final f in files) {
      if (f.symbols.isEmpty) continue;
      final block = StringBuffer()..writeln('${f.path}:');
      for (final s in f.symbols) {
        block.writeln('  L${s.line} ${s.kind} ${s.name}');
      }
      final chunk = block.toString();
      if (buf.length + chunk.length > maxChars && renderedFiles > 0) {
        final remaining = files.length - renderedFiles;
        buf.writeln('...（已达字符预算，剩余 $remaining 个文件省略）');
        break;
      }
      buf.write(chunk);
      renderedFiles++;
    }
    if (renderedFiles == 0) return '（未提取到顶层符号）';
    return buf.toString().trimRight();
  }
}
