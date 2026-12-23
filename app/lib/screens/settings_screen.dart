import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:heracles/i18n/l10n.dart';

import '../models/jev.dart';
import '../models/pet_sprite.dart';
import '../models/settings.dart';
import '../services/app_update_service.dart';
import '../services/config_backup_service.dart';
import '../services/agent_bridge.dart';
import '../services/agent_docs_service.dart';
import '../services/device_capabilities.dart' show DeviceChannelClient;
import '../services/global_memory.dart';
import '../services/jev_service.dart';
import '../services/image_gen_config_service.dart';
import '../services/media_gen_config_services.dart';
import '../services/settings_controller.dart';
import '../services/voice_service.dart';
import '../services/wireless_adb_service.dart';
import '../theme/adaptive_layout.dart';
import '../theme/app_theme.dart';
import '../widgets/h_ui/h_ui.dart';
import '../widgets/provider_test_button.dart';
import '../theme/cupertino_kit.dart';
import '../theme/elastic_switch.dart';
import '../theme/pressable.dart';
import '../theme/stretch_segmented.dart';
import '../theme/theme_reveal.dart';
import '../data/open_source_licenses.dart';
import '../models/token_count.dart';
import '../widgets/model_catalog_row.dart';
import '../widgets/bw_approval.dart';
import '../widgets/bw_model_sheet.dart';
import '../widgets/background_keepalive_card.dart';
// 技能 / MCP / 自动化三页的入口已移到主页抽屉（2026-11-02 用户裁定），
// 这里不再 import（单一入口，避免两处维护）。
import 'robot_access_screen.dart';
import 'search_settings_screen.dart';
import 'agent_files_screen.dart';
import 'jev_settings_screen.dart';
import 'onboarding_wizard.dart';
import 'wireless_adb_screen.dart';
import 'oss_licenses_screen.dart';
import 'voice_settings_screen.dart';
import '../services/sandbox_service.dart';
import '../services/self_signed_http_overrides.dart';
import 'sandbox_screen.dart';

