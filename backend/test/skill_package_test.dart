// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **技能包解析测试**（2026-11-27 用户目标：
// 「skill 一般是一个 yaml 文件和一个 md 文件。我要的是 Heracles 可以完美装上
//  电脑 agent 的 skill」）。
//
// 覆盖电脑上 agent 技能的真实形态：
// 1. Claude / Agent Skills 标准：`SKILL.md`（front-matter + 正文）
// 2. yaml + md 分离：`skill.yaml` + `skill.md`
// 3. 纯 yaml：正文写在 `instructions: |` 块里
// 4. 带脚本的包：`SKILL.md` + `scripts/run.py`
// 5. 认不出来的：必须**明确报错**并列出收到的文件（不猜）

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  group('SKILL.md（Claude / Agent Skills 标准）', () {
    test('front-matter + 正文 ⇒ 解析出 name/description/body', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('SKILL.md', '''
---
name: pdf-report
description: 把表格数据做成 PDF 报表
---

# 用法
1. 读取数据
2. 生成 PDF
'''),
      ]);
      expect(r.ok, isTrue, reason: r.error ?? '');
      expect(r.format, 'skill-md');
      expect(r.skill!.name, 'pdf-report');
      expect(r.skill!.description, '把表格数据做成 PDF 报表');
      expect(r.skill!.body, contains('生成 PDF'));
      expect(r.skill!.source, 'user');
    });

    test('带子目录脚本 ⇒ 脚本进 extraFiles（不丢）', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('SKILL.md', '''
---
name: csv-tool
description: 处理 CSV
---
按 scripts/run.py 执行。
'''),
        SkillPackageFile('scripts/run.py', 'print("hi")'),
        SkillPackageFile('references/schema.md', '# schema'),
      ]);
      expect(r.ok, isTrue, reason: r.error ?? '');
      expect(r.extraFiles, containsAll(['scripts/run.py', 'references/schema.md']));
    });

    test('★ 缺 front-matter ⇒ **不拒绝**：退化成纯 md 技能（2026-11-27 用户实测）', () {
      // 用户原话：「点击安装技能，选择了一个 skill.md，但是解析失败，
      //   报错信息：skill.md 缺少 front-matter」。
      // 电脑上大量 agent 技能就是一份 markdown 指令，没有元数据头 ⇒ 必须能装。
      final r = parseSkillPackage(const [
        SkillPackageFile('skill.md', '# 周报流程\n1. 收集提交\n2. 汇总'),
      ]);
      expect(r.ok, isTrue, reason: r.error ?? '');
      expect(r.format, 'md-plain');
      expect(r.skill!.body, contains('汇总'));
      expect(r.skill!.body, contains('周报流程'));
      expect(r.skill!.name, '周报流程', reason: '通用文件名 ⇒ 取首个标题当 name');
    });

    test('纯 md 但文件名有意义 ⇒ name 用文件名（不取标题）', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('weekly-report.md', '# 周报\n正文'),
      ]);
      expect(r.ok, isTrue, reason: r.error ?? '');
      expect(r.skill!.name, 'weekly-report');
      expect(r.skill!.body, contains('正文'));
    });

    test('任意名字的单个 md ⇒ 也能装', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('我的技能.md', '一份中文指令'),
      ]);
      expect(r.ok, isTrue, reason: r.error ?? '');
      expect(r.skill!.name, '我的技能');
    });

    test('空 md ⇒ 明确报错（装了也没内容可注入）', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('skill.md', '   \n  \n'),
      ]);
      expect(r.ok, isFalse);
      expect(r.error, contains('空'));
    });
  });

  group('yaml + md 分离（用户说的那种）', () {
    test('skill.yaml 元数据 + skill.md 正文 ⇒ 合成一个技能', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('skill.yaml', '''
name: weekly-report
description: 生成周报
version: 1.2.0
allowed-tools: [read_file, write_file]
'''),
        SkillPackageFile('skill.md', '''
# 周报流程
1. 收集本周提交
2. 汇总成 markdown
'''),
      ]);
      expect(r.ok, isTrue, reason: r.error ?? '');
      expect(r.format, 'yaml+md');
      expect(r.skill!.name, 'weekly-report');
      expect(r.skill!.description, '生成周报');
      expect(r.skill!.body, contains('汇总成 markdown'));
    });

    test('大写文件名 / 别名（SKILL.yaml + instructions.md）也认', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('SKILL.yaml', 'name: big-case\ndescription: 大写'),
        SkillPackageFile('instructions.md', '正文在这里'),
      ]);
      expect(r.ok, isTrue, reason: r.error ?? '');
      expect(r.skill!.name, 'big-case');
      expect(r.skill!.body, '正文在这里');
    });

    test('yaml 缺 name ⇒ 报错并指出文件', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('skill.yaml', 'description: 没有名字'),
        SkillPackageFile('skill.md', '正文'),
      ]);
      expect(r.ok, isFalse);
      expect(r.error, contains('skill.yaml'));
      expect(r.error, contains('name'));
    });

    test('md 正文为空 ⇒ 报错（装了也没内容可注入）', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('skill.yaml', 'name: empty-body'),
        SkillPackageFile('skill.md', '   \n  \n'),
      ]);
      expect(r.ok, isFalse);
      expect(r.error, contains('正文为空'));
    });
  });

  group('纯 yaml（正文内嵌 instructions 块）', () {
    test('instructions: | 多行块 ⇒ 作为正文', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('skill.yaml', '''
name: inline-skill
description: 内嵌正文
instructions: |
  第一行指令
  第二行指令
'''),
      ]);
      expect(r.ok, isTrue, reason: r.error ?? '');
      expect(r.format, 'yaml-only');
      expect(r.skill!.body, contains('第一行指令'));
      expect(r.skill!.body, contains('第二行指令'));
    });

    test('yaml 只有元数据没有正文 ⇒ 提示补 skill.md 或 instructions 块', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('skill.yaml', 'name: meta-only\ndescription: x'),
      ]);
      expect(r.ok, isFalse);
      expect(r.error, contains('skill.md'));
    });
  });

  group('认不出来的输入', () {
    test('空包 ⇒ 明确报错', () {
      final r = parseSkillPackage(const []);
      expect(r.ok, isFalse);
      expect(r.error, contains('空'));
    });

    test('只有无关文件 ⇒ 报错并列出收到的文件（用户能看出选错了）', () {
      final r = parseSkillPackage(const [
        SkillPackageFile('readme.txt', 'hello'),
        SkillPackageFile('data.csv', 'a,b'),
      ]);
      expect(r.ok, isFalse);
      expect(r.error, contains('.md'));
      expect(r.error, contains('readme.txt'));
    });
  });

  group('parseSimpleYaml', () {
    test('引号、注释、BOM 都处理掉', () {
      final m = parseSimpleYaml('\uFEFFname: "quoted-name"\n# 注释\ndescription: 描述');
      expect(m['name'], 'quoted-name');
      expect(m['description'], '描述');
    });

    test('多行块读到下一个顶格键为止', () {
      final m = parseSimpleYaml('body: |\n  一\n  二\nother: x');
      expect(m['body'], '一\n二');
      expect(m['other'], 'x');
    });
  });
}
