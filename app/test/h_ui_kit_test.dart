// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 统一父组件库 `lib/widgets/h_ui/h_ui.dart` 回归测试：
// 覆盖全部 13 类父组件（Toast / 上拉抽屉 / 多段式滑轨选项 / 开关 / 滑轨 /
// 回弹式按钮与并排等宽行 / 图标按钮 / 下拉框 / 日期选择器 / 时间选择器 /
// 复选列表框 / 单选列表框 / 灵动岛展开动画 / 输入框）。

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:heracles/models/settings.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/theme/cupertino_kit.dart';
import 'package:heracles/widgets/chat_plus_sheet.dart';
import 'package:heracles/widgets/h_ui/h_ui.dart';

void main() {
  Widget wrap(Widget child, {Hue hue = Hue.darkHue}) => MaterialApp(
        theme: buildHeraclesTheme(dark: hue.dark),
        builder: (context, inner) => HueScope(
          hue: hue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: Scaffold(body: child),
      );

  testWidgets('HButtonRow 强制两个按钮并排且等宽', (tester) async {
    var leftTapped = false;
    var rightTapped = false;
    await tester.pumpWidget(wrap(Padding(
      padding: const EdgeInsets.all(16),
      child: HButtonRow(
        children: [
          HButton(
            key: const Key('btn-left'),
            label: '取消',
            variant: HButtonVariant.secondary,
            onPressed: () => leftTapped = true,
          ),
          HButton(
            key: const Key('btn-right'),
            label: '确定保存',
            variant: HButtonVariant.primary,
            onPressed: () => rightTapped = true,
          ),
        ],
      ),
    )));

    final leftRect = tester.getRect(find.byKey(const Key('btn-left')));
    final rightRect = tester.getRect(find.byKey(const Key('btn-right')));
    expect(leftRect.top, closeTo(rightRect.top, 0.5), reason: '必须并排');
    expect(leftRect.width, closeTo(rightRect.width, 0.5), reason: '宽度必须一致');
    expect(rightRect.left, greaterThan(leftRect.right));

    await tester.tap(find.byKey(const Key('btn-left')));
    await tester.tap(find.byKey(const Key('btn-right')));
    await tester.pumpAndSettle();
    expect(leftTapped, isTrue);
    expect(rightTapped, isTrue);
  });

  testWidgets('HIconButton 支持图标点击与忙态禁用', (tester) async {
    var count = 0;
    await tester.pumpWidget(wrap(Center(
      child: HIconButton(
        key: const Key('add-icon'),
        icon: AppIcons.add,
        onPressed: () => count++,
      ),
    )));

    await tester.tap(find.byKey(const Key('add-icon')));
    await tester.pumpAndSettle();
    expect(count, 1);

    await tester.pumpWidget(wrap(Center(
      child: HIconButton(
        key: const Key('add-icon'),
        icon: AppIcons.add,
        busy: true,
        onPressed: () => count++,
      ),
    )));
    await tester.tap(find.byKey(const Key('add-icon')));
    await tester.pump();
    expect(count, 1, reason: 'busy 状态不响应点击');
  });

  testWidgets('HSheet 统一规格：圆角 24-24-0-0、左右边距 24、36×4 圆角 2 顶距 8 抓手、32×32 关闭',
      (tester) async {
    await tester.pumpWidget(wrap(
      const HSheet(
        title: '测试抽屉',
        child: Text('内容'),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(HSheetHandle), findsOneWidget);
    expect(HSheetHandle.width, 36);
    expect(HSheetHandle.height, 4);
    expect(HSheetHandle.radius, 2);
    expect(HSheetHandle.topPadding, 8);
    expect(HSheet.topRadius, 24);
    expect(HSheet.horizontalPadding, 24);
    expect(HSheet.enterDuration, const Duration(milliseconds: 300));

    final closeFinder = find.byKey(const Key('h-sheet-close'));
    expect(closeFinder, findsOneWidget);
    final closeRect = tester.getRect(closeFinder);
    expect(closeRect.width, 32);
    expect(closeRect.height, 32);

    final handleBar = find.descendant(
      of: find.byType(HSheetHandle),
      matching: find.byType(Container),
    );
    expect(handleBar, findsOneWidget);
    final barSize = tester.getSize(handleBar);
    expect(barSize.width, 36);
    expect(barSize.height, 4);
    final barRect = tester.getRect(handleBar);
    final sheetRect = tester.getRect(find.byType(HSheet));
    expect(barRect.top - sheetRect.top, closeTo(8, 0.5));
    final barDeco =
        tester.widget<Container>(handleBar).decoration as BoxDecoration;
    expect(barDeco.borderRadius, BorderRadius.circular(2));

    // 标题行与 32×32 关闭按钮同一行，且左/顶/右/顶四边距全为 24，标题字号统一 kTitleSize
    final titleFinder = find.text('测试抽屉');
    final titleRect = tester.getRect(titleFinder);
    final titleStyle = tester.widget<Text>(titleFinder).style!;
    expect(titleStyle.fontSize, kTitleSize);
    expect(titleRect.left - sheetRect.left, closeTo(24, 0.5));
    expect(sheetRect.right - closeRect.right, closeTo(24, 0.5));
    expect(closeRect.top - sheetRect.top, closeTo(24, 0.5));
    expect(titleRect.center.dy, closeTo(closeRect.center.dy, 1.0));
  });

  testWidgets('showHSheet 三种关闭方式均可用：点关闭按钮 / 按住抓手下滑 / 点蒙层',
      (tester) async {
    await tester.pumpWidget(wrap(Builder(
      builder: (ctx) => Center(
        child: HButton(
          label: '打开抽屉',
          onPressed: () => showHSheet<void>(
            ctx,
            title: '统一样式抽屉',
            builder: (_) => const Text('抽屉正文'),
          ),
        ),
      ),
    )));

    // 1. 点击右上角 32×32 关闭按钮
    await tester.tap(find.text('打开抽屉'));
    await tester.pumpAndSettle();
    expect(find.text('抽屉正文'), findsOneWidget);
    await tester.tap(find.byKey(const Key('h-sheet-close')));
    await tester.pumpAndSettle();
    expect(find.text('抽屉正文'), findsNothing);

    // 2. 按住顶部拖拽手柄向下滑关闭
    await tester.tap(find.text('打开抽屉'));
    await tester.pumpAndSettle();
    expect(find.text('抽屉正文'), findsOneWidget);
    await tester.drag(
      find.byKey(const Key('h-sheet-drag-zone')),
      const Offset(0, 140),
    );
    await tester.pumpAndSettle();
    expect(find.text('抽屉正文'), findsNothing);

    // 3. 点击蒙层关闭
    await tester.tap(find.text('打开抽屉'));
    await tester.pumpAndSettle();
    expect(find.text('抽屉正文'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('抽屉正文'), findsNothing);
  });

  testWidgets('ChatPlusSheet 三个圆角正方形 + 4 个功能行 + 二级抽屉 <- 返回与直接关闭',
      (tester) async {
    tester.view.physicalSize = const Size(411, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var perm = PermissionMode.manual;
    await tester.pumpWidget(wrap(Builder(
      builder: (ctx) => Center(
        child: HButton(
          label: '打开加号',
          onPressed: () => showChatPlusSheet(
            ctx,
            workspacePath: '/tmp/demo',
            workspaceName: 'demo',
            permission: perm,
            onPermissionChanged: (m) async => perm = m,
          ),
        ),
      ),
    )));

    await tester.tap(find.text('打开加号'));
    await tester.pumpAndSettle();

    // 1. 三个圆角正方形排成一行且为 1:1 正方形（相机 / 相册 / 文件）
    Rect tileBox(String key) => tester.getRect(find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(Material),
        ));
    final camRect = tileBox('plus-tile-camera');
    final albumRect = tileBox('plus-tile-album');
    final fileRect = tileBox('plus-tile-file');
    expect(camRect.width, closeTo(camRect.height, 1.0));
    expect(albumRect.width, closeTo(albumRect.height, 1.0));
    expect(fileRect.width, closeTo(fileRect.height, 1.0));
    expect(camRect.top, closeTo(albumRect.top, 0.5));
    expect(albumRect.top, closeTo(fileRect.top, 0.5));
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('照片'), findsNothing);

    // 文件卡片用文件图标而非文件夹图标；相册用线性图标；MCP 用链接图标
    expect(
      find.descendant(
        of: find.byKey(const Key('plus-tile-file')),
        matching: find.byIcon(AppIcons.file),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('plus-tile-album')),
        matching: find.byIcon(Icons.photo_library_outlined),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('plus-row-mcp')),
        matching: find.byIcon(CupertinoIcons.link),
      ),
      findsOneWidget,
    );

    // 2. 下方 4 个功能行全部出现
    expect(find.text('当前项目的文件'), findsOneWidget);
    expect(find.text('技能'), findsOneWidget);
    expect(find.text('MCP服务商'), findsOneWidget);
    expect(find.text('手机操控'), findsOneWidget);

    // 3. 进「技能」二级抽屉：有搜索框、无开关、点 <- 返回一级
    await tester.tap(find.byKey(const Key('plus-row-skills')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plus-search-skills')), findsOneWidget);
    expect(find.byType(HSwitch), findsNothing);
    await tester.tap(find.byKey(const Key('h-sheet-back')));
    await tester.pumpAndSettle();
    expect(find.text('添加附件'), findsOneWidget);

    // 4. 点「手机操控」进入二级抽屉（显示确认方式 + 左侧 <- 返回）
    await tester.tap(find.byKey(const Key('plus-row-phone')));
    await tester.pumpAndSettle();
    expect(find.text('确认方式'), findsOneWidget);
    expect(find.byKey(const Key('h-sheet-back')), findsOneWidget);

    // 点 <- 返回一级抽屉
    await tester.tap(find.byKey(const Key('h-sheet-back')));
    await tester.pumpAndSettle();
    expect(find.text('添加附件'), findsOneWidget);
    expect(find.byKey(const Key('h-sheet-back')), findsNothing);

    // 4. 再次进入二级抽屉，点蒙层直接关闭整个抽屉
    await tester.tap(find.byKey(const Key('plus-row-phone')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('确认方式'), findsNothing);
    expect(find.text('添加附件'), findsNothing);
  });

  testWidgets('HToast 渲染毛玻璃单行胶囊并可点击弹出关闭', (tester) async {
    await tester.pumpWidget(wrap(Builder(
      builder: (ctx) => Center(
        child: HButton(
          label: '弹提示',
          onPressed: () => showHToast(ctx, '已保存', kind: HToastKind.success),
        ),
      ),
    )));

    await tester.tap(find.text('弹提示'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('已保存'), findsOneWidget);

    await tester.tap(find.text('已保存'));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsNothing);
  });

  testWidgets('HSegmentedControl 切换档位并忽略禁用档', (tester) async {
    var current = 'a';
    await tester.pumpWidget(wrap(StatefulBuilder(
      builder: (ctx, setState) => Padding(
        padding: const EdgeInsets.all(16),
        child: HSegmentedControl<String>(
          value: current,
          options: const ['a', 'b', 'c'],
          disabled: const {'c'},
          labelOf: (v) => v.toUpperCase(),
          onChanged: (v) => setState(() => current = v),
        ),
      ),
    )));

    await tester.tap(find.text('B'));
    await tester.pumpAndSettle();
    expect(current, 'b');

    await tester.tap(find.text('C'));
    await tester.pumpAndSettle();
    expect(current, 'b', reason: '禁用档不响应点击');
  });

  testWidgets('HSwitch 点击翻转状态', (tester) async {
    var on = false;
    await tester.pumpWidget(wrap(StatefulBuilder(
      builder: (ctx, setState) => Center(
        child: HSwitch(
          value: on,
          onChanged: (v) => setState(() => on = v),
        ),
      ),
    )));

    await tester.tap(find.byType(HSwitch));
    await tester.pumpAndSettle();
    expect(on, isTrue);
  });

  testWidgets('HSlider 拖动与点击更新数值', (tester) async {
    var val = 14.0;
    await tester.pumpWidget(wrap(StatefulBuilder(
      builder: (ctx, setState) => Padding(
        padding: const EdgeInsets.all(24),
        child: HSlider(
          label: '字号',
          valueText: '${val.round()}',
          value: val,
          min: 12,
          max: 20,
          divisions: 8,
          onChanged: (v) => setState(() => val = v),
        ),
      ),
    )));

    expect(find.text('字号'), findsOneWidget);
    expect(find.text('14'), findsOneWidget);
    final rect = tester.getRect(find.byType(HSlider));
    await tester.tapAt(Offset(rect.right - 2, rect.bottom - 18));
    await tester.pumpAndSettle();
    expect(val, closeTo(20.0, 0.5));
  });

  testWidgets('HRadioList 与 HCheckList 正确选择与反选', (tester) async {
    var radio = 'r1';
    var checks = <String>{'c1'};
    await tester.pumpWidget(wrap(StatefulBuilder(
      builder: (ctx, setState) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          HRadioList<String>(
            options: const ['r1', 'r2'],
            value: radio,
            labelOf: (v) => '单选 $v',
            onChanged: (v) => setState(() => radio = v),
          ),
          const SizedBox(height: 16),
          HCheckList<String>(
            options: const ['c1', 'c2'],
            selectedValues: checks,
            labelOf: (v) => '复选 $v',
            onChanged: (v) => setState(() => checks = v),
          ),
        ],
      ),
    )));

    await tester.tap(find.text('单选 r2'));
    await tester.pumpAndSettle();
    expect(radio, 'r2');

    await tester.tap(find.text('复选 c2'));
    await tester.pumpAndSettle();
    expect(checks, {'c1', 'c2'});

    await tester.tap(find.text('复选 c1'));
    await tester.pumpAndSettle();
    expect(checks, {'c2'});
  });

  testWidgets('HDropdown 弹出单选抽屉并回填选中项', (tester) async {
    String? picked;
    await tester.pumpWidget(wrap(StatefulBuilder(
      builder: (ctx, setState) => Padding(
        padding: const EdgeInsets.all(16),
        child: HDropdown<String>(
          label: '协议',
          hint: '请选择协议',
          options: const ['OpenAI', 'Anthropic'],
          value: picked,
          labelOf: (v) => v,
          onChanged: (v) => setState(() => picked = v),
        ),
      ),
    )));

    await tester.tap(find.text('请选择协议'));
    await tester.pumpAndSettle();
    expect(find.byType(HSheetHandle), findsOneWidget);

    await tester.tap(find.text('Anthropic'));
    await tester.pumpAndSettle();
    expect(picked, 'Anthropic');
    expect(find.text('Anthropic'), findsOneWidget);
  });

  testWidgets('showHDatePicker 与 showHTimePicker 正常选值返回', (tester) async {
    DateTime? pickedDate;
    TimeOfDay? pickedTime;
    await tester.pumpWidget(wrap(Builder(
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: HButtonRow(
          children: [
            HButton(
              label: '选日期',
              onPressed: () async {
                pickedDate = await showHDatePicker(
                  ctx,
                  initialDate: DateTime(2026, 12, 6),
                );
              },
            ),
            HButton(
              label: '选时间',
              onPressed: () async {
                pickedTime = await showHTimePicker(
                  ctx,
                  initialTime: const TimeOfDay(hour: 9, minute: 30),
                );
              },
            ),
          ],
        ),
      ),
    )));

    // 日期选择
    await tester.tap(find.text('选日期'));
    await tester.pumpAndSettle();
    expect(find.byType(HSheetHandle), findsOneWidget);
    await tester.tap(find.byKey(const Key('h-date-day-15')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(pickedDate, DateTime(2026, 12, 15));

    // 时间选择
    await tester.tap(find.text('选时间'));
    await tester.pumpAndSettle();
    expect(find.byType(HSheetHandle), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(pickedTime, const TimeOfDay(hour: 9, minute: 30));
  });

  testWidgets('HIslandShell 展开/收起流体动画不崩且尺寸合法', (tester) async {
    var collapsed = true;
    await tester.pumpWidget(wrap(StatefulBuilder(
      builder: (ctx, setState) => Center(
        child: HIslandShell(
          collapsed: collapsed,
          onTap: () => setState(() => collapsed = !collapsed),
          child: Text(
            collapsed ? '1/3' : '步骤一\n步骤二\n步骤三',
            style: const TextStyle(fontSize: kBodySize, color: Colors.black),
          ),
        ),
      ),
    )));

    final small = tester.getSize(find.byType(HIslandShell));
    await tester.tap(find.byType(HIslandShell));
    await tester.pumpAndSettle();
    final expanded = tester.getSize(find.byType(HIslandShell));
    expect(expanded.height, greaterThan(small.height));

    await tester.tap(find.byType(HIslandShell));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('HTextField 支持校验错误与一键清空', (tester) async {
    final ctrl = TextEditingController(text: 'hello');
    addTearDown(ctrl.dispose);
    var changed = 'hello';
    await tester.pumpWidget(wrap(Padding(
      padding: const EdgeInsets.all(16),
      child: HTextField(
        controller: ctrl,
        label: '名称',
        hint: '请输入名称',
        errorText: '格式不正确',
        showClearButton: true,
        onChanged: (v) => changed = v,
      ),
    )));

    expect(find.text('名称'), findsOneWidget);
    expect(find.text('格式不正确'), findsOneWidget);
    await tester.tap(find.byIcon(AppIcons.close));
    await tester.pump();
    expect(ctrl.text, isEmpty);
    expect(changed, isEmpty);
  });
}