/// 设置主页 —— 分类列表（窄屏全屏 push，宽屏左右 Master-Detail 分栏）。
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.controller,
    this.starredCountLoader,
    this.onOpenStarred,
    this.starredBuilder,
    this.archivedCountLoader,
    this.onOpenArchived,
    this.archivedBuilder,
    this.memorySource,
    this.onCustomizePet,
  });

  final SettingsController controller;

  /// 点击桌面宠物「自定义样式」后跳回主页并预填提示词。
  final VoidCallback? onCustomizePet;

  /// 收藏对话入口：数量借读 + 打开二级页，都由聊天页提供。
  final int Function()? starredCountLoader;
  final Future<void> Function()? onOpenStarred;
  final Widget Function()? starredBuilder;

  /// 已归档对话入口：数量借读 + 打开二级页，都由聊天页提供
  /// （会话数据在它手里）。两者缺一就不画这一行 —— 防"入口在、
  /// 点了没反应"。
  final int Function()? archivedCountLoader;
  final Future<void> Function()? onOpenArchived;
  final Widget Function()? archivedBuilder;

  /// 记忆页数据源（测试注入 mock / 将来由 B1 实现替换）；null = 默认。
  final MemoryDataSource? memorySource;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _selectedId = 'general';

  static const _devOnlyIds = <String>{'agent_files', 'sandbox', 'search'};

  String _effectiveSelectedId(AppSettings s) {
    if (!s.developerMode && _devOnlyIds.contains(_selectedId)) {
      return 'general';
    }
    return _selectedId;
  }

  Widget _buildDetailPage(String id) {
    switch (id) {
      case 'general':
        return GeneralSettingsPage(controller: widget.controller);
      case 'model':
        return ModelSettingsPage(controller: widget.controller);
      case 'appearance':
        return AppearanceSettingsPage(controller: widget.controller);
      case 'pet':
        return PetSettingsPage(
          controller: widget.controller,
          onCustomizePet: widget.onCustomizePet,
        );
      case 'starred':
        return widget.starredBuilder?.call() ??
            GeneralSettingsPage(controller: widget.controller);
      case 'archived':
        return widget.archivedBuilder?.call() ??
            GeneralSettingsPage(controller: widget.controller);
      case 'memory':
        return GlobalMemoryPage(source: widget.memorySource);
      case 'agent_files':
        return const AgentFilesScreen();
      case 'permission':
        return const DevicePermissionPage();
      case 'phone_control':
        return const PhoneControlSettingsPage();
      case 'multi_agent':
        return MultiAgentTeamSettingsPage(controller: widget.controller);
      case 'voice':
        return const VoiceSettingsScreen();
      case 'sandbox':
        return const SandboxScreen();
      case 'search':
        return const SearchSettingsScreen();
      case 'robot':
        return const RobotAccessScreen();
      case 'backup':
        return BackupSettingsPage(controller: widget.controller);
      case 'about':
        return const AboutPage();
      case 'licenses':
        return const OssLicensesScreen();
      default:
        return GeneralSettingsPage(controller: widget.controller);
    }
  }

  /// 构建设置主页的分组卡片列表（宽屏自动左右分栏）。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);

    Widget buildMasterList(AppSettings s, {required bool split}) {
      return ListView(
        padding: const EdgeInsets.only(bottom: HSpace.xl),
        children: [
          _SectionLabel(tr('通用')),
          _GroupCard(
            children: [
              _HomeRow(
                title: tr('通用设置'),
                subtitle: tr('界面字号 · 工作步骤 · 繁忙发送 · 最大轮次'),
                selected: split && _selectedId == 'general',
                showChevron: !split,
                onTap: () => _open(
                  context,
                  split: split,
                  id: 'general',
                  page: GeneralSettingsPage(controller: widget.controller),
                ),
              ),
              _HomeRow(
                title: tr('模型'),
                subtitle: s.effectiveProvider == null
                    ? tr('未选择')
                    : '${s.effectiveProvider!.model.isEmpty ? s.effectiveProvider!.name : '${s.effectiveProvider!.name} · ${s.effectiveProvider!.model}'}'
                          ' · 窗口 ${s.effectiveProvider!.effectiveContextWindow > 0 ? formatTokenCount(s.effectiveProvider!.effectiveContextWindow) : '未设置(默认128K)'}',
                selected: split && _selectedId == 'model',
                showChevron: !split,
                onTap: () => _open(
                  context,
                  split: split,
                  id: 'model',
                  page: ModelSettingsPage(controller: widget.controller),
                ),
              ),
              _HomeRow(
                title: tr('外观'),
                subtitle: s.appearance.label,
                selected: split && _selectedId == 'appearance',
                showChevron: !split,
                onTap: () => _open(
                  context,
                  split: split,
                  id: 'appearance',
                  page: AppearanceSettingsPage(controller: widget.controller),
                ),
              ),
              _HomeRow(
                key: const Key('settings-pet-entry'),
                title: tr('桌面宠物'),
                subtitle: s.petEnabled ? s.activePetSprite.name : tr('已关闭'),
                selected: split && _selectedId == 'pet',
                showChevron: !split,
                onTap: () => _open(
                  context,
                  split: split,
                  id: 'pet',
                  page: PetSettingsPage(
                    controller: widget.controller,
                    onCustomizePet: widget.onCustomizePet,
                  ),
                ),
              ),
            ],
          ),
          _SectionLabel(tr('工作区')),
          _GroupCard(
            children: [
              if (widget.starredCountLoader != null &&
                  widget.onOpenStarred != null)
                _SessionCountEntry(
                  title: tr('收藏对话'),
                  countOf: widget.starredCountLoader!,
                  selected: split && _selectedId == 'starred',
                  showChevron: !split,
                  onOpen: () async {
                    if (split && widget.starredBuilder != null) {
                      setState(() => _selectedId = 'starred');
                      return;
                    }
                    await widget.onOpenStarred!();
                  },
                ),
              if (widget.archivedCountLoader != null &&
                  widget.onOpenArchived != null)
                _SessionCountEntry(
                  title: tr('已归档对话'),
                  countOf: widget.archivedCountLoader!,
                  selected: split && _selectedId == 'archived',
                  showChevron: !split,
                  onOpen: () async {
                    if (split && widget.archivedBuilder != null) {
                      setState(() => _selectedId = 'archived');
                      return;
                    }
                    await widget.onOpenArchived!();
                  },
                ),
              _GlobalMemoryEntry(
                source: widget.memorySource,
                selected: split && _selectedId == 'memory',
                showChevron: !split,
                onOpen: () => _open(
                  context,
                  split: split,
                  id: 'memory',
                  page: GlobalMemoryPage(source: widget.memorySource),
                ),
              ),
              if (s.developerMode)
                _HomeRow(
                  title: tr('Agent 档案'),
                  subtitle: tr('AGENTS.md · SOUL.md · MEMORY.md'),
                  selected: split && _selectedId == 'agent_files',
                  showChevron: !split,
                  onTap: () => _open(
                    context,
                    split: split,
                    id: 'agent_files',
                    page: const AgentFilesScreen(),
                  ),
                ),
            ],
          ),
          _SectionLabel(tr('智能体')),
          _GroupCard(
            children: [
              _PhoneControlEntry(
                selected: split && _selectedId == 'phone_control',
                showChevron: !split,
                onOpen: () => _open(
                  context,
                  split: split,
                  id: 'phone_control',
                  page: const PhoneControlSettingsPage(),
                ),
              ),
              _DevicePermissionEntry(
                selected: split && _selectedId == 'permission',
                showChevron: !split,
                onOpen: () => _open(
                  context,
                  split: split,
                  id: 'permission',
                  page: const DevicePermissionPage(),
                ),
              ),
              _HomeRow(
                key: const Key('settings-multi-agent-team-entry'),
                title: tr('多智能体团队协作'),
                badge: 'Beta',
                subtitle: s.multiAgentEnabled ? tr('已开启') : tr('已关闭'),
                selected: split && _selectedId == 'multi_agent',
                showChevron: !split,
                onTap: () => _open(
                  context,
                  split: split,
                  id: 'multi_agent',
                  page: MultiAgentTeamSettingsPage(
                    controller: widget.controller,
                  ),
                ),
              ),
              _VoiceEntry(
                selected: split && _selectedId == 'voice',
                showChevron: !split,
                onOpen: () => _open(
                  context,
                  split: split,
                  id: 'voice',
                  page: const VoiceSettingsScreen(),
                ),
              ),
              if (s.developerMode)
                _SandboxEntry(
                  selected: split && _selectedId == 'sandbox',
                  showChevron: !split,
                  onOpen: () => _open(
                    context,
                    split: split,
                    id: 'sandbox',
                    page: const SandboxScreen(),
                  ),
                ),
              if (s.developerMode)
                _HomeRow(
                  title: tr('搜索服务'),
                  subtitle: tr('endpoint 配置 · 仅免鉴权'),
                  selected: split && _selectedId == 'search',
                  showChevron: !split,
                  onTap: () => _open(
                    context,
                    split: split,
                    id: 'search',
                    page: const SearchSettingsScreen(),
                  ),
                ),
              _HomeRow(
                title: tr('机器人接入'),
                subtitle: tr('飞书 · QQ · 微信 ClawBot'),
                selected: split && _selectedId == 'robot',
                showChevron: !split,
                onTap: () => _open(
                  context,
                  split: split,
                  id: 'robot',
                  page: const RobotAccessScreen(),
                ),
              ),
            ],
          ),
          _SectionLabel(tr('应用')),
          _GroupCard(
            children: [
              _HomeRow(
                key: const Key('settings-backup-entry'),
                title: tr('备份与导出'),
                subtitle: tr('导出备份 · 恢复备份'),
                selected: split && _selectedId == 'backup',
                showChevron: !split,
                onTap: () => _open(
                  context,
                  split: split,
                  id: 'backup',
                  page: BackupSettingsPage(controller: widget.controller),
                ),
              ),
              _HomeRow(
                title: tr('引导页'),
                subtitle: tr('首次使用流程'),
                onTap: () => _push(
                  context,
                  OnboardingWizard(
                    settings: widget.controller,
                    onDone: () => Navigator.of(context).pop(),
                  ),
                ),
              ),
              _HomeRow(
                title: tr('关于 Heracles'),
                subtitle: tr('Dart 内核'),
                selected: split && _selectedId == 'about',
                showChevron: !split,
                onTap: () => _open(
                  context,
                  split: split,
                  id: 'about',
                  page: const AboutPage(),
                ),
              ),
              _HomeRow(
                title: tr('开源许可'),
                subtitle: '${kOssEntries.length} 个开源项目',
                selected: split && _selectedId == 'licenses',
                showChevron: !split,
                onTap: () => _open(
                  context,
                  split: split,
                  id: 'licenses',
                  page: const OssLicensesScreen(),
                ),
              ),
            ],
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(tr('设置')), leading: _iosBackLeading(context)),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final split =
              AdaptiveLayout.useSettingsSplitWidth(constraints.maxWidth);
          return ValueListenableBuilder<AppSettings>(
            valueListenable: widget.controller,
            builder: (context, s, _) {
              if (!split) {
                return buildMasterList(s, split: false);
              }
              return Row(
                key: const Key('settings-split-layout'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: AdaptiveLayout.settingsMasterWidth,
                    child: buildMasterList(s, split: true),
                  ),
                  VerticalDivider(width: 1, thickness: 1, color: h.border),
                  Expanded(
                    child: ClipRect(
                      child: KeyedSubtree(
                        key: ValueKey('settings-detail-${_effectiveSelectedId(s)}'),
                        child: Navigator(
                          onGenerateRoute: (_) => CupertinoPageRoute<void>(
                            builder: (_) =>
                                _buildDetailPage(_effectiveSelectedId(s)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _open(
    BuildContext context, {
    required bool split,
    required String id,
    required Widget page,
  }) async {
    if (split) {
      setState(() => _selectedId = id);
      return;
    }
    await _push(context, page);
  }

  /// 二级页统一入口（iOS 侧滑路由）。
  Future<void> _push(BuildContext context, Widget page) async {
    await Navigator.of(context).push(CupertinoPageRoute(builder: (_) => page));
  }
}

/// **设备权限入口**（2026-10-16，无线调试/Shizuku/adb 授权引导）。
///
/// ## 用户需求
///
/// > 「接入shizuku获取更高权限 / 接入stellar获取最高权限，
/// >   或者自己通过无线调试获取adb权限操控手机」
///
/// ## 本批范围（用户确认：先做授权引导）
///
/// 检测 + 引导 —— 不做配对执行器（完整 shell 能力下批）。
/// `WRITE_SECURE_SETTINGS` 是无障碍自愈的钥匙（ADR-016，P0），
/// 授权一次三类能力全解锁（pm grant 的效果是复用的）。
/// **设备权限入口行**（2026-10-16，二级页面形态 —— 与「模型」一致）。
///
/// 用户反馈：「设备权限放到二级界面去，跟模型界面一样，
///           不要放到设置界面」—— 主页只放一行入口 + 状态徽章，
///           详情（引导文案、刷新按钮）在二级页。
/// 设置主页「智能体 → 手机操控」独立入口行（实时反映无障碍与悬浮窗就绪状态）。
class _PhoneControlEntry extends StatefulWidget {
  const _PhoneControlEntry({
    required this.onOpen,
    this.selected = false,
    this.showChevron = true,
  });

  final VoidCallback onOpen;
  final bool selected;
  final bool showChevron;

  @override
  State<_PhoneControlEntry> createState() => _PhoneControlEntryState();
}

class _PhoneControlEntryState extends State<_PhoneControlEntry> {
  Map<String, String> _perms = const {};
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final perms = await AgentBridge().devicePermissions();
    if (!mounted) return;
    setState(() {
      _perms = perms;
      _loaded = true;
    });
  }

  String get _subtitle {
    if (!_loaded) return '…';
    final a11y = _perms['accessibility'] == 'granted';
    final overlay = _perms['overlay'] == 'granted';
    if (a11y && overlay) return tr('无障碍 · 悬浮窗已就绪');
    if (a11y) return tr('无障碍已开启 · 悬浮窗未开启');
    if (overlay) return tr('无障碍未开启 · 悬浮窗已开启');
    return tr('未开启');
  }

  @override
  Widget build(BuildContext context) {
    return _HomeRow(
      key: const Key('settings-phone-control-entry'),
      title: tr('手机操控'),
      subtitle: _subtitle,
      selected: widget.selected,
      showChevron: widget.showChevron,
      onTap: () {
        widget.onOpen();
        Future<void>.delayed(const Duration(milliseconds: 300), () {
          if (mounted) unawaited(_refresh());
        });
      },
    );
  }
}

/// **手机操控**独立二级设置页（聚合无障碍服务、悬浮窗小岛、自愈与高级操控通道）。
class PhoneControlSettingsPage extends StatefulWidget {
  const PhoneControlSettingsPage({super.key});

  @override
  State<PhoneControlSettingsPage> createState() =>
      _PhoneControlSettingsPageState();
}

class _PhoneControlSettingsPageState extends State<PhoneControlSettingsPage>
    with WidgetsBindingObserver {
  Map<String, String> _perms = const {};
  bool? _writeSecureGranted;
  bool _loading = true;
  bool _openingSystemPage = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    final st = await AgentBridge().devicePermission();
    final perms = await AgentBridge().devicePermissions();
    if (!mounted) return;
    setState(() {
      _writeSecureGranted = st.writeSecureSettings;
      _perms = perms;
      _loading = false;
    });
  }

  Future<void> _request(String key) async {
    if (_openingSystemPage) return;
    setState(() => _openingSystemPage = true);
    try {
      final r = await AgentBridge().requestPermissionDetailed(key);
      if (!mounted) return;
      if (!r.ok) {
        showIosToast(context, r.error ?? tr('没能打开系统授权界面'));
      }
    } finally {
      if (mounted) {
        setState(() => _openingSystemPage = false);
        unawaited(_refresh());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final a11yGranted = _perms['accessibility'] == 'granted';
    final overlayGranted = _perms['overlay'] == 'granted';

    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text(tr('手机操控')),
        leading: _iosBackLeading(context),
      ),
      body: _loading
          ? const HSkeletonList(groups: 2, rowsPerGroup: 3)
          : ListView(
              padding: const EdgeInsets.only(bottom: HSpace.xl),
              children: [
                _SectionLabel(tr('操控权限')),
                _GroupCard(
                  children: [
                    _GroupedItem(
                      title: tr('无障碍服务'),
                      trailing: ElasticSwitch(
                        key: const Key('phone-control-a11y-switch'),
                        value: a11yGranted,
                        optimistic: false,
                        onChanged: _openingSystemPage
                            ? null
                            : (_) => unawaited(_request('accessibility')),
                      ),
                    ),
                    _GroupedItem(
                      title: tr('悬浮窗'),
                      trailing: ElasticSwitch(
                        key: const Key('phone-control-overlay-switch'),
                        value: overlayGranted,
                        optimistic: false,
                        onChanged: _openingSystemPage
                            ? null
                            : (_) => unawaited(_request('overlay')),
                      ),
                    ),
                    _HomeRow(
                      title: tr('无障碍自愈'),
                      subtitle: _writeSecureGranted == true
                          ? tr('已授权（WRITE_SECURE_SETTINGS）')
                          : tr('未授权 · 通过无线调试或 Shizuku 授予'),
                      onTap: () => Navigator.of(context).push(
                        CupertinoPageRoute<void>(
                          builder: (_) => const WirelessAdbScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
                _SectionLabel(tr('操控通道')),
                _GroupCard(
                  children: [
                    _WirelessAdbEntry(
                      onOpen: () => Navigator.of(context).push(
                        CupertinoPageRoute<void>(
                          builder: (_) => const WirelessAdbScreen(),
                        ),
                      ),
                    ),
                    const _ShellRouteEntry(),
                  ],
                ),
              ],
            ),
    );
  }
}

class _DevicePermissionEntry extends StatefulWidget {
  const _DevicePermissionEntry({
    required this.onOpen,
    this.selected = false,
    this.showChevron = true,
  });

  final VoidCallback onOpen;
  final bool selected;
  final bool showChevron;

  /// 创建设备权限入口行状态。
  @override
  State<_DevicePermissionEntry> createState() => _DevicePermissionEntryState();
}

class _DevicePermissionEntryState extends State<_DevicePermissionEntry> {
  bool? _granted;

  /// N8 总览里「未授权」的项数（allFiles 按设计不计）；null = 无数据。
  int? _deniedCount;

  /// 初始化时拉取当前设备权限状态。
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  /// 查询并刷新设备授权与未开启项数。
  Future<void> _refresh() async {
    final st = await AgentBridge().devicePermission();
    final perms = await AgentBridge().devicePermissions();
    if (!mounted) return;
    setState(() {
      _granted = st.writeSecureSettings;
      if (perms.isNotEmpty) {
        const keys = [
          'notifications',
          'battery',
        ];
        _deniedCount = keys.where((k) => perms[k] == 'denied').length;
      }
    });
  }

  /// 返回副行展示的权限状态摘要文本。
  String get _badge {
    final n = _deniedCount;
    if (n != null) return n == 0 ? tr('全部开启') : '$n 项未开启';
    if (_granted == null) return '…';
    return _granted! ? tr('已授权') : '未授权';
  }

  /// 构建设备权限入口行并在返回后刷新状态。
  @override
  Widget build(BuildContext context) {
    return _HomeRow(
      title: tr('设备权限'),
      // 状态作卡片副行 —— 不进二级页也知道几项没开
      subtitle: _badge,
      selected: widget.selected,
      showChevron: widget.showChevron,
      onTap: () async {
        widget.onOpen();
        // 从二级页返回后刷新状态（用户可能刚执行了授权命令）
        await _refresh();
      },
    );
  }
}

/// **无线 ADB 入口**（2026-12-04）—— 副行显示真实状态：
/// 「未配对 / 已配对未连接 / 已连接 host:port」，不写引导说明。
class _WirelessAdbEntry extends StatefulWidget {
  const _WirelessAdbEntry({required this.onOpen});

  final Future<void> Function() onOpen;

  /// 创建无线 ADB 入口行状态。
  @override
  State<_WirelessAdbEntry> createState() => _WirelessAdbEntryState();
}

class _WirelessAdbEntryState extends State<_WirelessAdbEntry> {
  WirelessAdbStatus? _st;

  /// 初始化时加载无线 ADB 连接状态。
  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  /// 读取最新的无线 ADB 配对与连接状态。
  Future<void> _refresh() async {
    final st = await const WirelessAdbService().status();
    if (mounted) setState(() => _st = st);
  }

  /// 返回副行展示的无线 ADB 状态文本。
  String get _badge {
    final s = _st;
    if (s == null) return '…';
    if (!s.binaryReady) return tr('adb 不可用');
    if (s.host.isNotEmpty && s.port > 0) {
      return s.reachable
          ? '${s.host}:${s.port}'
          : '${tr('已配对，未连接')} ${s.host}:${s.port}';
    }
    return s.paired ? tr('已配对，未连接') : tr('未配对');
  }

  /// 构建无线 ADB 入口行并在返回后刷新。
  @override
  Widget build(BuildContext context) {
    return _HomeRow(
      title: tr('无线 ADB'),
      subtitle: _badge,
      onTap: () async {
        await widget.onOpen();
        if (mounted) await _refresh();
      },
    );
  }
}

/// **设备命令路由 + 自检**（2026-12-04 用户问「连上 Shizuku/Stellar 有什么用」）。
///
/// 不写说明文案：副行直接显示**当前真实路由**（Stellar · ADB / Shizuku /
/// 无线 ADB / 无）；点一下就用当前路由真跑 `id; getprop ro.product.model`，
/// 把真实 stdout 弹出来 —— 有没有用由输出证明，不由文案声称。
class _ShellRouteEntry extends StatefulWidget {
  const _ShellRouteEntry();

  /// 创建设备命令路由入口行状态。
  @override
  State<_ShellRouteEntry> createState() => _ShellRouteEntryState();
}

class _ShellRouteEntryState extends State<_ShellRouteEntry> {
  static const _ch = DeviceChannelClient();
  String _label = '…';
  bool _busy = false;

  /// 初始化时查询当前生效的命令执行路由。
  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  /// 拉取设备命令执行路由标签并刷新显示。
  Future<void> _refresh() async {
    final raw = await _ch.call('shell.route');
    if (!mounted) return;
    setState(() {
      _label = (raw['label'] as String?) ?? '无';
    });
  }

  /// 运行设备命令自检并弹出原始输出底栏。
  Future<void> _selfTest() async {
    if (_busy) return;
    setState(() => _busy = true);
    final raw = await _ch.call('shell.selfTest');
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);
    final code = raw['code'];
    final stdout = (raw['stdout'] as String?)?.trim() ?? '';
    final stderr = (raw['stderr'] as String?)?.trim() ?? '';
    final error = raw['error'] as String?;
    final body = [
      if (stdout.isNotEmpty) stdout,
      if (stderr.isNotEmpty) stderr,
      if (stdout.isEmpty && stderr.isEmpty && error != null) error,
      if (code != null) 'exit=$code',
    ].join('\n');
    final h = Hue.of(context);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => BwSheetShell(
        onDismissRequest: () => Navigator.of(ctx).pop(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            HSpace.lg,
            HSpace.sm,
            HSpace.lg,
            HSpace.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('设备命令自检'),
                style: TextStyle(
                  fontSize: kTitleSize,
                  fontWeight: FontWeight.w600,
                  color: h.text,
                ),
              ),
              const SizedBox(height: HSpace.sm),
              SelectableText(
                body.isEmpty ? tr('没有输出') : body,
                key: const Key('device-shell-selftest-output'),
                style: TextStyle(
                  fontSize: kBodySize,
                  height: 1.45,
                  fontFamily: kMonoFontFamily,
                  fontFamilyFallback: kMonoFallback,
                  color: h.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await _refresh();
  }

  /// 构建设备命令路由入口行。
  @override
  Widget build(BuildContext context) {
    return _HomeRow(
      title: tr('设备命令'),
      subtitle: '$_label${_busy ? ' · ${tr('自检中…')}' : ''}',
      onTap: () => unawaited(_selfTest()),
    );
  }
}

/// **语音识别入口**（2026-10-29）—— 副行带模型状态（未下载 /
/// 下载中 / 已就绪），与设备权限入口同一形态：不进二级页也
/// 知道配没配好；从二级页返回后刷新。
class _VoiceEntry extends StatefulWidget {
  const _VoiceEntry({
    required this.onOpen,
    this.selected = false,
    this.showChevron = true,
  });

  final VoidCallback onOpen;
  final bool selected;
  final bool showChevron;

  /// 创建语音识别入口行状态。
  @override
  State<_VoiceEntry> createState() => _VoiceEntryState();
}

class _VoiceEntryState extends State<_VoiceEntry> {
  final _voice = VoiceModelController.shared();

  /// 初始化时加载语音模型状态并监听变更。
  @override
  void initState() {
    super.initState();
    unawaited(_voice.load());
    _voice.addListener(_onVoiceChanged);
  }

  /// 响应语音模型状态变化并触发界面重建。
  void _onVoiceChanged() {
    if (mounted) setState(() {});
  }

  /// 释放时移除语音控制器监听器。
  @override
  void dispose() {
    _voice.removeListener(_onVoiceChanged);
    super.dispose();
  }

  /// 返回副行展示的语音模型状态摘要。
  String get _badge {
    if (_voice.engineReady) return 'SenseVoiceSmall · 已就绪';
    if (_voice.preparing) return 'SenseVoiceSmall · 准备中';
    if (_voice.installed) return 'SenseVoiceSmall · 已下载';
    if (_voice.downloading) return 'SenseVoiceSmall · 下载中';
    return 'SenseVoiceSmall · 未下载';
  }

  /// 构建语音识别入口行并在返回后刷新安装状态。
  @override
  Widget build(BuildContext context) {
    return _HomeRow(
      title: tr('语音识别'),
      subtitle: _badge,
      selected: widget.selected,
      showChevron: widget.showChevron,
      onTap: () async {
        widget.onOpen();
        _voice.refreshInstalled();
        if (mounted) setState(() {});
      },
    );
  }
}

/// **设备权限二级页**（2026-10-16）—— 检测状态 + 三渠道授权引导。
///
/// ## 本批范围（用户确认：先做授权引导）
///
/// 检测 + 引导 —— 不做配对执行器（完整 shell 能力下批）。
/// `WRITE_SECURE_SETTINGS` 是无障碍自愈的钥匙（ADR-016，P0），
/// 授权一次三类能力全解锁（pm grant 的效果是复用的）。
/// **后台运行二级页**（2026-11-02 用户裁定）：入口在「设备权限」第一行，
/// 点进来是独立页；卡片形态与权限页一致，不再占设置主页。
class BackgroundKeepalivePage extends StatelessWidget {
  const BackgroundKeepalivePage({super.key});

  /// 构建后台运行保活设置二级页。
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('后台运行')),
        leading: _iosBackLeading(context),
      ),
      body: ListView(
        padding: const EdgeInsets.all(HSpace.lg),
        children: [
          const BackgroundKeepaliveCard(),
        ],
      ),
    );
  }
}

class DevicePermissionPage extends StatefulWidget {
  const DevicePermissionPage({super.key});

  /// 创建设备权限二级页状态。
  @override
  State<DevicePermissionPage> createState() => _DevicePermissionPageState();
}

class _DevicePermissionPageState extends State<DevicePermissionPage>
    with WidgetsBindingObserver {
  bool? _granted;
  String _guidance = '';

  /// Shizuku 一键授权进行中（按钮转圈）
  bool _shizukuBusy = false;

  /// Shizuku 授权结果文案 + 成败（成败单独存，不靠文案前缀判断）
  String? _shizukuMsg;
  bool _shizukuOk = false;
  bool _loading = true;

  /// 执行路由诊断（ping / granted / sui）——
  /// 解释「命令执行成功但 Shizuku 显示 0 个已授权应用」
  Map<String, dynamic> _diag = const {};

  /// **编码层自检**进行中（2026-10-17）—— 构建要 1–3 分钟，按钮要能锁住
  bool _selfCheckBusy = false;

  /// 自检报告（逐行：前台服务/shell 路由/工具链/工作区/构建/产物核对）
  String? _selfCheckMsg;

  /// N8 统一权限总览（六项 → granted/denied/unknown）；空 = 通道无数据，
  /// 整段不渲染，不画假状态。
  Map<String, String> _perms = const {};

  /// 系统授权页 / 应用详情页打开中（2026-10-29）：期间全部权限开关禁点，
  /// 否则连点会叠着拉起多个系统意图。
  bool _openingSystemPage = false;

  /// 用户试图关闭一个**App 无权自行撤销**的运行时权限后，记下键与
  /// 展示名：等从系统页回到前台、重查完真实状态再解释一次
  /// （若用户真在系统里关了，开关会自己变关，就不再解释）。
  String? _pendingCloseKey;
  String? _pendingCloseLabel;

  /// 执行路由诊断明细是否展开（默认收起：页面只给结论，
  /// 逐项清单是调试信息，不该整墙糊在用户脸上）。
  bool _diagExpanded = false;

  /// 注册生命周期监听并加载初始权限状态。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  /// 移除生命周期监听并销毁页面状态。
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 从系统授权界面（运行时弹窗/设置页）回到前台 → 立刻重查状态，
  /// 开关跟着真实授权状态走（用户在系统里拒了，开关自己弹回去）。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_refreshThenExplainClose());
    }
  }

  /// 从系统页回到前台：先查真实状态，再决定要不要解释"关不掉"。
  /// 顺序很重要 —— 先刷新，用户真在系统里撤了权限时开关自己就关了，
  /// 这时再弹出"系统不允许 App 自行关闭"就是错的。
  Future<void> _refreshThenExplainClose() async {
    await _refresh();
    final key = _pendingCloseKey;
    if (key == null || !mounted) return;
    _pendingCloseKey = null;
    if (_perms[key] == 'granted') {
      showIosToast(
        context,
        '系统不允许 App 自行关闭权限：「${_pendingCloseLabel ?? key}」'
        '仍是开启状态，请在应用详情页里关闭。',
      );
    }
  }

  /// 拉取设备授权、Shizuku 诊断与六项系统权限状态。
  Future<void> _refresh() async {
    final st = await AgentBridge().devicePermission();
    final perms = await AgentBridge().devicePermissions();
    if (!mounted) return;
    setState(() {
      _granted = st.writeSecureSettings;
      _guidance = st.guidance;
      _diag = st.shizuku;
      _perms = perms;
      _loading = false;
    });
  }

  /// 权限总览卡：每行 名称 + 说明 + 右侧控件。能拨的项一律弹性开关
  /// （拨动拉起系统授权流程，见 [control]）。
  ///
  /// ★ 2026-12-04（用户裁定）：`Shizuku` / `所有文件访问` / `屏幕自动化` /
  ///   `安装未知应用` 四项**点了也开不了**（前两项按设计不申请，后两项
  ///   是厂商预留 / 安装时才申请）—— 直接从权限列表删掉，不留假开关。
  Widget _permOverview(Hue h) {
    const rows = [
      ('media', '文件访问', '读取图片、视频与文件（发送附件、处理素材）'),
      ('camera', '相机', '拍照后直接作为附件发送'),
      ('microphone', '麦克风', '语音输入，把说的话转成文字'),
      ('notifications', '通知', '任务完成与审批请求提醒'),
      // ★ 2026-11-26（用户裁定）：后台长任务 + 本地审批通知的前提，首次进入就该引导。
      ('battery', '电池优化', '设为「无限制」，后台任务和审批提醒才不会被系统杀掉'),
      ('calendar', '日历', '后续自动化任务可能需要读写日历'),
    ];

    // 右侧控件：**能拨的项一律弹性开关** —— 拨开就走系统授权流程
    // （通知弹运行时授权框；无障碍/悬浮窗去各自的系统设置页）。开关的
    // 开/合只绑真实查询结果，用户在系统里拒绝，回来刷新后开关自己弹回去。
    Widget pill(String label, bool filled) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: filled ? h.text : h.surface,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: kBodySize,
            fontWeight: FontWeight.w600,
            color: filled ? h.bg : h.text,
          ),
        ),
      );
    }

    Widget control(String key) {
      final v = _perms[key] ?? 'unknown';

      /// 权限开关统一形态（2026-10-29）：**不乐观预演**（视觉只跟真实查询
      /// 值走，见 ElasticSwitch.optimistic）+ 系统页打开期间禁点。
      Widget toggle({
        required bool value,
        required ValueChanged<bool> onChanged,
      }) => ElasticSwitch(
        value: value,
        optimistic: false,
        onChanged: _openingSystemPage ? null : onChanged,
      );

      // 状态未知：不许画成一个"关着但能拨"的假开关（拨了也没有真实值可查）。
      if (v == 'unknown' &&
          const {
            'media',
            'camera',
            'microphone',
            'calendar',
            'notifications',
            'accessibility',
            'overlay',
          }.contains(key)) {
        return pill('检测中', false);
      }

      // 运行时权限（mic / camera / media / calendar）：拨开走系统授权弹窗；
      // 拨关 —— **Android 不允许 App 自己撤销运行时权限**，只能把用户送去
      // 应用详情页，开关保持真实状态（旧行为会先翻成关，骗人）。
      Widget runtimePerm(String label) => toggle(
        value: v == 'granted',
        onChanged: (want) => unawaited(
          want ? _requestPermission(key) : _explainCannotClose(key, label),
        ),
      );

      switch ((key, v)) {
        case ('media', _):
          return runtimePerm('文件访问');
        case ('camera', _):
          return runtimePerm('相机');
        case ('microphone', _):
          return runtimePerm('麦克风');
        case ('calendar', _):
          return runtimePerm('日历');
        case ('notifications', _):
          return toggle(
            value: v == 'granted',
            onChanged: (want) => unawaited(
              _requestPermission(want ? 'notifications' : 'notificationsOff'),
            ),
          );
        case ('accessibility', _):
          return toggle(
            value: v == 'granted',
            onChanged: (_) => unawaited(_requestPermission('accessibility')),
          );
        case ('overlay', _):
          return toggle(
            value: v == 'granted',
            onChanged: (_) => unawaited(_requestPermission('overlay')),
          );
        case ('battery', _):
          // ★ 2026-11-26（用户裁定）：电池优化白名单。拨开拉起系统「忽略电池优化」页
          //   （ROM 不支持时退到总列表）。开关只跟系统真值走，不乐观预演。
          return toggle(
            value: v == 'granted',
            onChanged: (want) {
              if (want) {
                unawaited(_requestPermission('battery'));
              } else {
                showIosToast(context, tr('如需关闭，请在系统「电池 → 应用 → 无限制」里改回'));
              }
            },
          );
        default:
          return pill('未知', false);
      }
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.xl),
      ),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          // ★ F-A（2026-11-02）：「后台运行」入口行并入本卡（第一行），
          //   视觉归组 —— 点击仍进 BackgroundKeepalivePage（内容不变）。
          KeyedSubtree(
            key: const Key('device-permission-background-row'),
            child: _HomeRow(
              title: tr('后台运行'),
              subtitle: tr('保活状态 · 电池优化 · 自启动'),
              onTap: () => Navigator.of(context).push(
                CupertinoPageRoute(
                  builder: (_) => const BackgroundKeepalivePage(),
                ),
              ),
            ),
          ),
          Divider(height: 1, indent: 18, endIndent: 18, color: h.border),
          // ★ 2026-12-04（用户裁定）：无线 ADB / 设备命令并到「后台运行」
          //   正下方，与后台运行同一张卡、同一行样式 —— 不再单独两张卡。
          KeyedSubtree(
            key: const Key('device-permission-wireless-adb-row'),
            child: _WirelessAdbEntry(
              onOpen: () => Navigator.of(context).push(
                CupertinoPageRoute(builder: (_) => const WirelessAdbScreen()),
              ),
            ),
          ),
          Divider(height: 1, indent: 18, endIndent: 18, color: h.border),
          const KeyedSubtree(
            key: Key('device-permission-shell-route-row'),
            child: _ShellRouteEntry(),
          ),
          for (var i = 0; i < rows.length; i++) ...[
            Divider(height: 1, indent: 18, endIndent: 18, color: h.border),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rows[i].$2,
                          style: TextStyle(fontSize: 15, color: h.text),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          rows[i].$3,
                          style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  control(rows[i].$1),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// **开关拨动 → 拉起系统授权流程**（通知/无障碍/悬浮窗共用）。
  /// 结果不猜：回到前台时 [didChangeAppLifecycleState] 会重查；
  /// 这里再补一次延时重查，覆盖运行时弹窗那种不切生命周期的情况。
  Future<void> _requestPermission(String kind) async {
    if (_openingSystemPage) return;
    setState(() => _openingSystemPage = true);
    try {
      final r = await AgentBridge().requestPermissionDetailed(kind);
      if (!mounted) return;
      if (!r.ok) {
        showIosToast(context, r.error ?? tr('没能打开系统授权界面'));
        return;
      }
      if (r.action == PermissionAction.settingsOpened) {
        // 系统不再弹授权框（永久拒绝/通知总开关关闭等）—— 已把用户送到设置页，
        // 回来重查才是权威；这里明确告诉用户接下来要做什么。
        showIosToast(context, tr('系统不再弹授权框，已打开设置页；请在那里开启'));
      } else if (r.action == PermissionAction.alreadyGranted) {
        showIosToast(context, tr('该权限已经开启'));
      }
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (mounted) await _refresh();
    } finally {
      if (mounted) setState(() => _openingSystemPage = false);
    }
  }

  /// 用户想把一个**已授**的运行时权限关掉（2026-10-29）。
  ///
  /// Android 不允许 App 自行撤销运行时权限 —— 只有用户能在系统设置里关。
  /// 所以这里**不预演、不假翻**：记住意图 → 送去应用详情页 → 回来重查
  /// 后若仍是开启，再由 [_refreshThenExplainClose] 解释一次。
  /// 绝不把"关不掉"画成"已关"。
  Future<void> _explainCannotClose(String key, String label) async {
    _pendingCloseKey = key;
    _pendingCloseLabel = label;
    showIosToast(context, '系统不允许 App 自行关闭权限，请在应用详情页里关闭「$label」');
    await _requestPermission('appSettings');
  }

  /// Shizuku 授权动作（胶囊「去开启」/ 一键授权 / 重新申请共用）：
  /// force=false 走 shizukuGrant（未授权时的一键授权）；force=true
  /// 走 shizukuForceRequest（已授权时强制再弹一次，让 Shizuku 的
  /// 「已授权应用」列表收录本 App —— 2026-10-16 实测问题）。
  Future<void> _runShizuku({required bool force}) async {
    setState(() => _shizukuBusy = true);
    final r = force
        ? await AgentBridge().shizukuForceRequest()
        : await AgentBridge().shizukuGrant();
    if (!mounted) return;
    setState(() {
      _shizukuOk = r.success;
      _shizukuMsg = r.message;
    });
    await _refresh();
    if (!mounted) return;
    setState(() => _shizukuBusy = false);
  }

  /// 授权结果一行（成功绿 / 失败红，纯文字无装饰符号）
  Widget _shizukuMsgLine(Hue h) {
    if (_shizukuMsg == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: HSpace.sm),
      child: Text(
        _shizukuMsg!,
        style: TextStyle(
          fontSize: kBodySize,
          height: 1.45,
          color: _shizukuOk
              ? HColors.successOn(h.dark)
              : HColors.errorOn(h.dark),
        ),
      ),
    );
  }

  /// 构建设备权限总览、授权引导与诊断自检界面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('设备权限')),
        leading: _iosBackLeading(context),
      ),
      body: _loading
          ? const HSkeletonList(groups: 2, rowsPerGroup: 4)
          : ListView(
              padding: const EdgeInsets.all(HSpace.lg),
              children: [
                // ---- F-A（2026-11-02）：「后台运行」入口行**并入权限卡**
                //   （视觉归组，不再单独一张卡割裂）。权限查询为空时才单独
                //   兜底一张卡，保证入口恒在。点击仍进 BackgroundKeepalivePage。
                if (_perms.isNotEmpty)
                  _permOverview(h)
                else
                  _GroupCard(
                    children: [
                      KeyedSubtree(
                        key: const Key('device-permission-background-row'),
                        child: _HomeRow(
                          title: tr('后台运行'),
                          subtitle: tr('保活状态 · 电池优化 · 自启动'),
                          onTap: () => Navigator.of(context).push(
                            CupertinoPageRoute(
                              builder: (_) => const BackgroundKeepalivePage(),
                            ),
                          ),
                        ),
                      ),
                      KeyedSubtree(
                        key: const Key('device-permission-wireless-adb-row'),
                        child: _WirelessAdbEntry(
                          onOpen: () => Navigator.of(context).push(
                            CupertinoPageRoute(
                              builder: (_) => const WirelessAdbScreen(),
                            ),
                          ),
                        ),
                      ),
                      const KeyedSubtree(
                        key: Key('device-permission-shell-route-row'),
                        child: _ShellRouteEntry(),
                      ),
                    ],
                  ),
                if (_granted != null) ...[
                  const SizedBox(height: HSpace.md),
                  Text(
                    '无障碍自愈${_granted == true ? tr('可用') : '不可用'}',
                    style: TextStyle(
                      fontSize: kBodySize,
                      height: 1.5,
                      color: h.textFaint,
                    ),
                  ),
                ],
                // ---- 未授权：授权引导（方式说明 + 一键授权）----
                if (_granted == false && _guidance.isNotEmpty) ...[
                  const SizedBox(height: HSpace.lg),
                  Text(
                    tr('授权引导'),
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: h.text,
                    ),
                  ),
                  const SizedBox(height: HSpace.sm),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(HSpace.md),
                    decoration: BoxDecoration(
                      color: h.surfaceAlt,
                      borderRadius: BorderRadius.circular(HRadius.md),
                      border: Border.all(color: h.border),
                    ),
                    child: Text(
                      _guidance,
                      style: TextStyle(
                        fontSize: kBodySize,
                        height: 1.5,
                        fontFamily: kMonoFontFamily,
                        fontFamilyFallback: kMonoFallback,
                        color: h.text,
                      ),
                    ),
                  ),
                  const SizedBox(height: HSpace.md),
                  SizedBox(
                    width: double.infinity,
                    child: IosButton(
                      label: tr('通过 Shizuku 一键授权'),
                      color: h.accent,
                      busy: _shizukuBusy,
                      onPressed: _shizukuBusy
                          ? null
                          : () => _runShizuku(force: false),
                    ),
                  ),
                  _shizukuMsgLine(h),
                  const SizedBox(height: HSpace.sm),
                  SizedBox(
                    width: double.infinity,
                    child: IosButton(
                      label: tr('我已执行授权，刷新状态'),
                      filled: false,
                      color: h.accent,
                      onPressed: _refresh,
                    ),
                  ),
                ] else if (_granted == true) ...[
                  const SizedBox(height: HSpace.sm),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: CupertinoButton(
                      onPressed: _shizukuBusy
                          ? null
                          : () => _runShizuku(force: true),
                      minimumSize: const Size(0, 36),
                      padding: EdgeInsets.zero,
                      child: Text(
                        tr('重新向 Shizuku 申请授权（收录本 App）'),
                        style: TextStyle(fontSize: kBodySize, color: h.textDim),
                      ),
                    ),
                  ),
                  _shizukuMsgLine(h),
                ],
                // ---- 诊断与自检（默认收起：调试信息不是正文）----
                const SizedBox(height: HSpace.lg),
                GestureDetector(
                  onTap: () => setState(() => _diagExpanded = !_diagExpanded),
                  behavior: HitTestBehavior.opaque,
                  child: Row(
                    children: [
                      Text(
                        tr('诊断与自检'),
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w600,
                          color: h.text,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        _diagExpanded ? tr('收起') : '详情',
                        style: TextStyle(fontSize: kBodySize, color: h.textDim),
                      ),
                      Icon(
                        _diagExpanded
                            ? AppIcons.chevronUp
                            : AppIcons.chevronDown,
                        size: 15,
                        color: h.textDim,
                      ),
                    ],
                  ),
                ),
                if (_diagExpanded) ...[
                  // 执行路由诊断：本机同时装 Stellar（Sui 系）时
                  // Shizuku-API 内置 Sui 支持会改走 Sui，它的授权
                  // 列表自然是 0 —— 如实显示实际路由，不让用户猜。
                  if (_diag.isNotEmpty) ...[
                    const SizedBox(height: HSpace.sm),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(HSpace.md),
                      decoration: BoxDecoration(
                        color: h.surfaceAlt,
                        borderRadius: BorderRadius.circular(HRadius.lg),
                        border: Border.all(color: h.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                tr('当前执行路由：'),
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  color: h.textDim,
                                ),
                              ),
                              Text(
                                (_diag['route'] as String?) ?? tr('无'),
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  fontWeight: FontWeight.w700,
                                  color: (_diag['route'] as String?) == '无'
                                      ? HColors.errorOn(h.dark)
                                      : HColors.successOn(h.dark),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: HSpace.xs),
                          Divider(height: 1, color: h.border),
                          const SizedBox(height: HSpace.xs),
                          _diagRow(h, 'Stellar 已安装', _diag['stellarInstalled']),
                          _diagRow(h, 'Stellar 服务在运行', _diag['stellarRunning']),
                          _diagRow(
                            h,
                            'Stellar 已授权本 App',
                            _diag['stellarGranted'],
                          ),
                          if (_diag['stellarGranted'] == true)
                            _diagText(
                              h,
                              (_diag['stellarRoot'] == true)
                                  ? tr('Stellar 模式：Root（能力最强）')
                                  : 'Stellar 模式：ADB / Shell（uid=${_diag['stellarUid']}）',
                            ),
                          const SizedBox(height: HSpace.xs),
                          _diagRow(h, 'Shizuku 已安装', _diag['shizukuInstalled']),
                          _diagRow(
                            h,
                            'Shizuku binder 连通',
                            _diag['shizukuPing'],
                          ),
                          _diagRow(
                            h,
                            'Shizuku 已授权本 App',
                            _diag['shizukuGranted'],
                          ),
                          _diagRow(
                            h,
                            'Shizuku 版本过旧(pre-v11)',
                            _diag['shizukuPreV11'],
                          ),
                          const SizedBox(height: HSpace.sm),
                          Text(
                            _diagConclusion(),
                            style: TextStyle(
                              fontSize: kBodySize,
                              height: 1.5,
                              color: h.textDim,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: HSpace.lg),
                  Text(
                    tr('编码层自检'),
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: h.text,
                    ),
                  ),
                  const SizedBox(height: HSpace.sm),
                  SizedBox(
                    width: double.infinity,
                    child: IosButton(
                      label: tr('跑一遍编码层自检'),
                      color: h.accent,
                      busy: _selfCheckBusy,
                      onPressed: _selfCheckBusy
                          ? null
                          : () async {
                              setState(() {
                                _selfCheckBusy = true;
                                _selfCheckMsg = null;
                              });
                              final r = await AgentBridge().encodeSelfCheck();
                              if (!mounted) return;
                              setState(() {
                                _selfCheckMsg = r;
                                _selfCheckBusy = false;
                              });
                            },
                    ),
                  ),
                  if (_selfCheckBusy)
                    Padding(
                      padding: const EdgeInsets.only(top: HSpace.xs),
                      child: Text(
                        tr('构建要 1–3 分钟，期间请不要切走应用…'),
                        style: TextStyle(fontSize: kBodySize, color: h.textDim),
                      ),
                    ),
                  if (_selfCheckMsg != null) ...[
                    const SizedBox(height: HSpace.sm),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(HSpace.md),
                      decoration: BoxDecoration(
                        color: h.surfaceAlt,
                        borderRadius: BorderRadius.circular(HRadius.md),
                        border: Border.all(color: h.border),
                      ),
                      child: SelectableText(
                        _selfCheckMsg!,
                        style: TextStyle(
                          fontSize: kBodySize,
                          height: 1.5,
                          fontFamily: kMonoFontFamily,
                          fontFamilyFallback: kMonoFallback,
                          color: h.text,
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
    );
  }

  /// 诊断行：名称 + ✅/❌
  Widget _diagRow(Hue h, String label, Object? value) {
    final ok = value == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Icon(
            ok ? CupertinoIcons.checkmark_circle : CupertinoIcons.minus_circle,
            size: 15,
            color: ok ? HColors.successOn(h.dark) : h.textFaint,
          ),
          const SizedBox(width: HSpace.xs),
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: kBodySize, color: h.textDim),
            ),
          ),
          Text(
            ok ? tr('是') : '否',
            style: TextStyle(
              fontSize: kBodySize,
              fontFamily: kMonoFontFamily,
              fontFamilyFallback: kMonoFallback,
              color: ok ? HColors.successOn(h.dark) : h.textFaint,
            ),
          ),
        ],
      ),
    );
  }

  /// 诊断补充文字
  Widget _diagText(Hue h, String text) => Padding(
    padding: const EdgeInsets.only(left: 22, bottom: 4),
    child: Text(text, style: TextStyle(fontSize: kBodySize, color: h.textFaint)),
  );

  /// **诊断结论**（把四个状态翻译成一句人话）。
  ///
  /// 用户真正想知道的是"我现在到底能用什么、不能用什么、为什么"。
  String _diagConclusion() {
    final route = (_diag['route'] as String?) ?? tr('无');
    final stellarGranted = _diag['stellarGranted'] == true;
    final anyInstalled =
        _diag['stellarInstalled'] == true || _diag['shizukuInstalled'] == true;

    if (route == 'Stellar') {
      return '本机通过 Stellar 提供 shell 能力'
          '${_diag['stellarRoot'] == true ? "（Root 模式，能力最强）" : "（ADB/Shell 模式）"}。'
          '授权请到 Stellar 的「授权应用」里查看。';
    }
    if (route == 'Shizuku') {
      return '本机通过 Shizuku 提供 shell 能力。'
          '若 Shizuku 界面显示 0 个已授权应用，那是它自身的列表问题，不影响功能。';
    }
    if (!anyInstalled) {
      return '未安装 Stellar / Shizuku。请先安装其一并启动服务，再回到这里点授权按钮。';
    }
    if (!stellarGranted && _diag['stellarRunning'] == true) {
      return 'Stellar 服务在运行但尚未授权本 App —— 点上方按钮会弹出它的授权框。';
    }
    return '检测到管理器但服务未运行（或未授权）。'
        '请先在 Stellar / Shizuku 里启动服务，再回到这里点授权按钮。';
  }
}

/// iOS 返回键（AppBar 的 leading）—— 用 Cupertino 的 ‹ 而不是 Material 的 ←。
/// 布局槽位不变，只换视觉语言。
Widget _iosBackLeading(BuildContext context) => IconButton(
  icon: const Icon(AppIcons.back, size: 21),
  onPressed: () => AdaptiveLayout.adaptivePop(context),
);

// ============================================================ 已归档对话

/// **已归档对话入口**（2026-10-27）—— 与「全局记忆」同一形态：
/// 主页一行 + 数量徽章，列表在二级页；从二级页返回后重读一次
/// 数量（用户可能刚取消归档或删了几条，徽章得跟着变）。
/// **沙箱入口**（2026-10-28 新增，2026-10-29 合并回补）。
///
/// 副行如实显示激活状态 —— 与「设备权限」「全局记忆」同一形态：
/// 主页一行看状态，管理面（激活/挂载/通道/重置）在二级页 [SandboxScreen]。
///
/// ⚠️ 为什么副行必须显示状态：沙箱没激活时，模型跑命令会被**拒绝**
/// （不回落手机）。用户看到「未激活」才知道该点进去。
class _SandboxEntry extends StatefulWidget {
  const _SandboxEntry({
    required this.onOpen,
    this.selected = false,
    this.showChevron = true,
  });

  /// 打开二级页；**返回后**才完成（副行状态据此刷新）。
  final Future<void> Function() onOpen;
  final bool selected;
  final bool showChevron;

  /// 创建沙箱入口行状态。
  @override
  State<_SandboxEntry> createState() => _SandboxEntryState();
}

class _SandboxEntryState extends State<_SandboxEntry> {
  bool? _installed;

  /// 初始化时检查沙箱安装状态。
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  /// 查询并更新沙箱是否已激活。
  Future<void> _refresh() async {
    final st = await SandboxService().status();
    if (!mounted) return;
    setState(() => _installed = st.installed);
  }

  /// 构建沙箱入口行并在返回后刷新激活状态。
  @override
  Widget build(BuildContext context) {
    return _HomeRow(
      title: tr('沙箱'),
      subtitle: _installed == null
          ? tr('内置 Linux 环境')
          : (_installed! ? tr('内置 Linux 环境 · 已激活') : '内置 Linux 环境 · 未激活'),
      selected: widget.selected,
      showChevron: widget.showChevron,
      onTap: () async {
        await widget.onOpen();
        if (mounted) _refresh();
      },
    );
  }
}

class _SessionCountEntry extends StatefulWidget {
  const _SessionCountEntry({
    required this.title,
    required this.countOf,
    required this.onOpen,
    this.selected = false,
    this.showChevron = true,
  });

  final String title;
  final int Function() countOf;

  /// 打开二级页；**返回后**才完成（徽章据此刷新）。
  final Future<void> Function() onOpen;
  final bool selected;
  final bool showChevron;

  /// 创建会话计数入口行状态。
  @override
  State<_SessionCountEntry> createState() => _SessionCountEntryState();
}

class _SessionCountEntryState extends State<_SessionCountEntry> {
  String? _badge;

  /// 初始化时读取当前会话数量徽章。
  @override
  void initState() {
    super.initState();
    _reload();
  }

  /// 重新计算并更新数量徽章文本。
  void _reload() {
    final n = widget.countOf();
    setState(() => _badge = n == 0 ? tr('暂无') : '$n 个');
  }

  /// 构建带数量徽章的会话列表入口行。
  @override
  Widget build(BuildContext context) {
    return _HomeRow(
      title: widget.title,
      subtitle: _badge ?? '…',
      selected: widget.selected,
      showChevron: widget.showChevron,
      onTap: () async {
        await widget.onOpen();
        if (mounted) _reload();
      },
    );
  }
}

// ============================================================ 记忆（三作用域）

/// **记忆作用域**（UI 侧视图；契约见 `docs/INTERFACE.md` §N12.1）。
///
/// 三段互相隔离：会话私有只在该会话可见，工作区在该工作区所有会话间共享，
/// 全局对 agent 只读（agent 只能提议，用户确认后晋升）。
enum MemoryScopeView { global, workspace, session }

/// 段标题（三段统一用这一份，别在别处再写字面量）。
const _memoryScopeTitles = {
  MemoryScopeView.global: '全局',
  MemoryScopeView.workspace: '本工作区',
  MemoryScopeView.session: '本会话',
};

/// 一条记忆的 **UI 视图模型**。
///
/// 为什么不直接用 `services/memory_service.dart` 的 `MemoryEntry`：
/// B1 还在后端线手里写，UI 不该 import 一个未交付的服务（会连锁编译失败）。
/// 这里只定义页面需要看到的字段，默认数据源负责把旧 API 映射过来。
class MemoryScopeEntry {
  const MemoryScopeEntry({
    required this.id,
    required this.kind,
    required this.text,
    required this.source,
    required this.createdAt,
    this.expiresAt,
  });

  final String id;
  final String kind;
  final String text;

  /// `user` / `agent` / `legacy` / `promoted`（§N12.3）
  final String source;
  final int createdAt;
  final int? expiresAt;
}

/// 作用域读取结果的状态。
///
/// ★ **"空"与"错"必须不同形**（§N12.4）：`ok` + 空列表 = 还没有记忆；
/// `error` = 读不出来；`unavailable` = 这条作用域还没接入（B1 未交付）。
enum MemoryLoadStatus { ok, error, unavailable }

/// 一个作用域的读取结果。
class MemoryScopeSnapshot {
  MemoryScopeSnapshot.ok({
    required List<MemoryScopeEntry> entries,
    this.usedBytes,
    this.softMaxBytes,
  }) : status = MemoryLoadStatus.ok,
       entries = List<MemoryScopeEntry>.unmodifiable(entries),
       message = null;

  const MemoryScopeSnapshot.error(String reason)
    : status = MemoryLoadStatus.error,
      entries = const <MemoryScopeEntry>[],
      usedBytes = null,
      softMaxBytes = null,
      message = reason;

  const MemoryScopeSnapshot.unavailable(String reason)
    : status = MemoryLoadStatus.unavailable,
      entries = const <MemoryScopeEntry>[],
      usedBytes = null,
      softMaxBytes = null,
      message = reason;

  final MemoryLoadStatus status;
  final List<MemoryScopeEntry> entries;

  /// 占用字节（宿主回报；null = 不知道）
  final int? usedBytes;

  /// 存储**软预算**字节 —— 不是"上限"：满了淘汰最旧条目，不拒写。
  /// null = 这条作用域还没有软预算数字（B1 未交付）。
  final int? softMaxBytes;

  /// error / unavailable 时的人话原因
  final String? message;
}

/// 一条「模型想记住」提议（`proposals.jsonl` → `memory.proposals`）。
class MemoryProposal {
  const MemoryProposal({
    required this.id,
    required this.text,
    required this.kind,
    this.createdAt = 0,
  });

  final String id;
  final String text;
  final String kind;
  final int createdAt;
}

class MemoryProposalsSnapshot {
  MemoryProposalsSnapshot.ok(List<MemoryProposal> entries)
    : status = MemoryLoadStatus.ok,
      entries = List<MemoryProposal>.unmodifiable(entries),
      message = null;

  const MemoryProposalsSnapshot.unavailable(String reason)
    : status = MemoryLoadStatus.unavailable,
      entries = const <MemoryProposal>[],
      message = reason;

  final MemoryLoadStatus status;
  final List<MemoryProposal> entries;
  final String? message;
}

/// **注入预算**（§N12.8：每轮的 token 花销，与存储量无关 —— 两组数字之一）。
class MemoryBudgetSnapshot {
  MemoryBudgetSnapshot.ok({
    required this.globalWorkspaceInjectChars,
    required this.sessionInjectChars,
    this.fromHost = false,
  }) : status = MemoryLoadStatus.ok,
       message = null;

  const MemoryBudgetSnapshot.unavailable(String reason)
    : status = MemoryLoadStatus.unavailable,
      globalWorkspaceInjectChars = 0,
      sessionInjectChars = 0,
      fromHost = false,
      message = reason;

  final MemoryLoadStatus status;

  /// 全局 + 工作区合计上限（字符）
  final int globalWorkspaceInjectChars;

  /// 会话独立上限（字符）
  final int sessionInjectChars;

  /// 数字是否来自宿主回报（false = 契约默认值 / 降级，UI 要如实标注）
  final bool fromHost;
  final String? message;
}

/// 一次写操作的结果（失败原因直接给人看，不吞）。
class MemoryWriteOutcome {
  const MemoryWriteOutcome.ok() : ok = true, error = null;
  const MemoryWriteOutcome.failure(this.error) : ok = false;

  final bool ok;
  final String? error;
}

/// **记忆页数据源**（UI 侧抽象，可在测试里注入 mock）。
///
/// 为什么不直接 `const GlobalMemory()`：三作用域是 B1 才有的形状，而
/// `services/memory_service.dart` 正在后端线手里写。默认实现
/// [BridgeMemoryDataSource] 只用 HEAD 就有的旧 API 读全局，工作区/会话
/// **如实降级**；B1 落地后换一个实现即可，页面与测试都不用动。
abstract class MemoryDataSource {
  /// 读取指定作用域下的记忆列表与容量信息。
  Future<MemoryScopeSnapshot> loadScope(MemoryScopeView scope);

  /// 读取模型提议待确认的全局记忆列表。
  Future<MemoryProposalsSnapshot> loadProposals();

  /// 读取各作用域记忆注入字符预算。
  Future<MemoryBudgetSnapshot> loadBudget();

  /// 向指定作用域新增一条记忆条目。
  Future<MemoryWriteOutcome> add(
    MemoryScopeView scope,
    String text, {
    String kind = 'other',
  });

  /// 更新指定作用域中某条记忆的正文。
  Future<MemoryWriteOutcome> update(
    MemoryScopeView scope,
    String id,
    String text,
  );

  /// 从指定作用域删除某条记忆。
  Future<MemoryWriteOutcome> remove(MemoryScopeView scope, String id);

  /// 清空指定作用域下的全部记忆。
  Future<MemoryWriteOutcome> clear(MemoryScopeView scope);

  /// 处理模型提议：晋升为全局记忆或忽略。
  Future<MemoryWriteOutcome> resolveProposal(
    String id, {
    required bool promote,
  });
}

/// 默认数据源：**只有全局是真的，工作区/会话如实降级**。
///
/// · 全局：走 HEAD 的 [GlobalMemory]（`memory.read` 全文 → 结构化条目）；
///   读失败原因原样透传（`readResult().error`），绝不吞成"暂无记忆"；
/// · 工作区 / 会话：B1 未交付 ⇒ [MemoryScopeSnapshot.unavailable]，
///   UI 写「后端 B1 接入中」，**不假造数据**；
/// · 提议 / 注入预算：同上（依赖 B1 的 `memory.proposals` / `memory.stats`）。
///
/// ⚠️ 过渡期：全局的写（新增/编辑/删除）暂时仍走旧 `clear + append` 实现
/// （B1 的 `memory.userEdit` 由后端线接，见 INTERFACE.md §N12.10）。
/// 在 B1 落地**且** AgentBridge 切到 `userEdit` 之前，真机上不要编辑/删除
/// 全局条目 —— 否则可能先清空再回写失败。
class BridgeMemoryDataSource implements MemoryDataSource {
  const BridgeMemoryDataSource({this.sessionId, this.workspacePath});

  /// 会话 / 工作区上下文 —— B1 落地后拼 `MemoryAddress` 用（§N12.4）。
  /// 现在工作区/会话段还没接通，只用于把降级说明说清楚；但接口先带上，
  /// 免得将来改页面 API（数据源本来就该知道自己寻址到哪一层）。
  final String? sessionId;
  final String? workspacePath;

  static const _b1Note = '后端 B1 接入中：本作用域的记忆读取与写入尚未接通';

  /// 加载作用域记忆；目前仅全局作用域返回真实数据，其余降级为未接入。
  @override
  Future<MemoryScopeSnapshot> loadScope(MemoryScopeView scope) async {
    if (scope != MemoryScopeView.global) {
      return const MemoryScopeSnapshot.unavailable(_b1Note);
    }
    final r = await const GlobalMemory().readResult();
    if (r.error != null) return MemoryScopeSnapshot.error(r.error!);
    final entries = <MemoryScopeEntry>[
      for (final e in GlobalMemory.parseEntries(r.text))
        if (e.isAlive())
          MemoryScopeEntry(
            id: e.id,
            kind: e.kind,
            text: e.text,
            source: e.source,
            createdAt: e.createdAt,
            expiresAt: e.expiresAt,
          ),
    ];
    // softMaxBytes 故意留 null：旧实现是 256KB **硬上限**（到顶拒写），
    // 软预算要等 B1 的 `memory.stats().limits`，这里不谎报。
    return MemoryScopeSnapshot.ok(entries: entries, usedBytes: r.bytes);
  }

  /// 返回未接入状态的记忆提议快照。
  @override
  Future<MemoryProposalsSnapshot> loadProposals() async =>
      const MemoryProposalsSnapshot.unavailable(_b1Note);

  /// 返回未接入状态的记忆注入预算快照。
  @override
  Future<MemoryBudgetSnapshot> loadBudget() async =>
      const MemoryBudgetSnapshot.unavailable(_b1Note);

  /// 向全局记忆新增条目；非全局作用域返回未接入失败。
  @override
  Future<MemoryWriteOutcome> add(
    MemoryScopeView scope,
    String text, {
    String kind = 'other',
  }) async {
    if (scope != MemoryScopeView.global) {
      return const MemoryWriteOutcome.failure(_b1Note);
    }
    final r = await const GlobalMemory().addEntry(
      text,
      kind: kind,
      source: 'user',
    );
    return r.ok
        ? const MemoryWriteOutcome.ok()
        : MemoryWriteOutcome.failure(r.error ?? tr('保存失败'));
  }

  /// 更新全局记忆条目正文；非全局作用域返回未接入失败。
  @override
  Future<MemoryWriteOutcome> update(
    MemoryScopeView scope,
    String id,
    String text,
  ) async {
    if (scope != MemoryScopeView.global) {
      return const MemoryWriteOutcome.failure(_b1Note);
    }
    final r = await const GlobalMemory().updateEntry(id, text);
    return r.ok
        ? const MemoryWriteOutcome.ok()
        : MemoryWriteOutcome.failure(r.error ?? tr('保存失败'));
  }

  /// 删除指定全局记忆条目；非全局作用域返回未接入失败。
  @override
  Future<MemoryWriteOutcome> remove(MemoryScopeView scope, String id) async {
    if (scope != MemoryScopeView.global) {
      return const MemoryWriteOutcome.failure(_b1Note);
    }
    final r = await const GlobalMemory().deleteEntry(id);
    return r.ok
        ? const MemoryWriteOutcome.ok()
        : MemoryWriteOutcome.failure(r.error ?? tr('删除失败'));
  }

  /// 清空全局记忆；非全局作用域返回未接入失败。
  @override
  Future<MemoryWriteOutcome> clear(MemoryScopeView scope) async {
    if (scope != MemoryScopeView.global) {
      return const MemoryWriteOutcome.failure(_b1Note);
    }
    final ok = await const GlobalMemory().clear();
    return ok
        ? const MemoryWriteOutcome.ok()
        : const MemoryWriteOutcome.failure('清空失败');
  }

  /// 暂不支持处理记忆提议，直接返回未接入提示。
  @override
  Future<MemoryWriteOutcome> resolveProposal(
    String id, {
    required bool promote,
  }) async => const MemoryWriteOutcome.failure(_b1Note);
}

/// **记忆入口**（2026-10-23；2026-10-29 扩成三作用域）—— 主页一行 + 规模徽章。
///
/// 与「设备权限」同一形态：主页只给"看一眼"的规模，全文在二级页。
/// 从二级页返回后**重新读一次**（用户可能刚清空/晋升 —— 徽章得跟着变）。
class _GlobalMemoryEntry extends StatefulWidget {
  const _GlobalMemoryEntry({
    required this.onOpen,
    this.source,
    this.selected = false,
    this.showChevron = true,
  });

  /// 打开二级页；**返回后**才完成（徽章据此刷新）。
  final Future<void> Function() onOpen;

  /// 可注入数据源（测试用）；null = 默认 [BridgeMemoryDataSource]。
  final MemoryDataSource? source;
  final bool selected;
  final bool showChevron;

  /// 创建全局记忆入口行状态。
  @override
  State<_GlobalMemoryEntry> createState() => _GlobalMemoryEntryState();
}

class _GlobalMemoryEntryState extends State<_GlobalMemoryEntry> {
  late final MemoryDataSource _src =
      widget.source ?? const BridgeMemoryDataSource();

  /// null = 还没读到。加载中显示 '…' —— 一闪而过的"暂无记忆"比不显示更骗人。
  String? _badge;

  /// 初始化时加载记忆条目数量徽章。
  @override
  void initState() {
    super.initState();
    _reload();
  }

  /// 重新读取全局与工作区记忆条数并更新副行摘要。
  Future<void> _reload() async {
    final g = await _src.loadScope(MemoryScopeView.global);
    final w = await _src.loadScope(MemoryScopeView.workspace);
    if (!mounted) return;
    // 读不出来**不说**"暂无记忆" —— 那是两句话，说错就骗人
    setState(() {
      if (g.status == MemoryLoadStatus.error) {
        _badge = '读取失败';
        return;
      }
      final gn = g.entries.length;
      final wn = w.entries.length;
      if (w.status == MemoryLoadStatus.ok) {
        _badge = gn == 0 && wn == 0 ? tr('暂无记忆') : '全局 $gn · 本工作区 $wn';
      } else {
        // 工作区还没接入（B1 未交付）⇒ 只报全局，不画一个假的本工作区数
        _badge = gn == 0 ? tr('暂无记忆') : '全局 $gn';
      }
    });
  }

  /// 构建全局记忆入口行并在返回后刷新条数。
  @override
  Widget build(BuildContext context) {
    return _HomeRow(
      key: const ValueKey('memory_home_row'),
      title: tr('全局记忆'),
      // 规模作卡片副行 —— 不进二级页也知道记了多少
      subtitle: _badge ?? '…',
      selected: widget.selected,
      showChevron: widget.showChevron,
      onTap: () async {
        await widget.onOpen();
        // 从二级页返回后再读一次（用户可能刚点了清空）—— 这次是真等 pop
        await _reload();
      },
    );
  }
}

/// **记忆二级页**（2026-10-29 三作用域重做）—— 全局 / 本工作区 / 本会话。
///
/// ## 为什么要分三段（用户报的问题）
/// 记忆只有"一份全局"时，会话里随手记的东西会串到所有会话，而全局又能被
/// 模型直接改写。契约（§N12）把它拆成三层：会话私有、工作区共享、
/// 全局（对 agent 只读，模型只能提议、用户确认后晋升）。
///
/// ## 诚实口径
/// · 每个作用域**单独**读：读失败 ≠ 暂无记忆（三态各有各的话）；
/// · B1 未交付的作用域显示「后端 B1 接入中」，不画假数据；
/// · 容量分两组数字：**存储软预算**（满了淘汰、不拒写）与
///   **注入预算**（每轮最多 N 字符、按任务检索后注入）——
///   不再有 256KB 上限压迫，也没有「会注入每次对话」那句错话。
class GlobalMemoryPage extends StatefulWidget {
  const GlobalMemoryPage({
    super.key,
    this.source,
    this.sessionId,
    this.workspacePath,
  });

  /// 可注入数据源（测试用）；null = 默认 [BridgeMemoryDataSource]。
  final MemoryDataSource? source;

  /// 会话上下文：null = 从设置主页进来（没有"本会话"这一段）。
  final String? sessionId;

  /// 当前工作区路径（决定"本工作区"是哪一层）；null = 未知。
  final String? workspacePath;

  /// 创建记忆二级页状态。
  @override
  State<GlobalMemoryPage> createState() => _GlobalMemoryPageState();
}

/// kind 词表（后端定，前端只展示）：分组顺序与中文名。
const _memoryKindOrder = ['preference', 'background', 'habit', 'other'];
const _memoryKindLabels = {
  'preference': '长期偏好',
  'background': '项目背景',
  'habit': '使用习惯',
  'other': '其他',
};

/// 将记忆来源标识映射为界面展示文案。
String _memorySourceLabel(String source) => switch (source) {
  'user' => '手动添加',
  'agent' => '模型记的',
  'legacy' => '旧格式',
  'promoted' => '提议晋升',
  _ => source,
};

/// 将毫秒时间戳格式化为「月日」短日期。
String _memoryDate(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.month}月${d.day}日';
}

