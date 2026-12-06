import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/skill_installer.dart';
import 'package:heracles_backend/heracles_backend.dart';

/// **技能安装器**（2026-11-27 用户目标：「我要的是 Heracles 可以完美装上
/// 电脑 agent 的 skill」）。
///
/// 这里跑**真实文件系统**（临时目录），因为安装器的工作就是读盘+落盘：
/// · `SKILL.md` 标准形态
/// · `skill.yaml` + `skill.md`（用户说的那种）
/// · `.zip` 技能包（含脚本）
/// · 全局目录（用户裁定：技能不绑工作区）
/// 断言到"落盘后的 SKILL.md 内容 + 附带文件"，而不只是返回 ok。
void main() {
  late Directory tmp;
  late String skillsRoot;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('heracles_skill_test');
    // ★ 全局技能目录：App 私有 filesDir/skills（所有工作区共用）
    skillsRoot = '${tmp.path}/files/skills';
    await Directory(skillsRoot).create(recursive: true);
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Future<File> writeSource(String name, String content) async {
    final f = File('${tmp.path}/$name');
    await f.parent.create(recursive: true);
    await f.writeAsString(content);
    return f;
  }

  test('SKILL.md 标准形态 ⇒ 落到 全局目录/<slug>/SKILL.md', () async {
    final src = await writeSource('SKILL.md', '''
---
name: pdf-report
description: 把表格做成 PDF
---

# 步骤
1. 读数据
2. 生成 PDF
''');

    final r = await const SkillInstaller().install(
      skillsRoot: skillsRoot,
      files: [SkillSourceFile(path: src.path, name: 'SKILL.md')],
    );

    expect(r.ok, isTrue, reason: r.message);
    expect(r.installedName, 'pdf-report');
    final target = File('${r.installedDir}/SKILL.md');
    expect(target.existsSync(), isTrue, reason: '必须真的落盘');
    expect(r.installedDir, startsWith(skillsRoot),
        reason: '必须落在全局技能目录，而不是某个工作区里');
    final text = await target.readAsString();
    expect(text, contains('name: pdf-report'));
    expect(text, contains('生成 PDF'));
  });

  test('skill.yaml + skill.md 一起选 ⇒ 合成一个技能并落盘', () async {
    final y = await writeSource('skill.yaml', '''
name: weekly-report
description: 生成周报
''');
    final m = await writeSource('skill.md', '# 周报流程\n1. 汇总\n');

    final r = await const SkillInstaller().install(
      skillsRoot: skillsRoot,
      files: [
        SkillSourceFile(path: y.path, name: 'skill.yaml'),
        SkillSourceFile(path: m.path, name: 'skill.md'),
      ],
    );

    expect(r.ok, isTrue, reason: r.message);
    expect(r.format, 'yaml+md');
    expect(r.installedName, 'weekly-report');
    final text = await File('${r.installedDir}/SKILL.md').readAsString();
    expect(text, contains('name: weekly-report'));
    expect(text, contains('汇总'));
  });

  test('认不出的文件 ⇒ 不落盘、明确报错', () async {
    final src = await writeSource('readme.txt', 'hello');
    final r = await const SkillInstaller().install(
      skillsRoot: skillsRoot,
      files: [SkillSourceFile(path: src.path, name: 'readme.txt')],
    );
    expect(r.ok, isFalse);
    expect(r.message, contains('.md'));
    final dir = Directory(skillsRoot);
    if (dir.existsSync()) {
      expect(dir.listSync(), isEmpty, reason: '解析失败绝不能留下半个技能');
    }
  });

  test('空技能目录路径 ⇒ 明确拒绝（不猜路径）', () async {
    final src = await writeSource('SKILL.md', '---\nname: x\n---\n正文');
    final r = await const SkillInstaller().install(
      skillsRoot: '   ',
      files: [SkillSourceFile(path: src.path, name: 'SKILL.md')],
    );
    expect(r.ok, isFalse);
    expect(r.message, contains('技能目录'));
  });

  test('skillDirSlug：中文/穿越名不会逃出技能目录', () {
    expect(skillDirSlug('pdf-report'), 'pdf-report');
    expect(skillDirSlug('../../etc/passwd'), isNot(contains('..')));
    expect(skillDirSlug('中文技能'), startsWith('skill-'),
        reason: '全非 ASCII ⇒ 用哈希兜底，避免所有中文技能挤同一目录');
  });

  test('zip 技能包 ⇒ 解包安装，脚本一起落盘', () async {
    // 用仓库里的真实 zip（由 PowerShell Compress-Archive 生成，
    // 含 SKILL.md + run.py）—— 验证我们手写的 zip 解析真的能用。
    final zip = File('test/fixtures/skill_pdf_report.zip');
    expect(zip.existsSync(), isTrue, reason: '缺少测试夹具 zip');

    final r = await const SkillInstaller().install(
      skillsRoot: skillsRoot,
      files: [
        SkillSourceFile(path: zip.absolute.path, name: 'skill_pdf_report.zip')
      ],
    );

    expect(r.ok, isTrue, reason: r.message);
    expect(r.installedName, 'pdf-report');
    expect(r.format, 'skill-md');
    final dir = Directory(r.installedDir!);
    expect(File('${dir.path}/SKILL.md').existsSync(), isTrue);
    expect(File('${dir.path}/run.py').existsSync(), isTrue,
        reason: 'zip 里的脚本必须一起装进去（技能可能靠它干活）');
    expect(await File('${dir.path}/run.py').readAsString(), contains('helper'));
  });

  test('装出来的 SKILL.md 必须能被 agent 的解析器认（闭环）', () async {
    // 只"写进磁盘"不够 —— runner 扫描时用的是 parseSkillMd。
    // 这条断言保证：安装产物的形状 = 扫描器能读的形状。
    final y = await writeSource(
        'skill.yaml', 'name: loop-check\ndescription: 闭环');
    final m = await writeSource('skill.md', '正文内容');
    final r = await const SkillInstaller().install(
      skillsRoot: skillsRoot,
      files: [
        SkillSourceFile(path: y.path, name: 'skill.yaml'),
        SkillSourceFile(path: m.path, name: 'skill.md'),
      ],
    );
    expect(r.ok, isTrue, reason: r.message);

    final raw = await File('${r.installedDir}/SKILL.md').readAsString();
    final parsed = parseSkillMd(raw);
    expect(parsed.ok, isTrue,
        reason:
            '安装产物必须能被 parseSkillMd 解析，否则装了也不生效：${parsed.error}');
    expect(parsed.skill!.name, 'loop-check');
    expect(parsed.skill!.body, contains('正文内容'));
  });

  test('★ 单个 skill.md（无 front-matter）⇒ 也能装上（2026-11-27 用户实测 bug）', () async {
    // 用户原话：「点击安装技能，选择了一个 skill.md，但是解析失败，
    //   报错信息：skill.md 缺少 front-matter」
    // ⇒ 电脑上大量 agent 技能就是纯 markdown 指令，没有元数据头。
    final src = await writeSource('skill.md', '''
# 周报流程

1. 收集本周提交
2. 汇总成 markdown
''');

    final r = await const SkillInstaller().install(
      skillsRoot: skillsRoot,
      files: [SkillSourceFile(path: src.path, name: 'skill.md')],
    );

    expect(r.ok, isTrue, reason: '不能有「缺少 front-matter」这种误拒：${r.message}');
    expect(r.format, 'md-plain');
    expect(r.installedName, '周报流程', reason: '通用文件名 ⇒ 取首个标题当 name');

    // 落盘产物必须能被 agent 的扫描器认（闭环）
    final text = await File('${r.installedDir}/SKILL.md').readAsString();
    final parsed = parseSkillMd(text);
    expect(parsed.ok, isTrue, reason: '装出来的文件必须能被 runner 解析：${parsed.error}');
    expect(parsed.skill!.name, '周报流程');
    expect(parsed.skill!.body, contains('汇总成 markdown'));
  });

  test('任意名字的单个 md ⇒ 也能装', () async {
    final src = await writeSource('my-prompt.md', '一段指令正文');
    final r = await const SkillInstaller().install(
      skillsRoot: skillsRoot,
      files: [SkillSourceFile(path: src.path, name: 'my-prompt.md')],
    );
    expect(r.ok, isTrue, reason: r.message);
    expect(r.installedName, 'my-prompt');
    expect(await File('${r.installedDir}/SKILL.md').readAsString(),
        contains('一段指令正文'));
  });
}
