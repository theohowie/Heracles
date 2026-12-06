import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/models/attachment.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/services/agent_bridge.dart'
    show AgentBridge, AgentEvent, AgentRunResult, AgentTurn;
import 'package:heracles/screens/chat_screen.dart';
import 'package:heracles/widgets/input_bar.dart';
import 'package:heracles/services/local_agent.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/stream_step.dart';

import 'support/send_message.dart';
import 'support/secure_storage_mock.dart';

/// **逐字渲染（S3）的测试** —— 思考与正文两条轨 + buffer/16ms flush。
///
/// ## 这一组测试防的是什么
///
/// 用户的原话：
/// > "AI 接收到任务后会先开始**思考**怎么完成，AI 的思考过程也是展示出来，
/// >  **一个字一个字出来**，不是等 AI 想完了再全部展示出来"
///
/// 最怕的回归有三条，每一条都不会报错、不会崩，只是用户又开始不满意：
///
/// 1. **未知事件类型把 App 搞崩** —— 事件词表里有 20+ 种事件，Dart 侧若没有
///    降级分支，用户一发消息就是闪退。
/// 2. **思考与正文粘成一条** —— 粘了就再也分不开，用户分不清哪句是结论。
/// 3. **每个 token 都 setState** —— 满载时每秒 250 次重建，逐字变卡顿。
///
/// ## 关于时钟：为什么不用 `await Future.delayed`
///
/// `tester.pump()` 推进的是**虚拟**时钟，而 `Future.delayed` 等的是
/// **真实**时间。两者混用会让测试在 `await` 上挂死（`pump` 不会让
/// 真实 timer 前进）。所以本文件**只用 `tester.pump(Duration)`** 驱动，
/// 事件的到达也由 pump 带过去 —— 见 [push] 的说明。
///
/// ⚠️ 同理不用 `pumpAndSettle`：16ms 周期定时器让 settle 条件永不成立，
/// 它会一直转到超时。
///
/// ## ★★ mock 基建重接（2026-10-25，mock 回家第二批）
///
/// 旧夹具 mock 的是**已删除的传输**：`heracles/command` 的
/// `runAgent` / `listSessions` / `loadMessages` / `createSession` +
/// `EventChannel('heracles/events')` 的 `sink.success`。内核迁到进程内 Dart 后
/// 那条传输在 `app/lib` 里**零构造** ⇒ mock 永不触发、事件永远不出现
/// ⇒ 本文件**第 4 条用例起挂死**（实测：10 分钟 `TimeoutException`，
/// 根因是没装 secure-storage mock，`SettingsController.load()` 永不完成）。
///
/// 现在：
/// · 事件由假执行器的事件流注入 —— `handle.events → AgentBridge.emitLocalEvent
///   → UI`（生产同一条路径）；
/// · 会话/消息走 `heracles/device` 的 `fs.*`（`SessionStore` 的真通道）；
/// · 工作区登记表仍在 `heracles/command`。
///
/// **断言与测试体零改动**（除 finder 随 UI 改版换过：输入框 =
/// `CupertinoTextField`、抽屉入口 = 品牌图标、「有新内容」按钮 =
/// `CupertinoIcons.arrow_down`）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ★ 安全存储通道 mock（坑 36）—— 没有它本文件第 4 条用例起就挂死。
  setUp(installSecureStorageMock);
  tearDown(removeSecureStorageMock);

  const commandChannel = MethodChannel('heracles/command');
  const deviceChannel = MethodChannel('heracles/device');

  const workspaceMap = <String, dynamic>{
    'path': '/storage/emulated/0/proj',
    'name': 'proj',
    'treeUri': '',
    'writable': true,
  };

  Completer<void>? gate;

  /// 会话列表（`sessions.json` 的内容）。测试可按需播种，默认空。
  late List<Map<String, dynamic>> sessions;

  /// **发送**一帧事件到 UI（不等待它到达 —— 与旧 `sink.success` 同形）。
  ///
  /// ⚠️ 刻意**不** `await Future.delayed(Duration.zero)`：
  /// 那是真实异步，而 `tester.pump` 只推进虚拟时钟 —— 混用会让测试
  /// 在 `await` 上挂死（`pump` 不会让真实 timer 前进）。
  /// 事件到达由随后的 `tester.pump()` 驱动。
  void Function(Map<String, dynamic>)? pushRef;

  void push(Map<String, dynamic> e) => pushRef!(e);

  void installMocks() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    // ---- 工作区登记表（heracles/command —— 这条至今是 Kotlin 的）----
    messenger.setMockMethodCallHandler(commandChannel, (call) async {
      if (call.method == 'listWorkspaces') return [workspaceMap];
      return null;
    });

    // ---- 会话存储（heracles/device 的 fs.* —— SessionStore 的真通道）----
    messenger.setMockMethodCallHandler(deviceChannel, (call) async {
      final args = call.arguments is Map ? call.arguments as Map : const {};
      final path = args['path'] as String? ?? '';
      switch (call.method) {
        case 'fs.stat':
          return <String, dynamic>{'ok': true, 'exists': false};
        case 'fs.readText':
          return <String, dynamic>{
            'ok': true,
            'text': path.endsWith('sessions.json')
                ? jsonEncode(sessions)
                : '',
            'truncated': false,
          };
        case 'fs.readTailLines':
          return <String, dynamic>{'ok': true, 'lines': <String>[]};
        case 'fs.appendText':
        case 'fs.writeText':
        case 'fs.mkdir':
        case 'fs.delete':
          return <String, dynamic>{'ok': true};
        default:
          return <String, dynamic>{
            'ok': false,
            'error': '测试 mock：未知方法 ${call.method}',
          };
      }
    });

    // ---- run 注入（executorFactoryForTest —— 生产同路）----
    //
    // 本文件只考察"事件到达 → 界面变化"，run 本身由 [gate] 卡住
    // （旧 mock 是在 `runAgent` 里 await gate）。
    AgentBridge.executorFactoryForTest =
        ({required workspacePath, required settings, required sessionStore, askGate}) {
      return _FakeExecutor(
        workspacePath: workspacePath,
        settings: settings,
        sessionStore: sessionStore,
        askGate: askGate,
        onScript: () async {
          final g = gate;
          if (g != null) await g.future;
        },
        onReady: (push) => pushRef = push,
      );
    };
  }

  /// 造一个**已配置**的设置控制器 —— 不配 provider 时 `AgentBridge.run()`
  /// 会**就地抛错**（ADR-035 S4 有意为之），根本走不到假执行器。
  Future<SettingsController> freshController() async {
    SharedPreferences.setMockInitialValues({});
    final c = await SettingsController.load();
    await c.updateProvider(const ModelProviderConfig(
      id: 'deepseek-account',
      name: 'DeepSeek 账号',
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
      apiKey: 'sk-test',
    ));
    await c.setActiveProvider('deepseek-account');
    return c;
  }

  Widget wrapScreen(SettingsController c) => MaterialApp(
        theme: buildHeraclesTheme(),
        builder: (context, inner) => HueScope(
          hue: Hue.darkHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: ChatScreen(settings: c),
      );

  /// 推进虚拟时钟。
  ///
  /// **每次 pump 至少 20ms**：16ms 帧窗口 + 一点余量。
  /// 用比窗口更小的步长会把"同一帧内的多次增量"拆成多帧 ——
  /// 那样量到的就不是缓冲了。
  Future<void> settle(WidgetTester tester, {int times = 10}) async {
    for (var i = 0; i < times; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  /// 起一个被 gate 卡住的运行（`run()` 不返回，事件照收）。
  Future<void> startRun(WidgetTester tester) async {
    await tester.enterText(find.byType(CupertinoTextField).first, '做个任务');
    await submitMessage(tester);
    await settle(tester);
  }

  /// 打开抽屉 → 点某个会话行（切会话）。
  Future<void> switchTo(WidgetTester tester, String title) async {
    final opener = find.descendant(
      of: find.byType(InputBar),
      matching: find.text('proj'),
    );
    expect(opener, findsOneWidget, reason: '输入条上必须有工作区名「proj」');
    await tester.tap(opener);
    await settle(tester);
    final row =
        find.descendant(of: find.byType(Drawer), matching: find.text(title));
    expect(row, findsOneWidget, reason: '抽屉里必须有会话「$title」');
    await tester.tap(row);
    await settle(tester);
  }

  /// 逐字步骤**自己**有没有在转圈。
  ///
  /// ⚠️ 不能直接 `find.byType(CircularProgressIndicator)` ——
  /// 运行被 gate 卡住时，界面顶部的「正在生成…」横幅**自己也有一个转圈**，
  /// 那是另一个 UI 元素。不加限定会得到假失败（"还有转圈"），
  /// 而被测的其实是那条步骤。
  ///
  /// 用 `StreamStepView`（逐字步骤的 widget）作限定范围。
  Finder stepSpinner() => find.descendant(
        of: find.byType(StreamStepView),
        matching: find.byType(CircularProgressIndicator),
      );

  setUp(() {
    sessions = <Map<String, dynamic>>[];
    gate = Completer<void>();
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(commandChannel, null);
    messenger.setMockMethodCallHandler(deviceChannel, null);
    AgentBridge.executorFactoryForTest = null;
    pushRef = null;
    gate = null;
  });

  /// 释放被 gate 卡住的运行，让测试干净收尾。
  Future<void> release(WidgetTester tester) async {
    gate?.complete();
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 400));
  }

  // ==================================================================
  // 0. ★★ 最高优先级：未知事件类型**不能崩**
  //
  // 为什么它排在渲染之前：事件词表里有 20+ 种事件类型。
  // 若解析路径会抛，用户一发消息直接闪退 —— 那比"看不到逐字"严重得多。
  // ==================================================================

  group('★ 未知事件的降级', () {
    test('fromMap 对完全陌生的类型不抛，且 isKnown=false', () {
      final e = AgentEvent.fromMap({
        'type': 'some_future_event_v99',
        'ts': 1,
        'stepId': 'turn-1',
        'delta': 'x',
      });
      expect(e.type, 'some_future_event_v99');
      expect(e.isKnown, isFalse);
      expect(e.isTerminal, isFalse);
    });

    test('★ token 级字段缺失时全是 null —— 不伪造空串', () {
      final e = AgentEvent.fromMap({'type': 'step_delta', 'ts': 1});
      expect(e.stepId, isNull);
      expect(e.delta, isNull);
      expect(e.status, isNull);
      expect(e.summary, isNull);
      expect(e.durationMs, isNull);
    });

    test('4 类 token 级事件都算 isKnown', () {
      for (final t in [
        'step_started',
        'reasoning_delta',
        'step_delta',
        'step_ended',
      ]) {
        expect(AgentEvent.fromMap({'type': t, 'ts': 1}).isKnown, isTrue,
            reason: '$t 必须被 Dart 认识');
      }
    });

    testWidgets('★★ 推送完全未知的事件类型 → App 不崩，且已有界面不受影响',
        (tester) async {
      final c = await freshController();
      installMocks();
      await tester.pumpWidget(wrapScreen(c));
      await settle(tester);
      await startRun(tester);

      // 先来一条真实事件，建立一个"有东西"的基线。
      //
      // ★ 2026-11-17 两处口径变更（意图不变：证明"已有界面"存在且不被未知事件冲掉）：
      //   ① 步骤标题改由**轮次**决定（`stream_step._label`），事件里的 `title`
      //      只用于「本轮输出」兜底，不再原样上屏 ⇒ 第一轮显示「正在分析」；
      //   ② 标题行只在"有内容可预览"时才画 ⇒ 必须先推一个 delta，否则整条
      //      步骤什么都不渲染（旧断言找 title 文字，本质是空转）。
      push({
        'type': 'step_started',
        'ts': 1,
        'stepId': 'turn-1',
        'title': '正在生成第 1 轮',
        'index': 1,
      });
      push({
        'type': 'step_delta',
        'ts': 1,
        'stepId': 'turn-1',
        'delta': '先来分析一下',
      });
      await settle(tester);
      expect(find.text('正在分析'), findsOneWidget);
      expect(find.textContaining('先来分析一下'), findsOneWidget,
          reason: '标题行必须给出这一轮的实时预览');

      // ★★ 未来的事件类型（Dart 完全不认识）★★
      push({'type': 'totally_unknown_event', 'ts': 2, 'whatever': 1});
      await settle(tester);

      // 不崩 + 已渲染的内容还在
      expect(tester.takeException(), isNull,
          reason: '未知事件类型必须降级忽略，不能抛 —— 否则用户一发消息就闪退');
      expect(find.text('正在分析'), findsOneWidget,
          reason: '未知事件不该冲掉已经渲染出来的步骤');
      expect(find.textContaining('先来分析一下'), findsOneWidget,
          reason: '未知事件不该冲掉已经渲染出来的内容');

      // 未知事件之后仍能正常继续收事件（没把订阅搞死）
      push({
        'type': 'step_delta',
        'ts': 3,
        'stepId': 'turn-1',
        'delta': '还能继续',
      });
      await settle(tester);
      expect(find.textContaining('还能继续'), findsOneWidget,
          reason: '未知事件之后事件流必须仍然可用');

      expect(tester.takeException(), isNull);
      await release(tester);
    });
  });

  // ==================================================================
  // 1. ★★ 逐字累积 + buffer/16ms flush
  // ==================================================================

  group('★ 逐字累积与 buffer flush', () {
    testWidgets('★★ 多个 delta 在一次帧窗口内累积，且一个字都不丢', (tester) async {
      final c = await freshController();
      installMocks();
      await tester.pumpWidget(wrapScreen(c));
      await settle(tester);
      await startRun(tester);

      push({
        'type': 'step_started',
        'ts': 0,
        'stepId': 'turn-1',
        'title': '正在生成第 1 轮',
        'index': 1,
      });
      await settle(tester);

      // 连推 5 个增量 —— **不 pump**，让它们全落进缓冲
      for (final ch in ['我', '需', '要', '先', '看']) {
        push({'type': 'step_delta', 'ts': 1, 'stepId': 'turn-1', 'delta': ch});
      }
      // 只把事件送到 Dart（一帧的时间），够它们进缓冲
      await tester.pump(const Duration(milliseconds: 1));

      // 此刻界面**还没**更新（缓冲尚未 flush）——
      // 这正是"不要每个 token 都 setState"的可见证据。
      //
      // ⚠️ 这一条断言就是**变异测试的靶子**：把 buffer 去掉
      // （每个 delta 直接 setState）之后，这里会立刻 findsOneWidget。
      expect(find.textContaining('我需要先看'), findsNothing,
          reason: 'delta 到达后到下一次 flush 之前，界面不该重建 —— '
              '否则每个 token 都重建一次（满载时每秒 250 次）');

      // 推进一帧
      await tester.pump(const Duration(milliseconds: 20));

      // 一帧之后，五个字**全部**到齐（不丢字）
      expect(find.text('我需要先看'), findsOneWidget);

      // 再推一批，确认是持续逐字而不是一次性的
      push({'type': 'step_delta', 'ts': 2, 'stepId': 'turn-1', 'delta': '文件'});
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('我需要先看文件'), findsOneWidget);

      expect(tester.takeException(), isNull);
      await release(tester);
    });

    testWidgets('★★ 思考与正文是两条轨：分别累积，绝不互相污染', (tester) async {
      final c = await freshController();
      installMocks();
      await tester.pumpWidget(wrapScreen(c));
      await settle(tester);
      await startRun(tester);

      push({
        'type': 'step_started',
        'ts': 0,
        'stepId': 'turn-1',
        'title': '正在生成第 1 轮',
        'index': 1,
      });
      await settle(tester);

      // 交替推两条轨的增量（真实情况下它们就是交织到达的）
      push({
        'type': 'reasoning_delta', 'ts': 1, 'stepId': 'turn-1', 'delta': '让我想想',
      });
      push({
        'type': 'step_delta', 'ts': 2, 'stepId': 'turn-1', 'delta': '答案是',
      });
      push({
        'type': 'reasoning_delta', 'ts': 3, 'stepId': 'turn-1', 'delta': '好像要算一下',
      });
      push({
        'type': 'step_delta', 'ts': 4, 'stepId': 'turn-1', 'delta': '四十二',
      });
      await settle(tester);

      // ★★ 2026-11-17 口径变更（不改意图，只换断言对象）★★
      //
      // 产品口径（docs/25 §6 + stream_step.showBody）：**正文这一轮结束后才显示**，
      // 流式中标题行只给「一行预览」——有思考时预览的是**思考**的尾巴。
      // 所以流式期间正文文字本来就不在屏幕上，"找文字"必然命中 0。
      // 这里直接读 widget 的两条轨道数据：串轨 bug 在**数据层**就能抓，
      // 比找文字更硬（不受显示策略影响）。
      final stepView = tester
          .widgetList<StreamStepView>(find.byType(StreamStepView))
          .first;
      expect(stepView.step.reasoning, '让我想想好像要算一下',
          reason: '思考轨必须自己累积成一条完整的思考，不能被正文打断');
      expect(stepView.step.text, '答案是四十二',
          reason: '正文轨必须自己累积，不能被思考的字插进来');

      // 思考原文此刻**必须可见**（流式中默认展开）—— 否则用户看不到"正在想什么"
      expect(find.text('让我想想好像要算一下'), findsOneWidget,
          reason: '流式期间思考原文必须可见');

      // ★★ 关键：**不得**出现串轨 ★★
      // 串轨是这类实现最典型的 bug：一个 buffer 走天下，用户看到
      // "思考里混着答案、答案里混着思考"，且**再也分不开**。
      // 这几条仍是**变异测试的靶子**：把两条轨合成一个 buffer 后必然变红。
      expect(stepView.step.reasoning, isNot(contains('答案是')),
          reason: '★ 串轨：思考轨里混进了正文');
      expect(stepView.step.text, isNot(contains('让我想想')),
          reason: '★ 串轨：正文轨里混进了思考');
      expect(stepView.step.reasoning, isNot(contains('四十二')),
          reason: '★ 串轨：正文第二段落进了思考轨');

      expect(tester.takeException(), isNull);
      await release(tester);
    });

    testWidgets('★ 逐字到达的中间态是真递增的（不是等结束才出现）', (tester) async {
      final c = await freshController();
      installMocks();
      await tester.pumpWidget(wrapScreen(c));
      await settle(tester);
      await startRun(tester);

      push({
        'type': 'step_started', 'ts': 0, 'stepId': 'turn-1', 'index': 1,
      });
      await settle(tester);

      push({
        'type': 'step_delta', 'ts': 1, 'stepId': 'turn-1', 'delta': '第一段',
      });
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('第一段'), findsOneWidget);

      push({
        'type': 'step_delta', 'ts': 2, 'stepId': 'turn-1', 'delta': '第二段',
      });
      await tester.pump(const Duration(milliseconds: 20));
      // 累积（不是替换）—— 前半段必须还在
      expect(find.text('第一段第二段'), findsOneWidget,
          reason: 'delta 是【增量】，UI 必须累加；替换会让用户只看到最后一小段');

      await release(tester);
    });

    testWidgets('★ step_ended 用最终文本收口，并停止「逐字中」状态', (tester) async {
      final c = await freshController();
      installMocks();
      await tester.pumpWidget(wrapScreen(c));
      await settle(tester);
      await startRun(tester);

      push({
        'type': 'step_started', 'ts': 0, 'stepId': 'turn-1', 'index': 1,
      });
      push({
        'type': 'step_delta', 'ts': 1, 'stepId': 'turn-1', 'delta': '草稿',
      });
      await settle(tester);
      expect(find.text('草稿'), findsOneWidget);

      push({
        'type': 'step_ended',
        'ts': 2,
        'stepId': 'turn-1',
        'status': 'ok',
        'durationMs': 1234,
        'summary': '最终整理好的文本',
        'index': 1,
      });
      await settle(tester);

      expect(find.text('最终整理好的文本'), findsOneWidget);
      // ★ 2026-10-23：用户要求**删掉标签后面的 `xxxms`**（原话：
      //   「然后分析后面这个 xxxms 给我删了」）⇒ 这条断言反向钉住"不再显示耗时"。
      //   事件里 `durationMs` 仍然照发（落盘与其它界面在用），只是不再画出来。
      expect(find.text('1234ms'), findsNothing,
          reason: '★ 用户要求：步骤行不再显示耗时');
      expect(find.textContaining('ms'), findsNothing,
          reason: '不许换个单位/写法把耗时又漏出来');
      // 结束之后**这条步骤**不该还在转圈
      expect(stepSpinner(), findsNothing,
          reason: 'step_ended 之后必须停掉「生成中」，否则用户以为还在跑');

      await release(tester);
    });

    testWidgets('★ summary 比逐字累积短时不得吞掉已显示的字', (tester) async {
      final c = await freshController();
      installMocks();
      await tester.pumpWidget(wrapScreen(c));
      await settle(tester);
      await startRun(tester);

      push({
        'type': 'step_started', 'ts': 0, 'stepId': 'turn-1', 'index': 1,
      });
      push({
        'type': 'step_delta', 'ts': 1, 'stepId': 'turn-1', 'delta': '前半',
      });
      await tester.pump(const Duration(milliseconds: 20));

      // 最后一段塞进缓冲后**立刻**来 step_ended（不等下一帧）——
      // 这是真机上完全可能的时序
      push({
        'type': 'step_delta', 'ts': 2, 'stepId': 'turn-1', 'delta': '后半',
      });
      push({
        'type': 'step_ended',
        'ts': 3,
        'stepId': 'turn-1',
        'status': 'ok',
        'durationMs': 10,
        // summary 比累积更短 —— 模拟被截断（思考吃光预算，见 docs/25 §13.3）
        'summary': '前半',
        'index': 1,
      });
      await settle(tester);

      // 缓冲必须先 flush（否则末尾的「后半」永远丢）
      expect(find.text('前半后半'), findsOneWidget,
          reason: 'step_ended 前必须先 flush 缓冲，且 summary 更短时不得退步 —— '
              '用户会看到内容凭空变少');
      await release(tester);
    });

    testWidgets('★ 事件流断掉时缺失的 step_ended 会被兜底收口', (tester) async {
      final c = await freshController();
      installMocks();
      await tester.pumpWidget(wrapScreen(c));
      await settle(tester);
      await startRun(tester);

      push({
        'type': 'step_started', 'ts': 0, 'stepId': 'turn-1', 'index': 1,
      });
      push({
        'type': 'step_delta', 'ts': 1, 'stepId': 'turn-1', 'delta': '生成到一半',
      });
      await settle(tester);
      expect(find.text('生成到一半'), findsOneWidget);

      // finished 到了但 step_ended 丢了（流断了）
      push({'type': 'finished', 'ts': 2, 'finalText': '', 'turnCount': 1});
      await settle(tester);

      expect(stepSpinner(), findsNothing,
          reason: '运行结束后不得留下永远转圈的步骤 —— 用户会以为它还在跑');
      expect(find.text('生成到一半'), findsOneWidget,
          reason: '收口不得丢掉已经生成的文本');
      await release(tester);
    });
  });

  // ==================================================================
  // 2. ★ 自动滚动可打断（`docs/25` §5.3 第 3 条）
  // ==================================================================

  group('★ 自动滚动可打断', () {
    testWidgets('★ 用户上滑后暂停自动滚动，并出现「有新内容」按钮', (tester) async {
      final c = await freshController();
      installMocks();
      await tester.pumpWidget(wrapScreen(c));
      await settle(tester);
      await startRun(tester);

      push({
        'type': 'step_started', 'ts': 0, 'stepId': 'turn-1', 'index': 1,
      });
      // 堆足够多的内容，让列表真的能滚起来（惰性构建：要有东西可滚）
      //
      // ★ 2026-11-17：**必须先 step_ended 收口**。产品口径是「正文这一轮
      //   **结束后**才上屏」（stream_step.showBody），流式期间只有一行预览 ——
      //   光推 delta 列表根本没有高度，drag 是空操作，后面自然等不到
      //   「回到底部」按钮（这正是之前 4 条红里的 1 条）。
      for (var i = 0; i < 80; i++) {
        push({
          'type': 'step_delta',
          'ts': i,
          'stepId': 'turn-1',
          'delta': '第 $i 行内容\n',
        });
      }
      push({
        'type': 'step_ended',
        'ts': 81,
        'stepId': 'turn-1',
        'status': 'ok',
        'durationMs': 10,
        'index': 1,
      });
      await settle(tester);

      // 用户手动上滑 = 想看上面的东西
      //
      // ★ 2026-11-17 两处实测修正（意图不变：用户上滑 = 停止跟随）：
      //   ① 页面有**两个** Scrollable，`find.byType(Scrollable).first` 不一定命中消息列表
      //      ⇒ 改在列表区域内按坐标拖；
      //   ② 这里的内容是**从顶部开始累积**的（`px=0 / max=1657`），所以"上滑"是
      //      **负位移**（手指往上推）。原夹具写的是 +240（从底部往回拖的方向），
      //      在列表处于顶部时是空操作 —— 按钮自然永远等不到。
      await tester.dragFrom(const Offset(400, 250), const Offset(0, -260));
      await settle(tester);

      // 上滑之后**再来**新内容 —— 此时应当出现提示按钮
      push({
        'type': 'step_started', 'ts': 99, 'stepId': 'turn-2', 'index': 2,
      });
      push({
        'type': 'step_delta', 'ts': 100, 'stepId': 'turn-2', 'delta': '新来的一段\n',
      });
      await settle(tester);

      // ★ 2026-10-13：按钮改成**只有图标的小圆圈**（用户要求
      //   「有新内容占的空间太大了，应该变成一个小圆圈按钮」）——
      //   所以按 icon 找，不再按文字找。
      // ★ 2026-10-25：图标随 Cupertino 化换过（旧 Material
      //   `Icons.arrow_downward_rounded`）—— **只换 finder，断言未动**。
      final newContent = find.byIcon(CupertinoIcons.arrow_down);
      expect(newContent, findsOneWidget,
          reason: '用户上滑后仍源源不断来字，没有提示他会以为内容丢了');

      // 点它 → 回到跟随状态，提示消失
      await tester.tap(newContent);
      await settle(tester);
      expect(find.byIcon(CupertinoIcons.arrow_down), findsNothing,
          reason: '回到底部后提示必须消失 —— 否则用户以为又漏看了什么');

      await release(tester);
    });

    testWidgets('★ 没有上滑时不该出现「有新内容」按钮（不制造假提示）',
        (tester) async {
      final c = await freshController();
      installMocks();
      await tester.pumpWidget(wrapScreen(c));
      await settle(tester);
      await startRun(tester);

      push({
        'type': 'step_started', 'ts': 0, 'stepId': 'turn-1', 'index': 1,
      });
      for (var i = 0; i < 6; i++) {
        push({
          'type': 'step_delta', 'ts': i, 'stepId': 'turn-1', 'delta': '内容$i\n',
        });
      }
      await settle(tester);

      expect(find.text('有新内容'), findsNothing,
          reason: '视口一直跟着底部时显示「有新内容」只会让人以为漏看了东西');
      await release(tester);
    });
  });

  // ==================================================================
  // 3. 清理：Timer 不泄漏
  // ==================================================================

  group('★ 生命周期', () {
    testWidgets('★★ dispose 之后 16ms 定时器必须已取消（不能对着死 State 跑）',
        (tester) async {
      final c = await freshController();
      installMocks();
      await tester.pumpWidget(wrapScreen(c));
      await settle(tester);
      await startRun(tester);

      push({
        'type': 'step_started', 'ts': 0, 'stepId': 'turn-1', 'index': 1,
      });
      push({
        'type': 'step_delta', 'ts': 1, 'stepId': 'turn-1', 'delta': 'abc',
      });
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('abc'), findsOneWidget);

      // 前提：定时器此刻**确实活着**（否则下面的断言是空话）
      final state = tester.state<State<ChatScreen>>(find.byType(ChatScreen));
      expect(
        (state as dynamic).hasFlushTimer,
        isTrue,
        reason: '前提：逐字进行中，16ms 帧定时器应当在跑',
      );

      // 把页面换掉 = dispose
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await settle(tester);

      // ★★ 核心断言：定时器**已经取消** ★★
      //
      // ## 为什么必须直接看计时器状态，而不是"看有没有异常"
      //
      // 我先写的是"dispose 后 takeException 应为 null" —— 那条**测不出泄漏**：
      // 定时器还在，但缓冲已经空了，`_flushDeltas` 第一行就 return，
      // 于是既不 setState 也不抛异常。测试全绿，代码却在泄漏。
      // （这正是"绿测试保护不了错误代码"的典型：断言要盯着真实机制。）
      //
      // `Timer.periodic` 的问题在于它**不受 widget 生命周期管理**：
      // 不取消的话，离开页面后它每 16ms 还在跑，闭包持有 State ⇒
      // 整个 State 树无法回收。
      expect(
        (state as dynamic).hasFlushTimer,
        isFalse,
        reason: 'dispose 后 16ms 定时器仍在活动 —— 必须在 dispose 里 '
            '_flushTimer?.cancel()，否则每 16ms 泄漏一次回调',
      );

      // 再推进一大段时间：残留定时器还会继续触发
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);

      gate?.complete();
    });

    testWidgets('★ 切会话后缓冲被清空（旧会话的字不得并进新会话）',
        (tester) async {
      final c = await freshController();
      // ★ 2026-11-17：会话列表由本文件 mock 提供（之前恒为空 ⇒ 抽屉里没有可点的会话）。
      //   这里播两条，切到 B —— 与 session_switch_resume_test 同一套打法。
      sessions = [
        {'id': 'sess-A', 'title': '会话 A', 'updatedAt': 2000},
        {'id': 'sess-B', 'title': '会话 B', 'updatedAt': 1000},
      ];
      installMocks();
      await tester.pumpWidget(wrapScreen(c));
      await settle(tester);
      await startRun(tester);

      push({
        'type': 'step_started', 'ts': 0, 'stepId': 'turn-1', 'index': 1,
      });
      // ★ 只推到缓冲里，**不给它 flush 的机会** —— 模拟"用户恰好在
      //   一次帧窗口中间切走"
      push({
        'type': 'step_delta', 'ts': 1, 'stepId': 'turn-1', 'delta': '旧会话残留',
      });

      // 换上下文：切到另一个会话（同样走 _switchContext）
      await switchTo(tester, '会话 B');

      // 现在再推进时钟：残留的缓冲若没被清，会被 flush 出来
      await settle(tester);
      expect(find.textContaining('旧会话残留'), findsNothing,
          reason: '切会话后旧缓冲必须清掉 —— 否则上一个会话的字会串进新会话');

      await release(tester);
    });
  });
}

