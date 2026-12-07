import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/message.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/theme/cupertino_kit.dart';
import 'package:heracles/widgets/tool_call_card.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: Scaffold(body: child),
      );

  testWidgets('view_image 工具调用展示眼睛图标与「查看了一张图像」', (tester) async {
    await tester.pumpWidget(
      wrap(
        Column(
          children: [
            ToolCallCard(
              call: HToolCall(
                id: 'tc-1',
                tool: 'view_image',
                args: const {'path': 'shots/home.png'},
                status: ToolStatus.success,
                result: '已加载图像',
              ),
            ),
            ToolGroupRow(
              tools: const ['view_image'],
              expanded: false,
              onToggle: () {},
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(AppIcons.eye), findsNWidgets(2));
    expect(find.text('查看了一张图像'), findsNWidgets(2));
  });

  testWidgets('MarkdownLite 内联渲染工作区图片而非纯文件名', (tester) async {
    final dir = Directory.systemTemp.createTempSync('heracles_md_img_');
    addTearDown(() => dir.deleteSync(recursive: true));

    // 1×1 透明 PNG
    const b64Png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
    final imgFile = File('${dir.path}/preview.png')
      ..writeAsBytesSync(base64Decode(b64Png));
    expect(imgFile.existsSync(), isTrue);

    await tester.pumpWidget(
      wrap(
        MarkdownImageScope(
          baseDir: dir.path,
          child: const MarkdownLite(
            text: '验收截图如下：\n![首页效果](preview.png)',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('验收截图如下：'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.textContaining('![首页效果]'), findsNothing);
  });
}
