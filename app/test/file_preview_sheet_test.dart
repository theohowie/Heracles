// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/file_preview_body.dart';
import 'package:heracles/widgets/h_ui/h_sheet.dart';

void main() {
  test('classifyPreviewFile 覆盖常见图片/HTML/Markdown/文档/代码格式', () {
    expect(classifyPreviewFile('a.jpg'), PreviewFileKind.image);
    expect(classifyPreviewFile('a.PNG'), PreviewFileKind.image);
    expect(classifyPreviewFile('index.html'), PreviewFileKind.html);
    expect(classifyPreviewFile('README.md'), PreviewFileKind.markdown);
    expect(classifyPreviewFile('report.pdf'), PreviewFileKind.pdf);
    expect(classifyPreviewFile('sheet.xlsx'), PreviewFileKind.spreadsheet);
    expect(classifyPreviewFile('macro.xlsm'), PreviewFileKind.spreadsheet);
    expect(classifyPreviewFile('data.csv'), PreviewFileKind.spreadsheet);
    expect(classifyPreviewFile('slides.pptx'), PreviewFileKind.slides);
    expect(classifyPreviewFile('doc.docx'), PreviewFileKind.document);
    expect(classifyPreviewFile('notes.txt'), PreviewFileKind.text);
    expect(classifyPreviewFile('main.dart'), PreviewFileKind.text);
    expect(classifyPreviewFile('app.apk'), PreviewFileKind.binary);
    expect(looksLikeBinaryGarbledText('hello world\n你好'), isFalse);
    expect(looksLikeBinaryGarbledText('abc\u0000def'), isTrue);
    expect(looksLikeBinaryGarbledText('\uFFFD\uFFFD\uFFFD\uFFFD'), isTrue);

    expect(supportsPreviewCodeToggle(PreviewFileKind.html), isTrue);
    expect(supportsPreviewCodeToggle(PreviewFileKind.markdown), isTrue);
    expect(supportsPreviewCodeToggle(PreviewFileKind.document), isFalse);
    expect(supportsPreviewCodeToggle(PreviewFileKind.image), isFalse);
    expect(supportsPreviewCodeToggle(PreviewFileKind.text), isFalse);
  });

  testWidgets('FilePreviewHeaderActions 仅 html/md 显示胶囊分段，所有文件均有全屏按钮',
      (tester) async {
    var showCode = false;
    var fullscreen = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => HSheet(
              title: 'README.md',
              onBack: () {},
              fullscreen: fullscreen,
              trailing: FilePreviewHeaderActions(
                showModeToggle: true,
                showCode: showCode,
                onToggleMode: (v) => setState(() => showCode = v),
                fullscreen: fullscreen,
                onToggleFullscreen: () =>
                    setState(() => fullscreen = !fullscreen),
              ),
              child: const SizedBox(height: 120, child: Text('preview-body')),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('file-preview-mode-toggle')), findsOneWidget);
    expect(find.byKey(const Key('file-preview-expand')), findsOneWidget);
    expect(find.byIcon(Icons.open_in_full_rounded), findsOneWidget);

    // 切换代码模式
    await tester.tap(find.text('代码'));
    await tester.pumpAndSettle();
    expect(showCode, isTrue);

    // 展开全屏：圆角消失，图标切换为还原
    await tester.tap(find.byKey(const Key('file-preview-expand')));
    await tester.pumpAndSettle();
    expect(fullscreen, isTrue);
    expect(find.byIcon(Icons.close_fullscreen_rounded), findsOneWidget);
    expect(find.text('README.md'), findsOneWidget);
    expect(find.byKey(const Key('file-preview-mode-toggle')), findsOneWidget);
    expect(find.byKey(const Key('h-sheet-back')), findsOneWidget);
    expect(find.byKey(const Key('h-sheet-close')), findsOneWidget);

    // 验证全屏容器圆角为 BorderRadius.zero
    final containers = tester
        .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
        .where((c) => c.decoration is BoxDecoration)
        .toList();
    final sheetBox = containers.firstWhere((c) {
      final d = c.decoration! as BoxDecoration;
      return d.borderRadius == BorderRadius.zero;
    });
    expect((sheetBox.decoration! as BoxDecoration).borderRadius,
        BorderRadius.zero);
  });

  testWidgets('非 html/md 文件隐藏胶囊分段，仅保留全屏按钮', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: HSheet(
            title: 'report.pdf',
            onBack: () {},
            trailing: FilePreviewHeaderActions(
              showModeToggle: false,
              showCode: false,
              onToggleMode: (_) {},
              fullscreen: false,
              onToggleFullscreen: () {},
            ),
            child: const SizedBox(height: 120),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('file-preview-mode-toggle')), findsNothing);
    expect(find.byKey(const Key('file-preview-expand')), findsOneWidget);
  });

  testWidgets('全屏抽屉在真实 showModalBottomSheet 移除 padding+viewPadding 后仍避让状态栏',
      (tester) async {
    tester.view.devicePixelRatio = 2.625;
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.viewPadding = const FakeViewPadding(top: 104, bottom: 53);
    tester.view.padding = const FakeViewPadding(top: 104, bottom: 53);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () {
                  showModalBottomSheet<void>(
                    context: ctx,
                    backgroundColor: Colors.transparent,
                    isScrollControlled: true,
                    enableDrag: false,
                    builder: (_) => HSheet(
                      title: 'index.html',
                      onBack: () {},
                      fullscreen: true,
                      trailing: FilePreviewHeaderActions(
                        showModeToggle: true,
                        showCode: false,
                        onToggleMode: (_) {},
                        fullscreen: true,
                        onToggleFullscreen: () {},
                      ),
                      child: const SizedBox(height: 120),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final statusBarDp = 104 / 2.625;
    final closeRect = tester.getRect(find.byKey(const Key('h-sheet-close')));
    final expandRect =
        tester.getRect(find.byKey(const Key('file-preview-expand')));
    final backRect = tester.getRect(find.byKey(const Key('h-sheet-back')));
    expect(closeRect.top, greaterThanOrEqualTo(statusBarDp));
    expect(expandRect.top, greaterThanOrEqualTo(statusBarDp));
    expect(backRect.top, greaterThanOrEqualTo(statusBarDp));
  });
}
