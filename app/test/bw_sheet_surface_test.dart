import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/widgets/bw_approval.dart';
import 'package:heracles/theme/app_theme.dart';

/// 回归钉（2026-10-27 真机 bug「上拉抽屉就字动」）：
///
/// 旧版抽屉的可见表面由 showModalBottomSheet 的 backgroundColor 画，
/// 不在 BwSheetShell 的 Transform 里 —— 拖拽时只有内容在动、白卡不动，
/// 标题飘出卡外。修复后表面（Container）进了 Transform：
/// 本测试拖住抽屉不放，断言**标题与表面的位移量相等**（一起动）。
void main() {
  testWidgets('抽屉**拖不动**：下拖不会移动、也不会被关掉（2026-11-27 新契约）',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildHeraclesTheme(dark: false),
      builder: (context, inner) => HueScope(
        hue: Hue.forDark(false, 0xFFFF7A45),
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: TextButton(
              onPressed: () => showBwRadioSheet<String>(
                ctx,
                title: '选择一档',
                options: const ['甲', '乙'],
                current: '甲',
                labelOf: (v) => v,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('选择一档'), findsOneWidget);

    final surfaceFinder = find
        .descendant(
          of: find.byType(BwSheetShell),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.decoration is BoxDecoration,
          ),
        )
        .first;
    final before = tester.getTopLeft(surfaceFinder);

    // 在抽屉上按下并**下拖 70px**
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('选择一档')),
    );
    for (var i = 0; i < 7; i++) {
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final during = tester.getTopLeft(surfaceFinder);

    // ★ 用户要求「不允许被拉高或者拉低」⇒ 下拖期间位置**完全不变**。
    expect(during.dy - before.dy, closeTo(0, 0.5),
        reason: '下拉不允许把抽屉拉低（高度与位置都不跟手）');

    await gesture.up();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // 松手后也不该被"下滑关闭"——抽屉仍在。
    expect(find.text('选择一档'), findsOneWidget,
        reason: '下滑不再关闭抽屉（关闭只走按钮/点遮罩）');
    expect(tester.takeException(), isNull);
  });

  // ★ 2026-11-27 用户裁定（覆盖旧的 66%/80% 停靠档）：
  //   「所有的上拉式抽屉都不允许被拉高或者拉低。然后里面的内容有多少，
  //     上拉式的抽屉高度就有多高。上拉式抽屉里面可以滚动内容。」
  //   ⇒ 旧断言「上拉后停靠在 66%」已作废，改为钉「高度=内容、拖不动」。
  testWidgets('抽屉高度=内容高度，且**拉不高**（上拉无效）', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildHeraclesTheme(dark: false),
      builder: (context, inner) => HueScope(
        hue: Hue.forDark(false, 0xFFFF7A45),
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: TextButton(
              onPressed: () => showBwRadioSheet<String>(
                ctx,
                title: '选择一档',
                options: const ['甲', '乙'],
                current: '甲',
                labelOf: (v) => v,
              ),
              child: const Text('open2'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open2'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final surfaceFinder = find
        .descendant(
          of: find.byType(BwSheetShell),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.decoration is BoxDecoration,
          ),
        )
        .first;
    final screenH = tester.view.physicalSize.height /
        tester.view.devicePixelRatio;
    final before = tester.getSize(surfaceFinder).height;
    expect(before, lessThan(screenH * 0.9),
        reason: '前提：矮抽屉的高度应是内容高度，而不是顶到上限');

    // 用力上拉 160px ⇒ 高度必须**纹丝不动**
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('选择一档')),
    );
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    final after = tester.getSize(surfaceFinder).height;
    expect(after, closeTo(before, 0.5),
        reason: '不允许把抽屉拉高 —— 松手后高度必须还是内容高度');

    final bottom = tester.getBottomLeft(surfaceFinder).dy;
    expect(bottom, closeTo(screenH, 1.5),
        reason: '表面底边贴屏幕底');
    expect(tester.takeException(), isNull);
  });

  testWidgets('内容超高 ⇒ 高度停在上限且**内部可滚动**', (tester) async {
    // 100 行内容远超一屏：高度应被限制在 maxHeightFactor，且内容能滚。
    await tester.pumpWidget(MaterialApp(
      theme: buildHeraclesTheme(dark: false),
      builder: (context, inner) => HueScope(
        hue: Hue.forDark(false, 0xFFFF7A45),
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: ctx,
                backgroundColor: Colors.transparent,
                isScrollControlled: true,
                shape: const RoundedRectangleBorder(),
                builder: (c) => BwSheetShell(
                  onDismissRequest: () => Navigator.of(c).pop(),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < 100; i++)
                        SizedBox(height: 40, child: Text('行 $i')),
                    ],
                  ),
                ),
              ),
              child: const Text('open3'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open3'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final screenH = tester.view.physicalSize.height /
        tester.view.devicePixelRatio;
    final surfaceFinder = find
        .descendant(
          of: find.byType(BwSheetShell),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.decoration is BoxDecoration,
          ),
        )
        .first;
    final hgt = tester.getSize(surfaceFinder).height;
    expect(hgt, closeTo(screenH * BwSheetShell.defaultMaxHeightFactor, 8),
        reason: '内容超高时高度停在上限（不再往上无限长）');

    // 内部滚动：滚一下内容必须真的移动（SingleChildScrollView 会构建全部
    // 子项，所以不能靠"某行找不到"来判断在视口外）。
    final firstRowBefore = tester.getTopLeft(find.text('行 0')).dy;
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -300));
    await tester.pump();
    final firstRowAfter = tester.getTopLeft(find.text('行 0')).dy;
    expect(firstRowAfter, lessThan(firstRowBefore - 100),
        reason: '抽屉内部必须可滚动（内容往上走）');
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // ★ 2026-11-27 用户追问：「有时候 3 个、有时候 5 个、还有时候 25 个。
  //   你可以保证不管多少个模型都可以放好吗？25 个也不会让抽屉非常高？」
  //   ⇒ 三种数量都钉住：少量=内容高度；25 个=封顶在 72% 且内部滚动。
  for (final count in [3, 5, 25]) {
    testWidgets('模型列表 $count 个：高度不超高（${count > 8 ? "封顶+滚动" : "贴合内容"}）',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        builder: (context, inner) => HueScope(
          hue: Hue.forDark(false, 0xFFFF7A45),
          child: inner ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: ctx,
                  backgroundColor: Colors.transparent,
                  isScrollControlled: true,
                  enableDrag: false,
                  shape: const RoundedRectangleBorder(),
                  builder: (c) => BwSheetShell(
                    onDismissRequest: () => Navigator.of(c).pop(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('0.15 的模型'),
                        ),
                        for (var i = 0; i < count; i++)
                          SizedBox(height: 56, child: Text('模型 $i')),
                      ],
                    ),
                  ),
                ),
                child: const Text('openModels'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('openModels'));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      final screenH =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      final surfaceFinder = find
          .descendant(
            of: find.byType(BwSheetShell),
            matching: find.byWidgetPredicate(
              (w) => w is Container && w.decoration is BoxDecoration,
            ),
          )
          .first;
      final hgt = tester.getSize(surfaceFinder).height;
      final cap = screenH * BwSheetShell.defaultMaxHeightFactor;

      // 硬约束：任何数量都不许超过 72% 屏高（"不会非常高"）
      expect(hgt, lessThanOrEqualTo(cap + 1),
          reason: '$count 个模型时抽屉高度不许超过屏高 72%');
      if (count > 8) {
        // 大列表：正好封顶，且内部可滚
        expect(hgt, closeTo(cap, 8), reason: '$count 个模型应封顶在 72%');
        final firstBefore = tester.getTopLeft(find.text('模型 0')).dy;
        await tester.drag(
            find.byType(SingleChildScrollView), const Offset(0, -200));
        await tester.pump();
        expect(tester.getTopLeft(find.text('模型 0')).dy,
            lessThan(firstBefore - 100),
            reason: '超出上限的部分必须能在抽屉内部滚动');
      } else {
        // 小列表：贴合内容（明显低于上限）
        expect(hgt, lessThan(cap - 20),
            reason: '$count 个模型时应贴合内容，不该被撑到上限');
      }
      expect(tester.takeException(), isNull);
    });
  }
}
