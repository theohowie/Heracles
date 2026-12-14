// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// #07：零外部依赖的轻量原生 LaTeX 数学公式渲染器。
// 支持：
// · 块级公式（$$...$$ / \[...\]）：居中卡片、横向可滚动、点按复制 LaTeX 源码；
// · 行内公式（$...$ / \(...\)）：通过 WidgetSpan 与正文无缝混排；
// · 排版能力：上下堆叠分数 \frac{a}{b}、根号 \sqrt{x}、上下标 x^{2}_{i}、
//   求和/积分上下限、常用希腊字母与数学运算符。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';

/// 常见 LaTeX 命令到 Unicode 数学符号映射表。
const Map<String, String> kLatexSymbols = <String, String>{
  // 小写希腊字母
  'alpha': 'α', 'beta': 'β', 'gamma': 'γ', 'delta': 'δ',
  'epsilon': 'ε', 'varepsilon': 'ε', 'zeta': 'ζ', 'eta': 'η',
  'theta': 'θ', 'vartheta': 'ϑ', 'iota': 'ι', 'kappa': 'κ',
  'lambda': 'λ', 'mu': 'μ', 'nu': 'ν', 'xi': 'ξ',
  'pi': 'π', 'rho': 'ρ', 'sigma': 'σ', 'tau': 'τ',
  'upsilon': 'υ', 'phi': 'φ', 'varphi': 'φ', 'chi': 'χ',
  'psi': 'ψ', 'omega': 'ω',
  // 大写希腊字母
  'Gamma': 'Γ', 'Delta': 'Δ', 'Theta': 'Θ', 'Lambda': 'Λ',
  'Xi': 'Ξ', 'Pi': 'Π', 'Sigma': 'Σ', 'Phi': 'Φ',
  'Psi': 'Ψ', 'Omega': 'Ω',
  // 运算与关系符
  'pm': '±', 'mp': '∓', 'times': '×', 'div': '÷', 'cdot': '·',
  'ast': '∗', 'star': '⋆', 'circ': '∘', 'bullet': '•',
  'le': '≤', 'leq': '≤', 'ge': '≥', 'geq': '≥', 'neq': '≠', 'ne': '≠',
  'approx': '≈', 'equiv': '≡', 'sim': '∼', 'simeq': '≃', 'cong': '≅',
  'propto': '∝', 'll': '≪', 'gg': '≫',
  // 集合与逻辑
  'in': '∈', 'notin': '∉', 'ni': '∋', 'subset': '⊂', 'subseteq': '⊆',
  'supset': '⊃', 'supseteq': '⊇', 'cup': '∪', 'cap': '∩', 'emptyset': '∅',
  'varnothing': '∅', 'forall': '∀', 'exists': '∃', 'neg': '¬',
  'land': '∧', 'lor': '∨', 'wedge': '∧', 'vee': '∨',
  // 箭头
  'to': '→', 'rightarrow': '→', 'leftarrow': '←', 'leftrightarrow': '↔',
  'Rightarrow': '⇒', 'Leftarrow': '⇐', 'Leftrightarrow': '⇔', 'iff': '⇔',
  'mapsto': '↦', 'uparrow': '↑', 'downarrow': '↓',
  // 微积分与大型算子
  'infty': '∞', 'partial': '∂', 'nabla': '∇',
  'sum': '∑', 'prod': '∏', 'int': '∫', 'iint': '∬', 'iiint': '∭', 'oint': '∮',
  // 几何与杂项
  'angle': '∠', 'perp': '⊥', 'parallel': '∥', 'triangle': '△',
  'degree': '°', 'prime': '′', 'dots': '…', 'ldots': '…', 'cdots': '⋯',
  'vdots': '⋮', 'ddots': '⋱', 'because': '∵', 'therefore': '∴',
  'Re': 'ℜ', 'Im': 'ℑ', 'hbar': 'ℏ', 'ell': 'ℓ', 'aleph': 'ℵ',
  // 常见函数名
  'sin': 'sin', 'cos': 'cos', 'tan': 'tan', 'cot': 'cot',
  'sec': 'sec', 'csc': 'csc', 'arcsin': 'arcsin', 'arccos': 'arccos',
  'arctan': 'arctan', 'sinh': 'sinh', 'cosh': 'cosh', 'tanh': 'tanh',
  'log': 'log', 'ln': 'ln', 'lg': 'lg', 'exp': 'exp',
  'lim': 'lim', 'max': 'max', 'min': 'min', 'sup': 'sup', 'inf': 'inf',
  'det': 'det', 'dim': 'dim', 'gcd': 'gcd', 'arg': 'arg', 'mod': 'mod',
  // 空格命令
  'quad': '  ', 'qquad': '    ', ',': ' ', ';': ' ', ':': ' ', '!': '',
  ' ': ' ', '{': '{', '}': '}', '%': '%', '&': '&', '_': '_', '#': '#',
};

