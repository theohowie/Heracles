import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles_backend/heracles_backend.dart' show MemoryScope;
import 'package:heracles/services/local_agent.dart';
import 'package:heracles/services/memory_service.dart';

/// **openclaw 式"agent 自我档案 + 记忆文件"**的纯逻辑测试（2026-11-26）。
///
/// 覆盖三件事：
/// 1. `SOUL.md` 注入段的两种形态（文件不存在 / 存在 / 超限截断）；
/// 2. `MEMORY.md` 人类可读视图的渲染（空 / 多条 / 换行压平）；
/// 3. `autoExtract` 开关真的接进了 App 的运行参数 —— 这条用源码断言钉住
///    （它没有可注入的纯函数，但"被误删/被改回 false"是这次改动的核心风险）。
void main() {
  group('SOUL.md 注入段', () {
    test('文件不存在 ⇒ 提示模型可以创建它（而不是静默）', () {
      final note = buildSoulNote('');
      expect(note, contains('SOUL.md'));
      expect(note, contains('write_file'), reason: '必须告诉模型怎么维护它');
      expect(note, contains('还没有'), reason: '要明说当前没有这个文件');
    });

    test('文件存在 ⇒ 原文注入 + 说明可继续更新', () {
      final note = buildSoulNote('# 我\n\n- 在这个项目里负责后端\n- 喜欢先写测试');
      expect(note, contains('在这个项目里负责后端'));
      expect(note, contains('喜欢先写测试'));
      expect(note, contains('继续用 `write_file` 更新'));
    });

    test('超限 ⇒ 截断并明说（不许静默截）', () {
      final long = 'x' * 40000;
      final note = buildSoulNote(long);
      expect(note, contains('已截断'));
      expect(note.length, lessThan(long.length));
    });
  });

  group('MEMORY.md 人类可读视图', () {
    ScopedMemoryEntry entry(String text, {String id = 'e1'}) => ScopedMemoryEntry(
          id: id,
          scope: MemoryScope.workspace,
          kind: 'other',
          text: text,
          source: 'agent',
          createdAt: 0,
        );

    test('空记忆 ⇒ 明确写"暂无记忆"，不留空白文件', () {
      final md = buildMemoryMd(const [], now: DateTime.utc(2026, 11, 26));
      expect(md, startsWith('# MEMORY'));
      expect(md, contains('（暂无记忆）'));
      expect(md, contains('2026-11-26'));
    });

    test('多条记忆 ⇒ 一条一行，换行压平（Markdown 列表不被撑断）', () {
      final md = buildMemoryMd(
        [entry('用户偏好中文回复', id: 'a'), entry('第一行\n第二行', id: 'b')],
        now: DateTime.utc(2026, 11, 26),
      );
      expect(md, contains('- 用户偏好中文回复'));
      expect(md, contains('- 第一行 第二行'));
      expect(md, isNot(contains('- 第一行\n第二行')));
    });
  });

  group('autoExtract 接线（源码断言）', () {
    test('App 的 run 参数里 autoExtract 必须是 true', () {
      // 这条不是"测实现细节"：用户要的就是"记忆自动更新"，
      // 而 autoExtract 一旦被改回 false，整套记忆机制就静默失效、没有任何报错。
      // ignore: avoid_print
      final src = _readSource('lib/services/local_agent.dart');
      expect(
        src.contains('autoExtract: true'),
        isTrue,
        reason: 'autoExtract 被关掉 ⇒ 任务结束不会自动写记忆（用户要的功能消失）',
      );
    });
  });
}

String _readSource(String relativePath) {
  // 测试运行时 cwd = app/，直接读仓库内文件即可（避免引入 file 依赖）。
  // ignore: avoid_print
  final f = File(relativePath);
  if (!f.existsSync()) {
    fail('找不到 $relativePath（测试应从 app/ 目录运行）');
  }
  return f.readAsStringSync();
}