// ============================================================================
// 假执行器（2026-10-25 mock 基建重接）：走 AgentBridge.executorFactoryForTest
// —— 事件经 handle.events → emitLocalEvent → UI（生产同一条路径）。
// ============================================================================

/// 脚本化执行器：`run()` 立即返回句柄；事件由测试经 [onReady] 给的推送函数
/// **同步**注入（旧夹具是同步的 `sink.success`，本文件的缓冲/时序断言依赖
/// "推完立刻返回"这个性质）；结果在脚本（[onScript]）完成后收尾。
class _FakeExecutor extends LocalAgentExecutor {
  _FakeExecutor({
    required super.workspacePath,
    required super.settings,
    required super.sessionStore,
    super.askGate,
    required this.onScript,
    required this.onReady,
  });

  final Future<void> Function() onScript;
  final void Function(void Function(Map<String, dynamic>) push) onReady;

  @override
  Future<LocalRunHandle> run({
    required String request,
    String? sessionId,
    List<HAttachment> attachments = const [],
    String attachmentBlock = '',
  }) async {
    final controller = StreamController<AgentEvent>.broadcast();
    final done = Completer<AgentRunResult>();
    // ★ 同步推：`controller.add` 调用即返回（投递在微任务里，由 pump 带过去）
    //   —— 与旧 `sink.success` 同形，本文件的"缓冲未 flush"断言靠这个。
    onReady((m) {
      if (!controller.isClosed) controller.add(AgentEvent.fromMap(m));
    });

    // 脚本在句柄返回后的一拍再跑 —— 保证 AgentBridge 已挂上订阅
    //（广播流不缓冲，早推会丢）。
    unawaited(Future<void>(() async {
      await onScript();
      // 与生产同形：result 完成**之前**关流（见 local_agent.dart 的注释）。
      if (!controller.isClosed) unawaited(controller.close());
      if (!done.isCompleted) done.complete(_cannedResult());
    }));

    return LocalRunHandle(
      events: controller.stream,
      result: done.future,
      cancel: () async => true,
    );
  }

  /// 旧 Kotlin mock 的罐头返回值（形状对齐 AgentRunResult）。
  static AgentRunResult _cannedResult() => const AgentRunResult(
        stopReason: '已给出最终回答',
        finalText: '',
        sessionId: 'sess-new',
        totalCachedTokens: 0,
        totalPromptTokens: 0,
        totalOutputTokens: 0,
        turns: <AgentTurn>[],
      );
}
