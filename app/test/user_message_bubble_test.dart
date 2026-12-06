import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/message.dart';
import 'package:heracles/services/agent_bridge.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/message_row.dart';

/// **用户消息样式**（2026-11-26 用户要求「目前没有边框」）。
///
/// 钉住两件事：
/// 1. 用户消息必须是**带描边 + 圆角的独立气泡**（不是只有右侧竖条的纯文字）；
/// 2. 气泡里的文字仍然正常渲染（别为了加样式把内容弄丢）。
void main() {
  Future<void> pumpUser(WidgetTester tester, String text) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: ListView(
            children: [
              MessageRow(
                message: HUserMessage(id: 'u1', text: text),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// 找到包住这段文字的、**带边框的圆角容器**（气泡本体）。
  BoxDecoration? bubbleDecoration(WidgetTester tester, String text) {
    final containers = tester.widgetList<Container>(
      find.ancestor(of: find.text(text), matching: find.byType(Container)),
    );
    for (final c in containers) {
      final d = c.decoration;
      if (d is BoxDecoration && d.border != null) return d;
    }
    return null;
  }

  testWidgets('用户消息有描边气泡（边框 + 圆角 + 底色）', (tester) async {
    await pumpUser(tester, '帮我看一下这个文件');

    expect(find.text('帮我看一下这个文件'), findsOneWidget);
    final d = bubbleDecoration(tester, '帮我看一下这个文件');
    expect(d, isNotNull, reason: '用户消息必须是带边框的气泡，不能还是无边框纯文字');
    expect(d!.border, isNotNull);
    expect(d.borderRadius, isNotNull, reason: '气泡要有圆角');
    expect(d.color, isNotNull, reason: '气泡要有底色，才能和助手回答区分开');
  });

  testWidgets('气泡内文字**左对齐**（用户 2026-11-26 指出）', (tester) async {
    // 气泡整体贴右，但里面的字必须从左起排 —— 右对齐会让每行右边缘对齐，读起来别扭。
    await pumpUser(tester, '第一行很长很长很长\n第二行\n第三行短');

    final texts = tester.widgetList<Text>(find.byType(Text)).toList();
    final body = texts.firstWhere((t) => (t.data ?? '').contains('第一行很长'));
    expect(body.textAlign, TextAlign.left, reason: '气泡内正文必须左对齐');

    // Column 的交叉轴对齐同样必须是 start（否则短行会被推到右边）。
    final col = tester.widget<Column>(
      find.ancestor(of: find.text(body.data!), matching: find.byType(Column)).first,
    );
    expect(col.crossAxisAlignment, CrossAxisAlignment.start);
  });

  testWidgets('气泡里**不再有「你」标签**（用户 2026-11-26 要求去掉）', (tester) async {
    await pumpUser(tester, '帮我看一下这个文件');
    expect(find.text('你'), findsNothing,
        reason: '气泡贴右 + 有边框已足够表明归属，多余的"你"要去掉');
    expect(find.text('帮我看一下这个文件'), findsOneWidget);
  });

  testWidgets('气泡最宽不超过屏宽 82%（长段落不会顶满整行）', (tester) async {
    final long = '很长的一段话' * 40;
    await pumpUser(tester, long);

    final box = tester.renderObject<RenderBox>(
      find.ancestor(of: find.text(long), matching: find.byType(ConstrainedBox)).first,
    );
    final screenWidth = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(box.size.width, lessThanOrEqualTo(screenWidth * 0.83));
  });
  group('小岛只在操控手机时出现（2026-11-26 用户反馈）', () {
    AgentEvent started(String tool) =>
        AgentEvent(type: AgentEvent.kToolStarted, ts: 0, tool: tool);

    test('phone_ui 的任何动作 ⇒ 拉起小岛', () {
      for (final action in ['observe', 'tap', 'type', 'swipe', 'launch_app', 'wait']) {
        expect(
          islandWorthShowing(AgentEvent(
            type: AgentEvent.kToolStarted,
            ts: 0,
            tool: 'phone_ui',
            args: {'action': action},
          )),
          isTrue,
        );
      }
    });

    test('非手机工具 ⇒ 不拉起小岛（写代码/读文件/跑命令）', () {
      for (final tool in ['read_file', 'write_file', 'run_shell_command', 'grep_files', 'web_fetch']) {
        expect(islandWorthShowing(started(tool)), isFalse);
      }
    });

    test('非 tool_started 事件不触发拉起', () {
      expect(islandWorthShowing(AgentEvent(type: AgentEvent.kStepStarted, ts: 0, title: '分析')), isFalse);
      expect(islandWorthShowing(AgentEvent(type: AgentEvent.kFinished, ts: 0)), isFalse);
    });
  });

  group('非手机任务的审批用通知提醒（2026-11-26 用户裁定）', () {
    AgentEvent approval({String? reason, String callId = 'c1'}) => AgentEvent(
          type: AgentEvent.kApprovalRequired,
          ts: 0,
          callId: callId,
          tool: 'run_shell_command',
          reason: reason,
        );

    test('非手机任务 + 审批 ⇒ 发通知', () {
      expect(shouldNotifyApproval(event: approval(), islandActive: false), isTrue);
    });

    test('手机任务（小岛在）⇒ 不发通知（避免重复打扰）', () {
      expect(shouldNotifyApproval(event: approval(), islandActive: true), isFalse);
    });

    test('普通工具事件 / 结束事件 ⇒ 不发通知', () {
      expect(
        shouldNotifyApproval(
          event: AgentEvent(type: AgentEvent.kToolStarted, ts: 0, tool: 'read_file'),
          islandActive: false,
        ),
        isFalse,
      );
      expect(
        shouldNotifyApproval(
          event: AgentEvent(type: AgentEvent.kFinished, ts: 0),
          islandActive: false,
        ),
        isFalse,
      );
    });

    test('通知文案：说清要干什么，且超长要截断', () {
      final e = approval(reason: '执行命令：input tap 940 1406');
      expect(approvalNotificationTitle(e), contains('审批'));
      final body = approvalNotificationBody(e);
      expect(body, contains('input tap'));
      expect(body, contains('Heracles'), reason: '要说明点哪里回去');
      final long = approval(reason: 'x' * 500);
      expect(approvalNotificationBody(long).length, lessThan(200));
    });

    test('提问事件 ⇒ 标题是"等你回答"而非"审批"', () {
      final ask = AgentEvent(
        type: AgentEvent.kAskUser,
        ts: 0,
        questions: const [
          {'id': 'q1', 'question': '发给谁？', 'multi': false, 'options': []},
        ],
      );
      expect(shouldNotifyApproval(event: ask, islandActive: false), isTrue);
      expect(approvalNotificationTitle(ask), contains('回答'));
      expect(approvalNotificationBody(ask), contains('发给谁'));
    });
  });
}