/// 卡片头行的短标签（概念图 03 的标签形态：偏好 / 背景 / 习惯 / 其他）
const _memoryKindShort = {
  'preference': '偏好',
  'background': '背景',
  'habit': '习惯',
  'other': '其他',
};

/// 将毫秒时间戳格式化为「月日 时:分」时间文本。
String _memoryDateTime(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final hh = d.hour.toString().padLeft(2, '0');
  final mm = d.minute.toString().padLeft(2, '0');
  return '${d.month}月${d.day}日 $hh:$mm';
}

class _GlobalMemoryPageState extends State<GlobalMemoryPage> {
  late final MemoryDataSource _src =
      widget.source ??
      BridgeMemoryDataSource(
        sessionId: widget.sessionId,
        workspacePath: widget.workspacePath,
      );

  /// 各作用域的读取结果（缺 key = 还没读到 → 该段显示 '…'）
  final Map<MemoryScopeView, MemoryScopeSnapshot> _scopes = {};

  MemoryProposalsSnapshot? _proposals;
  MemoryBudgetSnapshot? _budget;

  /// 首次加载完成（false = 整页转圈）
  bool _loaded = false;

  /// 写入/清空/晋升进行中 —— 所有动作锁住，避免连点二次触发
  bool _busy = false;

  /// 单文件全局记忆模式（默认 `widget.source == null`）：只维护一个 `MEMORY.md`。
  bool get _singleFileMode => widget.source == null;
  String? _memoryFilePath;
  String _memoryFileText = '';
  String? _memoryFileError;
  static const AgentDocsService _docsService = AgentDocsService();

  /// 当前是否携带有有效的会话上下文 ID。
  bool get _hasSession =>
      widget.sessionId != null && widget.sessionId!.isNotEmpty;

  /// 页面上要显示的段（会话段只在有会话上下文时出现）
  List<MemoryScopeView> get _visibleScopes => [
    MemoryScopeView.global,
    MemoryScopeView.workspace,
    if (_hasSession) MemoryScopeView.session,
  ];

  /// 初始化时加载记忆文档或各作用域快照。
  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 按单文件模式或三作用域模式加载记忆内容。
  Future<void> _load() async {
    if (_singleFileMode) {
      try {
        final paths = await _docsService.ensure();
        if (!mounted) return;
        if (paths == null) {
          setState(() {
            _memoryFilePath = null;
            _memoryFileText = '';
            _memoryFileError = null;
            _loaded = true;
          });
          return;
        }
        var text = (await _docsService.readText(paths.memoryPath) ?? '').trim();
        // 全局记忆 MEMORY.md 为 App 自带文件，首次访问自动生成模板并始终存在
        if (text.isEmpty) {
          await _docsService.writeText(
            paths.memoryPath,
            AgentDocsPaths.kDefaultMemoryTemplate,
          );
          text = AgentDocsPaths.kDefaultMemoryTemplate.trim();
        }
        if (!mounted) return;
        setState(() {
          _memoryFilePath = paths.memoryPath;
          _memoryFileText = text;
          _memoryFileError = null;
          _loaded = true;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _memoryFileError = '$e';
          _loaded = true;
        });
      }
      return;
    }
    final snaps = <MemoryScopeView, MemoryScopeSnapshot>{};
    for (final s in _visibleScopes) {
      snaps[s] = await _guard(s);
    }
    final proposals = await _guardProposals();
    final budget = await _guardBudget();
    if (!mounted) return;
    setState(() {
      _scopes
        ..clear()
        ..addAll(snaps);
      _proposals = proposals;
      _budget = budget;
      _loaded = true;
    });
  }

