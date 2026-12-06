// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **V0.4 沙箱环境区**（2026-11-02，对应 #3/T0）—— 真实 API + 诚实降级。
//
// 2026-12-03 用户重新定义「已安装环境」：
//   「沙箱可以装载任意环境，每一次的安装记录，就是这个环境安装了就会显示在
//    这个已安装环境里面。这是一个列表，右侧可以点击移除。意思是**不要在这里
//    显示没有安装的环境**。」
// ⇒ 本文件钉住：已安装列表只出现**真装了的**；未安装的只在「+ 安装环境」
//    弹层里；右侧「移除」真调卸载。
//
// 另钉住：成功/失败/未校验版本、container 档位未实现、高风险文案原样、
// 通道未实现降级、项目认不出。断言抓缺陷（不是"有文字就算过"）。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:heracles/services/sandbox_service.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/sandbox_env_section.dart';

class _FakeSandbox extends SandboxService {
  _FakeSandbox({
    required this.profile,
    this.throwOnProfile = false,
    this.installResults = const <String, SandboxEnvInstallResult>{},
    this.uninstallOk = true,
  });

  SandboxEnvProfile profile;
  final bool throwOnProfile;
  final Map<String, SandboxEnvInstallResult> installResults;
  final bool uninstallOk;

  @override
  Future<SandboxEnvProfile> envProfile() async {
    if (throwOnProfile) {
      throw Exception('未知方法 envProfile');
    }
    return profile;
  }

  @override
  Future<SandboxEnvInstallResult> installEnv(String name) async {
    final r = installResults[name];
    if (r != null && r.ok) {
      profile = SandboxEnvProfile(
        isolationTier: profile.isolationTier,
        tierImplemented: profile.tierImplemented,
        tierNote: profile.tierNote,
        whitelistOnly: profile.whitelistOnly,
        allowAllOutbound: profile.allowAllOutbound,
        riskLevel: profile.riskLevel,
        riskNote: profile.riskNote,
        hosts: profile.hosts,
        proxy: profile.proxy,
        envs: <String>[...profile.envs, name],
      );
    }
    return r ?? const SandboxEnvInstallResult(ok: false, error: '未配置结果');
  }

  @override
  Future<SandboxEnvInstallResult> uninstallEnv(String name) async {
    if (uninstallOk) {
      profile = SandboxEnvProfile(
        isolationTier: profile.isolationTier,
        tierImplemented: profile.tierImplemented,
        tierNote: profile.tierNote,
        whitelistOnly: profile.whitelistOnly,
        allowAllOutbound: profile.allowAllOutbound,
        riskLevel: profile.riskLevel,
        riskNote: profile.riskNote,
        hosts: profile.hosts,
        proxy: profile.proxy,
        envs: profile.envs.where((e) => e != name).toList(),
      );
      return const SandboxEnvInstallResult(ok: true, name: 'x');
    }
    return const SandboxEnvInstallResult(ok: false, error: '移除失败：环境不支持卸载');
  }

  @override
  Future<List<String>> detectProjectEnv(List<String> fileNames) async =>
      const <String>[];
}

SandboxEnvProfile _profile({
  String tier = 'process',
  bool implemented = true,
  String? tierNote,
  bool allowAll = false,
  String risk = 'low',
  String riskNote = '强制力为策略级（代理环境变量 + 包管理器配置 + DNS 约束），非硬隔离',
  List<String> envs = const <String>[],
}) =>
    SandboxEnvProfile(
      isolationTier: tier,
      tierImplemented: implemented,
      tierNote: tierNote,
      whitelistOnly: !allowAll,
      allowAllOutbound: allowAll,
      riskLevel: risk,
      riskNote: riskNote,
      hosts: const <String>['registry.npmjs.org', 'pypi.org'],
      proxy: 'http://127.0.0.1:8899',
      envs: envs,
    );

