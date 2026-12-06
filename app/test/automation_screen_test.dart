// **自动化任务页的操作闭环**（2026-12-02）
//
// 用户报「自动化任务逻辑错误」。查下来的两个真问题：
//   ① 列表行是**只读**的：建完不能停用、不能删除（enabled 恒为 true）；
//   ② 到点在 App 前台时无人消费 pending（那条在 automation_wiring 里修）。
//
// 本文件锁住 ①：开关真的落库、删除真的落库、失败原因如实显示。

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/screens/automation_screen.dart';
import 'package:heracles/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget wrap(Widget child) => MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        builder: (context, inner) => HueScope(
          hue: Hue.forDark(false, 0xFFFF7A45),
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      );

  /// 内存版宿主：save 即"落盘"，load 返回最新那份。
  Future<void> pumpScreen(
    WidgetTester tester,
    List<Map<String, dynamic>> initial, {
    required List<String> savedJson,
  }) async {
    var current = List<Map<String, dynamic>>.from(initial);
    await tester.pumpWidget(wrap(AutomationScreen(
      load: () async => jsonEncode(current),
      save: (json) async {
        savedJson.add(json);
        final decoded = jsonDecode(json) as List;
        current = [for (final e in decoded) (e as Map).cast<String, dynamic>()];
        return true;
      },
    )));
    await tester.pumpAndSettle();
  }

  Map<String, dynamic> task({
    String id = 't1',
    bool enabled = true,
    Map<String, dynamic>? lastRun,
    String? lastError,
  }) =>
      {
        'id': id,
        'title': '每日汇报',
        'prompt': '汇总今天的提交',
        'intervalMinutes': 60,
        'enabled': enabled,
        'lastRun': ?lastRun,
        'lastError': ?lastError,
      };

  testWidgets('每行都有启用开关和删除入口（不再是只读 ListTile）', (tester) async {
    final saves = <String>[];
    await pumpScreen(tester, [task()], savedJson: saves);

    expect(find.byKey(const Key('automation-switch-t1')), findsOneWidget);
    expect(find.byKey(const Key('automation-delete-t1')), findsOneWidget);
  });

  testWidgets('拨开关到「停用」⇒ 真的落库（enabled:false）', (tester) async {
    final saves = <String>[];
    await pumpScreen(tester, [task()], savedJson: saves);

    await tester.tap(find.byKey(const Key('automation-switch-t1')));
    await tester.pumpAndSettle();

    expect(saves, isNotEmpty, reason: '停用必须写回宿主，否则下轮又排闹钟');
    final written = jsonDecode(saves.last) as List;
    expect((written.first as Map)['enabled'], isFalse);
  });

  testWidgets('删除 ⇒ 清单里不再有这条', (tester) async {
    final saves = <String>[];
    await pumpScreen(tester, [task(), task(id: 't2')], savedJson: saves);

    await tester.tap(find.byKey(const Key('automation-delete-t1')));
    await tester.pumpAndSettle();

    final written = jsonDecode(saves.last) as List;
    expect(written, hasLength(1));
    expect((written.first as Map)['id'], 't2');
  });

  testWidgets('上次失败 ⇒ 行里如实显示原因（不许假装成功）', (tester) async {
    final saves = <String>[];
    await pumpScreen(
      tester,
      [
        task(
          lastRun: {'ok': false, 'ts': 1764000000000},
          lastError: '没有可用的模型配置',
        ),
      ],
      savedJson: saves,
    );

    final sub = tester.widget<Text>(
        find.byKey(const Key('automation-sub-t1')));
    expect(sub.data, contains('失败'));
    expect(sub.data, contains('没有可用的模型配置'));
  });
}