  /// 弹出底部抽屉以编辑或基于模板创建 MEMORY.md。
  Future<void> _openMemoryMdEditor({required bool createFromTemplate}) async {
    final initial = createFromTemplate || _memoryFileText.isEmpty
        ? AgentDocsPaths.kDefaultMemoryTemplate
        : _memoryFileText;
    final ctrl = TextEditingController(text: initial);
    String? saveErr;
    var saving = false;

    final saved = await showModalBottomSheet<bool>(
      enableDrag: false,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: HSheet.defaultBarrierColor,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      shape: const RoundedRectangleBorder(),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final sh = Hue.of(ctx);
          return BwSheetShell(
            title: 'MEMORY.md',
            onDismissRequest: () => Navigator.of(sheetCtx).pop(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  constraints: const BoxConstraints(minHeight: 240, maxHeight: 420),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: sh.surface,
                    borderRadius: BorderRadius.circular(HRadius.md),
                    border: Border.all(color: sh.border),
                  ),
                  child: TextField(
                    controller: ctrl,
                    maxLines: null,
                    style: TextStyle(
                      fontSize: kBodySize,
                      height: 1.55,
                      color: sh.text,
                    ),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      isDense: true,
                    ),
                  ),
                ),
                if (saveErr != null) ...[
                  const SizedBox(height: HSpace.sm),
                  Text(
                    saveErr!,
                    style: TextStyle(
                      fontSize: kBodySize,
                      color: HColors.errorOn(sh.dark),
                    ),
                  ),
                ],
                const SizedBox(height: HSpace.md),
                HButtonRow(
                  children: [
                    HButton(
                      label: tr('取消'),
                      variant: HButtonVariant.secondary,
                      onPressed: saving ? null : () => Navigator.of(sheetCtx).pop(),
                    ),
                    HButton(
                      label: tr('保存'),
                      variant: HButtonVariant.primary,
                      busy: saving,
                      onPressed: saving
                          ? null
                          : () async {
                              setSheetState(() {
                                saving = true;
                                saveErr = null;
                              });
                              var path = _memoryFilePath;
                              if (path == null) {
                                final paths = await _docsService.ensure();
                                path = paths?.memoryPath;
                              }
                              if (path == null) {
                                setSheetState(() {
                                  saving = false;
                                  saveErr = tr('无法获取全局档案目录');
                                });
                                return;
                              }
                              final err = await _docsService.writeText(
                                path,
                                ctrl.text,
                              );
                              if (err != null) {
                                setSheetState(() {
                                  saving = false;
                                  saveErr = err;
                                });
                                return;
                              }
                              if (sheetCtx.mounted) {
                                Navigator.of(sheetCtx).pop(true);
                              }
                            },
                    ),
                  ],
                ),
              ],
            ),
            ),
          );
        },
      ),
    );
    ctrl.dispose();
    if (saved == true) {
      await _load();
      if (mounted) showIosToast(context, tr('已保存'));
    }
  }

  /// 二次确认后将 MEMORY.md 重置为默认模板。
  Future<void> _clearMemoryMd() async {
    final ok = await showBwConfirmSheet(
      context,
      title: tr('清空全局记忆？'),
      message: tr('将清空 MEMORY.md 中的内容，无法恢复。'),
      confirmLabel: tr('清空'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    final path = _memoryFilePath;
    if (path == null) return;
    setState(() => _busy = true);
    final err = await _docsService.writeText(
      path,
      AgentDocsPaths.kDefaultMemoryTemplate,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      showIosToast(context, err);
      return;
    }
    await _load();
    if (mounted) showIosToast(context, tr('已清空'));
  }

  /// 读一段：数据源自己抛异常也要变成**错误态**，不能当成"空"。
  Future<MemoryScopeSnapshot> _guard(MemoryScopeView scope) async {
    try {
      return await _src.loadScope(scope);
    } catch (e) {
      return MemoryScopeSnapshot.error('$e');
    }
  }

  /// 捕获异常并安全读取模型提议列表。
  Future<MemoryProposalsSnapshot> _guardProposals() async {
    try {
      return await _src.loadProposals();
    } catch (e) {
      return MemoryProposalsSnapshot.unavailable('提议列表读取失败：$e');
    }
  }

  /// 捕获异常并安全读取记忆注入预算。
  Future<MemoryBudgetSnapshot> _guardBudget() async {
    try {
      return await _src.loadBudget();
    } catch (e) {
      return MemoryBudgetSnapshot.unavailable('预算读取失败：$e');
    }
  }

  /// 返回记忆作用域对应的中文名称。
  String _scopeNoun(MemoryScopeView scope) => switch (scope) {
    MemoryScopeView.global => '全局记忆',
    MemoryScopeView.workspace => '本工作区记忆',
    MemoryScopeView.session => '本会话记忆',
  };

  /// 清空**不可逆** —— 按作用域分开确认（禁止一个按钮清三层）。
  Future<void> _confirmClear(MemoryScopeView scope) async {
    final noun = _scopeNoun(scope);
    final ok = await showBwConfirmSheet(
      context,
      title: '清空$noun？',
      message: switch (scope) {
        MemoryScopeView.global =>
          '所有跨会话记忆都会被删除，无法恢复。'
              '之后的新会话不再带着这些内容开始。',
        MemoryScopeView.workspace => '本工作区的共享记忆都会被删除（其它作用域不受影响），无法恢复。',
        MemoryScopeView.session =>
          '这个会话的私有记忆会被删除'
              '（工作区 / 全局不受影响），无法恢复。',
      },
      confirmLabel: tr('清空记忆'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final r = await _src.clear(scope);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showIosToast(context, r.error ?? tr('清空失败'));
      return;
    }
    await _load();
    if (!mounted) return;
    showIosToast(context, tr('已清空'));
  }

  /// 二次确认并删除指定作用域中的单条记忆。
  Future<void> _confirmDelete(MemoryScopeView scope, MemoryScopeEntry e) async {
    final ok = await showBwConfirmSheet(
      context,
      title: tr('删除这条记忆？'),
      message: e.text.length > 80 ? '${e.text.substring(0, 80)}…' : e.text,
      confirmLabel: tr('删除'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final r = await _src.remove(scope, e.id);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showIosToast(context, r.error ?? tr('删除失败'));
      return;
    }
    await _load();
  }

  /// 弹出记忆新增或编辑抽屉并在保存后刷新列表。
  Future<void> _openEditor({
    required MemoryScopeView scope,
    MemoryScopeEntry? entry,
  }) async {
    final saved = await showModalBottomSheet<bool>(
      enableDrag: false,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: HSheet.defaultBarrierColor,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      shape: const RoundedRectangleBorder(),
      builder: (sheetCtx) => BwSheetShell(
        title: entry == null ? tr('添加记忆') : tr('编辑记忆'),
        onDismissRequest: () => Navigator.of(sheetCtx).pop(),
        child: _MemoryEditorSheet(source: _src, scope: scope, entry: entry),
      ),
    );
    if (saved == true) {
      await _load();
      if (!mounted) return;
      showIosToast(context, entry == null ? tr('已添加') : '已保存');
    }
  }

  /// 提议：晋升为全局 / 忽略（**只有用户动作**能晋升，agent 不可触发）。
  Future<void> _resolveProposal(
    MemoryProposal item, {
    required bool promote,
  }) async {
    setState(() => _busy = true);
    final r = await _src.resolveProposal(item.id, promote: promote);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showIosToast(context, r.error ?? (promote ? tr('晋升失败') : '操作失败'));
      return;
    }
    await _load();
    if (!mounted) return;
    showIosToast(context, promote ? tr('已晋升为全局记忆') : '已忽略');
  }

  // ------------------------------------------------------------ 容量：两组数字

  /// **存储软预算 + 注入预算**（两组数字，§N12.8）。
  ///
  /// 旧卡把"存储硬上限"当"每轮都会注入的开销"展示（「会注入每次对话」/
  /// 「接近上限，建议清理」）—— 那是把用户吓坏的口径，这里删掉：
  /// 存储只管"能存多少"（满了淘汰，不拒写），注入只管"每轮花多少"。
  Widget _budgetCard(Hue h) {
    final budget = _budget;
    final rows = <Widget>[];
    for (final scope in _visibleScopes) {
      final snap = _scopes[scope];
      String right;
      if (snap == null) {
        right = '…';
      } else if (snap.status == MemoryLoadStatus.error) {
        right = '读取失败';
      } else if (snap.status == MemoryLoadStatus.unavailable) {
        right = '待后端 B1 接入';
      } else {
        final used = snap.usedBytes;
        final soft = snap.softMaxBytes;
        if (used == null) {
          right = '—';
        } else if (soft == null) {
          right = '已用 ${_fmtBytes(used)} · 软预算 待后端 B1 接入';
        } else {
          right = '已用 ${_fmtBytes(used)} · 软预算 ${_fmtBytes(soft)}';
        }
      }
      rows.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Text(
                _memoryScopeTitles[scope]!,
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
              const Spacer(),
              Text(right, style: TextStyle(fontSize: kBodySize, color: h.textFaint)),
            ],
          ),
        ),
      );
    }

    final injection = <Widget>[];
    if (budget != null && budget.status == MemoryLoadStatus.ok) {
      injection.addAll([
        Text(
          '每轮最多 ${budget.globalWorkspaceInjectChars} 字符（全局 + 本工作区）',
          style: TextStyle(fontSize: kBodySize, color: h.textDim),
        ),
        const SizedBox(height: 4),
        Text(
          '每轮最多 ${budget.sessionInjectChars} 字符（本会话）',
          style: TextStyle(fontSize: kBodySize, color: h.textDim),
        ),
        const SizedBox(height: 6),
        Text(
          tr('按任务检索后注入'),
          style: TextStyle(fontSize: kBodySize, height: 1.5, color: h.textFaint),
        ),
      ]);
    } else {
      injection.add(
        Text(
          budget?.message ?? tr('待后端 B1 接入'),
          style: TextStyle(fontSize: kBodySize, height: 1.5, color: h.textFaint),
        ),
      );
    }

    return Container(
      key: const ValueKey('memory_budget'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('存储软预算'),
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w600,
              color: h.textDim,
            ),
          ),
          const SizedBox(height: 8),
          ...rows,
          const SizedBox(height: 6),
          Text(
            tr('软预算：满了会淘汰最旧条目，不会拒绝新增'),
            style: TextStyle(fontSize: kBodySize, height: 1.5, color: h.textFaint),
          ),
          const SizedBox(height: 14),
          Divider(height: 1, color: h.border),
          const SizedBox(height: 14),
          Text(
            tr('注入预算'),
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w600,
              color: h.textDim,
            ),
          ),
          const SizedBox(height: 8),
          ...injection,
        ],
      ),
    );
  }

  // ------------------------------------------------------------ 三段

  /// 返回作用域段标题下方的说明文案。
  String _scopeCaption(MemoryScopeView scope) => switch (scope) {
    MemoryScopeView.global => '全局记忆对所有会话只读 · 模型只能提议，不能直接写',
    MemoryScopeView.workspace => '本工作区所有会话共享',
    MemoryScopeView.session => '只在本会话生效',
  };

  /// 构建作用域头部的文字操作按钮。
  Widget _scopeAction({
    required Key key,
    required String label,
    required Color color,
    VoidCallback? onTap,
  }) => GestureDetector(
    key: key,
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(label, style: TextStyle(fontSize: kBodySize, color: color)),
    ),
  );

  /// 构建单个记忆作用域的标题栏与条目区块。
  Widget _scopeSection(Hue h, MemoryScopeView scope) {
    final snap = _scopes[scope];
    final ok = snap?.status == MemoryLoadStatus.ok;
    final count = snap?.entries.length ?? 0;
    return Column(
      key: ValueKey('memory_scope_${scope.name}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              _memoryScopeTitles[scope]!,
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: FontWeight.w600,
                color: h.text,
              ),
            ),
            const SizedBox(width: 8),
            if (ok)
              Text(
                '$count 条',
                style: TextStyle(fontSize: kBodySize, color: h.textFaint),
              ),
            const Spacer(),
            // 没有条目就没有可清的东西 —— 动作干脆不出现（iOS 的做法）
            if (ok && count > 0)
              _scopeAction(
                key: ValueKey('memory_clear_${scope.name}'),
                label: tr('清空'),
                color: HColors.errorOn(h.dark),
                onTap: _busy ? null : () => _confirmClear(scope),
              ),
            if (ok)
              HIconButton(
                key: ValueKey('memory_add_${scope.name}'),
                icon: AppIcons.add,
                tooltip: tr('添加'),
                size: 34,
                iconSize: 19,
                onPressed: _busy ? null : () => _openEditor(scope: scope),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          _scopeCaption(scope),
          style: TextStyle(fontSize: kBodySize, height: 1.5, color: h.textFaint),
        ),
        const SizedBox(height: 10),
        ..._scopeBody(h, scope),
      ],
    );
  }

  /// 按作用域加载状态构建记忆列表、空态或错误重试视图。
  List<Widget> _scopeBody(Hue h, MemoryScopeView scope) {
    final snap = _scopes[scope];
    if (snap == null) {
      return [Text('…', style: TextStyle(fontSize: kBodySize, color: h.textFaint))];
    }
    switch (snap.status) {
      case MemoryLoadStatus.error:
        // ★ 读失败 ≠ 暂无记忆：显式说"读取失败"并给重试，绝不画成空
        return [
          Text(
            tr('读取失败'),
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w600,
              color: HColors.errorOn(h.dark),
            ),
          ),
          if (snap.message != null) const SizedBox(height: 4),
          if (snap.message != null)
            Text(
              snap.message!,
              style: TextStyle(fontSize: kBodySize, height: 1.5, color: h.textFaint),
            ),
          const SizedBox(height: 6),
          _scopeAction(
            key: ValueKey('memory_retry_${scope.name}'),
            label: tr('重试'),
            color: h.text,
            onTap: _busy ? null : () => _load(),
          ),
        ];
      case MemoryLoadStatus.unavailable:
        return [
          Text(
            snap.message ?? tr('暂不可用'),
            style: TextStyle(fontSize: kBodySize, height: 1.55, color: h.textFaint),
          ),
        ];
      case MemoryLoadStatus.ok:
        if (snap.entries.isEmpty) {
          return [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                tr('暂无记忆'),
                style: TextStyle(fontSize: kBodySize, color: h.textFaint),
              ),
            ),
          ];
        }
        return [
          for (final e in snap.entries)
            _MemoryCard(
              key: ValueKey('memory_entry_${scope.name}_${e.id}'),
              entry: e,
              h: h,
              onEdit: _busy ? null : () => _openEditor(scope: scope, entry: e),
              onDelete: _busy ? null : () => _confirmDelete(scope, e),
            ),
        ];
    }
  }

  // ------------------------------------------------------------ 模型想记住

  /// 构建待用户确认的模型提议记忆区块。
  List<Widget> _proposalsSection(Hue h) {
    final p = _proposals;
    if (p == null || p.status != MemoryLoadStatus.ok || p.entries.isEmpty) {
      // 未接入 / 没有提议 ⇒ 整段不渲染（不显示假的"0 条"）
      return const <Widget>[];
    }
    return [
      const SizedBox(height: HSpace.sm),
      Column(
        key: const ValueKey('memory_proposals'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '模型想记住（${p.entries.length}）',
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w600,
              color: h.text,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            tr('模型提议的全局记忆，只有你确认后才会对所有会话生效'),
            style: TextStyle(fontSize: kBodySize, height: 1.5, color: h.textFaint),
          ),
          const SizedBox(height: 10),
          for (final item in p.entries) _proposalCard(h, item),
        ],
      ),
    ];
  }

  /// 构建单条模型提议记忆卡片及忽略/晋升按钮。
  Widget _proposalCard(Hue h, MemoryProposal item) {
    return Container(
      key: ValueKey('memory_proposal_${item.id}'),
      margin: const EdgeInsets.only(bottom: HSpace.sm),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _memoryKindPill(h, item.kind),
              const SizedBox(width: 8),
              Text(
                tr('模型提议'),
                style: TextStyle(fontSize: kBodySize, color: h.textFaint),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            item.text,
            style: TextStyle(fontSize: kBodySize, height: 1.5, color: h.text),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Spacer(),
              _scopeAction(
                key: ValueKey('memory_reject_${item.id}'),
                label: tr('忽略'),
                color: h.textDim,
                onTap: _busy
                    ? null
                    : () => _resolveProposal(item, promote: false),
              ),
              const SizedBox(width: 6),
              _scopeAction(
                key: ValueKey('memory_promote_${item.id}'),
                label: tr('晋升为全局'),
                color: h.text,
                onTap: _busy
                    ? null
                    : () => _resolveProposal(item, promote: true),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 根据模式构建单文件全局记忆页或三作用域记忆管理页。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    if (_singleFileMode) {
      final hasContent = _memoryFileText.isNotEmpty;
      return Scaffold(
        backgroundColor: h.bg,
        appBar: AppBar(
          title: Text(tr('全局记忆')),
          leading: _iosBackLeading(context),
        ),
        body: !_loaded
            ? const HSkeletonDocument()
            : ListView(
                padding: const EdgeInsets.fromLTRB(
                    HSpace.lg, HSpace.md, HSpace.lg, HSpace.xl),
                children: [
                  if (_memoryFileError != null) ...[
                    Text(
                      _memoryFileError!,
                      style: TextStyle(
                        fontSize: kBodySize,
                        color: HColors.errorOn(h.dark),
                      ),
                    ),
                    const SizedBox(height: HSpace.md),
                  ],
                  if (!hasContent)
                    Container(
                      key: const Key('memory-empty'),
                      padding: const EdgeInsets.symmetric(
                          horizontal: HSpace.lg, vertical: HSpace.xl),
                      decoration: BoxDecoration(
                        color: h.surfaceAlt,
                        borderRadius: BorderRadius.circular(HRadius.xl),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(CupertinoIcons.doc_text,
                              size: 36, color: h.textFaint),
                          const SizedBox(height: HSpace.sm),
                          Text(
                            tr('还没有全局记忆'),
                            style: TextStyle(
                                fontSize: kBodySize, color: h.textDim),
                          ),
                          const SizedBox(height: HSpace.md),
                          HButton(
                            label: tr('新建 MEMORY.md'),
                            compact: true,
                            onPressed: _busy
                                ? null
                                : () => _openMemoryMdEditor(
                                    createFromTemplate: true),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    Container(
                      padding: const EdgeInsets.all(HSpace.lg),
                      decoration: BoxDecoration(
                        color: h.surfaceAlt,
                        borderRadius: BorderRadius.circular(HRadius.xl),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(CupertinoIcons.doc_text,
                                  size: 18, color: h.textDim),
                              const SizedBox(width: 8),
                              Text(
                                'MEMORY.md',
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  fontWeight: FontWeight.w600,
                                  color: h.text,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: HSpace.md),
                          SelectableText(
                            _memoryFileText,
                            style: TextStyle(
                              fontSize: kBodySize,
                              height: 1.6,
                              color: h.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: HSpace.md),
                    HButtonRow(
                      children: [
                        HButton(
                          label: tr('清空'),
                          variant: HButtonVariant.secondary,
                          onPressed: _busy ? null : _clearMemoryMd,
                        ),
                        HButton(
                          label: tr('编辑'),
                          variant: HButtonVariant.primary,
                          onPressed: _busy
                              ? null
                              : () => _openMemoryMdEditor(
                                  createFromTemplate: false),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(tr('记忆')), leading: _iosBackLeading(context)),
      body: !_loaded
          ? const HSkeletonList(groups: 2, rowsPerGroup: 3)
          : ListView(
              padding: const EdgeInsets.all(HSpace.lg),
              children: [
                _budgetCard(h),
                const SizedBox(height: HSpace.lg),
                for (final scope in _visibleScopes) ...[
                  _scopeSection(h, scope),
                  const SizedBox(height: HSpace.md),
                ],
                ..._proposalsSection(h),
              ],
            ),
    );
  }
}

/// 记忆类别的小胶囊（卡片头行与提议卡共用）。
Widget _memoryKindPill(Hue h, String kind) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
  decoration: BoxDecoration(
    color: h.surface,
    borderRadius: BorderRadius.circular(999),
  ),
  child: Text(
    _memoryKindShort[kind] ?? kind,
    style: TextStyle(
      fontSize: kBodySize,
      fontWeight: FontWeight.w600,
      color: h.textDim,
    ),
  ),
);

/// 一条记忆的卡片：正文 + 来源/日期元信息 + 编辑/删除。
///
/// [onEdit] / [onDelete] 为 null 时不画动作（例如只读段 / 动作锁住时）。
class _MemoryCard extends StatelessWidget {
  const _MemoryCard({
    super.key,
    required this.entry,
    required this.h,
    this.onEdit,
    this.onDelete,
  });

  final MemoryScopeEntry entry;
  final Hue h;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  /// 构建单条记忆卡片的头行、正文与来源元信息。
  @override
  Widget build(BuildContext context) {
    // 卡底元信息：来源（手动添加 / 模型记的 / 旧格式 / 提议晋升）+ 到期标注
    final meta = <String>[
      _memorySourceLabel(entry.source),
      if (entry.expiresAt != null) '到期 ${_memoryDate(entry.expiresAt!)}',
    ];
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: HSpace.sm),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 头行（概念图 03）：类别标签 + 日期 …… 编辑 / 删除小方钮
          Row(
            children: [
              _memoryKindPill(h, entry.kind),
              const SizedBox(width: 8),
              if (entry.createdAt > 0)
                Text(
                  _memoryDateTime(entry.createdAt),
                  style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                ),
              const Spacer(),
              if (onEdit != null) _iconBtn(AppIcons.edit, onEdit!),
              if (onEdit != null && onDelete != null) const SizedBox(width: 6),
              if (onDelete != null) _iconBtn(AppIcons.trash, onDelete!),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            entry.text,
            style: TextStyle(fontSize: kBodySize, height: 1.55, color: h.text),
          ),
          const SizedBox(height: 6),
          Text(
            meta.join(' · '),
            style: TextStyle(fontSize: kBodySize, color: h.textFaint),
          ),
        ],
      ),
    );
  }

  /// 头行小方钮：浅底圆角 + 填充图标（危险色留给确认抽屉承担）
  Widget _iconBtn(IconData icon, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(icon, size: 15, color: h.textDim),
    ),
  );
}

/// 记忆编辑抽屉：新增（可选 kind）/ 编辑正文。
///
/// 写入失败（疑似密钥拒收 / 超限 / 该作用域未接入）把数据源给的人话原因
/// 直接显示在输入框下方，不吞错误。
class _MemoryEditorSheet extends StatefulWidget {
  const _MemoryEditorSheet({
    required this.source,
    required this.scope,
    this.entry,
  });

  final MemoryDataSource source;

  /// 写进哪一层（三段各自独立）
  final MemoryScopeView scope;
  final MemoryScopeEntry? entry;

  /// 创建记忆编辑抽屉状态。
  @override
  State<_MemoryEditorSheet> createState() => _MemoryEditorSheetState();
}

class _MemoryEditorSheetState extends State<_MemoryEditorSheet> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.entry?.text ?? '',
  );
  String _kind = 'other';
  String? _error;
  bool _saving = false;

  /// 当前抽屉是否处于编辑已有记忆模式。
  bool get _isEdit => widget.entry != null;

  /// 校验并提交新增或更新记忆请求。
  Future<void> _save() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty) {
      setState(() => _error = '内容为空');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final r = _isEdit
        ? await widget.source.update(widget.scope, widget.entry!.id, text)
        : await widget.source.add(widget.scope, text, kind: _kind);
    if (!mounted) return;
    if (!r.ok) {
      setState(() {
        _saving = false;
        _error = r.error ?? tr('保存失败');
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  /// 构建记忆编辑抽屉的输入框、类别标签与保存按钮。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    // 表面由外层 BwSheetShell 提供（2026-10-27 统一）—— 这里只剩
    // 键盘避让 + 内边距 + 内容；内部块面色随之与壳面互换保持对比。
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HTextField(
                controller: _ctrl,
                autofocus: true,
                maxLines: 5,
                hint: tr('写下要长期记住的事…'),
              ),
              if (!_isEdit) ...[
                const SizedBox(height: HSpace.md),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final kind in _memoryKindOrder)
                      GestureDetector(
                        onTap: () => setState(() => _kind = kind),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: _kind == kind ? h.text : h.surface,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: h.border),
                          ),
                          child: Text(
                            _memoryKindLabels[kind] ?? kind,
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: _kind == kind
                                  ? (h.dark
                                        ? const Color(0xFF0A0A0B)
                                        : Colors.white)
                                  : h.textDim,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: HSpace.sm),
                Text(
                  _error!,
                  style: TextStyle(
                    fontSize: kBodySize,
                    color: HColors.errorOn(h.dark),
                  ),
                ),
              ],
              const SizedBox(height: HSpace.md),
              SizedBox(
                width: double.infinity,
                child: CupertinoButton(
                  onPressed: _saving ? null : _save,
                  color: h.text,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  borderRadius: BorderRadius.circular(HRadius.md),
                  child: _saving
                      ? CupertinoActivityIndicator(
                          radius: 9,
                          color: h.dark
                              ? const Color(0xFF0A0A0B)
                              : Colors.white,
                        )
                      : Text(
                          tr('保存'),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: h.dark
                                ? const Color(0xFF0A0A0B)
                                : Colors.white,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 人类可读的字节数：整数就不带小数（8 MB），否则一位小数（3.4 KB）。
String _fmtBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${_fmtNum(kb)} KB';
  return '${_fmtNum(kb / 1024)} MB';
}

/// 数字显示：整数值不带小数点（256），否则一位小数（3.4）。
String _fmtNum(double v) =>
    v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);

// ------------------------------------------------------------
// 记忆的**真存储**仍在 `services/global_memory.dart`（旧单文件
// `<externalFilesDir>/heracles/memory.md`）与后端线的 B1（三作用域
// `memory/` 目录）里 —— **UI 不碰存储、不做迁移**。
// 上面这一节只做展示与用户动作：数据源是 [MemoryDataSource]，
// 默认实现 [BridgeMemoryDataSource] 只读全局旧数据，工作区/会话
// 如实降级；测试注入 mock。B1 交付后换实现即可，页面不用重写。

// ============================================================ 通用设置
class GeneralSettingsPage extends StatelessWidget {
  const GeneralSettingsPage({super.key, required this.controller});

  final SettingsController controller;

  /// 构建通用设置二级页：按设置主页的分组卡片规范统一摆放。
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('通用设置')),
        leading: _iosBackLeading(context),
      ),
      body: ValueListenableBuilder<AppSettings>(
        valueListenable: controller,
        builder: (context, s, _) {
          final h = Hue.of(context);
          return ListView(
            padding: const EdgeInsets.only(bottom: HSpace.xl),
            children: [
              _SectionLabel(tr('显示')),
              _GroupCard(
                children: [
                  _GroupedItem(
                    title: tr('界面语言'),
                    child: _SegControl<AppLanguage>(
                      value: s.language,
                      options: AppLanguage.values,
                      labelOf: (v) => v.label,
                      onChanged: (v) {
                        setAppLocale(v.name);
                        unawaited(controller.setLanguage(v));
                      },
                    ),
                  ),
                  _GroupedItem(
                    title: tr('模型输出语言'),
                    child: _SegControl<AppLanguage>(
                      value: s.modelOutputLanguage,
                      options: AppLanguage.values,
                      labelOf: (v) => v.label,
                      onChanged: (v) =>
                          unawaited(controller.setModelOutputLanguage(v)),
                    ),
                  ),
                  _GroupedItem(
                    title: tr('字号大小'),
                    trailing: Text(
                      '${_fontStopLabel(s.fontSize)} · ${s.fontSize.round()}',
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _FontSlider(
                          h: h,
                          value: s.fontSize,
                          onChanged: controller.setFontSize,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                tr('小'),
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  color: h.textFaint,
                                ),
                              ),
                              Text(
                                tr('大'),
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  color: h.textFaint,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              _SectionLabel(tr('对话与交互')),
              _GroupCard(
                children: [
                  _GroupedItem(
                    title: tr('工作步骤展示'),
                    child: _SegControl<StepDetail>(
                      value: s.stepDetail,
                      options: StepDetail.values,
                      labelOf: (v) => v.label,
                      onChanged: controller.setStepDetail,
                    ),
                  ),
                  const _KeyboardEnterCard(grouped: true),
                  _GroupedItem(
                    title: tr('繁忙时发送'),
                    child: _SegControl<BusySendBehavior>(
                      value: s.busySend,
                      options: BusySendBehavior.values,
                      labelOf: (v) => v == BusySendBehavior.queue ? tr('排队') : '插队',
                      onChanged: controller.setBusySend,
                    ),
                  ),
                  _GroupedItem(
                    title: tr('决策模式入口'),
                    trailing: ElasticSwitch(
                      key: const Key('settings-decision-entry-switch'),
                      value: s.decisionEntryEnabled,
                      onChanged: (v) =>
                          unawaited(controller.setDecisionEntryEnabled(v)),
                    ),
                  ),
                ],
              ),
              _SectionLabel(tr('执行与费用')),
              _GroupCard(
                children: [
                  const _BackgroundRunCard(grouped: true),
                  _GroupedItem(
                    title: tr('最大轮次'),
                    child: _SegControl<int>(
                      value: s.maxTurns,
                      options: kMaxTurnsOptions,
                      labelOf: (v) => v == 0 ? tr('自动') : '$v',
                      onChanged: controller.setMaxTurns,
                    ),
                  ),
                  _BudgetAlertItem(
                    value: s.sessionBudgetAlertCny,
                    onChanged: (v) =>
                        unawaited(controller.setSessionBudgetAlertCny(v)),
                  ),
                ],
              ),
              _SectionLabel(tr('隐私与权限')),
              _GroupCard(
                children: [
                  _GroupedItem(
                    title: tr('本地隐私脱敏'),
                    trailing: ElasticSwitch(
                      key: const Key('settings-privacy-redact-switch'),
                      value: s.privacyRedactEnabled,
                      onChanged: (v) =>
                          unawaited(controller.setPrivacyRedactEnabled(v)),
                    ),
                  ),
                  _GroupedItem(
                    title: tr('新会话的默认权限'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _SegControl<PermissionMode>(
                          value: s.permission,
                          options: PermissionMode.values,
                          labelOf: (v) => v.label,
                          onChanged: controller.setPermission,
                        ),
                        if (s.permission.requiresElevation) ...[
                          const SizedBox(height: 13),
                          const _CardWarnNote(
                            '「完全访问」需要 Shizuku 或 root 才能真正生效。',
                          ),
                        ],
                      ],
                    ),
                  ),
                  _GroupedItem(
                    title: tr('确认方式'),
                    child: _SegControl<ConfirmMode>(
                      value: s.confirmMode,
                      options: ConfirmMode.values,
                      labelOf: (v) => v.label,
                      onChanged: controller.setConfirmMode,
                    ),
                  ),
                  const _AlwaysAllowedRow(grouped: true),
                ],
              ),
              _SectionLabel(tr('开发者')),
              _GroupCard(
                children: [
                  _GroupedItem(
                    title: tr('开发者模式'),
                    trailing: ElasticSwitch(
                      key: const Key('settings-developer-mode-switch'),
                      value: s.developerMode,
                      onChanged: (v) =>
                          unawaited(controller.setDeveloperMode(v)),
                    ),
                  ),
                  if (s.developerMode)
                    _GroupedItem(
                      title: tr('允许内网自签证书'),
                      trailing: ElasticSwitch(
                        key: const Key('settings-self-signed-switch'),
                        value: s.allowSelfSignedCerts,
                        onChanged: (v) {
                          applySelfSignedCertPolicy(v);
                          unawaited(controller.setAllowSelfSignedCerts(v));
                        },
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 分组大卡内部单项：保持与 [_SettingsCard] 相同的内边距与垂直居中规范。
class _GroupedItem extends StatelessWidget {
  const _GroupedItem({
    required this.title,
    this.trailing,
    this.child,
  });

  final String title;
  final Widget? trailing;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w500,
                    color: h.text,
                  ),
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: HSpace.sm),
                trailing!,
              ],
            ],
          ),
          if (child != null) ...[const SizedBox(height: 12), child!],
        ],
      ),
    );
  }
}

/// 单会话费用提醒自定义输入框（默认 ¥5；填 0 表示关闭）。
class _BudgetAlertItem extends StatefulWidget {
  const _BudgetAlertItem({
    required this.value,
    required this.onChanged,
  });

  final double value;
  final ValueChanged<double> onChanged;

  @override
  State<_BudgetAlertItem> createState() => _BudgetAlertItemState();
}

class _BudgetAlertItemState extends State<_BudgetAlertItem> {
  late final TextEditingController _ctrl;
  late final FocusNode _focus;

  String _format(double v) {
    if (v <= 0) return '0';
    return v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(2);
  }

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: _format(widget.value));
    _focus = FocusNode()..addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant _BudgetAlertItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus) {
      final next = _format(widget.value);
      if (_ctrl.text != next) _ctrl.text = next;
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (!_focus.hasFocus) _commit();
  }

  void _commit() {
    final raw = _ctrl.text.trim();
    if (raw.isEmpty) {
      _ctrl.text = '0';
      if (widget.value != 0) widget.onChanged(0);
      return;
    }
    final parsed = double.tryParse(raw);
    if (parsed == null || parsed < 0) {
      _ctrl.text = _format(widget.value);
      return;
    }
    final normalized = double.parse(parsed.toStringAsFixed(2));
    _ctrl.text = _format(normalized);
    if ((normalized - widget.value).abs() > 0.001) {
      widget.onChanged(normalized);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return _GroupedItem(
      title: tr('单会话费用提醒'),
      trailing: SizedBox(
        width: 112,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: h.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: h.border),
          ),
          child: Row(
            children: [
              Text(
                '¥',
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: TextField(
                  key: const Key('settings-budget-alert-input'),
                  controller: _ctrl,
                  focusNode: _focus,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: kBodySize, color: h.text),
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    border: InputBorder.none,
                  ),
                  onSubmitted: (_) => _commit(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================ 备份与导出（独立二级页）
class BackupSettingsPage extends StatelessWidget {
  const BackupSettingsPage({super.key, required this.controller});

  final SettingsController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('备份与导出')),
        leading: _iosBackLeading(context),
      ),
      body: ValueListenableBuilder<AppSettings>(
        valueListenable: controller,
        builder: (context, s, _) {
          return ListView(
            padding: const EdgeInsets.only(top: HSpace.md, bottom: HSpace.xl),
            children: [
              _GroupCard(
                children: [
                  _HomeRow(
                    key: const Key('settings-backup-export'),
                    title: tr('导出备份'),
                    subtitle: tr('复制 JSON 或分享备份文件'),
                    onTap: () => unawaited(_openBackupExportSheet(context, s)),
                  ),
                  _HomeRow(
                    key: const Key('settings-backup-import'),
                    title: tr('恢复备份'),
                    subtitle: tr('粘贴备份 JSON 恢复配置'),
                    onTap: () => unawaited(
                      _openBackupImportSheet(context, controller),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openBackupExportSheet(
    BuildContext context,
    AppSettings settings,
  ) async {
    var includeKeys = false;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      enableDrag: false,
      shape: const RoundedRectangleBorder(),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final h = Hue.of(ctx);
          return BwSheetShell(
            title: tr('导出配置备份'),
            onDismissRequest: () => Navigator.of(sheetCtx).pop(),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, HSpace.lg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('包含 API Key（换机专用）'),
                            style: TextStyle(fontSize: kBodySize, color: h.text),
                          ),
                        ),
                        ElasticSwitch(
                          value: includeKeys,
                          onChanged: (v) =>
                              setSheetState(() => includeKeys = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: HSpace.md),
                    HButtonRow(
                      children: [
                        HButton(
                          label: tr('复制 JSON'),
                          variant: HButtonVariant.secondary,
                          compact: true,
                          onPressed: () {
                            final json = ConfigBackupService.exportJson(
                              settings,
                              includeApiKeys: includeKeys,
                            );
                            unawaited(Clipboard.setData(ClipboardData(text: json)));
                            Navigator.of(sheetCtx).pop();
                            showIosToast(context, tr('已复制备份 JSON'));
                          },
                        ),
                        HButton(
                          label: tr('分享备份文件'),
                          variant: HButtonVariant.primary,
                          compact: true,
                          onPressed: () async {
                            Navigator.of(sheetCtx).pop();
                            final res = await ConfigBackupService.exportAndShareFile(
                              settings,
                              includeApiKeys: includeKeys,
                            );
                            if (!res.ok && context.mounted) {
                              showIosToast(context, res.error ?? tr('分享失败'));
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openBackupImportSheet(
    BuildContext context,
    SettingsController controller,
  ) async {
    final ctrl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      enableDrag: false,
      shape: const RoundedRectangleBorder(),
      builder: (sheetCtx) {
        final h = Hue.of(sheetCtx);
        return BwSheetShell(
          title: tr('恢复配置备份'),
          onDismissRequest: () => Navigator.of(sheetCtx).pop(),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                24,
                0,
                24,
                HSpace.lg + MediaQuery.viewInsetsOf(sheetCtx).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: h.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: h.border),
                    ),
                    child: TextField(
                      controller: ctrl,
                      maxLines: 6,
                      minLines: 4,
                      style: TextStyle(
                        fontSize: kBodySize,
                        color: h.text,
                        fontFamily: 'monospace',
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: tr('粘贴备份 JSON 内容'),
                        hintStyle: TextStyle(
                          fontSize: kBodySize,
                          color: h.textFaint,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: HSpace.md),
                  HButton(
                    label: tr('立即恢复'),
                    variant: HButtonVariant.primary,
                    compact: true,
                    onPressed: () async {
                      final res = await ConfigBackupService.importJson(
                        ctrl.text,
                        controller,
                      );
                      if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                      if (context.mounted) {
                        showIosToast(context, res.message);
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    ctrl.dispose();
  }
}

// ============================================================ 模型

class ModelSettingsPage extends StatelessWidget {
  const ModelSettingsPage({super.key, required this.controller});

  final SettingsController controller;

  /// 构建模型提供商列表与 JEV 决策引擎入口页。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('模型')),
        leading: _iosBackLeading(context),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: HSpace.sm),
            child: HIconButton(
              key: const Key('model-add-provider'),
              icon: AppIcons.add,
              tooltip: tr('添加模型提供商'),
              onPressed: () => _add(context),
            ),
          ),
        ],
      ),
      body: ValueListenableBuilder<AppSettings>(
        valueListenable: controller,
        builder: (context, s, _) => ListView(
          padding: const EdgeInsets.all(HSpace.lg),
          children: [
            Text(
              tr('填入各提供商的 API 密钥即可使用其模型。'),
              style: TextStyle(fontSize: kBodySize, color: h.textFaint),
            ),
            const SizedBox(height: HSpace.lg),
            ...s.providers.map(
              (p) => _ProviderCard(
                provider: p,
                onEdit: () => _edit(context, p),
                onSetDefault: () => controller.setDefaultProvider(p.id),
                onDelete: p.isOfficialAccount
                    ? null
                    : () => controller.removeProvider(p.id),
              ),
            ),
            // ★ JEV 决策引擎与提供商并列（2026-10-28 用户定）：
            // 同一张卡式行、同样点「编辑」进编辑页。
            _JevCard(
              onEdit: () => Navigator.of(context).push(
                CupertinoPageRoute(
                  builder: (_) =>
                      JevSettingsScreen(jev: JevController.shared()),
                ),
              ),
            ),
            const _ImageGenCard(),
            const _VideoGenCard(),
            const _CloudTtsCard(),

          ],
        ),
      ),
    );
  }

  /// 跳转编辑现有模型提供商并在返回后保存变更。
  Future<void> _edit(BuildContext context, ModelProviderConfig p) async {
    final result = await Navigator.of(context).push<ModelProviderConfig>(
      CupertinoPageRoute(builder: (_) => ProviderEditPage(provider: p)),
    );
    if (result != null) await controller.updateProvider(result);
  }

  /// 跳转新建模型提供商并在返回后添加到配置中。
  Future<void> _add(BuildContext context) async {
    final result = await Navigator.of(context).push<ModelProviderConfig>(
      CupertinoPageRoute(
        builder: (_) => const ProviderEditPage(
          provider: ModelProviderConfig(
            id: '',
            name: '',
            baseUrl: 'https://',
            model: '',
          ),
          isNew: true,
        ),
      ),
    );
    if (result != null) await controller.addProvider(result);
  }
}

/// 提供商菜单行已统一迁到 [BwActionCard]（2026-10-31 T2-4），不再保留裸 InkWell 行。

class _ProviderCard extends StatelessWidget {
  const _ProviderCard({
    required this.provider,
    required this.onEdit,
    required this.onSetDefault,
    this.onDelete,
  });

  final ModelProviderConfig provider;
  final VoidCallback onEdit;
  final VoidCallback onSetDefault;
  final VoidCallback? onDelete;

  /// **长按卡片 → 弹出操作菜单**（2026-10-14，用户要求）。
  ///
  /// ## 为什么用底部弹层而不是 contextMenu
  ///
  /// 与 App 其他地方一致（模型选择、权限选择都是 `showModalBottomSheet`）——
  /// 且真机实测锚点式菜单在键盘弹出时会错位（`docs/25` 记录的坑）。
  ///
  /// ## 为什么不用左滑删除
  ///
  /// `Dismissible` 在**卡片式列表**里容易误触（本卡片有"编辑/设为默认"
  /// 两个按钮在同一行），且删除 provider 是**不可逆**操作 ——
  /// 长按是明确的、需要停留的意图表达，更安全。
  Future<void> _showActions(BuildContext context) async {
    if (onDelete == null) return; // 官方账号不可删
    final h = Hue.of(context);
    final confirmed = await showModalBottomSheet<bool>(
      enableDrag: false,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(),
      builder: (sheetCtx) => BwSheetShell(
        onDismissRequest: () => Navigator.of(sheetCtx).pop(),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                  child: Text(
                    provider.name.isEmpty ? tr('(未命名)') : provider.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: h.text,
                    ),
                  ),
                ),
                BwActionCard(
                  h: h,
                  icon: CupertinoIcons.square_pencil,
                  label: tr('编辑'),
                  onTap: () => Navigator.of(sheetCtx).pop(false),
                ),
                const SizedBox(height: 8),
                BwActionCard(
                  h: h,
                  icon: CupertinoIcons.trash,
                  label: tr('删除'),
                  danger: true,
                  onTap: () => Navigator.of(sheetCtx).pop(true),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!context.mounted) return;
    if (confirmed == true) {
      // ★ 二次确认 —— 删除不可逆（连带清掉 Keystore 里的 Key）
      final ok = await showBwConfirmSheet(
        context,
        title: tr('删除这个提供商？'),
        message:
            '「${provider.name.isEmpty ? "(未命名)" : provider.name}」的配置'
            '与已保存的 API Key 都会被清除，无法恢复。',
        confirmLabel: tr('删除'),
        destructive: true,
      );
      if (ok && context.mounted) onDelete?.call();
    } else if (confirmed == false) {
      onEdit();
    }
  }

  /// 构建模型提供商卡片，展示配置状态与设为默认/编辑按钮。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    // ★★ "可用"的判据必须包含自建后端（2026-10-15 真机实测修复）★★
    //
    // ## 修的是什么
    //
    // 用户实测（截图）：**本地模型（llama.cpp）与 qwen 明明能用**
    //（聊天页能选、qwen 的"测试连接"通过），设置页却显示
    // ⚪ 灰点 + 「未配置 API Key」—— 用户会以为配置坏了。
    //
    // ## 根因
    //
    // 旧判据只有 `apiKey.isNotEmpty` —— **漏了"自建/局域网不需要 Key"**。
    // `AppSettings.isLocalConfig` 早已能识别自建后端
    //（RFC1918 私有网段 + 回环），但这里没用它。
    //
    // ⚠️ 这是**同一类 bug 的漏网**：模型选择弹层（`input_bar.dart`）
    //    早就用了 `isConfigured || isLocalConfig` 的正确判据，
    //    设置页这份没跟上 —— 两处判据不一致才会出现
    //    "能选但显示未配置"的矛盾现象。
    //
    // 现在两处统一：**判"可用"一律走这个方法**。
    final configured =
        provider.isConfigured || AppSettings.isLocalConfig(provider);
    return GestureDetector(
      // ★ 长按 → 操作菜单（编辑 / 删除）
      onLongPress: onDelete == null ? null : () => _showActions(context),
      child: Container(
        margin: const EdgeInsets.only(bottom: HSpace.md),
        decoration: BoxDecoration(
          color: h.surface,
          borderRadius: BorderRadius.circular(HRadius.lg),
          border: Border.all(
            color: provider.isDefault ? h.accent : h.border,
            width: provider.isDefault ? 1.5 : 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            HSpace.lg,
            HSpace.md,
            HSpace.sm,
            HSpace.md,
          ),
          child: Row(
            children: [
              // 配置状态点 —— 一眼看出哪个能用
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: configured ? HColors.successOn(h.dark) : h.textFaint,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: HSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            provider.name.isEmpty ? tr('(未命名)') : provider.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: kBodySize,
                              fontWeight: FontWeight.w500,
                              color: h.text,
                            ),
                          ),
                        ),
                        if (provider.isDefault) ...[
                          const SizedBox(width: HSpace.sm),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: h.accent.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(HRadius.pill),
                            ),
                            child: Text(
                              tr('默认'),
                              style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: h.accent,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      // ★ 副标题也要认自建后端（2026-10-15，BUG-4 同一处）——
                      //   本地/自建 provider 没有 API Key 是**正常的**，
                      //   不该显示"未配置"。
                      configured
                          ? '${provider.model} · ${provider.baseUrl}'
                          : tr('未配置 API Key'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                    ),
                  ],
                ),
              ),
              if (!provider.isDefault && configured)
                CupertinoButton(
                  onPressed: onSetDefault,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
                  foregroundColor: h.textDim,
                  child: Text(tr('设为默认'), style: TextStyle(fontSize: kBodySize)),
                ),
              CupertinoButton(
                onPressed: onEdit,
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
                foregroundColor: h.text,
                child: Text(tr('编辑'), style: TextStyle(fontSize: kBodySize)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// **JEV 决策引擎卡**（2026-10-28 用户定）：在「模型」页与提供商
/// 卡并列，版式与 `_ProviderCard` 一致（状态点 + 名称 + 状态副行 +
/// 右侧「编辑」）。状态如实：云端看接口地址是否已填，本地看模型
/// 是否已下载（引擎未接入也直说，不假装可用）。
class _JevCard extends StatefulWidget {
  const _JevCard({required this.onEdit});

  final VoidCallback onEdit;

  /// 创建 JEV 决策引擎卡片状态。
  @override
  State<_JevCard> createState() => _JevCardState();
}

class _JevCardState extends State<_JevCard> {
  final JevController _jev = JevController.shared();

  /// 首次挂载时加载 JEV 配置与本地模型状态。
  @override
  void initState() {
    super.initState();
    if (!_jev.loaded) unawaited(_jev.load());
  }

  /// 构建展示 JEV 来源与就绪状态的卡片行。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return AnimatedBuilder(
      animation: _jev,
      builder: (context, _) {
        final config = _jev.config;
        final bool ready;
        final String status;
        switch (config.source) {
          case JevSource.cloud:
            // 地址已预置（2026-10-29）→「配没配好」看密钥在不在位。
            if (!config.cloudReady) {
              ready = false;
              status = '未配置接口地址';
            } else if (!_jev.cloudKeyPresent) {
              ready = false;
              status = '待填密钥';
            } else {
              ready = true;
              status = '已配置';
            }
          case JevSource.local08:
          case JevSource.local2b:
            final downloaded = _jev.isDownloaded(config.source);
            ready = downloaded;
            status = downloaded ? tr('模型已下载 · 引擎未接入') : '模型未下载';
        }
        return Container(
          margin: const EdgeInsets.only(bottom: HSpace.md),
          decoration: BoxDecoration(
            color: h.surface,
            borderRadius: BorderRadius.circular(HRadius.lg),
            border: Border.all(color: h.border),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              HSpace.lg,
              HSpace.md,
              HSpace.sm,
              HSpace.md,
            ),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: ready ? HColors.successOn(h.dark) : h.textFaint,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: HSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('JEV 决策引擎'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w500,
                          color: h.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '来源 ${config.source.label} · $status',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                      ),
                    ],
                  ),
                ),
                CupertinoButton(
                  onPressed: widget.onEdit,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
                  foregroundColor: h.text,
                  child: Text(tr('编辑'), style: TextStyle(fontSize: kBodySize)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 生图模型卡片（与 `_JevCard` 同版式、同交互）：点「编辑」推入独立二级页。
class _ImageGenCard extends StatefulWidget {
  const _ImageGenCard();

  @override
  State<_ImageGenCard> createState() => _ImageGenCardState();
}

class _ImageGenCardState extends State<_ImageGenCard> {
  final ImageGenConfigService _svc = ImageGenConfigService.instance;

  @override
  void initState() {
    super.initState();
    if (!_svc.loaded) unawaited(_svc.load());
  }

  void _openEditor() {
    Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => const ImageGenSettingsPage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return AnimatedBuilder(
      animation: _svc,
      builder: (context, _) {
        final cfg = _svc.config;
        final ready = cfg.enabled &&
            cfg.model.trim().isNotEmpty &&
            (cfg.reuseActiveProvider ||
                (cfg.baseUrl.trim().isNotEmpty && cfg.apiKey.trim().isNotEmpty));
        final status = !cfg.enabled
            ? tr('未启用')
            : cfg.model.trim().isEmpty
                ? tr('未填模型名')
                : cfg.reuseActiveProvider
                    ? '${cfg.model.trim()} · ${tr('复用当前密钥')}'
                    : cfg.model.trim();
        return Container(
          margin: const EdgeInsets.only(bottom: HSpace.md),
          decoration: BoxDecoration(
            color: h.surface,
            borderRadius: BorderRadius.circular(HRadius.lg),
            border: Border.all(color: h.border),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              HSpace.lg,
              HSpace.md,
              HSpace.sm,
              HSpace.md,
            ),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: ready ? HColors.successOn(h.dark) : h.textFaint,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: HSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('生图模型'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w500,
                          color: h.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                      ),
                    ],
                  ),
                ),
                CupertinoButton(
                  onPressed: _openEditor,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
                  foregroundColor: h.text,
                  child: Text(tr('编辑'), style: TextStyle(fontSize: kBodySize)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 生图模型独立编辑页（与 `ProviderEditPage` / `JevSettingsScreen` 交互完全一致）。
class ImageGenSettingsPage extends StatefulWidget {
  const ImageGenSettingsPage({super.key});

  @override
  State<ImageGenSettingsPage> createState() => _ImageGenSettingsPageState();
}

class _ImageGenSettingsPageState extends State<ImageGenSettingsPage> {
  final ImageGenConfigService _svc = ImageGenConfigService.instance;
  late bool _enabled;
  late bool _reuseActive;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _keyCtrl;

  @override
  void initState() {
    super.initState();
    final cfg = _svc.config;
    _enabled = cfg.enabled;
    _reuseActive = cfg.reuseActiveProvider;
    _modelCtrl = TextEditingController(text: cfg.model);
    _urlCtrl = TextEditingController(text: cfg.baseUrl);
    _keyCtrl = TextEditingController(text: cfg.apiKey);
    if (!_svc.loaded) {
      unawaited(
        _svc.load().then((loaded) {
          if (!mounted) return;
          setState(() {
            _enabled = loaded.enabled;
            _reuseActive = loaded.reuseActiveProvider;
            _modelCtrl.text = loaded.model;
            _urlCtrl.text = loaded.baseUrl;
            _keyCtrl.text = loaded.apiKey;
          });
        }),
      );
    }
  }

  @override
  void dispose() {
    _modelCtrl.dispose();
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await _svc.save(
      ImageGenConfig(
        enabled: _enabled,
        reuseActiveProvider: _reuseActive,
        model: _modelCtrl.text.trim(),
        baseUrl: _urlCtrl.text.trim(),
        apiKey: _keyCtrl.text.trim(),
      ),
    );
    if (!mounted) return;
    showIosToast(context, tr('已保存'));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('生图模型')),
        leading: _iosBackLeading(context),
        actions: [
          CupertinoButton(
            onPressed: _save,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
            foregroundColor: h.accent,
            child: Text(tr('保存')),
          ),
          const SizedBox(width: HSpace.sm),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(HSpace.lg),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: HSpace.lg,
              vertical: HSpace.sm,
            ),
            decoration: BoxDecoration(
              color: h.surface,
              borderRadius: BorderRadius.circular(HRadius.lg),
              border: Border.all(color: h.border),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('启用'),
                          style: TextStyle(fontSize: kBodySize, color: h.text),
                        ),
                      ),
                      ElasticSwitch(
                        value: _enabled,
                        onChanged: (v) => setState(() => _enabled = v),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: h.border),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('复用当前提供商密钥'),
                          style: TextStyle(fontSize: kBodySize, color: h.text),
                        ),
                      ),
                      ElasticSwitch(
                        value: _reuseActive,
                        onChanged: (v) => setState(() => _reuseActive = v),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: HSpace.lg),
          HTextField(
            controller: _modelCtrl,
            label: tr('模型名'),
            hint: 'gpt-image-1 / FLUX / seedream',
          ),
          if (!_reuseActive) ...[
            const SizedBox(height: HSpace.md),
            HTextField(
              controller: _urlCtrl,
              label: 'Base URL',
              hint: 'https://api.example.com/v1',
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: HSpace.md),
            HTextField(
              controller: _keyCtrl,
              label: 'API Key',
              hint: 'sk-...',
              obscureText: true,
            ),
          ],
        ],
      ),
    );
  }
}

/// 视频生成模型卡片（与 `_ImageGenCard` 同版式、同交互）。
class _VideoGenCard extends StatefulWidget {
  const _VideoGenCard();

  @override
  State<_VideoGenCard> createState() => _VideoGenCardState();
}

class _VideoGenCardState extends State<_VideoGenCard> {
  final VideoGenConfigService _svc = VideoGenConfigService.instance;

  @override
  void initState() {
    super.initState();
    if (!_svc.loaded) unawaited(_svc.load());
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return AnimatedBuilder(
      animation: _svc,
      builder: (context, _) {
        final cfg = _svc.config;
        final ready = cfg.enabled &&
            cfg.model.trim().isNotEmpty &&
            (cfg.reuseActiveProvider ||
                (cfg.baseUrl.trim().isNotEmpty && cfg.apiKey.trim().isNotEmpty));
        final status = !cfg.enabled
            ? tr('未启用')
            : cfg.model.trim().isEmpty
                ? tr('未填模型名')
                : cfg.reuseActiveProvider
                    ? '${cfg.model.trim()} · ${tr('复用当前密钥')}'
                    : cfg.model.trim();
        return Container(
          margin: const EdgeInsets.only(bottom: HSpace.md),
          decoration: BoxDecoration(
            color: h.surface,
            borderRadius: BorderRadius.circular(HRadius.lg),
            border: Border.all(color: h.border),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              HSpace.lg,
              HSpace.md,
              HSpace.sm,
              HSpace.md,
            ),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: ready ? HColors.successOn(h.dark) : h.textFaint,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: HSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('视频生成模型'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w500,
                          color: h.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                      ),
                    ],
                  ),
                ),
                CupertinoButton(
                  onPressed: () => Navigator.of(context).push(
                    CupertinoPageRoute(
                      builder: (_) => const VideoGenSettingsPage(),
                    ),
                  ),
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
                  foregroundColor: h.text,
                  child: Text(tr('编辑'), style: TextStyle(fontSize: kBodySize)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class VideoGenSettingsPage extends StatefulWidget {
  const VideoGenSettingsPage({super.key});

  @override
  State<VideoGenSettingsPage> createState() => _VideoGenSettingsPageState();
}

class _VideoGenSettingsPageState extends State<VideoGenSettingsPage> {
  final VideoGenConfigService _svc = VideoGenConfigService.instance;
  late bool _enabled;
  late bool _reuseActive;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _keyCtrl;

  @override
  void initState() {
    super.initState();
    final cfg = _svc.config;
    _enabled = cfg.enabled;
    _reuseActive = cfg.reuseActiveProvider;
    _modelCtrl = TextEditingController(text: cfg.model);
    _urlCtrl = TextEditingController(text: cfg.baseUrl);
    _keyCtrl = TextEditingController(text: cfg.apiKey);
    if (!_svc.loaded) {
      unawaited(
        _svc.load().then((loaded) {
          if (!mounted) return;
          setState(() {
            _enabled = loaded.enabled;
            _reuseActive = loaded.reuseActiveProvider;
            _modelCtrl.text = loaded.model;
            _urlCtrl.text = loaded.baseUrl;
            _keyCtrl.text = loaded.apiKey;
          });
        }),
      );
    }
  }

  @override
  void dispose() {
    _modelCtrl.dispose();
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await _svc.save(
      VideoGenConfig(
        enabled: _enabled,
        reuseActiveProvider: _reuseActive,
        model: _modelCtrl.text.trim(),
        baseUrl: _urlCtrl.text.trim(),
        apiKey: _keyCtrl.text.trim(),
      ),
    );
    if (!mounted) return;
    showIosToast(context, tr('已保存'));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('视频生成模型')),
        leading: _iosBackLeading(context),
        actions: [
          CupertinoButton(
            onPressed: _save,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
            foregroundColor: h.accent,
            child: Text(tr('保存')),
          ),
          const SizedBox(width: HSpace.sm),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(HSpace.lg),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: HSpace.lg,
              vertical: HSpace.sm,
            ),
            decoration: BoxDecoration(
              color: h.surface,
              borderRadius: BorderRadius.circular(HRadius.lg),
              border: Border.all(color: h.border),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('启用'),
                          style: TextStyle(fontSize: kBodySize, color: h.text),
                        ),
                      ),
                      ElasticSwitch(
                        value: _enabled,
                        onChanged: (v) => setState(() => _enabled = v),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: h.border),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('复用当前提供商密钥'),
                          style: TextStyle(fontSize: kBodySize, color: h.text),
                        ),
                      ),
                      ElasticSwitch(
                        value: _reuseActive,
                        onChanged: (v) => setState(() => _reuseActive = v),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: HSpace.lg),
          HTextField(
            controller: _modelCtrl,
            label: tr('模型名'),
            hint: 'kling / wan / seedance / sora',
          ),
          if (!_reuseActive) ...[
            const SizedBox(height: HSpace.md),
            HTextField(
              controller: _urlCtrl,
              label: 'Base URL',
              hint: 'https://api.example.com/v1',
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: HSpace.md),
            HTextField(
              controller: _keyCtrl,
              label: 'API Key',
              hint: 'sk-...',
              obscureText: true,
            ),
          ],
        ],
      ),
    );
  }
}

/// 云端 TTS 音色卡片（默认关闭，回落免费离线 Android 系统 TTS）。
class _CloudTtsCard extends StatefulWidget {
  const _CloudTtsCard();

  @override
  State<_CloudTtsCard> createState() => _CloudTtsCardState();
}

class _CloudTtsCardState extends State<_CloudTtsCard> {
  final CloudTtsConfigService _svc = CloudTtsConfigService.instance;

  @override
  void initState() {
    super.initState();
    if (!_svc.loaded) unawaited(_svc.load());
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return AnimatedBuilder(
      animation: _svc,
      builder: (context, _) {
        final cfg = _svc.config;
        final ready = cfg.enabled &&
            cfg.model.trim().isNotEmpty &&
            (cfg.reuseActiveProvider ||
                (cfg.baseUrl.trim().isNotEmpty && cfg.apiKey.trim().isNotEmpty));
        final status = !cfg.enabled
            ? tr('默认系统离线音色')
            : cfg.voice.trim().isEmpty
                ? cfg.model.trim()
                : '${cfg.model.trim()} · ${cfg.voice.trim()}';
        return Container(
          margin: const EdgeInsets.only(bottom: HSpace.md),
          decoration: BoxDecoration(
            color: h.surface,
            borderRadius: BorderRadius.circular(HRadius.lg),
            border: Border.all(color: h.border),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              HSpace.lg,
              HSpace.md,
              HSpace.sm,
              HSpace.md,
            ),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: ready ? HColors.successOn(h.dark) : h.textFaint,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: HSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('云端语音音色'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w500,
                          color: h.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                      ),
                    ],
                  ),
                ),
                CupertinoButton(
                  onPressed: () => Navigator.of(context).push(
                    CupertinoPageRoute(
                      builder: (_) => const CloudTtsSettingsPage(),
                    ),
                  ),
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
                  foregroundColor: h.text,
                  child: Text(tr('编辑'), style: TextStyle(fontSize: kBodySize)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class CloudTtsSettingsPage extends StatefulWidget {
  const CloudTtsSettingsPage({super.key});

  @override
  State<CloudTtsSettingsPage> createState() => _CloudTtsSettingsPageState();
}

class _CloudTtsSettingsPageState extends State<CloudTtsSettingsPage> {
  final CloudTtsConfigService _svc = CloudTtsConfigService.instance;
  late bool _enabled;
  late bool _reuseActive;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _voiceCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _keyCtrl;

  @override
  void initState() {
    super.initState();
    final cfg = _svc.config;
    _enabled = cfg.enabled;
    _reuseActive = cfg.reuseActiveProvider;
    _modelCtrl = TextEditingController(text: cfg.model);
    _voiceCtrl = TextEditingController(text: cfg.voice);
    _urlCtrl = TextEditingController(text: cfg.baseUrl);
    _keyCtrl = TextEditingController(text: cfg.apiKey);
    if (!_svc.loaded) {
      unawaited(
        _svc.load().then((loaded) {
          if (!mounted) return;
          setState(() {
            _enabled = loaded.enabled;
            _reuseActive = loaded.reuseActiveProvider;
            _modelCtrl.text = loaded.model;
            _voiceCtrl.text = loaded.voice;
            _urlCtrl.text = loaded.baseUrl;
            _keyCtrl.text = loaded.apiKey;
          });
        }),
      );
    }
  }

  @override
  void dispose() {
    _modelCtrl.dispose();
    _voiceCtrl.dispose();
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await _svc.save(
      CloudTtsConfig(
        enabled: _enabled,
        reuseActiveProvider: _reuseActive,
        model: _modelCtrl.text.trim(),
        voice: _voiceCtrl.text.trim(),
        baseUrl: _urlCtrl.text.trim(),
        apiKey: _keyCtrl.text.trim(),
      ),
    );
    if (!mounted) return;
    showIosToast(context, tr('已保存'));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('云端语音音色')),
        leading: _iosBackLeading(context),
        actions: [
          CupertinoButton(
            onPressed: _save,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
            foregroundColor: h.accent,
            child: Text(tr('保存')),
          ),
          const SizedBox(width: HSpace.sm),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(HSpace.lg),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: HSpace.lg,
              vertical: HSpace.sm,
            ),
            decoration: BoxDecoration(
              color: h.surface,
              borderRadius: BorderRadius.circular(HRadius.lg),
              border: Border.all(color: h.border),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('启用'),
                          style: TextStyle(fontSize: kBodySize, color: h.text),
                        ),
                      ),
                      ElasticSwitch(
                        value: _enabled,
                        onChanged: (v) => setState(() => _enabled = v),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: h.border),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('复用当前提供商密钥'),
                          style: TextStyle(fontSize: kBodySize, color: h.text),
                        ),
                      ),
                      ElasticSwitch(
                        value: _reuseActive,
                        onChanged: (v) => setState(() => _reuseActive = v),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: HSpace.lg),
          HTextField(
            controller: _modelCtrl,
            label: tr('模型名'),
            hint: 'tts-1 / gpt-4o-mini-tts / CosyVoice',
          ),
          const SizedBox(height: HSpace.md),
          HTextField(
            controller: _voiceCtrl,
            label: tr('音色'),
            hint: 'alloy / nova / longxiaochun',
          ),
          if (!_reuseActive) ...[
            const SizedBox(height: HSpace.md),
            HTextField(
              controller: _urlCtrl,
              label: 'Base URL',
              hint: 'https://api.example.com/v1',
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: HSpace.md),
            HTextField(
              controller: _keyCtrl,
              label: 'API Key',
              hint: 'sk-...',
              obscureText: true,
            ),
          ],
        ],
      ),
    );
  }
}

/// 提供商编辑页 —— **真实功能**：填完后 `enabled` 变 true，
/// 可以作为后端使用。
class ProviderEditPage extends StatefulWidget {
  const ProviderEditPage({
    super.key,
    required this.provider,
    this.isNew = false,
  });

  final ModelProviderConfig provider;
  final bool isNew;

  /// 创建提供商编辑页状态。
  @override
  State<ProviderEditPage> createState() => _ProviderEditPageState();
}

class _ProviderEditPageState extends State<ProviderEditPage> {
  late final TextEditingController _name = TextEditingController(
    text: widget.provider.name,
  );
  late final TextEditingController _baseUrl = TextEditingController(
    text: widget.provider.baseUrl,
  );
  late final TextEditingController _model = TextEditingController(
    text: widget.provider.model,
  );
  late final TextEditingController _apiKey = TextEditingController(
    text: widget.provider.apiKey,
  );
  bool _obscure = true;

  // ---- P3：主流服务商一键预设 + 任意第三方自动拉取模型/上限 ----
  static const List<({String name, String baseUrl, ProviderProtocol protocol})>
      _presets = [
    (
      name: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com/v1',
      protocol: ProviderProtocol.openaiChat,
    ),
    (
      name: '通义千问',
      baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
      protocol: ProviderProtocol.openaiChat,
    ),
    (
      name: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      protocol: ProviderProtocol.openaiResponses,
    ),
    (
      name: 'Claude',
      baseUrl: 'https://api.anthropic.com',
      protocol: ProviderProtocol.anthropic,
    ),
    (
      name: 'Gemini',
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
      protocol: ProviderProtocol.openaiChat,
    ),
    (
      name: '智谱',
      baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      protocol: ProviderProtocol.openaiChat,
    ),
    (
      name: 'Kimi',
      baseUrl: 'https://api.moonshot.cn/v1',
      protocol: ProviderProtocol.openaiChat,
    ),
  ];

  Timer? _autoFetchDebounce;
  String? _lastAutoFetchedSignature;

  @override
  void initState() {
    super.initState();
    _baseUrl.addListener(_scheduleAutoFetch);
    _apiKey.addListener(_scheduleAutoFetch);
  }

  void _applyPreset(
    ({String name, String baseUrl, ProviderProtocol protocol}) preset,
  ) {
    setState(() {
      _name.text = preset.name;
      _baseUrl.text = preset.baseUrl;
      _protocol = preset.protocol;
    });
    _scheduleAutoFetch();
  }

  void _scheduleAutoFetch() {
    _autoFetchDebounce?.cancel();
    final url = _baseUrl.text.trim();
    final key = _apiKey.text.trim();
    final looksValidUrl =
        url.startsWith('https://') || url.startsWith('http://');
    if (!looksValidUrl || key.length < 8) return;
    final sig = '$url|$key';
    if (sig == _lastAutoFetchedSignature || _loadingModels) return;
    _autoFetchDebounce = Timer(const Duration(milliseconds: 800), () {
      if (!mounted || _loadingModels) return;
      final curUrl = _baseUrl.text.trim();
      final curKey = _apiKey.text.trim();
      final curSig = '$curUrl|$curKey';
      if (curSig == _lastAutoFetchedSignature) return;
      _lastAutoFetchedSignature = curSig;
      unawaited(_fetchModels(autoTriggered: true));
    });
  }

  /// **上下文长度**（token，2026-10-14 用户反馈新增）。
  ///
  /// 用户实测：基元律动的 `deepseek-v4-flash-0731` 是 **1M**，
  /// 而 App 猜 128K → ① 使用率失真 ② **按 128K×0.8 过早压缩会话**。
  ///
  /// 留空 = 用后端默认（本地 4096 / 云端 128K）。
  /// 「获取可用模型」若从 `/models` 读到真实值，会自动填进来。
  /// ★ 2026-11-10（用户点名）：初值必须走**人类可读单位** —— `128K` / `32K` /
  /// `1M`，不是换算后的 `131072` / `32768`。用户原话：「我要他显示的就是
  /// 128k 和 32k，或者 1M 也是！不是换算后的！」
  /// 规则由 [formatTokenCount] 承担（1M 整除 → `M`、1024 整除 → `K`、否则纯
  /// 数字、`<= 0` → 空串靠占位符）。**别写回 `.toString()`。**
  /// ★ 2026-11-27（用户要求）：**每个模型**单独设上下文窗口。
  ///
  /// 旧实现是一对共享 controller —— 目录里 3 个模型填的是同一个值，
  /// 用户改一个等于全改。现在按模型 id 各存一份，落到
  /// `modelCapabilities[id]`（逐模型优先，provider 级只当兜底）。
  final Map<String, TextEditingController> _ctxByModel = {};
  final Map<String, TextEditingController> _outByModel = {};

  /// 取某个模型的「上下文窗口」controller（懒建；初值 = 该模型已存值，
  /// 没有再回落到 provider 级）。
  TextEditingController _ctxCtl(String id) => _ctxByModel.putIfAbsent(id, () {
    final v = widget.provider.effectiveContextWindowOf(id);
    return TextEditingController(text: v > 0 ? formatTokenCount(v) : '');
  });

  /// 取某个模型的「最大输出」controller。
  TextEditingController _outCtl(String id) => _outByModel.putIfAbsent(id, () {
    final v = widget.provider.effectiveMaxOutputTokensOf(id);
    return TextEditingController(text: v > 0 ? formatTokenCount(v) : '');
  });

  /// **已选模型目录**（2026-10-14，参考图对齐：容器 + 多选）。
  ///
  /// 参考图的关键差异：不是"单选替换模型名"，而是**模型目录**——
  /// 拉回来打勾多个，目录外的 ID 仍可手填直发。
  ///
  /// ★ 初值必须来自 [widget.provider.modelCatalog]（2026-10-14
  ///   真机 bug：原来写死 `const []` —— 每次进编辑页目录都空，
  ///   保存后把已存的目录**覆盖回空**，用户"保存了但目录里不显示"）。
  /// **单轮最大输出 token**（2026-11-05 用户要求可配，留空 = 契约默认 16384）。
  /// ★ 同上：输出上限初值也走 [formatTokenCount]（`32768 → 32K`）。

  /// 哪一行模型展开了「窗口 / 输出上限」面板（null = 都收起）。
  String? _expandedModel;
  late List<String> _modelCatalog = [...widget.provider.modelCatalog];

  /// 拉取中（右上角轻量转圈）
  bool _loadingModels = false;

  /// **模型能力缓存**（2026-10-14 第三版）—— 从服务端拉到，
  /// 保存时随 provider 一起持久化。
  ///
  /// 为什么要持久化：第二版放内存里，App 重启就丢，用户又看到
  /// 「⚠️ 未从服务端获取」。用户实测抓到了这个。
  late Map<String, ModelCapability> _modelCapabilities = {
    ...widget.provider.modelCapabilities,
  };

  /// 拉取失败的提示
  String? _modelsError;

  /// **API 协议**（2026-10-14）—— 初值 = 已存的声明（默认 OpenAI Chat）
  late ProviderProtocol _protocol = widget.provider.protocol;

  /// **拉取可用模型**（GET {baseUrl}/models，OpenAI 标准端点；支持任意第三方服务商）。
  Future<void> _fetchModels({bool autoTriggered = false}) async {
    final baseUrl = _baseUrl.text.trim();
    final apiKey = _apiKey.text.trim();
    if (baseUrl.isEmpty) {
      if (!autoTriggered) setState(() => _modelsError = '先填 API 地址');
      return;
    }
    setState(() {
      _loadingModels = true;
      _modelsError = null;
    });
    try {
      final bridge = AgentBridge();
      final models = await bridge.fetchModels(baseUrl: baseUrl, apiKey: apiKey);
      if (!mounted) return;
      final caps = bridge.lastFetchedCaps;
      setState(() {
        // 合并进目录（保留用户手填的，去重 + 排序）
        final merged = [..._modelCatalog, ...models];
        _modelCatalog = merged.toSet().toList()..sort();

        // ★ P3：服务端返回上下文窗口 / 最大输出时，自动回填能力表与每行输入框（不覆盖用户已手填值）。
        if (caps.isNotEmpty) {
          _modelCapabilities = {
            ..._modelCapabilities,
            for (final e in caps.entries)
              e.key: ModelCapability(
                contextWindow: e.value.contextWindow ?? 0,
                maxOutputTokens: e.value.maxOutputTokens,
                supportsTools: e.value.supportsTools,
                supportsReasoning: e.value.supportsReasoning,
                reasoningLevelsEffective: _protocol.reasoningLevelsEffective,
              ),
          };
          for (final e in caps.entries) {
            final cw = e.value.contextWindow;
            if (cw != null && cw > 0) {
              final ctl = _ctxCtl(e.key);
              if (ctl.text.trim().isEmpty) {
                ctl.text = formatTokenCount(cw);
              }
            }
            final mo = e.value.maxOutputTokens;
            if (mo != null && mo > 0) {
              final ctl = _outCtl(e.key);
              if (ctl.text.trim().isEmpty) {
                ctl.text = formatTokenCount(mo);
              }
            }
          }
        }
      });

      if (!mounted) return;
      final withCaps = caps.values
          .where((c) => (c.contextWindow ?? 0) > 0 || (c.maxOutputTokens ?? 0) > 0)
          .length;
      showIosToast(
        context,
        '找到 ${models.length} 个模型'
        '${withCaps > 0 ? "（已自动填入 $withCaps 个模型上限）" : ""}',
      );
    } on AgentBridgeException catch (e) {
      if (!mounted) return;
      if (!autoTriggered) setState(() => _modelsError = e.message);
    } catch (e) {
      if (!mounted) return;
      if (!autoTriggered) setState(() => _modelsError = '$e');
    } finally {
      if (mounted) setState(() => _loadingModels = false);
    }
  }

  /// **删除 _FetchModelsButton 的说明**（2026-10-14）：
  /// 首版做成"大按钮 + 展开列表"，用户给了参考图 —— 形态是
  /// 「模型目录」标签 + 右上角轻量入口 + 已选容器（+ 添加）。
  /// 已按参考图重构为内联 UI（见 `_fetchModels` 与 build 里的目录区）。

  /// 释放所有文本输入控制器。
  @override
  void dispose() {
    _autoFetchDebounce?.cancel();
    _baseUrl.removeListener(_scheduleAutoFetch);
    _apiKey.removeListener(_scheduleAutoFetch);
    _name.dispose();
    _baseUrl.dispose();
    _model.dispose();
    _apiKey.dispose();
    for (final c in _ctxByModel.values) {
      c.dispose();
    }
    for (final c in _outByModel.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// 汇总每行填的「窗口 / 输出上限」，交给
  /// [ModelProviderConfig.withModelLimits] 物化进能力表。
  ///
  /// 关键：**目录里每个模型都会拿到自己的一条**（含未被编辑的那些，
  /// 用它们原本生效的值），所以保存 1017 不会让另外两个跟着变。
  Map<String, ModelCapability> _perModelLimits() {
    final limits = <String, ({int context, int maxOutput})>{};
    for (final id in <String>{
      ..._modelCatalog,
      ..._ctxByModel.keys,
      ..._outByModel.keys,
    }) {
      limits[id] = (
        context: parseTokenCount(_ctxCtl(id).text) ?? 0,
        maxOutput: parseTokenCount(_outCtl(id).text) ?? 0,
      );
    }
    // ase: _modelCapabilities —— 保住「获取可用模型」拉到的服务端能力。
    return widget.provider
        .withModelLimits(limits, base: _modelCapabilities)
        .modelCapabilities;
  }

  /// 组装提供商配置并回传给上级页面保存。
  void _save() {
    // ★ 模型同步（2026-10-14）：目录里的第一项 = 实际发送用的 model。
    //
    // 用户原话：「要模型名干嘛？下面不是加入了嘛？」——
    // 单值"模型名"输入框已删；model 字段保留（请求需要），
    // 但它的值来自目录（用户点选），不再有独立输入框。
    //
    // ⚠️ 目录为空且 _model 也空 → 不覆盖（保持原值，避免把
    //    已能用的配置改坏）。
    final currentModel = _model.text.trim();
    if (_modelCatalog.isNotEmpty && !_modelCatalog.contains(currentModel)) {
      _model.text = _modelCatalog.first;
    }
    final p = widget.provider.copyWith(
      name: _name.text.trim().isEmpty
          ? (_model.text.trim().isEmpty ? tr('未命名') : _model.text.trim())
          : _name.text.trim(),
      baseUrl: _baseUrl.text.trim(),
      model: _model.text.trim(),
      apiKey: _apiKey.text.trim(),
      // ★ API 协议（2026-10-14）：决定 AgentBridge 分派到哪个 provider
      protocol: _protocol,
      // ★ 2026-11-27（用户实测 bug「设了 1017，其他两个也变成一样」）：
      //   **provider 级不再被当前模型覆盖** —— 它只作为「目录外模型」的兜底；
      //   目录里每个模型在下面 `withModelLimits` 里各写一份真实值。
      contextLength: widget.provider.contextLength,
      maxOutputTokens: widget.provider.maxOutputTokens,
      modelCapabilities: _perModelLimits(),
      // ★ 模型目录（2026-10-14）：拉取/手填的可用模型清单
      modelCatalog: _modelCatalog,
    );
    final result = widget.isNew
        ? ModelProviderConfig(
            id: 'p${DateTime.now().millisecondsSinceEpoch}',
            name: p.name,
            baseUrl: p.baseUrl,
            model: p.model,
            apiKey: p.apiKey,
            enabled: p.isConfigured,
            modelCatalog: p.modelCatalog,
            // ★ 2026-10-19 修 bug：新增 provider 时漏了这三项 ——
            //   走"添加"路径保存后，协议退回 openaiChat、上下文长度归 0、
            //   刚拉到的模型能力全丢（编辑路径一直是对的，两处字段清单已经漂移）。
            protocol: p.protocol,
            contextLength: p.contextLength,
            modelCapabilities: p.modelCapabilities,
          )
        : p;
    Navigator.of(context).pop(result);
  }

  /// 构建提供商编辑表单、模型目录与连通性测试界面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? tr('添加提供商') : '编辑提供商'),
        leading: _iosBackLeading(context),
        actions: [
          CupertinoButton(
            onPressed: _save,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
            foregroundColor: h.accent,
            child: Text(tr('保存')),
          ),
          const SizedBox(width: HSpace.sm),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(HSpace.lg),
        children: [
          if (widget.isNew) ...[
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _presets.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  final preset = _presets[i];
                  final selected = _baseUrl.text.trim() == preset.baseUrl;
                  return Pressable(
                    borderRadius: BorderRadius.circular(HRadius.pill),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: Key('provider-preset-${preset.name}'),
                        borderRadius: BorderRadius.circular(HRadius.pill),
                        onTap: () => _applyPreset(preset),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: selected ? h.text : h.surfaceAlt,
                            borderRadius: BorderRadius.circular(HRadius.pill),
                            border: Border.all(
                              color: selected ? h.text : h.border,
                            ),
                          ),
                          child: Text(
                            preset.name,
                            style: TextStyle(
                              fontSize: kBodySize,
                              fontWeight: FontWeight.w500,
                              color: selected ? h.bg : h.text,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: HSpace.lg),
          ],
          _Field(
            label: tr('名称'),
            controller: _name,
            hint: tr('例如：我的 DeepSeek'),
          ),
          _Field(
            label: 'Base URL',
            controller: _baseUrl,
            hint: 'https://api.deepseek.com/v1',
            keyboard: TextInputType.url,
          ),
          // ---- ★ API 协议下拉（2026-10-14，三协议真实支持）----
          //
          // 参考图的下拉三项。三种都**真实实现**（各有 Kotlin provider），
          // 不是假装 —— 见 ProviderProtocol 的 doc 与 AgentBridge 分派。
          //
          // ## 顺序按参考图：API 地址 → API 协议 → API 密钥
          // 间距与 _Field 完全一致（组间 bottom lg、标签下 sm）——
          // 旧版这里用 top sm + xs，协议与 API Key 贴脸、与 Base URL
          // 又过开（2026-10-26 用户报间距不齐）。
          Padding(
            padding: const EdgeInsets.only(bottom: HSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('API 协议'),
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
                const SizedBox(height: HSpace.sm),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: HSpace.md),
                  decoration: BoxDecoration(
                    border: Border.all(color: h.border),
                    borderRadius: BorderRadius.circular(HRadius.sm),
                  ),
                  child: CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(
                      0,
                      kMinInteractiveDimensionCupertino,
                    ),
                    alignment: Alignment.centerLeft,
                    onPressed: () async {
                      // 旧 CupertinoActionSheet 弹窗退役（2026-10-26
                      // 用户报「还是古老 UI」）→ 与审批模式同款的
                      // bw 单选抽屉。
                      final p = await showBwRadioSheet<ProviderProtocol>(
                        context,
                        title: tr('API 协议'),
                        options: ProviderProtocol.values,
                        current: _protocol,
                        labelOf: (o) => o.label,
                      );
                      if (p != null) setState(() => _protocol = p);
                    },
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _protocol.label,
                            style: TextStyle(fontSize: kBodySize, color: h.text),
                          ),
                        ),
                        Icon(
                          AppIcons.chevronDown,
                          size: 17,
                          color: h.textFaint,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          // ★ 「模型名」单值字段已删（2026-10-14，用户原话：
          //   「要模型名干嘛？下面不是加入了嘛？」）——
          //   模型从**模型目录**选（目录第一项 = 实际发送用的 model）。
          _Field(
            label: 'API Key',
            controller: _apiKey,
            hint: 'sk-...',
            obscure: _obscure,
            trailing: CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
              minimumSize: const Size(0, 32),
              onPressed: () => setState(() => _obscure = !_obscure),
              child: Icon(
                _obscure ? CupertinoIcons.eye_slash : AppIcons.eye,
                size: 19,
                color: h.textFaint,
              ),
            ),
          ),
          // ★ Key 指纹（2026-10-14）—— 判断"填进去的到底是什么"
          //
          // ## 为什么需要
          //
          // 用户实测 401「未认证或登录已过期」时**无法区分**：
          //   · Key 填错了 / 复制少了字符
          //   · 前后带了空格或换行（复制常见）
          //   · 服务器侧未激活 / 余额不足
          //
          // 显示长度 + 首尾字符就能定位前两种，而**不泄漏 Key 本身**
          //（只露头尾各 4 字符）。
          //
          // 用 ValueListenableBuilder 跟随输入实时更新 ——
          // 否则用户改了内容提示不刷新，反而误导。
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _apiKey,
            builder: (_, v, _) {
              final k = v.text;
              if (k.isEmpty) return const SizedBox.shrink();
              final trimmed = k.trim();
              final hasWs = k != trimmed;
              return Padding(
                padding: const EdgeInsets.only(top: HSpace.xs),
                child: Text(
                  hasWs
                      ? '⚠️ Key 共 ${k.length} 字符，但首尾有空白'
                            '（${k.length - trimmed.length} 个）—— 请删掉'
                      : 'Key 共 ${k.length} 字符'
                            '（${k.substring(0, k.length >= 4 ? 4 : k.length)}…'
                            '${k.length >= 4 ? k.substring(k.length - 4) : ""}）',
                  style: TextStyle(
                    fontSize: kBodySize,
                    color: hasWs ? HColors.warnOn(h.dark) : h.textFaint,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: HSpace.md),
          // ★ 「上下文长度」输入框已移除（2026-10-14，用户批评后改）
          //
          // ## 用户原话
          //
          // > 「上下文长度是1M就是1M，**不用自己选的**，你还跟我让用户
          // >   自己去选，你觉得这合理吗？这对吗？」
          //
          // ## 用户是对的 —— 这是架构问题，不是配置问题
          //
          // 调研业界做法（2026-10-14）：
          // | 服务 | 上下文长度来源 |
          // |---|---|
          // | OpenRouter | `GET /api/v1/models` 的 `context_length` 字段（自动）|
          // | LiteLLM | 维护 `model_prices_and_context_window.json` 映射表（自动查表）|
          // | Claude Code / Codex | 内置模型元数据表（自动，用户从不配置）|
          //
          // **没有一个让用户手填** —— agent 必须自己知道模型能力，
          // 这是 harness 的责任（上下文管理模块）。
          //
          // 现在改为自动三层（见 `ModelContextTable`）：
          //   ① `/v1/models` 返回的 context_length（最准）
          //   ② 内置模型名 → 上下文长度表（已知模型）
          //   ③ 按后端类型的保守默认（兜底）
          // ---- ★ 模型目录（2026-10-14，按参考图对齐）----
          //
          // 参考图形态：「模型目录」标签 + 右上角轻量入口「获取可用模型」
          // + 已选容器（+ 添加模型；目录外 ID 仍可手填直发）。
          //
          // 为什么必须做：接入聚合服务（基元律动等）时**不可能手填对
          // 模型名** —— 一个字符错就 404/400。OpenAI 兼容服务都有
          // 标准端点 GET /v1/models。
          Row(
            children: [
              Text(
                tr('模型目录'),
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
              const Spacer(),
              // ★ 2026-11-05 用户要求：与「获取可用模型」同样的文字按钮样式，
              //   点一下把目录清空（没有"默认模型"清单，就不假装有 —— 直接清空，
              //   目录外的 ID 仍可手填直发）。
              IosTap(
                onTap: _loadingModels
                    ? null
                    : () => setState(() {
                        _modelCatalog = <String>[];
                        _expandedModel = null;
                        _modelsError = null;
                      }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: HSpace.xs),
                  child: Text(
                    tr('恢复默认模型'),
                    style: TextStyle(fontSize: kBodySize, color: h.textDim),
                  ),
                ),
              ),
              IosTap(
                onTap: _loadingModels ? null : _fetchModels,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: HSpace.xs),
                  child: _loadingModels
                      ? CupertinoActivityIndicator(radius: 6, color: h.accent)
                      : Text(
                          tr('获取可用模型'),
                          style: TextStyle(fontSize: kBodySize, color: h.accent),
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: HSpace.xs),
          // 拉取失败的人话提示（401 = Key 错 / 超时 = 网络不通 等）
          if (_modelsError != null) ...[
            Text(
              '❌ $_modelsError',
              style: TextStyle(fontSize: kBodySize, color: HColors.errorOn(h.dark)),
            ),
            const SizedBox(height: HSpace.xs),
          ],
          // 已选模型容器（虚线边框空态 = 参考图同款）
          if (_modelCatalog.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(HSpace.md),
              decoration: BoxDecoration(
                border: Border.all(color: h.border),
                borderRadius: BorderRadius.circular(HRadius.sm),
              ),
              child: Text(
                tr('暂无模型'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: kBodySize, color: h.textFaint),
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: h.border),
                borderRadius: BorderRadius.circular(HRadius.sm),
              ),
              child: Column(
                children: [
                  // ★ 点选目录项 = **选用**这个模型（2026-10-14）——
                  //   选中的会作为实际发送用的 model（对照参考图：
                  //   「选择基元律动来当模型用是可以点进去选择模型的」）
                  for (final id in _modelCatalog)
                    ModelCatalogRow(
                      id: id,
                      selected: id == _model.text,
                      expanded: _expandedModel == id,
                      // ★ 2026-11-27：每个模型**独立**的控制器（不再共享）
                      contextLength: _ctxCtl(id),
                      maxOutput: _outCtl(id),
                      onSelect: () => setState(() => _model.text = id),
                      onToggleExpand: () => setState(
                        () => _expandedModel = _expandedModel == id ? null : id,
                      ),
                      onRemove: () => setState(
                        () => _modelCatalog = [..._modelCatalog]..remove(id),
                      ),
                      // 占位 = 已获取/已设置的值（用户要求：输入框自己展示默认值）
                      // 占位 = **这个模型**已获取/已设置的值（不是共享单值）
                      contextPlaceholder:
                          widget.provider.effectiveContextWindowOf(id) > 0
                          ? formatTokenCount(
                              widget.provider.effectiveContextWindowOf(id),
                            )
                          : '128K',
                      maxOutputPlaceholder:
                          widget.provider.effectiveMaxOutputTokensOf(id) > 0
                          ? formatTokenCount(
                              widget.provider.effectiveMaxOutputTokensOf(id),
                            )
                          : '16K',
                    ),
                ],
              ),
            ),
          const SizedBox(height: HSpace.sm),
          // 手填入口（目录外 ID 仍可直发 —— 参考图说明）
          Row(
            children: [
              Expanded(
                child: HTextField(controller: _model, hint: tr('手填模型 ID')),
              ),
              const SizedBox(width: HSpace.sm),
              IosButton(
                label: tr('+ 添加'),
                filled: false,
                color: h.accent,
                dense: true,
                onPressed: () {
                  final id = _model.text.trim();
                  if (id.isEmpty) return;
                  setState(() {
                    if (!_modelCatalog.contains(id)) {
                      _modelCatalog = [..._modelCatalog, id];
                    }
                    // ★ 添加即选用（与点选目录项同语义）
                    _model.text = id;
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: HSpace.md),
          // ---- ★ 测试连接（2026-10-12，用户要求）----
          //
          // 填完 baseUrl/Key/模型名，点一下就知道通不通 ——
          // 不用保存回主界面再发消息试错。
          //
          // ## 为什么不用主界面的 AgentBridge
          //
          // 那条链路会建会话、落盘、吃上下文预算 —— 测连通性
          // 不该有副作用。这里直接 HTTP POST 一个 max_tokens=1 的
          // 最小请求，读状态码就够（OpenAI 兼容端点 401=Key 错、
          // 404=路径错、超时=网络不通）。
          ProviderTestButton(
            h: h,
            getBaseUrl: () => _baseUrl.text.trim(),
            getApiKey: () => _apiKey.text.trim(),
            getModel: () => _model.text.trim(),
            getProtocol: () => _protocol,
          ),
        ],
      ),
    );
  }
}

/// **「测试连接」按钮**（2026-10-12，用户要求加在自定义模型配置界面）。
///
/// 向 `<baseUrl>/chat/completions` 发一个 `max_tokens: 1` 的最小请求，
/// 把结果翻译成人话：
///   · 200 + 有 choices → ✅ 连接成功（顺带显示模型回的第一段字）
///   · 401              → ❌ API Key 不对
///   · 404              → ❌ 路径不对（检查 Base URL 是否含 /v1）
///   · 其它状态码        → ❌ HTTP xxx + 响应片段
///   · 超时/异常         → ❌ 网络不通（检查手机与电脑是否同一 WiFi）

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.controller,
    this.hint,
    this.keyboard,
    this.obscure = false,
    this.trailing,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final TextInputType? keyboard;
  final bool obscure;
  final Widget? trailing;

  /// 构建统一样式的表单输入项。
  @override
  Widget build(BuildContext context) {
    // ★ 2026-11-27：统一输入框（有边框 + 聚焦动效）；label 用浮动标签，
    //   不再在外面写一行小字说明（AGENTS.md 设计铁律）。
    return Padding(
      padding: const EdgeInsets.only(bottom: HSpace.lg),
      child: HTextField(
        controller: controller,
        keyboardType: keyboard,
        obscureText: obscure,
        label: label,
        hint: hint,
        suffix: trailing,
      ),
    );
  }
}

// ============================================================ 外观

class AppearanceSettingsPage extends StatelessWidget {
  const AppearanceSettingsPage({super.key, required this.controller});

  final SettingsController controller;

  /// 构建深浅模式、主题风格与显示效果设置页。
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('外观')), leading: _iosBackLeading(context)),
      body: ValueListenableBuilder<AppSettings>(
        valueListenable: controller,
        builder: (context, s, _) => ListView(
          padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
          children: [
            // ★ 深浅（2026-10-25 晚按概念图 08 定稿）：三张预览卡 ——
            //   卡内是界面骨架缩略图（浅 / 深 / 一半一半），比图标钮
            //   一眼更明白；选中 = 深色描边。
            _SectionLabel(tr('深浅')),
            _AppearancePreviewRow(
              value: s.appearance,
              onChanged: (v, center) {
                if (v == s.appearance) return;
                // 深浅切换圆形扩散（2026-10-26 用户定）：变深 = 新
                // 配色从卡片位置扩散铺满；变浅 = 沿原路收回。
                // 目标与当前实际深浅相同（如跟随系统恰好同色）时
                // 没有可扩散的变化，直接切换。
                final platformDark =
                    MediaQuery.platformBrightnessOf(context) == Brightness.dark;
                final toDark = switch (v) {
                  AppAppearance.dark => true,
                  AppAppearance.light => false,
                  AppAppearance.system => platformDark,
                };
                final nowDark = Hue.of(context).dark;
                if (toDark == nowDark) {
                  controller.setAppearance(v);
                } else {
                  ThemeReveal.instance.reveal(
                    center,
                    () => controller.setAppearance(v),
                    toDark: toDark,
                  );
                }
              },
            ),
            // ★ 主题选择（2026-10-24，用户拍板）：代替已移除的强调色选择。
            //   只换颜色与背景，不换布局；默认黑白。
            _SectionLabel(tr('主题')),
            for (final t in AppThemeStyle.values)
              _ThemeCard(
                style: t,
                selected: s.themeStyle == t,
                dark: Hue.of(context).dark,
                onTap: () => controller.setThemeStyle(t),
              ),
            _SectionLabel(tr('显示')),
            // 显示 + 效果合并一张卡（概念图 08 形态）：三行共用
            // _CardRow、同一左缩进顶格对齐。图标风格是既定设计语言
            // （黑白填充），只报状态不做假开关。
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: HSpace.lg),
              child: Container(
                decoration: BoxDecoration(
                  color: Hue.of(context).surfaceAlt,
                  borderRadius: BorderRadius.circular(HRadius.xl),
                ),
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    _CardRow(
                      title: tr('界面字号'),
                      value: _fontStopLabel(_nearestFontStop(s.fontSize)),
                      onTap: () => Navigator.of(context).push(
                        CupertinoPageRoute(
                          builder: (_) =>
                              GeneralSettingsPage(controller: controller),
                        ),
                      ),
                    ),
                    Divider(
                      height: 1,
                      indent: 18,
                      endIndent: 18,
                      color: Hue.of(context).border,
                    ),
                    _CardRow(title: tr('图标风格'), value: '填充 · 黑白'),
                    Divider(
                      height: 1,
                      indent: 18,
                      endIndent: 18,
                      color: Hue.of(context).border,
                    ),
                    _CardRow(
                      title: tr('玻璃效果'),
                      trailing: ElasticSwitch(
                        value: s.glassEffect,
                        onChanged: controller.setGlassEffect,
                      ),
                    ),
                    Divider(
                      height: 1,
                      indent: 18,
                      endIndent: 18,
                      color: Hue.of(context).border,
                    ),
                    _CardRow(
                      title: tr('简洁模式'),
                      trailing: ElasticSwitch(
                        key: const Key('settings-minimal-mode-switch'),
                        value: s.minimalMode,
                        onChanged: controller.setMinimalMode,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 主题选择卡：名字 + 一句话 + 该主题在当前深浅下的色板预览。
class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.style,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final AppThemeStyle style;
  final bool selected;
  final bool dark;
  final VoidCallback onTap;

  /// 构建主题风格预览卡片及其色板圆点。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final preview = Hue.forTheme(style, dark);
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.lg, 0, HSpace.lg, HSpace.sm),
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: HSpace.lg,
            vertical: HSpace.md,
          ),
          decoration: BoxDecoration(
            color: h.surface,
            borderRadius: BorderRadius.circular(HRadius.md),
            border: Border.all(
              color: selected ? h.text : h.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              // 色板：底色 / 卡片色 / 强调色
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _dot(preview.bg, preview.border),
                  const SizedBox(width: 4),
                  _dot(preview.surface, preview.border),
                  const SizedBox(width: 4),
                  _dot(preview.accent, preview.border),
                ],
              ),
              const SizedBox(width: HSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      style.label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: h.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      style.description,
                      style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                    ),
                  ],
                ),
              ),
              if (selected) Icon(AppIcons.check, size: 19, color: h.text),
            ],
          ),
        ),
      ),
    );
  }

  /// 构建单个圆形色板预览点。
  Widget _dot(Color fill, Color ring) => Container(
    width: 18,
    height: 18,
    decoration: BoxDecoration(
      color: fill,
      shape: BoxShape.circle,
      border: Border.all(color: ring),
    ),
  );
}

/// 打开一条外部链接（可注入：widget 测试给假实现断言 URL/模式；
/// 生产默认走 `url_launcher` 的系统浏览器）。
typedef AboutUrlOpener = Future<bool> Function(Uri url, LaunchMode mode);

/// 生产默认实现：**系统浏览器**打开（[LaunchMode.externalApplication]）。
///
/// 返回值就是 url_launcher 的语义：`false` = 没打开（没有处理该 URL 的
/// Activity 等）——调用方必须如实提示，不能默认成功。
Future<bool> openExternalInBrowser(Uri url, LaunchMode mode) =>
    launchUrl(url, mode: mode);

class AboutPage extends StatefulWidget {
  const AboutPage({super.key, this.urlOpener, this.updateChecker});

  /// 外链打开实现；null = 生产默认 [openExternalInBrowser]。
  final AboutUrlOpener? urlOpener;

  /// 检查更新实现（便于 widget 测试注入）。
  final Future<AppUpdateCheckResult> Function()? updateChecker;

  /// 创建关于页面状态。
  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  /// 真实版本号（2026-10-26 用户令：不要静态写死）——运行时从
  /// 应用包信息读（即 pubspec 的 version），打包升版自动跟随。
  String _version = '';
  String _build = '';
  bool _checkingUpdate = false;

  /// 初始化时异步读取应用版本号与构建号。
  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform()
        .then((info) {
          if (mounted) {
            setState(() {
              _version = info.version;
              _build = info.buildNumber;
            });
          }
        })
        .catchError((_) {});
  }

  static const _websiteUrl = AppUpdateService.kWebsiteUrl;
  static const _repoUrl = 'https://github.com/theohowie/Heracles';
  static const _issuesUrl = 'https://github.com/theohowie/Heracles/issues';

  /// 检查应用更新并按结果弹出更新弹窗或状态提示。
  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final result = await (widget.updateChecker?.call() ??
          AppUpdateService.checkForUpdate(
            currentVersionOverride: _version.isEmpty ? null : _version,
          ));
      if (!mounted) return;
      if (result.hasUpdate && result.info != null) {
        await showAppUpdateDialog(
          context,
          result.info!,
          urlOpener: widget.urlOpener,
        );
      } else if (result.error != null) {
        showIosToast(context, tr('检查更新失败，请稍后重试'));
      } else {
        showIosToast(context, tr('已是最新版本'));
      }
    } finally {
      if (mounted) {
        setState(() => _checkingUpdate = false);
      }
    }
  }

  /// 外链 = **真跳转**（2026-10-29 T1 第 5 条）：
  /// 旧版只把链接塞剪贴板 + 「链接已复制」，用户点了浏览器没反应；
  /// 现在一律 `externalApplication` 交给系统浏览器打开，失败如实 Toast。
  Future<void> _openUrl(String url) async {
    var opened = false;
    try {
      final opener = widget.urlOpener ?? openExternalInBrowser;
      opened = await opener(Uri.parse(url), LaunchMode.externalApplication);
    } catch (_) {
      // 通道不可用 / ActivityNotFound：统一折成"没打开"，交给下面说人话。
      opened = false;
    }
    if (!mounted) return;
    if (!opened) showIosToast(context, tr('无法打开浏览器'));
  }

  /// 开源许可证 = **应用内完整列表**（同一套 iOS 侧滑路由，与设置页二级页一致）。
  void _openLicenses() {
    Navigator.of(
      context,
    ).push(CupertinoPageRoute<void>(builder: (_) => const OssLicensesScreen()));
  }

  /// 构建关于页面，展示品牌信息、安全说明、链接与版本信息。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('关于')), leading: _iosBackLeading(context)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          // ---- 头部：图标 + 名称 + 一句话 + 版本 ----
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(17),
                child: Image.asset(
                  'assets/branding/app_icon_source.png',
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Heracles',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        color: h.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr('手机上的开发智能体'),
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _version.isEmpty ? tr('版本 —') : '版本 $_version',
                      style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _AboutSection(
            title: tr('安全与隐私'),
            children: [
              _CardRow(title: tr('Key 仅本机保存'), value: tr('不经中转')),
              _CardRow(title: tr('高风险操作'), value: tr('先经确认')),
              _CardRow(title: tr('数据去向'), value: tr('直连模型')),
            ],
          ),
          const SizedBox(height: 20),
          _AboutSection(
            title: tr('开源与反馈'),
            children: [
              _CardRow(
                title: tr('项目官网'),
                value: 'theohowie.github.io',
                onTap: () => _openUrl(_websiteUrl),
              ),
              _CardRow(
                title: tr('GitHub 仓库'),
                value: 'theohowie/Heracles',
                onTap: () => _openUrl(_repoUrl),
              ),
              _CardRow(
                title: tr('问题反馈'),
                value: 'GitHub Issues',
                onTap: () => _openUrl(_issuesUrl),
              ),
              _CardRow(title: tr('开源许可证'), value: '完整列表', onTap: _openLicenses),
            ],
          ),
          const SizedBox(height: 20),
          _AboutSection(
            title: tr('版本信息'),
            children: [
              _CardRow(
                title: tr('检查更新'),
                value: _checkingUpdate ? tr('检查中…') : 'Gitee',
                onTap: _checkingUpdate ? null : _checkUpdate,
              ),
              _CardRow(
                title: tr('当前版本'),
                value: _version.isEmpty ? '—' : _version,
              ),
              if (_build.isNotEmpty) _CardRow(title: tr('构建号'), value: _build),
              _CardRow(title: tr('运行平台'), value: 'Android'),
              _CardRow(title: tr('开发框架'), value: 'Flutter · Dart'),
            ],
          ),
          const SizedBox(height: 26),
          Text(
            tr('© 2026 Heracles 项目 · 开源软件'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: kBodySize, color: h.textFaint),
          ),
        ],
      ),
    );
  }
}

/// 关于页的分组：小标签 + 一张圆角卡（与设置页同一套语言）。
class _AboutSection extends StatelessWidget {
  const _AboutSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  /// 构建关于页的分组标题与圆角卡片容器。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            title,
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w600,
              color: h.textFaint,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: h.surfaceAlt,
            borderRadius: BorderRadius.circular(HRadius.xl),
          ),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(children: children),
        ),
      ],
    );
  }
}

// ============================================================ 通用组件

/// 设置主页的平直行（原型 05）：标题左对齐、无图标无副标题，
/// 右侧是值/徽标 + 淡箭头。[onTap] 为 null = 纯信息行（无箭头）。
/// 卡内行（外观页显示卡用，2026-10-25 晚）：标题 + 可选副行 + 右侧
/// 值 / 自定义尾部 / 箭头，左缩进与卡片内边距一致（18）。同一张卡
/// 里的行全部走它 —— 左缘顶格对齐，不再各行各的缩进。
class _CardRow extends StatelessWidget {
  const _CardRow({
    required this.title,
    this.value,
    this.trailing,
    this.onTap,
  });

  final String title;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// 构建卡片内单行布局，支持左侧标题、右侧值及可选跳转箭头。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        child: Row(
          children: [
            Expanded(
              child: Text(title, style: TextStyle(fontSize: kBodySize, color: h.text)),
            ),
            if (value != null)
              Text(value!, style: TextStyle(fontSize: kBodySize, color: h.textDim)),
            ?trailing,
            if (onTap != null) ...[
              const SizedBox(width: 6),
              Icon(AppIcons.chevronRight, size: 15, color: h.textFaint),
            ],
          ],
        ),
      ),
    );
  }
}

/// 深浅三选预览卡组（概念图 08 定稿形态）：每张卡内是界面骨架
/// 缩略图 + 下方标签，选中 = 深色描边 + 标签粗体。
class _AppearancePreviewRow extends StatelessWidget {
  const _AppearancePreviewRow({required this.value, required this.onChanged});

  final AppAppearance value;
  final void Function(AppAppearance, Offset) onChanged;

  /// 构建并排展示深色、浅色与跟随系统的预览卡片行。
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.lg, 0, HSpace.lg, HSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < AppAppearance.values.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(
              child: _AppearanceOption(
                option: AppAppearance.values[i],
                selected: AppAppearance.values[i] == value,
                onTap: (center) => onChanged(AppAppearance.values[i], center),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AppearanceOption extends StatelessWidget {
  const _AppearanceOption({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final AppAppearance option;
  final bool selected;
  final ValueChanged<Offset> onTap;

  /// 构建单个深浅外观选项卡片，点击时回传卡片中心坐标用于扩散动画。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return GestureDetector(
      // 圆揭的圆心 = 这张卡的中心（全局坐标）
      onTap: () {
        final rb = context.findRenderObject() as RenderBox?;
        if (rb != null && rb.hasSize) {
          onTap(rb.localToGlobal(rb.size.center(Offset.zero)));
        } else {
          onTap(Offset.zero);
        }
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.xl),
          border: Border.all(
            color: selected ? h.text : h.border,
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                height: 62,
                width: double.infinity,
                child: _previewBox(option),
              ),
            ),
            const SizedBox(height: 9),
            Text(
              option.label,
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: h.text,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 界面骨架缩略：两条文本线 + 一块主按钮，颜色随深浅选项；
  /// 「跟随系统」= 左右各半 + 中性骨架。
  Widget _previewBox(AppAppearance v) {
    Widget skeleton(Color bar, Color pill) => Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 6,
            decoration: BoxDecoration(
              color: bar,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(height: 5),
          Container(
            width: 48,
            height: 6,
            decoration: BoxDecoration(
              color: bar,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const Spacer(),
          Container(
            height: 15,
            decoration: BoxDecoration(
              color: pill,
              borderRadius: BorderRadius.circular(7.5),
            ),
          ),
        ],
      ),
    );
    return switch (v) {
      AppAppearance.light => Container(
        color: const Color(0xFFF5F5F4),
        child: skeleton(const Color(0xFFD8D8D5), const Color(0xFF161616)),
      ),
      AppAppearance.dark => Container(
        color: const Color(0xFF161616),
        child: skeleton(const Color(0xFF4A4A4A), const Color(0xFFF5F5F4)),
      ),
      AppAppearance.system => Stack(
        children: [
          const Row(
            children: [
              Expanded(child: ColoredBox(color: Color(0xFFF5F5F4))),
              Expanded(child: ColoredBox(color: Color(0xFF161616))),
            ],
          ),
          skeleton(const Color(0xFFB9B9B6), const Color(0xFF8C8C8C)),
        ],
      ),
    };
  }
}

/// 设置子页的卡片容器（2026-10-25 晚，通用设置改版起）：标题 + 副行
/// 说明 + 可选右上状态 + 卡内控件。与主页 [_HomeCard] 同语言（圆角
/// 20、surfaceAlt 底），区别是主页卡是导航行、这里是内容容器。
class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.title,
    this.trailing,
    this.child,
  });

  final String title;
  final Widget? trailing;
  final Widget? child;

  /// 构建设置子页的圆角卡片容器。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.lg, 0, HSpace.lg, 10),
      child: Container(
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.xl),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: child == null
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w500,
                      color: h.text,
                    ),
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: HSpace.sm),
                  trailing!,
                ],
              ],
            ),
            if (child != null) ...[const SizedBox(height: 13), child!],
          ],
        ),
      ),
    );
  }
}