Widget _wrap(Widget child) => MaterialApp(
      theme: buildHeraclesTheme(),
      builder: (context, inner) => HueScope(
        hue: Hue.darkHue,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

/// 打开「+ 安装环境」弹层并点一个配方。
Future<void> _installViaSheet(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(const Key('sandbox-env-install')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('sandbox-env-install-$name')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('★ 已安装列表**只显示装了的**：未安装的环境不许出现在上面',
      (tester) async {
    final fake = _FakeSandbox(
      profile: _profile(envs: const <String>['node']),
    );
    await tester.pumpWidget(_wrap(SandboxEnvSection(service: fake)));
    await tester.pumpAndSettle();

    // node 已装 ⇒ 在列表里，右侧有「移除」
    expect(find.byKey(const Key('sandbox-env-node')), findsOneWidget);
    expect(find.byKey(const Key('sandbox-env-node-status')), findsOneWidget);
    expect(find.byKey(const Key('sandbox-env-node-remove')), findsOneWidget);

    // python3/deno/bun/go 没装 ⇒ **一个都不许**出现在「已安装环境」里
    for (final name in const ['python3', 'deno', 'bun', 'go']) {
      expect(find.byKey(Key('sandbox-env-$name')), findsNothing,
          reason: '没安装的 $name 不许出现在已安装环境列表');
      expect(find.byKey(Key('sandbox-env-$name-status')), findsNothing);
      expect(find.byKey(Key('sandbox-env-$name-remove')), findsNothing);
    }

    // 安装入口是独立的「+」：点开才看得到没装的配方
    expect(find.byKey(const Key('sandbox-env-install')), findsOneWidget);
    await tester.tap(find.byKey(const Key('sandbox-env-install')));
    await tester.pumpAndSettle();
    for (final name in const ['python3', 'deno', 'bun', 'go']) {
      expect(find.byKey(Key('sandbox-env-install-$name')), findsOneWidget,
          reason: '安装弹层里才列出未安装的配方');
    }
    expect(find.byKey(const Key('sandbox-env-install-node')), findsNothing,
        reason: '已安装的不再出现在安装弹层里');
  });

  testWidgets('★★ 安装成功：走真实结果 + 版本校验 + 重查清单（新装的出现）',
      (tester) async {
    final fake = _FakeSandbox(
      profile: _profile(envs: const <String>['node']),
      installResults: const <String, SandboxEnvInstallResult>{
        'python3': SandboxEnvInstallResult(
          ok: true,
          name: 'python3',
          approxBytes: 60 * 1024 * 1024,
          verifiedVersion: '3.12.1',
        ),
      },
    );
    await tester.pumpWidget(_wrap(SandboxEnvSection(service: fake)));
    await tester.pumpAndSettle();

    expect(find.text('已实现（L1 进程级）'), findsOneWidget);
    await _installViaSheet(tester, 'python3');

    final note = tester.widget<Text>(
        find.byKey(const Key('sandbox-env-python3-note')));
    expect(note.data, contains('已安装'));
    expect(note.data, contains('版本 3.12.1'));
    expect(note.data, contains('60 MB'));
    // 重查后状态变已安装：出现在「已安装环境」列表
    final status = tester.widget<Text>(
        find.byKey(const Key('sandbox-env-python3-status')));
    expect(status.data, '已安装');
    expect(find.byKey(const Key('sandbox-env-python3-remove')), findsOneWidget);
  });

  testWidgets('★★ 安装失败：显示 error 人话，绝不显示成功、不进已安装列表',
      (tester) async {
    final fake = _FakeSandbox(
      profile: _profile(envs: const <String>['node']),
      installResults: const <String, SandboxEnvInstallResult>{
        'go': SandboxEnvInstallResult(
          ok: false,
          name: 'go',
          error: '下载失败：网络不可达（可重试）',
        ),
      },
    );
    await tester.pumpWidget(_wrap(SandboxEnvSection(service: fake)));
    await tester.pumpAndSettle();

    await _installViaSheet(tester, 'go');

    final note =
        tester.widget<Text>(find.byKey(const Key('sandbox-env-go-note')));
    expect(note.data, contains('安装失败'));
    expect(note.data, contains('网络不可达'));
    expect(note.data, isNot(contains('已安装')), reason: '失败绝不许写成已安装');
    // 失败后仍不在「已安装环境」列表里
    expect(find.byKey(const Key('sandbox-env-go-status')), findsNothing);
    expect(find.byKey(const Key('sandbox-env-go-remove')), findsNothing);
  });

  testWidgets('★★ verifiedVersion==null ⇒ 显示「未校验」，不编版本号', (tester) async {
    final fake = _FakeSandbox(
      profile: _profile(),
      installResults: const <String, SandboxEnvInstallResult>{
        'bun': SandboxEnvInstallResult(ok: true, name: 'bun'),
      },
    );
    await tester.pumpWidget(_wrap(SandboxEnvSection(service: fake)));
    await tester.pumpAndSettle();

    await _installViaSheet(tester, 'bun');

    final note =
        tester.widget<Text>(find.byKey(const Key('sandbox-env-bun-note')));
    expect(note.data, contains('版本未校验'));
    expect(note.data, isNot(contains('版本 1')));
  });

  testWidgets('★★ 右侧「移除」真调卸载；移完从列表消失（回到空态）', (tester) async {
    final fake = _FakeSandbox(
      profile: _profile(envs: const <String>['node']),
    );
    await tester.pumpWidget(_wrap(SandboxEnvSection(service: fake)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('sandbox-env-node-remove')));
    await tester.pumpAndSettle();

    final note =
        tester.widget<Text>(find.byKey(const Key('sandbox-env-node-note')));
    expect(note.data, contains('已移除'));
    expect(find.byKey(const Key('sandbox-env-node')), findsNothing,
        reason: '卸载成功后必须从已安装列表消失');
    expect(find.byKey(const Key('sandbox-env-empty')), findsOneWidget,
        reason: '列表空了给空态，不把"没装"再画成一行');
  });

  testWidgets('★★ 移除失败：如实显示原因，环境仍留在列表里（不假装删掉）',
      (tester) async {
    final fake = _FakeSandbox(
      profile: _profile(envs: const <String>['node']),
      uninstallOk: false,
    );
    await tester.pumpWidget(_wrap(SandboxEnvSection(service: fake)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('sandbox-env-node-remove')));
    await tester.pumpAndSettle();

    final note =
        tester.widget<Text>(find.byKey(const Key('sandbox-env-node-note')));
    expect(note.data, contains('移除失败'));
    expect(find.byKey(const Key('sandbox-env-node')), findsOneWidget,
        reason: '卸载失败时环境仍在，列表不能把它抹掉');
  });

  testWidgets('★★ container 档位：显示未实现 + note，且不给安装/移除入口',
      (tester) async {
    final fake = _FakeSandbox(
      profile: _profile(
        tier: 'container',
        implemented: false,
        tierNote: 'L2 容器隔离尚未实现，当前仅提供 L1 进程级',
        envs: const <String>['node'],
      ),
    );
    await tester.pumpWidget(_wrap(SandboxEnvSection(service: fake)));
    await tester.pumpAndSettle();

    final tier =
        tester.widget<Text>(find.byKey(const Key('sandbox-env-tier')));
    expect(tier.data, contains('未实现'));
    expect(find.byKey(const Key('sandbox-env-tier-note')), findsOneWidget);
    // 安装入口禁用（点击不弹层）
    final add = tester
        .widget<IconButton>(find.byKey(const Key('sandbox-env-install')));
    expect(add.onPressed, isNull, reason: '未实现的隔离档不许给安装入口');
    // 已安装行的「移除」也禁用
    final remove = tester.widget<TextButton>(
        find.byKey(const Key('sandbox-env-node-remove')));
    expect(remove.onPressed, isNull, reason: '未实现的隔离档不许给卸载按钮');
  });

  testWidgets('★★ 自由出网 + high 风险：风险标 + riskNote 原样（含"策略级，非硬隔离"）',
      (tester) async {
    final fake = _FakeSandbox(
      profile: _profile(
        allowAll: true,
        risk: 'high',
        riskNote: '允许自由出网：Agent 可能被提示注入外带数据；强制力为策略级，非硬隔离',
      ),
    );
    await tester.pumpWidget(_wrap(SandboxEnvSection(service: fake)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('sandbox-env-risk-badge')), findsOneWidget);
    final note = tester
        .widget<Text>(find.byKey(const Key('sandbox-env-risk-note')));
    expect(note.data, contains('策略级，非硬隔离'));
    final net =
        tester.widget<Text>(find.byKey(const Key('sandbox-env-network')));
    expect(net.data, contains('自由出网'));
  });

  testWidgets('★★ 通道未实现 ⇒ 「当前版本不支持环境管理」+ 原因（不画假开关）',
      (tester) async {
    final fake = _FakeSandbox(profile: _profile(), throwOnProfile: true);
    await tester.pumpWidget(_wrap(SandboxEnvSection(service: fake)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('sandbox-env-degrade')), findsOneWidget);
    expect(find.textContaining('当前版本不支持环境管理'), findsWidgets);
    expect(find.byKey(const Key('sandbox-env-install')), findsNothing,
        reason: '降级时不许出现可点的安装假开关');
    expect(find.byKey(const Key('sandbox-env-node-remove')), findsNothing,
        reason: '降级时不许出现可点的卸载假开关');
  });

  testWidgets('★ 项目认不出 ⇒ 显示「认不出项目类型」，不猜命令', (tester) async {
    final fake = _FakeSandbox(profile: _profile());
    await tester.pumpWidget(_wrap(SandboxEnvSection(service: fake)));
    await tester.pumpAndSettle();

    final project =
        tester.widget<Text>(find.byKey(const Key('sandbox-env-project')));
    expect(project.data, contains('认不出项目类型'));
  });
}
