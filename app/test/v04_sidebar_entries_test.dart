// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **V0.4 技能 / MCP / 自动化 三页**（2026-11-02，对应 #4/T1）。
//
// 钉住：接口未接通时如实降级、不假保存、不假数据；
// 自动化：保存后**重新读回**再渲染（不乐观假成功）；文案不得写"到点自动执行"。

import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:heracles/models/view_options.dart';
import 'package:heracles/screens/settings_screen.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/screens/robot_access_screen.dart';
import 'package:heracles/screens/search_settings_screen.dart';
import 'package:heracles/services/search_config_service.dart';
import 'package:heracles/services/skills_service.dart';
import 'package:heracles/widgets/workspace_drawer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/theme/elastic_switch.dart';
import 'package:heracles/theme/stretch_segmented.dart';
import 'package:heracles/widgets/bw_approval.dart';
import 'support/secure_storage_mock.dart';
import 'package:heracles/screens/automation_screen.dart';
import 'package:heracles/screens/mcp_screen.dart';
import 'package:heracles/screens/skills_screen.dart';
import 'package:heracles/services/mcp_service.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles_backend/heracles_backend.dart'
    show ContractMcp, McpServerConfig;

Widget _wrap(Widget child) => MaterialApp(
      theme: buildHeraclesTheme(),
      builder: (context, inner) => HueScope(
        hue: Hue.darkHue,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: child,
    );

void main() {
  // ---- 技能页（2026-11-03 接真数据：SkillsService） ----

  /// 假技能通道：快照可配；启停会**改内部快照**（模拟后端落盘），
  /// 页面重读后才能看到新状态 —— 用来钉“结果以重读为准，不乐观置位”。
  testWidgets('★★ 技能页：列表条数与通道数据一致 + 启停以重读为准',
      (tester) async {
    final svc = _FakeSkillsService(SkillsSnapshot(
      builtin: [
        SkillView(
            name: '翻译',
            description: '中英互译',
            source: 'builtin',
            enabled: true,
            path: '/b/1'),
        SkillView(
            name: '审阅',
            description: '',
            source: 'builtin',
            enabled: false,
            path: '/b/2'),
      ],
      user: [
        SkillView(
            name: 'deploy',
            description: '部署脚本',
            source: 'user',
            enabled: false,
            path: '/u/1'),
      ],
      errors: const ['SKILL.md 缺 name 字段：/u/broken'],
    ));
    await tester.pumpWidget(_wrap(SkillsScreen(service: svc)));
    await tester.pumpAndSettle();

    // 条数与通道数据一致（组标签计数 + 行 Key）
    expect(find.text('内置技能（2）'), findsOneWidget);
    expect(find.text('用户技能（1）'), findsOneWidget);
    expect(find.byKey(const Key('skills-row-翻译')), findsOneWidget);
    expect(find.byKey(const Key('skills-row-审阅')), findsOneWidget);
    expect(find.byKey(const Key('skills-row-deploy')), findsOneWidget);
    // snap.errors（非法 SKILL.md）必须显示（§12 原话）
    expect(find.byKey(const Key('skills-errors')), findsOneWidget);
    expect(find.textContaining('SKILL.md 缺 name 字段'), findsOneWidget);
    // description 为空 ⇒ 写“（无说明）”，不留空行
    expect(find.text('（无说明）'), findsOneWidget);

    // 启停：点「翻译」开关 ⇒ 调通道 ⇒ **重读后**开关变 false
    // （假服务已把快照落成 false；若页面乐观置位/不重读，这里抓得住）
    await tester.tap(find.byKey(const Key('skills-switch-翻译')));
    await tester.pumpAndSettle();
    expect(svc.toggleCalls, 1, reason: '开关必须真的调 setSkillEnabled');
    final sw = tester.widget<ElasticSwitch>(
        find.byKey(const Key('skills-switch-翻译')));
    expect(sw.value, isFalse,
        reason: '开关状态来自重读结果 —— 不许本地点一下就当已生效');

    // ★ 2026-11-27：安装入口已落地（技能是全局的）—— 这里钉「按钮在」
    //   而不是原来的「不许有按钮」。
    expect(find.byKey(const Key('skills-install')), findsOneWidget,
        reason: '安装入口必须真的在（不再是"下一批"占位）');
    expect(find.textContaining('下一批'), findsNothing,
        reason: '占位文案必须消失');
    // 权限说明照旧（这是安全边界，属于决策必需事实）
    expect(find.textContaining('不绕过工具审批门禁'), findsOneWidget);
  });

  testWidgets('★ 技能页：通道异常 ⇒ 降级如实（skills-unavailable），不编列表',
      (tester) async {
    final svc = _FakeSkillsService(SkillsSnapshot(
      builtin: const [],
      user: const [],
      errors: const [],
    ));
    svc.throwOnList = true;
    await tester.pumpWidget(_wrap(SkillsScreen(service: svc)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('skills-unavailable')), findsOneWidget,
        reason: '整次调用抛异常 ⇒ 降级说明，不许显示半真半假的清单');
    expect(find.byType(ElasticSwitch), findsNothing,
        reason: '没有数据就没有开关 —— 假开关比没有开关更伤信任');
  });

  // ★ 2026-11-27：MCP 页从「摆设」改成真接 McpService。原用例钉的是
  //   「提交必须明确失败、不许假保存」—— 现在保存是**真的**，所以改成钉
  //   「真的落盘 + 列表以重读为准 + 真能删」。
  // ★ 2026-11-27 用户报的 bug：「添加 mcp 返回上一级不是返回到 mcp 服务器」。
  //   表单是同页状态，系统返回键以前会把整个 McpScreen 弹掉。现在必须
  //   **先回列表**，再按一次才离开本页。
  testWidgets('★★ MCP：编辑中按返回 ⇒ 回到 MCP 列表（不退出本页）', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(800, 1500));
    final svc = _FakeMcpService()
      ..servers = [
        const McpServerConfig(
            name: 'srv', transport: 'http', url: 'https://example.com/mcp')
      ];

    // 外层套一个可被 pop 的路由，才能验证"有没有真的退出本页"。
    await tester.pumpWidget(_wrap(
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const Key('open-mcp'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => McpScreen(service: svc),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('open-mcp')));
    await tester.pumpAndSettle();

    // 进新增表单
    await tester.tap(find.byKey(const Key('mcp-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mcp-name')), findsOneWidget,
        reason: '应进入编辑表单');

    // 按左上角「返回」⇒ 必须回到列表（仍在 MCP 页）
    await tester.tap(find.byKey(const Key('mcp-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mcp-name')), findsNothing,
        reason: '表单应被撤销');
    expect(find.byKey(const Key('mcp-row-srv')), findsOneWidget,
        reason: '★ 必须回到 MCP 服务器列表，而不是退出到上一个页面');

    // 再按一次才真正离开本页
    await tester.tap(find.byKey(const Key('mcp-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('open-mcp')), findsOneWidget,
        reason: '列表态按返回才退出本页');
  });

  testWidgets('★★ MCP：保存真的落盘、列表以重读为准、能删', (tester) async {
    // 编辑表单现在有 5 个 48dp 输入框 + label，默认 800×600 装不下。
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(800, 1500));
    final svc = _FakeMcpService();
    await tester.pumpWidget(_wrap(McpScreen(service: svc)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('mcp-empty')), findsOneWidget);

    // 打开新增表单
    await tester.tap(find.byKey(const Key('mcp-add')));
    await tester.pumpAndSettle();

    // ★ §4 唯一形态：分档 = StretchSegmented、开关 = ElasticSwitch
    expect(find.byType(StretchSegmented), findsOneWidget,
        reason: '传输方式（stdio/http）必须用 StretchSegmented');
    expect(find.byType(ElasticSwitch), findsOneWidget,
        reason: '启用开关必须用 ElasticSwitch');

    await tester.enterText(find.byKey(const Key('mcp-name')), 'demo');
    await tester.tap(find.text('http'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('mcp-url')), 'https://example.com/mcp');
    await tester.ensureVisible(find.byKey(const Key('mcp-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mcp-save')));
    await tester.pumpAndSettle();

    // 1) 真的写进服务层
    expect(svc.servers.length, 1, reason: '保存必须真的调用 saveServer');
    expect(svc.servers.first.name, 'demo');
    // 2) 列表来自**重读**（不是本地乐观插入）
    expect(find.byKey(const Key('mcp-row-demo')), findsOneWidget);
    expect(find.byKey(const Key('mcp-empty')), findsNothing);

    // 3) 删除也真的走服务层，且列表跟着变
    await tester.tap(find.byKey(const Key('mcp-delete-demo')));
    await tester.pumpAndSettle();
    expect(svc.servers, isEmpty);
    expect(find.byKey(const Key('mcp-empty')), findsOneWidget);
  });

  testWidgets('★★ MCP：保存被服务层拒绝时如实显示原因，不强装成功', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(800, 1500));
    final svc = _FakeMcpService()..rejectSave = '名字重复';
    await tester.pumpWidget(_wrap(McpScreen(service: svc)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mcp-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('mcp-name')), 'dup');
    await tester.ensureVisible(find.byKey(const Key('mcp-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mcp-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('mcp-error')), findsOneWidget);
    expect(find.textContaining('名字重复'), findsOneWidget);
    expect(find.byKey(const Key('mcp-row-dup')), findsNothing,
        reason: '被拒绝的配置不许出现在列表里');
  });

  testWidgets('★★ MCP：连接测试结果如实显示，不假报连上', (tester) async {
    final svc = _FakeMcpService()
      ..servers = [
        const McpServerConfig(
            name: 'srv', transport: 'http', url: 'https://example.com/mcp')
      ];
    svc.testError = '连接超时（5 秒）';
    await tester.pumpWidget(_wrap(McpScreen(service: svc)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('mcp-test-srv')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('mcp-test-result-srv')), findsOneWidget);
    expect(find.textContaining('连接超时'), findsOneWidget);
    expect(find.textContaining('已连接'), findsNothing,
        reason: '连接失败时绝不许显示"已连接"');
  });

  testWidgets('★★ 自动化：保存后重新读回再渲染（不乐观假成功）', (tester) async {
    var stored = '[]';
    var saveCalls = 0;
    await tester.pumpWidget(_wrap(AutomationScreen(
      load: () async => stored,
      save: (json) async {
        saveCalls++;
        stored = json; // 模拟后端写入
        return true;
      },
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('automation-empty')), findsOneWidget);
    // 语义红线文案（后端 §12，2026-11-02 改口径）：
    //   到点写"待执行"标记；App 没打开时只提醒，下次打开/回到 App 时执行。
    expect(find.textContaining('到点后在你下次打开/回到 App 时自动执行'),
        findsOneWidget,
        reason: '文案必须照后端 §12 写清"下次打开/回到 App 才执行"');
    expect(find.textContaining('App 没打开时只提醒'), findsOneWidget,
        reason: '必须说清 App 没打开时只提醒 —— 否则用户以为后台会自动跑');
    expect(find.textContaining('到点自动执行'), findsNothing,
        reason: '不许承诺"到点自动执行"（没有任何后台自动跑的路径）');

    await tester.tap(find.byKey(const Key('automation-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('automation-title')), '喝水');
    await tester.enterText(find.byKey(const Key('automation-prompt')), '提醒喝水');
    await tester.enterText(find.byKey(const Key('automation-interval')), '30');
    // ★ 2026-11-27：输入框改成「标题在上 + 48dp 定高」后表单更高了；
    //   抽屉内部可滚动（新契约），所以点保存前必须先滚到可见。
    await tester.ensureVisible(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(saveCalls, 1);
    // 读回后渲染：标题来自 stored（不是本地乐观插入）
    expect(find.text('喝水'), findsOneWidget);
    expect(find.textContaining('每 30 分钟'), findsOneWidget);
    final decoded = jsonDecode(stored) as List;
    expect(decoded.length, 1);
  });

  testWidgets('★★ 自动化：cron 入口置灰 + 明说未实现（不许静默忽略）', (tester) async {
    await tester.pumpWidget(_wrap(AutomationScreen(
      load: () async => '[]',
      save: (_) async => true,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('automation-add')));
    await tester.pumpAndSettle();

    // ① 入口在：用户要能看见"有 cron 这回事"，而不是被悄悄抹掉
    expect(find.byKey(const Key('automation-cron-disabled')), findsOneWidget,
        reason: 'cron 入口不许静默消失 —— 要置灰并说明，而不是藏起来');

    // ② 明说未实现（一句就够；静默置灰会被当成"没配对"）
    expect(find.byKey(const Key('automation-cron-note')), findsOneWidget,
        reason: '必须写明 cron 未实现，不许静默忽略');
    expect(find.text('按 cron 表达式'), findsOneWidget);

    // ③ 真的不可用：ElasticSwitch（§4.1 开关唯一形态，组件类型断言）
    //    onChanged == null（点不动）且恒为关
    expect(find.byType(BwSheetShell), findsOneWidget,
        reason: '新建表单必须是上拉抽屉（§4.4 弹层唯一形态），不是居中对话框');
    final sw = tester.widget<ElasticSwitch>(
      find.descendant(
        of: find.byKey(const Key('automation-cron-disabled')),
        matching: find.byType(ElasticSwitch),
      ),
    );
    expect(sw.onChanged, isNull,
        reason: 'cron 必须真的不可用 —— 能打开却没有调度实现，'
            '等于给用户一条永远不跑的任务');
    expect(sw.value, isFalse, reason: 'cron 不允许处于"已启用"状态');

    // ④ 没有可填 cron 的输入框：只有 标题/提示词/间隔 三个。
    //    这条防"以后有人顺手把 cron 输入加回来"。
    expect(find.byType(TextField), findsNWidgets(3),
        reason: '对话框只应有 标题/提示词/间隔 三个输入；'
            '多一个就意味着 cron 又被放开了');
  });

  testWidgets('★★ 自动化：保存失败 ⇒ 显示原因且列表不新增（不假成功）', (tester) async {
    await tester.pumpWidget(_wrap(AutomationScreen(
      load: () async => '[]',
      save: (_) async => false,
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('automation-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('automation-title')), '失败任务');
    await tester.enterText(find.byKey(const Key('automation-prompt')), 'x');
    await tester.enterText(find.byKey(const Key('automation-interval')), '10');
    await tester.ensureVisible(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('automation-error')), findsOneWidget);
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(find.text('失败任务'), findsNothing, reason: '保存失败不许把任务插进列表');
  });

testWidgets('★★ 抽屉：三行按序出现（自动化 → Skill → MCP），点击各自回调', (tester) async {
  var openAutomation = 0, openSkills = 0, openMcp = 0;
  await tester.pumpWidget(_wrap(_drawer(
    onAutomation: () => openAutomation++,
    onSkills: () => openSkills++,
    onMcp: () => openMcp++,
  )));
  await _settleDrawer(tester);

  // Key 精确定位（不用 .first）
  final automationRow = find.byKey(const Key('drawer-nav-automation'));
  final skillsRow = find.byKey(const Key('drawer-nav-skills'));
  final mcpRow = find.byKey(const Key('drawer-nav-mcp'));
  expect(automationRow, findsOneWidget);
  expect(skillsRow, findsOneWidget);
  expect(mcpRow, findsOneWidget);

  // Key 在、文字也必须对（防 Key 挂在错误的行上）
  expect(find.descendant(of: automationRow, matching: find.text('自动化任务')),
      findsOneWidget);
  expect(find.descendant(of: skillsRow, matching: find.text('Skill技能')),
      findsOneWidget);
  expect(find.descendant(of: mcpRow, matching: find.text('MCP 服务器')),
      findsOneWidget);

  // ★ 密度：紧凑菜单行（2026-11-03）—— 行高 ≤56（原设置行规格
  //   vertical lg=20 ⇒ ~70+；收窄到 9 ⇒ 48）。行高回弹即红。
  final hAutomation = tester.getSize(automationRow).height;
  expect(hAutomation, lessThanOrEqualTo(56),
      reason: '导航行必须紧凑（与会话列表行密度看齐）—— 行高超过 56 说明'
          '又套回了设置行的大间距规格');
  expect(hAutomation, greaterThanOrEqualTo(44),
      reason: '太矮会牺牲可点面积 —— 44 是图标砖 30 + 最小呼吸');

  // 顺序：Y 坐标递增 —— 自动化任务 → Skill技能 → MCP 服务器
  final yAutomation = tester.getTopLeft(automationRow).dy;
  final ySkills = tester.getTopLeft(skillsRow).dy;
  final yMcp = tester.getTopLeft(mcpRow).dy;
  expect(yAutomation, lessThan(ySkills),
      reason: '顺序（用户定）：自动化任务 在 Skill 之上');
  expect(ySkills, lessThan(yMcp),
      reason: '顺序（用户定）：Skill 在 MCP 服务器之上');

  // 位置：必须在 _header 之后、_SectionHeader（搜索/添加行）之前 ——
  // 用「工作区」分区标签当锚（它属于 _SectionHeader，必须排在三行之下）
  final sectionLabel = find.text('工作区');
  expect(sectionLabel, findsOneWidget,
      reason: '找不到分区标签 —— _SectionHeader 的结构变了，位置断言要跟着改');
  expect(yMcp, lessThan(tester.getTopLeft(sectionLabel).dy),
      reason: '三行必须插在 _header 之后、_SectionHeader 之前（用户指定的原位）');

  // 点击 → 各自回调（三行互不串扰）
  await tester.tap(automationRow);
  await _settleDrawer(tester);
  await tester.tap(skillsRow);
  await _settleDrawer(tester);
  await tester.tap(mcpRow);
  await _settleDrawer(tester);
  expect(openAutomation, 1, reason: '自动化行必须触发 onOpenAutomation');
  expect(openSkills, 1, reason: 'Skill 行必须触发 onOpenSkills');
  expect(openMcp, 1, reason: 'MCP 行必须触发 onOpenMcp');
});

testWidgets('★★ 抽屉：多选模式下三行不可见（与工作区区块行为一致）', (tester) async {
  await tester.pumpWidget(_wrap(_drawer(
    onAutomation: () {},
    onSkills: () {},
    onMcp: () {},
    // 多选模式要 batch 回调已接线才开得起来（batchWired）
    onBatchDelete: (_) {},
  )));
  await _settleDrawer(tester);

  // 三行先在
  expect(find.byKey(const Key('drawer-nav-automation')), findsOneWidget);

  // 进多选：点 _SectionHeader 的选择按钮（checkmark_square）
  await tester.tap(find.byIcon(CupertinoIcons.checkmark_square));
  await _settleDrawer(tester);

  // 三行隐藏
  expect(find.byKey(const Key('drawer-nav-automation')), findsNothing,
      reason: '多选模式下导航行必须隐藏 —— 与工作区区块行为一致');
  expect(find.byKey(const Key('drawer-nav-skills')), findsNothing);
  expect(find.byKey(const Key('drawer-nav-mcp')), findsNothing);
});

testWidgets('★ 设置页不再有 技能/MCP/自动化 三行（入口移到抽屉，单一入口）',
    (tester) async {
  installSecureStorageMock();
  SharedPreferences.setMockInitialValues({});
  final controller = await SettingsController.load();
  await tester.pumpWidget(_wrap(SettingsScreen(controller: controller)));
  await _settleDrawer(tester);

  expect(find.text('技能'), findsNothing,
      reason: '技能入口已移到抽屉 —— 设置页不许再有（两处维护必漂移）');
  expect(find.text('MCP 服务器'), findsNothing,
      reason: 'MCP 入口已移到抽屉');
  expect(find.text('自动化任务'), findsNothing,
      reason: '自动化入口已移到抽屉');
  // 沙箱行不动（用户明确保留）
  expect(find.text('沙箱'), findsOneWidget,
      reason: '沙箱入口必须留在设置页 —— 用户令"沙箱行不动"');

});
  // ---- 搜索服务设置（2026-11-03，#6：SearchConfigService 已就绪，仅免鉴权） ----

  /// 内存版凭据存储（免 secure storage mock）。
  testWidgets('★★ 搜索服务：未配置态 + 保存成功 + 非法拒绝 + 清除',
      (tester) async {
    await tester.pumpWidget(_wrap(SearchSettingsScreen(
      service: SearchConfigService(store: _MemSearchStore()),
    )));
    await tester.pumpAndSettle();

    // 未配置态
    expect(find.textContaining('未配置'), findsWidgets);

    // 保存成功 → 三态变“已配置 + endpoint 原样”
    await tester.enterText(find.byKey(const Key('search-endpoint')),
        'https://search.example.com/v1');
    await tester.tap(find.byKey(const Key('search-save')));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsOneWidget);
    expect(find.textContaining('https://search.example.com/v1'), findsWidgets);

    // 非法拒绝：save() 的人话原样上屏，不许假成功
    await tester.enterText(
        find.byKey(const Key('search-endpoint')), '不是URL');
    await tester.tap(find.byKey(const Key('search-save')));
    await tester.pumpAndSettle();
    final msg = tester
            .widget<Text>(find.byKey(const Key('search-save-message')))
            .data ??
        '';
    expect(msg.contains('已保存'), isFalse,
        reason: '非法 endpoint 不许显示“已保存”');
    expect(msg, isNotEmpty, reason: 'save() 的拒绝原因（人话）必须上屏');

    // 清除 → 回未配置
    await tester.enterText(find.byKey(const Key('search-endpoint')),
        'https://search.example.com/v1');
    await tester.tap(find.byKey(const Key('search-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('search-clear')));
    await tester.pumpAndSettle();
    expect(find.textContaining('未配置'), findsWidgets);

    // ★ 2026-11-27：假的禁用 API Key 输入框已删除（当前版本仅免鉴权，
    //   放一个永远禁用的框等于画蛇添足）—— 钉住"它不再出现"。
    expect(find.byKey(const Key('search-key-note')), findsNothing,
        reason: '不建 Key 输入框（含假的禁用框）');

    // 清除弹了 toast（2200ms 自收）—— 测试末尾把计时器走完
    await tester.pump(const Duration(milliseconds: 2400));
  });

  testWidgets('★ 机器人接入：三卡 + 两句话术 + OneBot 全禁用（不画假开关）',
      (tester) async {
    // OneBot 卡很高（表单骨架），默认 600 高窗口会把后两张卡留在
    // ListView 之外（根本没 build）—— 放大窗口让三张卡都在。
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(800, 2000));
    await tester.pumpWidget(_wrap(const RobotAccessScreen()));
    await tester.pumpAndSettle();

    // ★ 2026-11-27：假表单（4 个永远禁用的输入框 + 永远不可用的按钮）
    //   已按"没有不必要的说明"整块删掉 —— 现在只有三条通道 + 状态胶囊。
    //   钉住：状态如实、三条通道都在、两条必需事实仍在、**没有假输入框**。
    expect(find.byKey(const Key('robot-onbot-status')), findsOneWidget);
    expect(find.text('QQ（OneBot）'), findsOneWidget);
    expect(find.text('飞书'), findsOneWidget);
    expect(find.text('微信官方'), findsOneWidget);

    // 两条决策必需的事实（用户此前明示保留）
    expect(find.textContaining('手机离线时消息排队'), findsOneWidget);
    expect(find.textContaining('Bot 不能绕过审批'), findsOneWidget);

    // 不许画假表单：任何输入框 / 开关都是"看起来能用其实不能用"
    expect(find.byType(TextField), findsNothing,
        reason: '通道未接通 ⇒ 不许画假输入框');
    expect(find.byType(ElasticSwitch), findsNothing,
        reason: '通道未接通 ⇒ 不许画假开关');
  });
}

WorkspaceDrawer _drawer({
  VoidCallback? onAutomation,
  VoidCallback? onSkills,
  VoidCallback? onMcp,
  void Function(List<(String, String)> items)? onBatchDelete,
}) =>
    WorkspaceDrawer(
      workspaces: const [],
      onSelectSession: (_, _) {},
      onNewSession: (_) {},
      onOpenSettings: () {},
      viewOptions: const ViewOptions(),
      onViewOptionsChanged: (_) {},
      searchQuery: '',
      onSearchChanged: (_) {},
      onOpenAutomation: onAutomation,
      onOpenSkills: onSkills,
      onOpenMcp: onMcp,
      onBatchDeleteSessions: onBatchDelete,
    );


/// ★ 不用 `pumpAndSettle`：抽屉里有常驻动画（loading 态的转圈）会超时
///   （`workspace_drawer_add_menu_test.dart` 同款手法 —— 固定推虚拟时钟）。
Future<void> _settleDrawer(WidgetTester tester, {int times = 10}) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

class _FakeSkillsService extends SkillsService {
    _FakeSkillsService(this.snap) : super();
    SkillsSnapshot snap;
    int toggleCalls = 0;
    bool throwOnList = false;

    @override
    Future<SkillsSnapshot> listSkills() async {
      if (throwOnList) throw Exception('通道炸了');
      return snap;
    }

    @override
    Future<SkillOpResult> setSkillEnabled(String name, bool enabled) async {
      toggleCalls++;
      SkillView repl(SkillView v) => v.name == name
          ? SkillView(
              name: v.name,
              description: v.description,
              source: v.source,
              enabled: enabled,
              path: v.path)
          : v;
      snap = SkillsSnapshot(
        builtin: [for (final v in snap.builtin) repl(v)],
        user: [for (final v in snap.user) repl(v)],
        errors: snap.errors,
      );
      return const SkillOpResult.ok();
    }
  }

class _MemSearchStore implements SearchCredStore {
    final _m = <String, String>{};
    @override
    Future<String?> read(String key) async => _m[key];
    @override
    Future<void> write(String key, String value) async {
      _m[key] = value;
    }
    @override
    Future<void> delete(String key) async {
      _m.remove(key);
    }
  }

/// McpService 替身：内存里存 servers，保存/删除/测试都走真实方法语义。
///
/// 页面只依赖 `McpService` 的四个方法（list/save/delete/testConnection），
/// 所以继承它并按需覆写即可 —— 不 mock 通道，避免"通道形状对不上"的假绿。
class _FakeMcpService extends McpService {
  _FakeMcpService() : super(backendProbe: false);

  List<McpServerConfig> servers = <McpServerConfig>[];
  String? rejectSave;
  String? testError;

  @override
  Future<List<McpServerConfig>> listServers() async =>
      List<McpServerConfig>.of(servers);

  @override
  Future<McpSaveResult> saveServer(McpServerConfig cfg) async {
    final reject = rejectSave;
    if (reject != null) return McpSaveResult.fail('E_TEST', reject);
    servers = [
      for (final s in servers)
        if (s.name != cfg.name) s,
      cfg,
    ];
    return const McpSaveResult.success();
  }

  @override
  Future<McpDeleteResult> deleteServer(String name) async {
    final before = servers.length;
    servers = [for (final s in servers) if (s.name != name) s];
    return McpDeleteResult(ok: true, deleted: servers.length != before);
  }

  @override
  Future<McpTestResult> testConnection(String name) async {
    final err = testError;
    if (err != null) {
      return McpTestResult(
        status: ContractMcp.statusFailed,
        error: err,
        latencyMs: 120,
      );
    }
    return const McpTestResult(
      status: ContractMcp.statusConnected,
      tools: 3,
      latencyMs: 88,
    );
  }
}