/// 分段胶囊（离散档位专用，2026-10-25 晚）：一排等分选项，
/// 选中 = 主色底 + 反色粗字。连续量（字号）不要用它，用滑杆。
/// **字号滑杆**（2026-10-26，用户按真机体验定）：
///
/// 自绘长滑杆 —— 轨道占满卡片整宽；填充进度、滑钮位置、右上读数
/// 与全局预览全部由 controller 的同一个 fontSize 值驱动，拖动时
/// 每一帧同源更新，节奏天然一致（系统 CupertinoSlider 轨道短、
/// 滑钮与读数各走各的节奏，用户嫌不连贯）。拖动中滑钮微微放大。
class _FontSlider extends StatelessWidget {
  const _FontSlider({
    required this.h,
    required this.value,
    required this.onChanged,
  });

  final Hue h;
  final double value;
  final ValueChanged<double> onChanged;

  /// 构建字号连续调节滑杆。
  @override
  Widget build(BuildContext context) {
    return HSlider(
      value: value,
      min: 12,
      max: 20,
      onChanged: onChanged,
    );
  }
}
class _SegControl<T> extends StatelessWidget {
  const _SegControl({
    required this.value,
    required this.options,
    required this.labelOf,
    required this.onChanged,
  });

  final T value;
  final List<T> options;
  final String Function(T) labelOf;
  final void Function(T) onChanged;

