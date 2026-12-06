// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **文件预览与输出流链接**（2026-12-04 用户要求）：
//   · 发送出去的文件点开能看到内容；
//   · 输出流里的 `文件名` / 外链可直接点开预览 / 浏览器。
//
// 走真实 widget + mock `heracles/device`（不 mock 已删除的旧通道）。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:heracles/models/attachment.dart';
import 'package:heracles/models/message.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/file_preview.dart';
import 'package:heracles/widgets/message_row.dart';
import 'package:heracles/widgets/tool_call_card.dart';

Widget _wrap(Widget child) => MaterialApp(
      builder: (context, inner) =>
          HueScope(hue: Hue.lightHue, child: inner ?? const SizedBox.shrink()),
      home: Scaffold(body: child),
    );

Future<void> _settle(WidgetTester tester, {int times = 20}) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> files;

  void mockDevice() {
    files = <String, String>{'/w/a.txt': 'hello preview'};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('heracles/device'),
            (call) async {
      switch (call.method) {
        case 'fs.stat':
          final path = (call.arguments as Map)['path'] as String;
          final exists = files.containsKey(path) || path == '/w/blob.zip';
          return <String, Object?>{
            'ok': true,
            'exists': exists,
            'isDir': false,
            'size': path == '/w/blob.zip' ? 1536 : (files[path]?.length ?? 0),
            'mtimeMs': 0,
          };
        case 'fs.readText':
          final path = (call.arguments as Map)['path'] as String;
          final text = files[path];
          if (text == null) {
            return <String, Object?>{
              'ok': false,
              'error': '文件不存在：$path',
            };
          }
          return <String, Object?>{'ok': true, 'text': text, 'truncated': false};
        default:
          return <String, Object?>{'ok': false, 'error': '意外方法 ${call.method}'};
      }
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('heracles/device'), null);
    });
  }

  testWidgets('文件预览页：文本文件显示真实内容', (tester) async {
    mockDevice();
    await tester.pumpWidget(
      _wrap(const FilePreviewPage(path: '/w/a.txt', name: 'a.txt')),
    );
    await _settle(tester);

    final st = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(st.data, 'hello preview');
  });

  testWidgets('文件预览页：二进制只给大小，不假装能读', (tester) async {
    mockDevice();
    await tester.pumpWidget(
      _wrap(const FilePreviewPage(path: '/w/blob.zip', name: 'blob.zip')),
    );
    await _settle(tester);

    expect(find.textContaining('这个格式不能在 App 内预览'), findsOneWidget);
    expect(find.textContaining('1.5KB'), findsOneWidget);
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets('已发送的文件附件：点名片打开预览', (tester) async {
    mockDevice();
    await tester.pumpWidget(
      _wrap(
        MessageRow(
          message: const HUserMessage(
            id: 'u1',
            // 纯附件（无文字）也必须渲染 —— 否则图片/文件根本没机会被点开。
            text: '',
            attachments: [
              HAttachment(
                id: 'f1',
                name: 'a.txt',
                path: '/w/a.txt',
                kind: AttachmentKind.text,
              ),
            ],
          ),
        ),
      ),
    );
    await _settle(tester);

    await tester.tap(find.byKey(const Key('sent-file-f1')));
    await _settle(tester, times: 30);

    expect(find.byType(FilePreviewPage), findsOneWidget,
        reason: '点已发送的文件名片必须真的打开预览页');
    final st = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(st.data, 'hello preview');
  });

  testWidgets('工具行尾的「查看」入口打开文件预览', (tester) async {
    mockDevice();
    await tester.pumpWidget(
      _wrap(
        MessageRow(
          message: const HToolCall(
            id: 't1',
            tool: 'write_file',
            args: {'path': '/w/a.txt'},
            result: '已写入',
            status: ToolStatus.success,
          ),
        ),
      ),
    );
    await _settle(tester);

    expect(find.byKey(const Key('plain-tool-open')), findsOneWidget,
        reason: '文件类工具行必须有查看入口');
    await tester.tap(find.byKey(const Key('plain-tool-open')));
    await _settle(tester, times: 30);

    expect(find.byType(FilePreviewPage), findsOneWidget);
    final st = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(st.data, 'hello preview');
  });

  testWidgets('输出流的 `文件名` 可点开预览', (tester) async {
    mockDevice();
    await tester.pumpWidget(_wrap(const MarkdownLite(text: '`/w/a.txt`')));
    await _settle(tester);

    final rich = find.byType(RichText);
    expect(rich, findsOneWidget);
    // 文本从行首开始；点左侧 10dp 落在 `/w/a.txt` 上。
    await tester.tapAt(tester.getTopLeft(rich) + const Offset(10, 8));
    await _settle(tester, times: 30);

    expect(find.byType(FilePreviewPage), findsOneWidget);
    final st = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(st.data, 'hello preview');
  });

  testWidgets('输出流在可滚动列表里也能点开文件链接', (tester) async {
    mockDevice();
    await tester.pumpWidget(_wrap(
      ListView(children: const [MarkdownLite(text: '`/w/a.txt`')]),
    ));
    await _settle(tester);

    final rich = find.byType(RichText);
    await tester.tapAt(tester.getTopLeft(rich) + const Offset(10, 8));
    await _settle(tester, times: 30);

    expect(find.byType(FilePreviewPage), findsOneWidget);
  });

  testWidgets('输出流的外链交给系统浏览器（不是 App 内预览）', (tester) async {
    Uri? opened;
    externalLinkOpenerOverride = (uri) async {
      opened = uri;
      return true;
    };
    addTearDown(() => externalLinkOpenerOverride = null);

    await tester.pumpWidget(
      _wrap(const MarkdownLite(text: '看 https://example.com/x 这里')),
    );
    await _settle(tester);

    final rich = find.byType(RichText);
    // `看 ` 之后就是链接；x≈20 落在 https 上。
    await tester.tapAt(tester.getTopLeft(rich) + const Offset(35, 8));
    await _settle(tester);

    expect(opened, isNotNull, reason: '外链必须真的调用打开器');
    expect(opened.toString(), 'https://example.com/x');
    expect(find.byType(FilePreviewPage), findsNothing,
        reason: '外链不该被当成文件预览');
  });
}
