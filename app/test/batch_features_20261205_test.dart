import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/screens/settings_screen.dart';
import 'package:heracles/screens/voice_settings_screen.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/services/voice_cloud_asr.dart';
import 'package:heracles/services/voice_stream.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/theme/cupertino_kit.dart';
import 'package:heracles/widgets/file_preview.dart';
import 'package:heracles/widgets/input_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secure_storage_mock.dart';

class _FakeAsrWs implements AsrWebSocket {
  final _in = StreamController<dynamic>.broadcast();
  final List<dynamic> sent = [];
  bool closed = false;

  @override
  Stream<dynamic> get stream => _in.stream;

  @override
  void add(dynamic data) => sent.add(data);

  void push(dynamic data) => _in.add(data);

  @override
  Future<void> close() async {
    closed = true;
    await _in.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    installSecureStorageMock();
  });

  tearDown(() {
    cloudWebSocketConnectorForTest = null;
  });

  testWidgets('1) 收起键盘状态下点击发送不呼出键盘', (tester) async {
    String? sent;
    await tester.pumpWidget(
      HueScope(
        hue: Hue.forDark(false, 0xFFFF7A45),
        child: MaterialApp(
          theme: buildHeraclesTheme(dark: false),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: InputBar(
                onSend: (t) => sent = t,
                reasoningLevel: ReasoningLevel.max,
                permission: PermissionMode.fullAccess,
                providerLabel: 'model',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.enterText(find.byType(EditableText), '你好世界');
    await tester.pump();
    // 模拟用户收起键盘（输入框失焦）
    final editableBefore =
        tester.widget<EditableText>(find.byType(EditableText));
    editableBefore.focusNode.unfocus();
    await tester.pump();
    expect(editableBefore.focusNode.hasFocus, isFalse);

    await tester.tap(find.byIcon(AppIcons.send));
    await tester.pump();

    expect(sent, '你好世界');
    // 发送后键盘仍保持收起，没有被主动呼出
    expect(editableBefore.focusNode.hasFocus, isFalse);

    // 呼出键盘状态下点击发送，同样自动收起键盘
    editableBefore.focusNode.requestFocus();
    await tester.pump();
    expect(editableBefore.focusNode.hasFocus, isTrue);
    await tester.enterText(find.byType(EditableText), '第二条');
    await tester.pump();
    await tester.tap(find.byIcon(AppIcons.send));
    await tester.pump();
    expect(sent, '第二条');
    expect(editableBefore.focusNode.hasFocus, isFalse);
  });

  testWidgets('2) 点击 HTML 文件默认预览，点代码按钮可切换查看源码', (tester) async {
    const channel = MethodChannel('heracles/device');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'fs.stat') {
        return <String, Object?>{'ok': true, 'exists': true, 'size': 42};
      }
      if (call.method == 'fs.readText') {
        return <String, Object?>{
          'ok': true,
          'text': '<h1>Hello Heracles</h1><p>Preview Body</p>',
        };
      }
      return <String, Object?>{'ok': true};
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      HueScope(
        hue: Hue.forDark(false, 0xFFFF7A45),
        child: MaterialApp(
          theme: buildHeraclesTheme(dark: false),
          home: const FilePreviewPage(
            path: '/ws/index.html',
            name: 'index.html',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 默认处于预览模式
    expect(find.byKey(const Key('html-preview-fallback')), findsOneWidget);
    expect(find.textContaining('Hello Heracles'), findsOneWidget);
    expect(find.text('代码'), findsOneWidget);

    // 切换到查看代码
    await tester.tap(find.byKey(const Key('html-toggle-source')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('html-preview-fallback')), findsNothing);
    expect(find.textContaining('<h1>Hello Heracles</h1>'), findsOneWidget);
    expect(find.text('预览'), findsOneWidget);

    // 切回预览
    await tester.tap(find.byKey(const Key('html-toggle-source')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('html-preview-fallback')), findsOneWidget);
  });

  test('3a) 千问流式语音解码器：run-task / PCM / result-generated / finish-task',
      () async {
    late _FakeAsrWs ws;
    cloudWebSocketConnectorForTest = (url, headers) async {
      expect(url, kDefaultQwenAsrEndpoint);
      expect(headers['Authorization'], 'bearer sk-qwen-test');
      ws = _FakeAsrWs();
      return ws;
    };

    final dec = QwenStreamDecoder(const VoiceAsrProviderConfig(
      kind: VoiceAsrProviderKind.qwen,
      qwenApiKey: 'sk-qwen-test',
    ));
    final updates = <VoiceDecodeUpdate>[];
    final sub = dec.updates.listen(updates.add);

    final startFuture = dec.start();
    await Future<void>.delayed(Duration.zero);
    ws.push(jsonEncode({
      'header': {'event': 'task-started'},
    }));
    await startFuture;
    dec.accept(Uint8List.fromList([1, 2, 3, 4]));
    ws.push(jsonEncode({
      'header': {'event': 'result-generated'},
      'payload': {
        'output': {
          'sentence': {'text': '你好', 'sentence_end': true}
        }
      },
    }));
    ws.push(jsonEncode({
      'header': {'event': 'result-generated'},
      'payload': {
        'output': {
          'sentence': {'text': '世界', 'sentence_end': false}
        }
      },
    }));
    dec.finish();
    ws.push(jsonEncode({
      'header': {'event': 'task-finished'},
    }));
    await Future<void>.delayed(Duration.zero);

    expect(updates.last.done, isTrue);
    expect(updates.last.text, '你好世界');
    expect(ws.sent.whereType<Uint8List>(), isNotEmpty);

    await sub.cancel();
    await dec.dispose();
  });

  test('3b) 豆包流式语音解码器：二进制握手与 gzip 音频帧', () async {
    late _FakeAsrWs ws;
    cloudWebSocketConnectorForTest = (url, headers) async {
      expect(url, kDefaultDoubaoAsrEndpoint);
      expect(headers['X-Api-App-Key'], 'app-123');
      expect(headers['X-Api-Access-Key'], 'tok-456');
      ws = _FakeAsrWs();
      return ws;
    };

    final dec = DoubaoStreamDecoder(const VoiceAsrProviderConfig(
      kind: VoiceAsrProviderKind.doubao,
      doubaoAppId: 'app-123',
      doubaoAccessToken: 'tok-456',
    ));
    await dec.start();
    dec.accept(Uint8List.fromList([10, 20, 30, 40]));
    dec.finish();

    // 首包 full client request + 音频包 + 尾包 = 3 个二进制帧
    expect(ws.sent, hasLength(3));
    final first = ws.sent.first as Uint8List;
    expect(first[0], 0x11);
    expect((first[1] >> 4) & 0x0F, 0x01); // full client request
    final gzPayload = first.sublist(8);
    final decoded = jsonDecode(utf8.decode(gzip.decode(gzPayload))) as Map;
    expect(decoded['audio']['rate'], 16000);

    await dec.dispose();
  });

  testWidgets('3c) 语音识别设置页支持切换千问与豆包服务商并显示对应配置项',
      (tester) async {
    await tester.pumpWidget(
      HueScope(
        hue: Hue.forDark(false, 0xFFFF7A45),
        child: MaterialApp(
          theme: buildHeraclesTheme(dark: false),
          home: const VoiceSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('asr-provider-local')), findsOneWidget);
    expect(find.byKey(const Key('asr-provider-qwen')), findsOneWidget);
    expect(find.byKey(const Key('asr-provider-doubao')), findsOneWidget);

    await tester.tap(find.byKey(const Key('asr-provider-qwen')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('asr-qwen-key')), findsOneWidget);

    await tester.tap(find.byKey(const Key('asr-provider-doubao')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('asr-doubao-appid')), findsOneWidget);
    expect(find.byKey(const Key('asr-doubao-token')), findsOneWidget);
  });

  testWidgets('4) 设置页：收藏/已归档/全局记忆/Agent档案位于「工作区」组（通用下、智能体上）',
      (tester) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await SettingsController.load();

    await tester.pumpWidget(
      HueScope(
        hue: Hue.forDark(false, 0xFFFF7A45),
        child: MaterialApp(
          theme: buildHeraclesTheme(dark: false),
          home: SettingsScreen(
            controller: ctrl,
            starredCountLoader: () => 2,
            onOpenStarred: () async {},
            archivedCountLoader: () => 3,
            onOpenArchived: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    double topOf(String label) => tester.getTopLeft(find.text(label)).dy;

    expect(topOf('通用'), lessThan(topOf('工作区')));
    expect(topOf('工作区'), lessThan(topOf('收藏对话')));
    expect(topOf('收藏对话'), lessThan(topOf('已归档对话')));
    expect(topOf('已归档对话'), lessThan(topOf('全局记忆')));
    expect(topOf('全局记忆'), lessThan(topOf('Agent 档案')));
    expect(topOf('Agent 档案'), lessThan(topOf('智能体')));
  });
}