  /// 构建离散选项的弹性分段胶囊控件。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    // 弹性拉伸动画走共用实现（StretchSegmented）；这里只做
    // 泛型 T → 下标 的映射与「选同一档不回调」守卫（同值不写盘）。
    return StretchSegmented(
      labels: [for (final o in options) labelOf(o)],
      selected: options.indexOf(value),
      onSelected: (i) {
        if (options[i] != value) onChanged(options[i]);
      },
      trackColor: h.surface,
      blockColor: h.text,
      selectedLabelColor: h.bg,
      labelColor: h.textDim,
    );
  }
}

/// 卡内警示行（中性款）：灰底 + 橙盾图标 + 正文。取代旧版整块橙色
/// 警告框 —— 黑白语言里只留图标一点橙，其余中性。
class _CardWarnNote extends StatelessWidget {
  const _CardWarnNote(this.text);

  final String text;

  /// 构建卡片内嵌的中性警示提示条。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Container(
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            CupertinoIcons.exclamationmark_shield,
            size: 16,
            color: HColors.warnOn(h.dark),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: kBodySize, height: 1.55, color: h.textDim),
            ),
          ),
        ],
      ),
    );
  }
}

/// 设置主页的卡片项（2026-10-25 用户参照账户页截图指定）：圆角卡片
/// 包裹，标题在上、状态值作副行（整行省略）、右侧箭头。与子页里
/// 继续使用的平直行 [_HomeRow] 分工：主页用卡片，子页用行。
/// **分组卡片**（2026-10-29）：一个设置分组 = 一张圆角卡，
/// 组内每行之间一条缩进细线（对齐系统设置页的观感）。
class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.children});

  final List<Widget> children;

  /// 构建带行间分隔线的分组圆角卡片容器。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.lg, 0, HSpace.lg, 10),
      child: Container(
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.xl),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Container(
                  height: 1,
                  margin: const EdgeInsets.only(left: 18),
                  color: h.border,
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// 设置主页的一行（住在 [_GroupCard] 里，不自带卡片外壳）：
/// 标题 + 副行状态值 + 右箭头，整行可点。
class _HomeRow extends StatelessWidget {
  const _HomeRow({
    super.key,
    required this.title,
    this.badge,
    this.subtitle,
    this.onTap,
    this.selected = false,
    this.showChevron = true,
  });

  final String title;
  final String? badge;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool selected;
  final bool showChevron;

  /// 构建设置主页的分组内导航行。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        color: selected ? h.surfaceAlt : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: h.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (badge != null && badge!.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: h.surfaceAlt,
                            borderRadius: BorderRadius.circular(HRadius.pill),
                            border: Border.all(color: h.border),
                          ),
                          child: Text(
                            badge!,
                            style: TextStyle(
                              fontSize: kBodySize,
                              fontWeight: FontWeight.w600,
                              color: h.textDim,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                    ),
                  ],
                ],
              ),
            ),
            if (onTap != null && showChevron) ...[
              const SizedBox(width: HSpace.sm),
              Icon(AppIcons.chevronRight, size: 16, color: h.textFaint),
            ],
          ],
        ),
      ),
    );
  }
}

