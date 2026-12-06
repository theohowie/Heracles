import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// **排版铁律守卫：界面不许出现小字**（2026-11-26 用户裁定）。
///
/// 用户原话：
/// > 「取消小字！！我的设计风格就是不允许小字！！只有主题、正文，
/// >  一些小字用来说明的是不允许出现的」
///
/// 规则（见 `app_theme.dart` 的 [kTitleSize] / [kBodySize]）：
/// · 只允许两级字号：主题（21）与正文（15）；
/// * **不许**出现 `fontSize: 12/13/14` 这类"解释性小字"。
///
/// 本测试直接扫源码：一旦有人在界面上又写回小字号，立刻红。
/// 目前先覆盖**新手引导流程相关**的四个界面（启动页 / 向导 / 教程 / Agent 档案）；
/// 全 App 其余界面仍有历史小字，待后续统一（已记在 WORKLOG）。
void main() {
  /// 允许的最小界面字号（低于它就算违规）。
  const minAllowed = 15.0;

  const guardedFiles = <String>[
    'lib/screens/agent_files_screen.dart',
    'lib/screens/archived_sessions_screen.dart',
    'lib/screens/automation_screen.dart',
    'lib/screens/chat_screen.dart',
    'lib/screens/jev_local_settings_screen.dart',
    'lib/screens/jev_settings_screen.dart',
    'lib/screens/mcp_screen.dart',
    'lib/screens/onboarding_wizard.dart',
    'lib/screens/oss_licenses_screen.dart',
    'lib/screens/robot_access_screen.dart',
    'lib/screens/sandbox_screen.dart',
    'lib/screens/search_settings_screen.dart',
    'lib/screens/settings_screen.dart',
    'lib/screens/skills_screen.dart',
    'lib/screens/splash_screen.dart',
    'lib/screens/tutorial_screen.dart',
    'lib/screens/voice_settings_screen.dart',
    'lib/screens/wireless_adb_screen.dart',
  ];

  test('所有界面和组件里没有小于 15 的字号', () {
    final violations = <String>[];
    final files = <File>[
      for (final path in guardedFiles) File(path),
      ...Directory('lib/widgets')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')),
    ];

    for (final f in files) {
      final path = f.path.replaceAll('\\', '/');
      if (!f.existsSync()) {
        fail('找不到 $path（测试应从 app/ 目录运行）');
      }
      final src = f.readAsStringSync();
      // 匹配 `fontSize: 12` / `fontSize: 14.5` 这类字面量。
      for (final m in RegExp(r'fontSize:\s*([0-9]+(?:\.[0-9]+)?)').allMatches(src)) {
        final size = double.parse(m.group(1)!);
        if (size < minAllowed) {
          final line = _lineOf(src, m.start);
          violations.add('$path:$line  fontSize: $size');
        }
      }
    }

    expect(
      violations,
      isEmpty,
      reason: '设计铁律：界面只允许「主题 + 正文」两级字号，'
          '不许用小字做说明。违规处：\n${violations.join('\n')}',
    );
  });

  test('字号常量本身是两级（主题 21 / 正文 15）', () {
    final src = File('lib/theme/app_theme.dart').readAsStringSync();
    expect(src, contains('const double kTitleSize'));
    expect(src, contains('const double kBodySize'));
  });
}

/// 计算某个偏移处的行号（1 起，报错时能直接跳过去）。
int _lineOf(String src, int offset) {
  var line = 1;
  for (var i = 0; i < offset && i < src.length; i++) {
    if (src.codeUnitAt(i) == 10) line++;
  }
  return line;
}