/// 将 LaTeX 源码做轻度规范化，同时提供纯文本降级表示（供测试/复制校验）。
String latexToReadableText(String raw) {
  var s = raw.trim();
  s = s.replaceAll(r'\left', '').replaceAll(r'\right', '');
  s = s.replaceAllMapped(RegExp(r'\\([a-zA-Z]+|[,;:! %&_{}#])'), (m) {
    final cmd = m.group(1)!;
    return kLatexSymbols[cmd] ?? m.group(0)!;
  });
  return s;
}

/// 判断一行文本是否包含行内 LaTeX 公式（`$...$` 或 `\(...\)`）。
bool containsInlineMath(String line) {
  if (line.contains(r'\(') && line.contains(r'\)')) return true;
  final matches = _inlineMathPattern.allMatches(line);
  return matches.isNotEmpty;
}

/// 匹配行内公式：`$...$`（排除 `\$` 与纯数字价格如 `$100`）或 `\(...\)`。
final RegExp _inlineMathPattern = RegExp(
  r'(?<!\\)\$((?!\s)(?:[^$\\]|\\.)+(?<!\s))(?<!\\)\$|\\\((.+?)\\\)',
);

/// 块级公式卡片（支持横向滚动与点击复制原始 LaTeX）。
class MathTexBlock extends StatelessWidget {
  const MathTexBlock({
    super.key,
    required this.tex,
    required this.color,
    this.fontSize = 17,
  });

  final String tex;
  final Color color;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return GestureDetector(
      key: const Key('math-tex-block'),
      onTap: () {
        unawaited(Clipboard.setData(ClipboardData(text: tex)));
        showIosToast(context, '已复制公式');
      },
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: HSpace.sm),
        padding: const EdgeInsets.symmetric(
          horizontal: HSpace.md,
          vertical: HSpace.md,
        ),
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.md),
          border: Border.all(color: h.border, width: 0.75),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Center(
            child: MathTexInline(
              tex: tex,
              color: color,
              fontSize: fontSize,
              displayMode: true,
            ),
          ),
        ),
      ),
    );
  }
}

/// 将包含 `$...$` / `\(...\)` 的普通文本段落渲染为图文混排 `Text.rich`。
class MathMixedParagraph extends StatelessWidget {
  const MathMixedParagraph({
    super.key,
    required this.line,
    required this.baseStyle,
  });

  final String line;
  final TextStyle baseStyle;

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final m in _inlineMathPattern.allMatches(line)) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: line.substring(cursor, m.start)));
      }
      final tex = (m.group(1) ?? m.group(2) ?? '').trim();
      if (tex.isNotEmpty) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: MathTexInline(
                tex: tex,
                color: baseStyle.color ?? Colors.black,
                fontSize: baseStyle.fontSize ?? kBodySize,
              ),
            ),
          ),
        );
      }
      cursor = m.end;
    }
    if (cursor < line.length) {
      spans.add(TextSpan(text: line.substring(cursor)));
    }
    return Text.rich(TextSpan(style: baseStyle, children: spans));
  }
}

