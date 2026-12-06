// **「选择分支」面板：底部按钮不许被挤出可视区**（2026-12-02）
//
// 用户报：「选择分支的按钮溢出，需要滚动才可以点击按钮」。
//
// 面板结构 = 标题 + 搜索 + 分支列表 + 底部动作（新建分支 / 提交与推送）。
// 原来列表高度**写死 320**：矮屏（≤640dp）或系统字体放大时，底部两个按钮
// 被顶出屏幕 ⇒ 用户必须先把面板往上拖才点得到。
//
// 这里直接泵面板本体（`GitBranchSheet`），按 屏幕高度 × 字号 两维断言
// 两个按钮都落在可视区内。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/git_branch_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget host({
    required double width,
    required double height,
    required double textScale,
    double bottomInset = 24,
  }) {
    return HueScope(
      hue: Hue.forDark(false, 0xFFFF7A45),
      child: MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(width, height),
            padding: EdgeInsets.only(bottom: bottomInset),
            viewPadding: EdgeInsets.only(bottom: bottomInset),
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showGitBranchSheet(
                      ctx,
                      loader: () async => List.generate(
                          8, (i) => 'feature/a-really-long-branch-name-$i'),
                      current: 'main',
                      onAdvanced: () {},
                    );
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  for (final size in const [
    Size(393, 844),
    Size(360, 720),
    Size(360, 640),
    Size(320, 568),
  ]) {
    for (final scale in const [1.0, 1.4]) {
      testWidgets(
          '${size.width.toInt()}x${size.height.toInt()} / 字号 ${scale}x：showGitBranchSheet 底部按钮无需滚动即可点击',
          (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(host(
          width: size.width,
          height: size.height,
          textScale: scale,
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull,
            reason: '${size.width.toInt()}x${size.height.toInt()} / ${scale}x 下不应溢出');

        final create = find.text('新建分支');
        final advanced = find.text('提交与推送');
        expect(create, findsOneWidget);
        expect(advanced, findsOneWidget);

        for (final f in [create, advanced]) {
          final r = tester.getRect(f);
          expect(r.bottom, lessThanOrEqualTo(size.height),
              reason: '底部动作被挤出屏幕（用户说的"要滚动才能点"）');
          expect(r.top, greaterThanOrEqualTo(0));
        }

        // 真的无需滚动就点得到（hitTestable 确保未被 BwSheetShell 的滚动视口裁掉）
        expect(create.hitTestable(), findsOneWidget);
        expect(advanced.hitTestable(), findsOneWidget);

        await tester.tap(create);
        await tester.pumpAndSettle();
      });
    }
  }
}