/// 字号三档（原型 06：小 / 标准 / 大）与产品连续字号的映射。
double _nearestFontStop(double v) {
  const stops = [13.0, 15.0, 18.0];
  return stops.reduce((a, b) => (v - a).abs() <= (v - b).abs() ? a : b);
}

/// 根据字号数值返回对应的档位名称标签。
String _fontStopLabel(double v) =>
    v <= 13.0 ? tr('小') : (v >= 18.0 ? tr('大') : '标准');

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  /// 构建设置分组顶部的标题标签。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        HSpace.lg,
        HSpace.lg,
        HSpace.lg,
        HSpace.sm,
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: kBodySize,
          fontWeight: FontWeight.w600,
          color: h.textFaint,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

/// **「始终允许」白名单**（2026-10-19）—— 展示 + 清除。
///
/// 用户点过「本会话始终允许」的工具会被原生侧**跨 run 记住**，所以必须有个地方
/// 能看到并清掉它；否则用户会疑惑"为什么这次不问我了"。
/// 数据在原生侧（`SharedPreferences("heracles_approvals")`），不进 `AppSettings`。
class _AlwaysAllowedRow extends StatefulWidget {
  const _AlwaysAllowedRow({this.grouped = false});

  final bool grouped;

  /// 创建「始终允许」工具白名单卡片状态。
  @override
  State<_AlwaysAllowedRow> createState() => _AlwaysAllowedRowState();
}