/// 核心 LaTeX 递归渲染组件（支持分数、根号、上下标、大型算子与符号）。
class MathTexInline extends StatelessWidget {
  const MathTexInline({
    super.key,
    required this.tex,
    required this.color,
    this.fontSize = kBodySize,
    this.displayMode = false,
  });

  final String tex;
  final Color color;
  final double fontSize;
  final bool displayMode;

  @override
  Widget build(BuildContext context) {
    final nodes = _TexParser(tex).parseSequence();
    return _buildRow(nodes, fontSize);
  }

  Widget _buildRow(List<_TexNode> nodes, double size) {
    if (nodes.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [for (final n in nodes) _buildNode(n, size)],
    );
  }

  Widget _buildNode(_TexNode node, double size) {
    switch (node) {
      case _TextNode(:final text, :final italic, :final bold, :final large):
        return Text(
          text,
          style: TextStyle(
            fontSize: large ? size * 1.35 : size,
            fontStyle: italic ? FontStyle.italic : FontStyle.normal,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
            color: color,
            height: 1.2,
          ),
        );
      case _FracNode(:final num, :final den):
        final subSize = (size * 0.85).clamp(11.0, size);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: IntrinsicWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 1.5),
                  child: _buildRow(num, subSize),
                ),
                Container(
                  height: 1.1,
                  color: color,
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 1.5),
                  child: _buildRow(den, subSize),
                ),
              ],
            ),
          ),
        );
      case _SqrtNode(:final body, :final index):
        final subSize = (size * 0.72).clamp(10.0, size);
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (index != null && index.isNotEmpty)
              Transform.translate(
                offset: Offset(2, -size * 0.28),
                child: _buildRow(index, subSize),
              ),
            Text(
              '√',
              style: TextStyle(
                fontSize: size * 1.15,
                color: color,
                height: 1.1,
              ),
            ),
            Container(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: color, width: 1.0)),
              ),
              padding: const EdgeInsets.fromLTRB(2, 1.5, 2, 0),
              child: _buildRow(body, size),
            ),
          ],
        );
      case _ScriptNode(:final base, :final sup, :final sub):
        final scriptSize = (size * 0.74).clamp(10.0, size);
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _buildNode(base, size),
            if (sup != null || sub != null)
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (sup != null)
                    Transform.translate(
                      offset: Offset(0, sub == null ? -size * 0.25 : 0),
                      child: _buildRow(sup, scriptSize),
                    ),
                  if (sub != null)
                    Transform.translate(
                      offset: Offset(0, sup == null ? size * 0.25 : 0),
                      child: _buildRow(sub, scriptSize),
                    ),
                ],
              ),
          ],
        );
    }
  }
}

sealed class _TexNode {
  const _TexNode();
}

class _TextNode extends _TexNode {
  const _TextNode(
    this.text, {
    this.italic = false,
    this.bold = false,
    this.large = false,
  });
  final String text;
  final bool italic;
  final bool bold;
  final bool large;
}

class _FracNode extends _TexNode {
  const _FracNode(this.num, this.den);
  final List<_TexNode> num;
  final List<_TexNode> den;
}

class _SqrtNode extends _TexNode {
  const _SqrtNode(this.body, {this.index});
  final List<_TexNode> body;
  final List<_TexNode>? index;
}

class _ScriptNode extends _TexNode {
  const _ScriptNode(this.base, {this.sup, this.sub});
  final _TexNode base;
  final List<_TexNode>? sup;
  final List<_TexNode>? sub;
}

class _TexParser {
  _TexParser(this.src);
  final String src;
  int _pos = 0;

  bool get _eof => _pos >= src.length;

