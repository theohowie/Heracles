// **底部信息条不许溢出**（2026-12-02）
//
// 用户报：「选择分支的按钮溢出，需要滚动才可以点击按钮」。
//
// 底部三段是「工作区 / GitHub / 分支」+ 各自右侧箭头；长仓库名、长分支名，
// 或者**系统字体放大**时，第三段会被挤出屏幕（箭头与点击区被裁掉 ⇒
// 点不到，只能横着挪）。这里按 宽度 × 字号 两维锁住布局。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/input_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget wrap(Widget child, {double textScale = 1.0}) => MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        builder: (context, inner) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(textScale)),
            child: HueScope(
              hue: Hue.forDark(false, 0xFFFF7A45),
              child: inner ?? const SizedBox.shrink(),
            ),
          );
        },
        home: Scaffold(
          body: Align(alignment: Alignment.bottomCenter, child: child),
        ),
      );

  for (final width in [393.0, 360.0, 320.0]) {
    for (final scale in [1.0, 1.3, 1.5]) {
      testWidgets(
          '★ ${width.toInt()}dp / 字号 ${scale}x + 超长仓库名/分支名 → 底部条不溢出、分支项可点',
          (tester) async {
        tester.view.physicalSize = Size(width, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var gitTapped = 0;
        await tester.pumpWidget(wrap(
          InputBar(
            onSend: (_) {},
            reasoningLevel: ReasoningLevel.high,
            permission: PermissionMode.fullAccess,
            providerLabel: 'deepseek-v4.1-flash',
            workspaceLabel: '默认工作区',
            githubAccount: 'theohowie',
            githubRepoName: 'a-very-long-repository-name-for-testing',
            gitBranch: 'feature/some-really-long-branch-name',
            onGitTap: () => gitTapped++,
          ),
          textScale: scale,
        ));
        await tester.pump();

        expect(tester.takeException(), isNull,
            reason: '${width.toInt()}dp / ${scale}x 下底部条不应溢出');

        // 分支项的文字必须在屏幕内（旧的溢出会把右段挤出去）
        final branchText = find.text('feature/some-really-long-branch-name');
        expect(branchText, findsOneWidget);
        final rect = tester.getRect(branchText);
        expect(rect.right, lessThanOrEqualTo(width + 0.5),
            reason: '分支文字不能被挤出屏幕');

        // 而且**点得到**（溢出时点击区会被裁掉）
        await tester.tap(branchText);
        await tester.pump();
        expect(gitTapped, 1, reason: '分支项必须可点击');
      });
    }
  }
}