class _AlwaysAllowedRowState extends State<_AlwaysAllowedRow> {
  List<String>? _tools;

  /// 初始化时读取已记住的始终允许工具列表。
  @override
  void initState() {
    super.initState();
    _reload();
  }

  /// 从原生侧刷新始终允许的工具名称列表。
  Future<void> _reload() async {
    final list = await AgentBridge().alwaysAllowedTools();
    if (!mounted) return;
    setState(() => _tools = list);
  }

  /// 清空原生侧保存的始终允许工具白名单并刷新。
  Future<void> _clear() async {
    await AgentBridge().clearAlwaysAllowed();
    await _reload();
  }

  /// 构建「已始终允许的工具」展示与清除卡片。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final tools = _tools;
    // 加载中不显示（一闪而过的"无"比不显示更让人困惑）
    if (tools == null) return const SizedBox.shrink();
    final content = Row(
      children: [
        Expanded(
          child: Text(
            tools.isEmpty ? tr('无') : tools.join('、'),
            style: TextStyle(fontSize: kBodySize, color: h.textDim),
          ),
        ),
        if (tools.isNotEmpty)
          CupertinoButton(
            onPressed: _clear,
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
            child: Text(tr('清除'), style: TextStyle(fontSize: kBodySize)),
          ),
      ],
    );
    if (widget.grouped) {
      return _GroupedItem(title: tr('已始终允许的工具'), child: content);
    }
    return _SettingsCard(title: tr('已始终允许的工具'), child: content);
  }
}

/// **键盘回车语义**（2026-11-08 用户要求）。
///
/// 默认开启「使用独立发送按钮」⇒ 键盘回车**插入换行**，发送只走右下按钮；
/// 关闭 ⇒ 回到旧行为（回车即发送）。
/// 值存 `SharedPreferences`（`heracles.separate_send_button`），跨重启保留。
class _KeyboardEnterCard extends StatefulWidget {
  const _KeyboardEnterCard({this.grouped = false});

  final bool grouped;

  /// 创建独立发送按钮设置卡片状态。
  @override
  State<_KeyboardEnterCard> createState() => _KeyboardEnterCardState();
}

class _KeyboardEnterCardState extends State<_KeyboardEnterCard> {
  /// 构建键盘回车行为切换开关卡片。
  @override
  Widget build(BuildContext context) {
    final sw = ElasticSwitch(
      value: AgentBridge.separateSendButton,
      onChanged: (v) async {
        await AgentBridge.writeSeparateSendButton(v);
        if (mounted) setState(() {});
      },
    );
    if (widget.grouped) {
      return _GroupedItem(title: tr('使用独立发送按钮'), trailing: sw);
    }
    return _SettingsCard(title: tr('使用独立发送按钮'), trailing: sw);
  }
}

/// **后台执行**（2026-12-02，双 Engine 架构的开关）。
class _BackgroundRunCard extends StatefulWidget {
  const _BackgroundRunCard({this.grouped = false});

  final bool grouped;

  /// 创建后台执行开关卡片状态。
  @override
  State<_BackgroundRunCard> createState() => _BackgroundRunCardState();
}

class _BackgroundRunCardState extends State<_BackgroundRunCard> {
  /// 构建后台执行开关设置卡片。
  @override
  Widget build(BuildContext context) {
    final sw = ElasticSwitch(
      value: AgentBridge.backgroundChatRunEnabled,
      onChanged: (v) async {
        await AgentBridge.writeBackgroundRunEnabled(v);
        if (mounted) setState(() {});
      },
    );
    if (widget.grouped) {
      return _GroupedItem(title: tr('后台执行'), trailing: sw);
    }
    return _SettingsCard(title: tr('后台执行'), trailing: sw);
  }
}

/// 多智能体团队协作二级设置页（Beta）：
/// · 启用开关（开启后主智能体作为 Lead 与用户直接对话并协调团队）；
/// · 允许直接与子智能体对话开关；
/// · 团队角色（调研员 / 实现员 / 审查员）独立模型配置。
class MultiAgentTeamSettingsPage extends StatelessWidget {
  const MultiAgentTeamSettingsPage({super.key, required this.controller});

  final SettingsController controller;

  /// 构建多智能体团队协作配置页面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text('${tr('多智能体团队协作')} · Beta'),
        leading: _iosBackLeading(context),
      ),
      body: ValueListenableBuilder<AppSettings>(
        valueListenable: controller,
        builder: (context, s, _) {
          return ListView(
            padding: const EdgeInsets.only(top: HSpace.md, bottom: HSpace.xl),
            children: [
              _SettingsCard(
                title: tr('多智能体团队协作'),
                trailing: ElasticSwitch(
                  key: const Key('settings-multi-agent-switch'),
                  value: s.multiAgentEnabled,
                  onChanged: (v) =>
                      unawaited(controller.setMultiAgentEnabled(v)),
                ),
              ),
              if (s.multiAgentEnabled) ...[
                _SettingsCard(
                  title: tr('允许直接与子智能体对话'),
                  trailing: ElasticSwitch(
                    key: const Key('settings-multi-agent-direct-chat-switch'),
                    value: s.multiAgentDirectChatEnabled,
                    onChanged: (v) => unawaited(
                      controller.setMultiAgentDirectChatEnabled(v),
                    ),
                  ),
                ),
                _SettingsCard(
                  title: tr('运行限制'),
                  child: _MultiAgentLimitsSection(
                    settings: s,
                    controller: controller,
                  ),
                ),
                _SettingsCard(
                  title: tr('团队角色模型'),
                  child: _SubAgentRoleModelsList(
                    settings: s,
                    controller: controller,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// 多智能体运行限制（最大递归深度 · 子智能体并行数量上限，支持「已覆盖 / 恢复默认」）。
class _MultiAgentLimitsSection extends StatefulWidget {
  const _MultiAgentLimitsSection({
    required this.settings,
    required this.controller,
  });

  final AppSettings settings;
  final SettingsController controller;

  /// 创建多智能体运行限制表单状态。
  @override
  State<_MultiAgentLimitsSection> createState() =>
      _MultiAgentLimitsSectionState();
}

class _MultiAgentLimitsSectionState extends State<_MultiAgentLimitsSection> {
  late final TextEditingController _depthCtrl;
  late final TextEditingController _parallelCtrl;
  late final FocusNode _depthFocus;
  late final FocusNode _parallelFocus;

  /// 初始化递归深度与并行上限输入控制器。
  @override
  void initState() {
    super.initState();
    _depthCtrl = TextEditingController(
      text: '${widget.settings.effectiveSubAgentMaxDepth}',
    );
    _parallelCtrl = TextEditingController(
      text: '${widget.settings.effectiveSubAgentMaxParallel}',
    );
    _depthFocus = FocusNode();
    _parallelFocus = FocusNode();
  }

  /// 在外部配置更新且输入框未聚焦时同步显示数值。
  @override
  void didUpdateWidget(covariant _MultiAgentLimitsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextDepth = '${widget.settings.effectiveSubAgentMaxDepth}';
    if (!_depthFocus.hasFocus && _depthCtrl.text != nextDepth) {
      _depthCtrl.text = nextDepth;
    }
    final nextParallel = '${widget.settings.effectiveSubAgentMaxParallel}';
    if (!_parallelFocus.hasFocus && _parallelCtrl.text != nextParallel) {
      _parallelCtrl.text = nextParallel;
    }
  }

  /// 释放文本控制器与焦点节点。
  @override
  void dispose() {
    _depthCtrl.dispose();
    _parallelCtrl.dispose();
    _depthFocus.dispose();
    _parallelFocus.dispose();
    super.dispose();
  }

  /// 解析并提交最大递归深度配置（范围 1..8）。
  void _commitDepth(String raw) {
    final parsed = int.tryParse(raw.trim());
    if (parsed == null) return;
    final clamped = parsed.clamp(1, 8);
    if (clamped == AppSettings.defaultSubAgentMaxDepth &&
        widget.settings.subAgentMaxDepthOverride == null) {
      return;
    }
    unawaited(widget.controller.setSubAgentMaxDepth(clamped));
  }

  /// 解析并提交子智能体并行上限配置（范围 1..32）。
  void _commitParallel(String raw) {
    final parsed = int.tryParse(raw.trim());
    if (parsed == null) return;
    final clamped = parsed.clamp(1, 32);
    if (clamped == AppSettings.defaultSubAgentMaxParallel &&
        widget.settings.subAgentMaxParallelOverride == null) {
      return;
    }
    unawaited(widget.controller.setSubAgentMaxParallel(clamped));
  }

  /// 构建带「已覆盖 / 恢复默认」操作的数字限制输入项。
  Widget _buildLimitField({
    required Key fieldKey,
    required String label,
    required TextEditingController textController,
    required FocusNode focusNode,
    required bool overridden,
    required VoidCallback onReset,
    required ValueChanged<String> onChanged,
  }) {
    final h = Hue.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w500,
                  color: h.text,
                ),
              ),
            ),
            if (overridden) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: h.surfaceAlt,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  tr('已覆盖'),
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onReset,
                child: Text(
                  tr('恢复默认'),
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w500,
                    color: h.text,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: HSpace.xs + 2),
        TextField(
          key: fieldKey,
          controller: textController,
          focusNode: focusNode,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: TextStyle(fontSize: kBodySize, color: h.text),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: h.surfaceAlt,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: HSpace.md,
              vertical: 11,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(HRadius.md),
              borderSide: BorderSide(color: h.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(HRadius.md),
              borderSide: BorderSide(color: h.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(HRadius.md),
              borderSide: BorderSide(color: h.text, width: 1.2),
            ),
          ),
          onChanged: onChanged,
          onSubmitted: onChanged,
        ),
      ],
    );
  }

  /// 构建最大递归深度与子智能体并行上限表单区域。
  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: HSpace.sm),
        _buildLimitField(
          fieldKey: const Key('settings-subagent-max-depth'),
          label: tr('最大递归深度'),
          textController: _depthCtrl,
          focusNode: _depthFocus,
          overridden: s.subAgentMaxDepthOverride != null,
          onReset: () {
            _depthFocus.unfocus();
            _depthCtrl.text = '${AppSettings.defaultSubAgentMaxDepth}';
            unawaited(widget.controller.setSubAgentMaxDepth(null));
          },
          onChanged: _commitDepth,
        ),
        const SizedBox(height: HSpace.md),
        _buildLimitField(
          fieldKey: const Key('settings-subagent-max-parallel'),
          label: tr('子智能体并行数量上限'),
          textController: _parallelCtrl,
          focusNode: _parallelFocus,
          overridden: s.subAgentMaxParallelOverride != null,
          onReset: () {
            _parallelFocus.unfocus();
            _parallelCtrl.text = '${AppSettings.defaultSubAgentMaxParallel}';
            unawaited(widget.controller.setSubAgentMaxParallel(null));
          },
          onChanged: _commitParallel,
        ),
      ],
    );
  }
}

/// 多智能体各专职角色独立模型配置列表（为空则跟随主模型）。
class _SubAgentRoleModelsList extends StatelessWidget {
  const _SubAgentRoleModelsList({
    required this.settings,
    required this.controller,
  });

  final AppSettings settings;
  final SettingsController controller;

  static const List<({String id, String label})> _roles = [
    (id: 'researcher', label: '调研员'),
    (id: 'coder', label: '实现员'),
    (id: 'reviewer', label: '审查员'),
  ];

  /// 获取指定角色当前配置的模型名称，未覆盖时返回跟随主模型。
  String _currentModelLabel(String roleId) {
    final raw = settings.subAgentModelOverrides[roleId] ?? '';
    if (raw.isEmpty) return tr('跟随主模型');
    final idx = raw.indexOf('::');
    if (idx < 0) return tr('跟随主模型');
    final modelId = raw.substring(idx + 2).trim();
    return modelId.isEmpty ? tr('跟随主模型') : modelId;
  }

  /// 弹出模型选择器为指定团队角色设置独立模型或恢复跟随主模型。
  Future<void> _pickModel(
    BuildContext context,
    String roleId,
    String roleLabel,
  ) async {
    final currentRaw = settings.subAgentModelOverrides[roleId] ?? '';
    String? curProviderId;
    String? curModelId;
    final idx = currentRaw.indexOf('::');
    if (idx > 0) {
      curProviderId = currentRaw.substring(0, idx).trim();
      curModelId = currentRaw.substring(idx + 2).trim();
    }
    final picked = await showProviderModelPickerSheet(
      context,
      providers: settings.providers,
      selectedProviderId: curProviderId,
      selectedModelId: curModelId,
      title: '${tr(roleLabel)} · ${tr('模型')}',
      allowFollowMain: true,
    );
    if (picked == null) return;
    if (picked.followMain) {
      unawaited(controller.setSubAgentModel(roleId, null, null));
    } else if (picked.providerId != null && picked.modelId != null) {
      unawaited(
        controller.setSubAgentModel(roleId, picked.providerId, picked.modelId),
      );
    }
  }

  /// 构建各团队角色模型选择行列表。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: HSpace.sm),
        for (final role in _roles)
          GestureDetector(
            key: ValueKey<String>('subagent-model-${role.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(_pickModel(context, role.id, role.label)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Text(
                    tr(role.label),
                    style: TextStyle(fontSize: kBodySize, color: h.text),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _currentModelLabel(role.id),
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: h.textFaint,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}


/// 桌面像素宠物设置页：
/// · 开关；
/// · 4 套 Heracles 专属内置像素形象选择；
/// · 已保存的自定义像素宠物切换/删除；
/// · 「自定义样式」入口：跳回主页辅助调用 `create_pet_sprite` 工具生成新形象。
class PetSettingsPage extends StatelessWidget {
  const PetSettingsPage({
    super.key,
    required this.controller,
    this.onCustomizePet,
  });

  final SettingsController controller;
  final VoidCallback? onCustomizePet;

  /// 构建桌面宠物开关、内置/自定义形象选择与样式定制页面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text(tr('桌面宠物')),
        leading: _iosBackLeading(context),
      ),
      body: ValueListenableBuilder<AppSettings>(
        valueListenable: controller,
        builder: (context, s, _) {
          return ListView(
            padding: const EdgeInsets.only(top: HSpace.md, bottom: HSpace.xl),
            children: [
              _SettingsCard(
                title: tr('桌面宠物'),
                trailing: ElasticSwitch(
                  key: const Key('settings-pet-switch'),
                  value: s.petEnabled,
                  onChanged: (v) => unawaited(controller.setPetEnabled(v)),
                ),
              ),
              if (s.petEnabled) ...[
                _SettingsCard(
                  title: tr('内置样式'),
                  child: Padding(
                    padding: const EdgeInsets.only(top: HSpace.sm),
                    child: GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: kBuiltinPetSprites.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        crossAxisSpacing: HSpace.sm,
                        mainAxisSpacing: HSpace.sm,
                        childAspectRatio: 1.35,
                      ),
                      itemBuilder: (context, idx) {
                        final sprite = kBuiltinPetSprites[idx];
                        final selected = s.activePetSprite.id == sprite.id;
                        return GestureDetector(
                          key: ValueKey<String>('pet-preset-${sprite.id}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () =>
                              unawaited(controller.setPetStyleId(sprite.id)),
                          child: Container(
                            padding: const EdgeInsets.all(HSpace.sm),
                            decoration: BoxDecoration(
                              color: h.surfaceAlt,
                              borderRadius: BorderRadius.circular(HRadius.md),
                              border: Border.all(
                                color: selected ? h.text : h.border,
                                width: selected ? 1.5 : 1,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                PetSpriteView(sprite: sprite, size: 52),
                                const SizedBox(height: HSpace.xs + 2),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        sprite.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: kBodySize,
                                          fontWeight: selected
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          color: h.text,
                                        ),
                                      ),
                                    ),
                                    if (selected) ...[
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.check_rounded,
                                        size: 16,
                                        color: h.text,
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                if (s.customPetSprites.isNotEmpty)
                  _SettingsCard(
                    title: tr('我的自定义'),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: HSpace.sm),
                        for (final sprite in s.customPetSprites)
                          GestureDetector(
                            key: ValueKey<String>('pet-custom-${sprite.id}'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () =>
                                unawaited(controller.setPetStyleId(sprite.id)),
                            child: Container(
                              margin: const EdgeInsets.only(bottom: HSpace.xs),
                              padding: const EdgeInsets.symmetric(
                                horizontal: HSpace.sm,
                                vertical: HSpace.xs + 2,
                              ),
                              decoration: BoxDecoration(
                                color: h.surfaceAlt,
                                borderRadius: BorderRadius.circular(HRadius.md),
                                border: Border.all(
                                  color: s.activePetSprite.id == sprite.id
                                      ? h.text
                                      : h.border,
                                  width:
                                      s.activePetSprite.id == sprite.id ? 1.5 : 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  PetSpriteView(sprite: sprite, size: 42),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      sprite.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: kBodySize,
                                        fontWeight: FontWeight.w500,
                                        color: h.text,
                                      ),
                                    ),
                                  ),
                                  if (s.activePetSprite.id == sprite.id)
                                    Icon(
                                      Icons.check_rounded,
                                      size: 18,
                                      color: h.text,
                                    ),
                                  const SizedBox(width: 8),
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => unawaited(
                                      controller
                                          .deleteCustomPetSprite(sprite.id),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(4),
                                      child: Icon(
                                        Icons.delete_outline_rounded,
                                        size: 19,
                                        color: h.textDim,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                GestureDetector(
                  key: const Key('settings-pet-customize-btn'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (onCustomizePet != null) {
                      onCustomizePet!();
                    } else {
                      Navigator.of(context).pop();
                    }
                  },
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(
                      HSpace.lg,
                      0,
                      HSpace.lg,
                      HSpace.md,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: HSpace.lg,
                      vertical: HSpace.md,
                    ),
                    decoration: BoxDecoration(
                      color: h.surface,
                      borderRadius: BorderRadius.circular(HRadius.lg),
                      border: Border.all(color: h.border),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.auto_awesome_outlined,
                          size: 20,
                          color: h.text,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tr('自定义样式'),
                            style: TextStyle(
                              fontSize: kBodySize,
                              fontWeight: FontWeight.w600,
                              color: h.text,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: h.textFaint,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