  List<_TexNode> parseSequence({String? stopAt}) {
    final out = <_TexNode>[];
    while (!_eof) {
      if (stopAt != null && src[_pos] == stopAt) {
        _pos++;
        break;
      }
      final ch = src[_pos];
      if (ch == ' ' || ch == '\t' || ch == '\n') {
        _pos++;
        continue;
      }
      if (ch == '^' || ch == '_') {
        final isSup = ch == '^';
        _pos++;
        final arg = _parseArg();
        if (out.isEmpty) {
          out.add(
            _ScriptNode(
              const _TextNode(''),
              sup: isSup ? arg : null,
              sub: isSup ? null : arg,
            ),
          );
        } else {
          final prev = out.removeLast();
          if (prev is _ScriptNode) {
            out.add(
              _ScriptNode(
                prev.base,
                sup: isSup ? arg : prev.sup,
                sub: isSup ? prev.sub : arg,
              ),
            );
          } else {
            out.add(
              _ScriptNode(
                prev,
                sup: isSup ? arg : null,
                sub: isSup ? null : arg,
              ),
            );
          }
        }
        continue;
      }
      final atom = _parseAtom();
      if (atom != null) out.add(atom);
    }
    return out;
  }

  List<_TexNode> _parseArg() {
    while (!_eof && src[_pos] == ' ') {
      _pos++;
    }
    if (_eof) return const [];
    if (src[_pos] == '{') {
      _pos++;
      return parseSequence(stopAt: '}');
    }
    final single = _parseAtom();
    return single == null ? const [] : <_TexNode>[single];
  }

  _TexNode? _parseAtom() {
    if (_eof) return null;
    final ch = src[_pos];
    if (ch == '{') {
      _pos++;
      final inner = parseSequence(stopAt: '}');
      if (inner.length == 1) return inner.first;
      return _TextNode(
        inner
            .map((e) => e is _TextNode ? e.text : '')
            .join(),
      );
    }
    if (ch == '\\') {
      _pos++;
      if (_eof) return const _TextNode(r'\');
      if (RegExp(r'[a-zA-Z]').hasMatch(src[_pos])) {
        final start = _pos;
        while (!_eof && RegExp(r'[a-zA-Z]').hasMatch(src[_pos])) {
          _pos++;
        }
        final cmd = src.substring(start, _pos);
        if (cmd == 'left' || cmd == 'right') {
          return null;
        }
        if (cmd == 'frac' || cmd == 'dfrac' || cmd == 'tfrac') {
          final num = _parseArg();
          final den = _parseArg();
          return _FracNode(num, den);
        }
        if (cmd == 'sqrt') {
          List<_TexNode>? idx;
          if (!_eof && src[_pos] == '[') {
            _pos++;
            idx = parseSequence(stopAt: ']');
          }
          final body = _parseArg();
          return _SqrtNode(body, index: idx);
        }
        if (cmd == 'text' || cmd == 'mathrm' || cmd == 'operatorname') {
          final inner = _parseArg();
          final txt = inner.map((e) => e is _TextNode ? e.text : '').join();
          return _TextNode(txt);
        }
        if (cmd == 'mathbf' || cmd == 'boldsymbol') {
          final inner = _parseArg();
          final txt = inner.map((e) => e is _TextNode ? e.text : '').join();
          return _TextNode(txt, bold: true);
        }
        final mapped = kLatexSymbols[cmd];
        if (mapped != null) {
          final isLarge = cmd == 'sum' ||
              cmd == 'prod' ||
              cmd == 'int' ||
              cmd == 'iint' ||
              cmd == 'oint';
          return _TextNode(mapped, large: isLarge);
        }
        return _TextNode(cmd);
      } else {
        final sym = src[_pos++];
        return _TextNode(kLatexSymbols[sym] ?? sym);
      }
    }
    _pos++;
    if (ch == '+' || ch == '-' || ch == '=' || ch == '<' || ch == '>') {
      return _TextNode(' $ch ');
    }
    final isVar = RegExp(r'[a-zA-Z]').hasMatch(ch);
    return _TextNode(ch, italic: isVar);
  }
}
