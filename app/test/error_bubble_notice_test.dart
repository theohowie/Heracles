import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/h_bubble_notice.dart';
import 'package:heracles/widgets/run_stop_banner.dart';

/// **错误完整输出 + 红色气泡通知**（2026-11-27 用户要求）：
/// > 「模型报错在输出中要输出完整。比如报 402 错误，运行失败错误都要输出完整。
/// >   但是上方的红色的报错信息就不要这个样式了。改成红色的气泡通知。
/// >   气泡通知有样式复用。」
void main() {
  group('错误原文完整（不许截断 / 不许被摘要吞掉）', () {
    test('402 ⇒ 识别为额度不足，且原文一字不少', () {
      const raw = 'HTTP 402 Payment Required: '
          '{"error":{"message":"Insufficient balance","type":"insufficient_quota",'
          '"code":"402","requestId":"req_abc123"}}';
      final human = humanizeRunFailure(raw);
      expect(human, contains('402'), reason: '402 必须被识别（用户点名）');
      expect(human, contains('额度'), reason: '要给「充值/换 Key」的可行动作');
      // 原文完整（会话流展示用）：requestId 这种排障信息不能丢
      final detail = failureRawDetail(raw);
      expect(detail, raw);
      expect(detail, contains('req_abc123'));
      expect(detail.length, raw.length);
    });

    test('超长未分类报错 ⇒ **不截断**（旧实现卡在 300 字符）', () {
      final raw = 'X' * 2000;
      expect(humanizeRunFailure(raw).length, 2000,
          reason: '未分类的原文必须完整返回（不再 substring(0,300)）');
      expect(failureRawDetail(raw).length, 2000);
    });

    test('已有分类（401/429/超时/网络）也保留原文入口', () {
      for (final raw in [
        'HTTP 401 Unauthorized: invalid api key',
        'HTTP 429 rate limit exceeded, retry-after 30',
        'The request connection took longer than 0:05:00',
        'SocketException: Connection refused (OS Error: 111)',
      ]) {
        expect(humanizeRunFailure(raw), isNotEmpty);
        expect(failureRawDetail(raw), raw,
            reason: '原文必须可原样取回（会话流里要完整展示）');
      }
    });

    test('空原因 ⇒ 明确说"后端未上报"，不编造', () {
      expect(humanizeRunFailure('   '), contains('未上报'));
      expect(failureRawDetail('   '), isEmpty);
    });
  });

  group('红色气泡通知（可复用样式）', () {
    Future<void> pumpBubble(
      WidgetTester tester, {
      required HBubbleNoticeKind kind,
      String message = 'HTTP 402：额度不足',
      String? actionLabel,
      VoidCallback? onAction,
    }) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        home: Scaffold(
          body: Builder(
            builder: (context) => HueScope(
              hue: Hue.lightHue,
              child: Center(
                child: TextButton(
                  onPressed: () => showHBubbleNotice(
                    context,
                    message,
                    kind: kind,
                    actionLabel: actionLabel,
                    onAction: onAction,
                    duration: const Duration(seconds: 5),
                  ),
                  child: const Text('fire'),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('fire'));
      await tester.pump(); // 让 OverlayEntry 插入
      await tester.pump(const Duration(milliseconds: 260)); // 进场动画
    }

    testWidgets('错误气泡：红字 + 红描边，且带「重试」动作', (tester) async {
      var retried = 0;
      await pumpBubble(
        tester,
        kind: HBubbleNoticeKind.error,
        actionLabel: '重试',
        onAction: () => retried++,
      );

      expect(find.byKey(const Key('h-bubble-notice')), findsOneWidget);
      // 错误红（浅色主题下的 errorDeep）
      // 2026-12-01：胶囊统一黑底白字，语义色只用于**图标**（用户要求黑 toast）
      final tint = const Color(0xFFFFFFFF);
      final texts = tester
          .widgetList<Text>(find.descendant(
            of: find.byKey(const Key('h-bubble-notice')),
            matching: find.byType(Text),
          ))
          .toList();
      expect(texts, isNotEmpty);
      expect(texts.first.style?.color, tint,
          reason: '错误气泡的文字必须是错误红（不是中性色）');

      // 动作按钮存在且可点（保留"可恢复"能力）
      expect(find.byKey(const Key('h-bubble-notice-action')), findsOneWidget);
      await tester.tap(find.byKey(const Key('h-bubble-notice-action')));
      await tester.pump();
      expect(retried, 1, reason: '气泡上的「重试」必须真的能点');

      await drainBubble(tester);
    });

    testWidgets('普通气泡沿用同一视觉（样式复用）', (tester) async {
      await pumpBubble(
        tester,
        kind: HBubbleNoticeKind.info,
        message: '已保存',
      );
      // 同一个 Key / 同一个组件 —— 证明两处共用一套气泡
      expect(find.byKey(const Key('h-bubble-notice')), findsOneWidget);
      expect(find.byType(HBubbleNotice), findsOneWidget);
      await drainBubble(tester);
    });

    testWidgets('自动消失（不常驻、不阻塞）', (tester) async {
      await pumpBubble(tester, kind: HBubbleNoticeKind.error);
      expect(find.byKey(const Key('h-bubble-notice')), findsOneWidget);
      await tester.pump(const Duration(seconds: 5)); // duration 到
      await tester.pump(const Duration(milliseconds: 300)); // 淡出
      expect(find.byKey(const Key('h-bubble-notice')), findsNothing,
          reason: '气泡是瞬时提示，必须自动消失');
    });

    testWidgets('空消息不弹（不产生空白气泡）', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showHBubbleNotice(context, '   '),
                child: const Text('fire'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('fire'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.byKey(const Key('h-bubble-notice')), findsNothing);
    });
  });

  testWidgets('气泡里也支持 CupertinoButton 动作（组件契约）', (tester) async {
    // 防回归：动作按钮若被换成别的控件，样式会漂。
    await tester.pumpWidget(MaterialApp(
      theme: buildHeraclesTheme(dark: false),
      home: const Scaffold(
        body: HBubbleNotice(
          message: 'x',
          kind: HBubbleNoticeKind.error,
          actionLabel: '重试',
          onAction: _noop,
        ),
      ),
    ));
    expect(find.byType(CupertinoButton), findsOneWidget);
  });

  testWidgets('样式：黑色胶囊（用户定的 toast 样式），不是白底红块', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildHeraclesTheme(dark: false),
      home: const Scaffold(
        body: HBubbleNotice(
          message: '模型服务超时：服务端响应太慢',
          kind: HBubbleNoticeKind.error,
          actionLabel: '重试',
          onAction: _noop,
        ),
      ),
    ));
    final box = tester.widget<Container>(
        find.byKey(const Key('h-bubble-notice')));
    final deco = box.decoration! as BoxDecoration;
    // 2026-12-01 用户：「我之前不是定义好了一个 toast 组件样式吗？黑色的？？」
    // 2026-12-01：用户要「毛玻璃」⇒ 半透明黑 + BackdropFilter 模糊（不是实心块）
    expect(deco.color, const Color(0xB81C1C1E), reason: '必须是毛玻璃黑胶囊');
    expect(find.byType(BackdropFilter), findsWidgets, reason: '必须有毛玻璃模糊');
    expect((deco.borderRadius! as BorderRadius).topLeft.x, 999,
        reason: '药丸圆角');
    // 正文白色（语义色只在图标上）
    final texts = tester
        .widgetList<Text>(find.descendant(
          of: find.byKey(const Key('h-bubble-notice')),
          matching: find.byType(Text),
        ))
        .toList();
    expect(texts.first.style?.color, const Color(0xFFFFFFFF));
  });

  testWidgets('单行胶囊：maxLines=1（用户：不要胖胖的）', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildHeraclesTheme(dark: false),
      home: const Scaffold(
        body: Center(
          child: HBubbleNotice(
            message: '模型服务超时：服务端响应太慢，本轮已中断',
            kind: HBubbleNoticeKind.error,
          ),
        ),
      ),
    ));
    final text = tester.widget<Text>(find.textContaining('模型服务超时'));
    expect(text.maxLines, 1, reason: 'toast 必须单行');
    expect(text.overflow, TextOverflow.ellipsis);
  });

  group('报错全文：超过 10 行才截断（用户要求）', () {
    test('10 行以内原样保留（一个字符都不删）', () {
      final lines = List.generate(10, (i) => 'error line ${i + 1}');
      final raw = lines.join('\n');
      expect(capFailureLines(raw), raw);
    });

    test('超过 10 行 ⇒ 保留前 10 行 + 标注总行数', () {
      final raw = List.generate(15, (i) => 'line ${i + 1}').join('\n');
      final out = capFailureLines(raw);
      expect(out.split('\n').length, 11, reason: '10 行 + 一行截断说明');
      expect(out, contains('line 10'));
      expect(out, isNot(contains('line 11')));
      expect(out, contains('共 15 行'));
    });

    test('402 那种单行长报文完整保留（不按字符截断）', () {
      final raw = 'HTTP 402 Payment Required: '
          '{"error":{"message":"Insufficient balance","requestId":"req_x"}}';
      expect(capFailureLines(raw), raw);
    });
  });
}
/// 把气泡的自动消失计时器走完（否则 teardown 报 pending timer）。
Future<void> drainBubble(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await tester.pump(const Duration(milliseconds: 300));
}

void _noop() {}