// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **输出流里的外链 / 文件链接**（2026-12-04 用户要求）：
//   · 外链（http/https）⇒ 系统浏览器；
//   · 生成的文件名（`report.md` / `lib/a.dart:12`）⇒ App 内预览。
//
// 这里钉**纯逻辑**：判定、行号剥离、Markdown 行内解析。UI 预览另有用例。

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/link_target.dart';

void main() {
  group('外链判定', () {
    test('http/https/mailto/tel 是外链', () {
      expect(isExternalLink('https://github.com/theohowie/Heracles'), isTrue);
      expect(isExternalLink('http://127.0.0.1:8080/x'), isTrue);
      expect(isExternalLink('mailto:a@b.c'), isTrue);
      expect(isExternalLink('tel:10086'), isTrue);
    });

    test('本地路径/裸文件名不是外链', () {
      expect(isExternalLink('report.md'), isFalse);
      expect(isExternalLink('/data/user/0/x/files/a.txt'), isFalse);
      expect(isExternalLink('lib/a.dart'), isFalse);
    });
  });

  group('行号后缀', () {
    test('剥掉 :行 / :行:列', () {
      expect(stripLineSuffix('lib/a.dart:12'), 'lib/a.dart');
      expect(stripLineSuffix('lib/a.dart:12:5'), 'lib/a.dart');
      expect(stripLineSuffix('valley.txt:27'), 'valley.txt');
    });

    test('URL 端口 / 盘符 / 普通文本不剥', () {
      expect(stripLineSuffix('https://a.com:8080/x'), 'https://a.com:8080/x');
      expect(stripLineSuffix('C:'), 'C:');
      expect(stripLineSuffix('第 12 行'), '第 12 行');
    });
  });

  group('文件目标判定', () {
    test('带扩展名的路径/裸文件名认', () {
      for (final p in [
        'report.md',
        'lib/a.dart',
        './notes.txt',
        '/w/data.json',
        'shot.png',
        'app-release.apk',
        'valley.txt:27',
      ]) {
        expect(looksLikeFileTarget(p), isTrue, reason: p);
      }
    });

    test('命令 / 普通词 / URL / 版本号不认', () {
      for (final p in [
        'flutter test',
        'https://dart.dev/guides',
        '1.2.3',
        'README',
        '--path=x',
        '/w/somedir/',
        'a | b',
      ]) {
        expect(looksLikeFileTarget(p), isFalse, reason: p);
      }
    });

    test('相对路径拼接工作区（去重复斜杠）', () {
      expect(joinWorkspacePath('/w', 'a.txt'), '/w/a.txt');
      expect(joinWorkspacePath('/w/', './a.txt'), '/w/a.txt');
      expect(joinWorkspacePath('/w', '/abs/a.txt'), '/abs/a.txt');
    });

    test('URL 末尾标点不并进链接', () {
      expect(trimTrailingUrlPunctuation('https://a.com/x。'), 'https://a.com/x');
      expect(trimTrailingUrlPunctuation('https://a.com/x).'), 'https://a.com/x');
      expect(
        trimTrailingUrlPunctuation('https://en.wikipedia.org/wiki/Foo_(bar)'),
        'https://en.wikipedia.org/wiki/Foo_(bar)',
      );
    });
  });

  group('Markdown 行内解析', () {
    test('行内代码里的文件 ⇒ 可点击的代码链接', () {
      final tokens = parseMarkdownInline('已生成 `report.md` 了');
      expect(tokens.map((t) => t.text), ['已生成 ', 'report.md', ' 了']);
      final link = tokens[1];
      expect(link.kind, InlineKind.link);
      expect(link.asCode, isTrue);
      expect(link.target, 'report.md');
    });

    test('普通命令不是链接（`flutter test` 不会被做成可点）', () {
      final tokens = parseMarkdownInline('跑 `flutter test`');
      expect(tokens[1].kind, InlineKind.code);
      expect(tokens[1].tappable, isFalse);
    });

    test('Markdown 链接：标签显示、目标保留', () {
      final tokens = parseMarkdownInline('见[报告](report.md)');
      expect(tokens.last.kind, InlineKind.link);
      expect(tokens.last.text, '报告');
      expect(tokens.last.target, 'report.md');
    });

    test('裸 URL 可点，末尾中文句号被剥掉', () {
      final tokens = parseMarkdownInline('来源：https://dart.dev/guides。');
      final link = tokens.firstWhere((t) => t.kind == InlineKind.link);
      expect(link.target, 'https://dart.dev/guides');
      expect(link.text, 'https://dart.dev/guides');
      expect(tokens.last.text, '。');
    });

    test('粗体与行内代码仍按老语法拆', () {
      final tokens = parseMarkdownInline('**重点** 和 `code`');
      expect(tokens[0].kind, InlineKind.bold);
      expect(tokens[0].text, '重点');
      expect(tokens.last.kind, InlineKind.code);
      expect(tokens.last.text, 'code');
    });

    test('file:// 目标规范化成路径', () {
      final tokens = parseMarkdownInline('[a](file:///w/a.txt)');
      expect(tokens.single.target, '/w/a.txt');
    });
  });
}
