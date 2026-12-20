// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **首次引导向导（6 步）**（2026-11-26 初版 4 步，2026-12-02 扩充为 6 步）。
//
// 当前步骤顺序：
// 1. 沙箱激活（可跳过，#03 引导减负）
// 2. 选择外观（有默认选择，可直接下一步）
// 3. 设置 API Key（不可跳过：没 Key 无法发起云端请求）
// 4. 操控手机确认方式（有默认值，可跳过）
// 5. 设备权限开启（可跳过；每开一项立即拉起真实系统授权页，不假获取）
// 6. 语音识别（可跳过）
//
// ## 铁律：**不要假获取**
//
// 每一项都必须是**真实动作**（拉起系统页 / 真的下载解压模型 / 真的 SAF 选目录），
// 状态必须来自**真实查询**（回到前台就重查），绝不用乐观 UI 假装已开启。
// 见各 `_on*` 方法的实现与注释。

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoButton, CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/settings.dart';
import '../services/agent_bridge.dart';
import '../services/device_capabilities.dart';
import '../services/sandbox_service.dart';
import '../services/settings_controller.dart';
import '../services/voice_cloud_asr.dart';
import '../services/voice_service.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/theme_reveal.dart';
import '../widgets/bw_approval.dart';
import '../widgets/h_ui/h_ui.dart';
import '../widgets/provider_test_button.dart';
import '../widgets/settings_kit.dart';
import 'tutorial_screen.dart' show TutorialSeenStore;

import 'package:heracles/i18n/l10n.dart';

/// 向导完成标记（与教程页共用同一个键：看完一次就不再拦）。
const String kOnboardingDoneKey = 'heracles.onboarding_done';

/// 六步的定义（前四步是 2026-11-26 用户口述的顺序，后加的两步见下）。
///
/// ★ 2026-12-02（用户要求）：
/// · 「引导页要设置 key」⇒ [apiKey]（第 3 步，**不可跳过**：没 Key 什么都发不出去）；
/// · 「引导页要设置操控手机确认方式」⇒ [controlMode]（第 4 步，有默认值可跳过）。
enum OnboardingStep {
  sandbox,
  appearance,
  apiKey,
  controlMode,
  permissions,
  voice,
}

class OnboardingWizard extends StatefulWidget {
  const OnboardingWizard({
    super.key,
    required this.settings,
    required this.onDone,
  });

  final SettingsController settings;
  final VoidCallback onDone;

  /// 创建引导向导状态实例。
  @override
  State<OnboardingWizard> createState() => _OnboardingWizardState();
}

class _OnboardingWizardState extends State<OnboardingWizard>
    with WidgetsBindingObserver {
  OnboardingStep _step = OnboardingStep.sandbox;

  // ---- 第一步：沙箱 2.0（PRoot Alpine + 内嵌 Termux）----
  final SandboxService _sandboxService = SandboxService();
  StreamSubscription<SandboxOutputChunk>? _sandboxProgressSub;
  bool _sandboxChecking = true;
  bool _sandboxReady = false;
  bool _termuxReady = false;
  bool _sandboxBusy = false;
  int _sandboxPercent = -1;
  String _sandboxStage = '';
  String? _sandboxError;

  // ---- 第三步：权限（键 → 真实状态）----
  bool _permsLoading = true;
  Map<String, String> _perms = const <String, String>{};
  bool _batteryExempt = false;
  bool _openingSystem = false;

  // ---- 第四步：语音 ----
  bool _voiceBusy = false;
  bool _voiceReady = false;
  String? _voiceMsg;

  // ---- 第四步：操控手机确认方式 ----
  final VoiceModelController _voice = VoiceModelController.shared();

  /// 初始化监听并加载沙箱状态、权限及语音就绪状态。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 设置项变化（保存 Key / 选确认方式）后要重建本页 —— 否则状态不刷新
    widget.settings.addListener(_onSettingsChanged);
    _sandboxService.attachOutputChannel();
    _sandboxProgressSub = _sandboxService.outputStream.listen((c) {
      if (!c.isProgress || !_sandboxBusy || !mounted) return;
      setState(() {
        _sandboxPercent = c.progressPercent;
        if (c.progressMessage.isNotEmpty) _sandboxStage = c.progressMessage;
      });
    });
    unawaited(_loadSandbox());
    unawaited(_loadPerms());
    _voiceReady = _voice.bundledStreamingReady;
  }

  /// 在设置变更时触发界面重建以刷新状态。
  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  /// 移除设置与生命周期监听并释放资源。
  @override
  void dispose() {
    _sandboxProgressSub?.cancel();
    _sandboxService.dispose();
    widget.settings.removeListener(_onSettingsChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 从系统授权页回来 ⇒ **重查真实状态**（不许拿"我点过了"当已开启）。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_loadPerms());
    }
  }

  // ------------------------------------------------------------ 沙箱

  /// 查询并更新沙箱 2.0（PRoot Alpine + 内嵌 Termux）的安装状态。
  Future<void> _loadSandbox() async {
    setState(() => _sandboxChecking = true);
    try {
      final st = await _sandboxService.status();
      if (!mounted) return;
      setState(() {
        _sandboxReady = st.installed;
        _termuxReady = st.termuxInstalled;
        _sandboxChecking = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sandboxChecking = false;
        _sandboxReady = false;
        _termuxReady = false;
        _sandboxError = '$e';
      });
    }
  }

  /// 一键激活完整沙箱 2.0（PRoot Alpine + 内嵌 Termux）并在完成后刷新状态。
  Future<void> _activateSandbox() async {
    setState(() {
      _sandboxBusy = true;
      _sandboxPercent = -1;
      _sandboxStage = tr('正在激活 PRoot 与内嵌 Termux…');
      _sandboxError = null;
    });
    try {
      final st = await _sandboxService.activate();
      if (!mounted) return;
      setState(() {
        _sandboxReady = st.installed;
        _termuxReady = st.termuxInstalled;
        if (!st.termuxInstalled && st.termuxError.isNotEmpty) {
          _sandboxError = st.termuxError;
        }
      });
      await _loadSandbox();
    } catch (e) {
      if (mounted) setState(() => _sandboxError = '$e');
    } finally {
      if (mounted) {
        setState(() {
          _sandboxBusy = false;
          _sandboxPercent = -1;
          _sandboxStage = '';
        });
      }
    }
  }

  // ------------------------------------------------------------ 模型提供商（抽屉编辑 / 新增）

  /// 打开模型提供商配置抽屉并在保存后更新设置与默认选中项。
  Future<void> _openProviderSheet({ModelProviderConfig? initial}) async {
    final saved = await showModalBottomSheet<ModelProviderConfig>(
      enableDrag: false,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      barrierColor: HSheet.defaultBarrierColor,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => _OnboardingProviderSheet(initial: initial),
    );
    if (saved == null || !mounted) return;
    if (initial == null) {
      await widget.settings.addProvider(saved);
    } else {
      await widget.settings.updateProvider(saved);
    }
    if (saved.isConfigured || AppSettings.isLocalConfig(saved)) {
      await widget.settings.setActiveProvider(saved.id);
      await widget.settings.setDefaultProvider(saved.id);
    }
  }

  /// 弹出提供商操作菜单以支持编辑或确认删除。
  Future<void> _showProviderActions(ModelProviderConfig provider) async {
    if (provider.isOfficialAccount) return;
    final h = Hue.of(context);
    final confirmed = await showModalBottomSheet<bool>(
      enableDrag: false,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      barrierColor: HSheet.defaultBarrierColor,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      shape: const RoundedRectangleBorder(),
      builder: (sheetCtx) => BwSheetShell(
        title: provider.name.isEmpty ? tr('(未命名)') : provider.name,
        onDismissRequest: () => Navigator.of(sheetCtx).pop(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            HSheet.horizontalPadding,
            4,
            HSheet.horizontalPadding,
            24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
    );
    if (!mounted) return;
    if (confirmed == true) {
      final ok = await showBwConfirmSheet(
        context,
        title: tr('删除这个提供商？'),
        message: tr(
          '「{name}」的配置与已保存的 API Key 都会被清除，无法恢复。',
          args: {
            'name': provider.name.isEmpty ? tr('(未命名)') : provider.name,
          },
        ),
        confirmLabel: tr('删除'),
        destructive: true,
      );
      if (ok && mounted) {
        await widget.settings.removeProvider(provider.id);
      }
    } else if (confirmed == false) {
      await _openProviderSheet(initial: provider);
    }
  }

  // ------------------------------------------------------------ 权限

  /// 读取设备各项权限与电池白名单的当前状态。
  Future<void> _loadPerms() async {
    setState(() => _permsLoading = true);
    final perms = await AgentBridge().devicePermissions();
    final exempt = await const DevicePhoneAutomationCapability().batteryExempt();
    if (!mounted) return;
    setState(() {
      _perms = perms;
      _batteryExempt = exempt ?? false;
      _permsLoading = false;
    });
  }

  /// 真实拉起某一项的系统授权流程。**每一项都要真的去拿**。
  Future<void> _onPermission(String key) async {
    if (_openingSystem) return;
    setState(() => _openingSystem = true);
    try {
      switch (key) {
        // ★ 2026-11-27（用户指正）：
        //   「怎么开启文件访问是找一个工作区呢？是打开需要获取图片、视频、文件的权限」
        //   ⇒ 这一项**不是选工作区**，而是申请读取图片/视频/文件（媒体权限）。
        //   工作区选择属于"开始干活"的流程，不该混进权限引导里。
        case 'files':
          await AgentBridge().requestPermissionDetailed('media');
        case 'autostart':
          // ★ 2026-11-27（用户指正）：「自启动打开也不跳转系统设置自启动界面？」
          //   ⇒ 真的拉起厂商自启动管理页（小米安全中心等），失败再退应用详情页。
          final where = await const DevicePhoneAutomationCapability()
              .openAutostartSettings();
          if (mounted && where == null) {
            showIosToast(context, tr('本机没有可用的自启动设置入口'));
          }
        case 'battery':
          await const DevicePhoneAutomationCapability()
              .requestBatteryExemption();
        default:
          // accessibility / overlay / notifications：走宿主真实申请。
          await AgentBridge().requestPermissionDetailed(key);
      }
    } catch (_) {
      // 系统页打不开也不谎报，回来重查状态即可。
    } finally {
      if (mounted) setState(() => _openingSystem = false);
    }
    // 系统页通常需要用户操作后返回，这里先刷新一次已授予的项；
    // App 回到前台时 `didChangeAppLifecycleState` 还会再刷一次。
    unawaited(_loadPerms());
  }

  /// **把某一项拨到"关"**（2026-11-27 用户指正：
  /// 「已经打开的就不可以关闭了？」）。
  ///
  /// Android 不允许 App 自行撤销运行时权限/系统开关 —— 但**可以**把用户送到
  /// 能真正关闭它的那个系统页。之前这里只弹一句 toast 什么都不做，等于关不掉：
  /// 现在按项跳转，用户回来重查状态，开关跟着真实值走。
  Future<void> _turnOff(String key) async {
    if (_openingSystem) return;
    setState(() => _openingSystem = true);
    try {
      switch (key) {
        case 'files':
          // 媒体权限只能去应用详情页关。
          await const DevicePhoneAutomationCapability().openAppSettings();
        case 'autostart':
          await const DevicePhoneAutomationCapability().openAutostartSettings();
        case 'battery':
          // 电池白名单：拉起"忽略电池优化"列表让用户撤掉。
          await const DevicePhoneAutomationCapability().requestBatteryExemption();
        case 'notifications':
        case 'background':
          // 通知关闭页（系统不再弹框时这条路是唯一入口）。
          // 「后台运行」的开关同样落在通知/电池上，关它就走同一条路。
          await AgentBridge().requestPermissionDetailed('notificationsOff');
        default:
          // accessibility / overlay：直接打开各自的系统设置页。
          await AgentBridge().requestPermissionDetailed(key);
      }
    } catch (_) {
      // 打不开也不谎报。
    } finally {
      if (mounted) setState(() => _openingSystem = false);
    }
    unawaited(_loadPerms());
  }
  // ------------------------------------------------------------ 语音

  /// 下载并初始化本地流式语音模型。
  Future<void> _installVoice() async {
    setState(() {
      _voiceBusy = true;
      _voiceMsg = null;
    });
    try {
      final r = await _voice.ensureStreamingReady();
      if (!mounted) return;
      setState(() {
        _voiceReady = r.ok;
        _voiceMsg = r.ok ? '语音模型已就绪' : (r.message);
      });
    } catch (e) {
      if (mounted) setState(() => _voiceMsg = '$e');
    } finally {
      if (mounted) setState(() => _voiceBusy = false);
    }
  }

  // ------------------------------------------------------------ 导航

  /// 当前步骤是否满足进入下一步的前置条件。
  bool get _canGoNext {
    switch (_step) {
      case OnboardingStep.sandbox:
        // #03 引导减负：沙箱改为可选步骤，普通用户无需强等解包即可继续。
        return true;
      case OnboardingStep.appearance:
        return true; // 有默认值，直接下一步
      case OnboardingStep.apiKey:
        // 2026-12-02 用户要求：「引导页要设置 key」——没配好不许过。
        // 判据用**真实状态**（有可用的 provider），不是"点过保存"。
        return widget.settings.value.hasUsableProvider;
      case OnboardingStep.controlMode:
        return true; // 有默认值（每次都询问）
      case OnboardingStep.permissions:
        return true; // 可跳过
      case OnboardingStep.voice:
        return true; // 可跳过
    }
  }

  /// 当前步骤是否允许跳过。
  bool get _canSkip {
    switch (_step) {
      case OnboardingStep.sandbox:
        return true; // #03 引导减负：沙箱改为可跳过
      case OnboardingStep.apiKey:
        return false; // 没 Key 用不了，跳过去只是把坑留到后面
      case OnboardingStep.appearance:
      case OnboardingStep.controlMode:
      case OnboardingStep.permissions:
      case OnboardingStep.voice:
        return true;
    }
  }

  /// 前进到下一步，若已是最后一步则完成引导。
  void _next() {
    final i = OnboardingStep.values.indexOf(_step);
    if (i >= OnboardingStep.values.length - 1) {
      unawaited(_finish());
      return;
    }
    setState(() => _step = OnboardingStep.values[i + 1]);
  }

  /// 回上一步（2026-11-26 用户要求：与「下一步」并排）。
  ///
  /// 第 1 步没有上一步（按钮置灰，不隐藏 —— 隐藏会让"下一步"忽然变宽跳一下）。
  void _back() {
    final i = OnboardingStep.values.indexOf(_step);
    if (i <= 0) return;
    setState(() => _step = OnboardingStep.values[i - 1]);
  }

  /// 跳到最后一页（"跳过"语义：跳过当前页 → 直接到最后一步或结束）。
  void _skip() {
    final i = OnboardingStep.values.indexOf(_step);
    if (i >= OnboardingStep.values.length - 1) {
      unawaited(_finish());
      return;
    }
    setState(() => _step = OnboardingStep.values[i + 1]);
  }

  /// 标记引导已完成并触发完成回调。
  Future<void> _finish() async {
    await markOnboardingSeen();
    if (mounted) widget.onDone();
  }

  // ------------------------------------------------------------ UI

  /// 构建引导向导主体页面、步骤指示器与底部导航栏。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final i = OnboardingStep.values.indexOf(_step);
    return Scaffold(
      backgroundColor: h.bg,
      body: SafeArea(
        child: Column(
          children: [
            // ★ 2026-11-26（用户要求）：不再在右上角放「跳过」——
            //   改成主按钮下方的**幽灵按钮**（见下方 Column 尾部）。
            //   所以这里只留一点呼吸空间。
            const SizedBox(height: HSpace.sm),
            Expanded(child: _body(h)),
            // 步骤指示
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var k = 0; k < OnboardingStep.values.length; k++)
                  Container(
                    width: k == i ? 18 : 6,
                    height: 6,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      color: k == i ? h.text : h.border,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  HSpace.xl, HSpace.lg, HSpace.xl, HSpace.md),
              // ★ 上一步与下一步并排等宽（HButtonRow）。
              child: HButtonRow(
                children: [
                  HButton(
                    key: const Key('onboarding-back'),
                    label: tr('上一步'),
                    variant: HButtonVariant.secondary,
                    onPressed: i == 0 ? null : _back,
                  ),
                  HButton(
                    key: const Key('onboarding-next'),
                    label: i == OnboardingStep.values.length - 1
                        ? tr('进入 Heracles')
                        : tr('下一步'),
                    variant: HButtonVariant.primary,
                    onPressed: _canGoNext ? _next : null,
                  ),
                ],
              ),
            ),
            if (_canSkip)
              HButton(
                key: const Key('onboarding-skip'),
                label: tr('跳过'),
                variant: HButtonVariant.ghost,
                compact: true,
                onPressed: _skip,
              )
            else
              const SizedBox(height: 38),
            const SizedBox(height: HSpace.sm),
          ],
        ),
      ),
    );
  }

  /// 根据当前步骤枚举构建对应的引导页面。
  Widget _body(Hue h) {
    switch (_step) {
      case OnboardingStep.sandbox:
        return _sandboxPage(h);
      case OnboardingStep.appearance:
        return _appearancePage(h);
      case OnboardingStep.apiKey:
        return _apiKeyPage(h);
      case OnboardingStep.controlMode:
        return _controlModePage(h);
      case OnboardingStep.permissions:
        return _permissionsPage(h);
      case OnboardingStep.voice:
        return _voicePage(h);
    }
  }

  /// **每页大标题**（主题级 21）—— 用户要求：每页都要有「第 N 步 · xxx」的大标题。
  Widget _pageTitle(Hue h, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(HSpace.lg, HSpace.lg, HSpace.lg, HSpace.sm),
        child: Text(
          tr(text),
          key: Key('page-title-${text.hashCode}'),
          style: TextStyle(
            fontSize: kTitleSize,
            fontWeight: FontWeight.w700,
            color: h.text,
          ),
        ),
      );

  // ===== 第 1 页：沙箱（对齐 SandboxScreen._statusCard 布局）=====
  /// 构建第 1 步“激活沙箱”页面。
  Widget _sandboxPage(Hue h) {
    return ListView(
      children: [
        _pageTitle(h, '第 1 步 · 激活沙箱'),
        const SettingsSectionLabel('沙箱'),
        Padding(
          padding: const EdgeInsets.fromLTRB(HSpace.lg, 0, HSpace.lg, 10),
          child: Container(
            key: const Key('sandbox-state'),
            decoration: BoxDecoration(
              color: h.surfaceAlt,
              borderRadius: BorderRadius.circular(HRadius.xl),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _sandboxChecking
                            ? h.textFaint
                            : (_sandboxReady
                                ? HColors.successOn(h.dark)
                                : h.textFaint),
                      ),
                    ),
                    const SizedBox(width: HSpace.sm),
                    Text(
                      _sandboxChecking
                          ? tr('正在读取状态…')
                          : (_sandboxReady && _termuxReady
                              ? tr('沙箱 2.0 已就绪')
                              : (_sandboxReady ? tr('PRoot 已就绪') : tr('未激活'))),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: h.text,
                      ),
                    ),
                    if (!_sandboxChecking && _sandboxReady) ...[
                      const Spacer(),
                      Text(
                        _termuxReady ? tr('PRoot + Termux') : tr('PRoot 就绪'),
                        style: TextStyle(
                            fontSize: kBodySize, color: h.textFaint),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: HSpace.sm),
                Text(
                  _sandboxReady && _termuxReady
                      ? tr('PRoot Alpine 与内嵌 Termux 已全部就绪')
                      : tr('PRoot Alpine + 内嵌 Termux（一键同步激活）'),
                  style: TextStyle(
                    fontSize: kBodySize,
                    color: h.textDim,
                    height: 1.5,
                  ),
                ),
                if (!_sandboxChecking && (_sandboxReady || _termuxReady)) ...[
                  const SizedBox(height: HSpace.xs),
                  Text(
                    'PRoot Alpine：${_sandboxReady ? tr('已就绪') : tr('未激活')} · Termux：${_termuxReady ? tr('已就绪') : tr('未激活')}',
                    style: TextStyle(
                      fontSize: kBodySize,
                      color: h.textFaint,
                    ),
                  ),
                ],
                if (_sandboxBusy) ...[
                  const SizedBox(height: HSpace.sm),
                  if (_sandboxStage.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        _sandboxStage,
                        style: TextStyle(fontSize: kBodySize, color: h.textDim),
                      ),
                    ),
                  LinearProgressIndicator(
                    value: _sandboxPercent >= 0
                        ? (_sandboxPercent / 100.0).clamp(0.0, 1.0)
                        : null,
                    minHeight: 4,
                    backgroundColor: h.border,
                    valueColor: AlwaysStoppedAnimation<Color>(h.text),
                  ),
                ],
                if (!_sandboxChecking && (!_sandboxReady || !_termuxReady)) ...[
                  const SizedBox(height: HSpace.md),
                  GestureDetector(
                    key: const Key('sandbox-activate'),
                    onTap: _sandboxBusy
                        ? null
                        : () => unawaited(_activateSandbox()),
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      height: 44,
                      decoration: BoxDecoration(
                        color: h.text,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Center(
                        child: _sandboxBusy
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: h.bg,
                                    ),
                                  ),
                                  const SizedBox(width: HSpace.sm),
                                  Text(
                                    tr('正在激活…'),
                                    style: TextStyle(
                                      fontSize: kBodySize,
                                      fontWeight: FontWeight.w600,
                                      color: h.bg,
                                    ),
                                  ),
                                ],
                              )
                            : Text(
                                _sandboxReady
                                    ? tr('继续激活内嵌 Termux')
                                    : tr('一键激活 PRoot + Termux'),
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  fontWeight: FontWeight.w600,
                                  color: h.bg,
                                ),
                              ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (_sandboxError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(HSpace.lg, HSpace.sm, HSpace.lg, 0),
            child: Text(tr('激活失败：$_sandboxError'),
                style: TextStyle(fontSize: kBodySize, color: HColors.errorOn(h.dark))),
          ),
      ],
    );
  }
  // ===== 第 2 页：外观 =====
  //
  // ★ 2026-11-26 用户裁定：「这个引导页不就是把设置界面重新拉过来吗？
  //   就一个一模一样的界面改一下，放个第一页第二页的，然后不用在引导界面
  //   出现的删掉这个组件不就好了吗？」
  //
  // ⇒ 页面结构**逐行照搬** `AppearanceSettingsPage`（设置 › 外观）：
  //   深浅（三张预览卡）→ 主题（四张色调卡）。唯一的删减是「显示」组
  //   （界面字号 / 图标风格 / 玻璃效果）—— 那一组引导阶段没有意义。
  /// 构建第 2 步“选择外观”页面。
  Widget _appearancePage(Hue h) {
    final s = widget.settings.value;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
      children: [
        _pageTitle(h, '第 2 步 · 选择外观'),
        const SettingsSectionLabel('深浅'),
        SettingsDepthCards(
          value: s.appearance,
          // ★ 2026-11-27（用户追问）：「我第二步的切换深浅的动画呢？」
          //   ⇒ 与设置页**完全同一段逻辑**：深浅变化时从被点的卡片中心做
          //   圆形扩散揭幕（变深=新配色扩散铺满，变浅=沿原路收回）；
          //   目标深浅与当前实际深浅相同（如跟随系统恰好同色）时没有可扩散的
          //   变化，直接切换。
          onChanged: (v, center) {
            if (v == s.appearance) return;
            final platformDark =
                MediaQuery.platformBrightnessOf(context) == Brightness.dark;
            final toDark = switch (v) {
              AppAppearance.dark => true,
              AppAppearance.light => false,
              AppAppearance.system => platformDark,
            };
            final nowDark = Hue.of(context).dark;
            if (toDark == nowDark) {
              unawaited(widget.settings.setAppearance(v));
            } else {
              unawaited(ThemeReveal.instance.reveal(
                center,
                () => widget.settings.setAppearance(v),
                toDark: toDark,
              ));
            }
          },
        ),
        const SettingsSectionLabel('主题'),
        for (final t in AppThemeStyle.values)
          SettingsThemeCard(
            label: t.label,
            description: t.description,
            preview: Hue.forTheme(t, h.dark),
            selected: s.themeStyle == t,
            onTap: () => unawaited(widget.settings.setThemeStyle(t)),
          ),
      ],
    );
  }
  // ===== 第 3 页：连接模型（对齐 ModelSettingsPage 列表 + 上拉抽屉配置，支持任意第三方）=====
  /// 构建第 3 步“连接模型”页面。
  Widget _apiKeyPage(Hue h) {
    final providers = widget.settings.value.providers;
    return ListView(
      padding: const EdgeInsets.only(bottom: HSpace.lg),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(HSpace.lg, HSpace.lg, HSpace.lg, HSpace.sm),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  tr('第 3 步 · 连接模型'),
                  key: Key('page-title-${'第 3 步 · 连接模型'.hashCode}'),
                  style: TextStyle(
                    fontSize: kTitleSize,
                    fontWeight: FontWeight.w700,
                    color: h.text,
                  ),
                ),
              ),
              HIconButton(
                key: const Key('onboarding-add-provider'),
                icon: AppIcons.add,
                tooltip: tr('添加模型提供商'),
                onPressed: () => unawaited(_openProviderSheet()),
              ),
            ],
          ),
        ),
        const SizedBox(height: HSpace.sm),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: HSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final p in providers)
                _buildProviderCard(h, p),
              HButton(
                key: const Key('onboarding-add-provider-btn'),
                label: tr('添加第三方模型提供商'),
                variant: HButtonVariant.secondary,
                expand: true,
                onPressed: () => unawaited(_openProviderSheet()),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 构建单个模型提供商的配置状态卡片。
  Widget _buildProviderCard(Hue h, ModelProviderConfig provider) {
    final configured =
        provider.isConfigured || AppSettings.isLocalConfig(provider);
    return GestureDetector(
      key: Key('onboarding-provider-card-${provider.id}'),
      onTap: () => unawaited(_openProviderSheet(initial: provider)),
      onLongPress: provider.isOfficialAccount
          ? null
          : () => unawaited(_showProviderActions(provider)),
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
                            provider.name.isEmpty
                                ? tr('(未命名)')
                                : provider.name,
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
                  onPressed: () =>
                      unawaited(widget.settings.setDefaultProvider(provider.id)),
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
                  foregroundColor: h.textDim,
                  child: Text(
                    tr('设为默认'),
                    style: const TextStyle(fontSize: kBodySize),
                  ),
                ),
              CupertinoButton(
                key: Key('onboarding-provider-edit-${provider.id}'),
                onPressed: () =>
                    unawaited(_openProviderSheet(initial: provider)),
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
                foregroundColor: h.text,
                child: Text(
                  tr('编辑'),
                  style: const TextStyle(fontSize: kBodySize),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===== 第 4 页：操控手机确认方式（对齐通用设置页确认方式分段卡片）=====
  /// 构建第 4 步“操控手机确认方式”页面。
  Widget _controlModePage(Hue h) {
    final cur = widget.settings.value.confirmMode;
    return ListView(
      children: [
        _pageTitle(h, '第 4 步 · 操控手机确认方式'),
        const SettingsSectionLabel('权限'),
        SettingsCard(
          title: tr('确认方式'),
          subtitle: cur.description,
          child: HSegmentedControl<ConfirmMode>(
            value: cur,
            options: ConfirmMode.values,
            labelOf: (v) => v.label,
            itemKeyOf: (v) => Key('confirm-mode-${v.name}'),
            trackColor: h.surface,
            blockColor: h.text,
            selectedLabelColor: h.bg,
            labelColor: h.textDim,
            onChanged: (mode) => unawaited(widget.settings.setConfirmMode(mode)),
          ),
        ),
      ],
    );
  }

  // ===== 第 5 页：开启权限（对齐设备权限页干净列表卡）=====
  /// 构建第 5 步“开启权限”页面。
  Widget _permissionsPage(Hue h) {
    final p = _perms;
    Widget row({
      required String key,
      required String title,
      required bool granted,
      required String Function()? hint,
    }) =>
        SettingsRow(
          key: Key('perm-$key'),
          title: title,
          subtitle: hint?.call(),
          trailing: SettingsPermissionSwitch(
            key: Key('perm-switch-$key'),
            value: granted,
            onChanged: _openingSystem
                ? null
                : (want) {
                    if (want) {
                      unawaited(_onPermission(key));
                    } else {
                      unawaited(_turnOff(key));
                    }
                  },
          ),
          onTap: _openingSystem ? null : () => unawaited(_onPermission(key)),
        );

    return ListView(
      children: [
        _pageTitle(h, '第 5 步 · 开启权限'),
        const SettingsSectionLabel('权限'),
        SettingsGroupCard(
          children: [
            row(
              key: 'files',
              title: '文件访问',
              granted: (p['media'] ?? '') == 'granted',
              hint: null,
            ),
            row(
              key: 'background',
              title: '后台运行',
              granted: (p['notifications'] ?? '') == 'granted' && _batteryExempt,
              hint: null,
            ),
            row(
              key: 'accessibility',
              title: '无障碍服务',
              granted: (p['accessibility'] ?? '') == 'granted',
              hint: null,
            ),
            row(
              key: 'overlay',
              title: '悬浮窗',
              granted: (p['overlay'] ?? '') == 'granted',
              hint: null,
            ),
            SettingsRow(
              key: const Key('perm-autostart'),
              title: '自启动',
              onTap: _openingSystem
                  ? null
                  : () => unawaited(_onPermission('autostart')),
              trailing: Icon(kSettingsChevron, size: 16, color: h.textFaint),
            ),
            row(
              key: 'battery',
              title: '电池无限制',
              granted: _batteryExempt,
              hint: null,
            ),
          ],
        ),
        if (_permsLoading)
          Padding(
            padding: const EdgeInsets.fromLTRB(HSpace.lg, HSpace.sm, HSpace.lg, 0),
            child: Text(tr('正在核对…'),
                style: TextStyle(fontSize: kBodySize, color: h.textFaint)),
          ),
      ],
    );
  }

  // ===== 第 6 页：语音识别（对齐 VoiceSettingsScreen 布局）=====
  /// 构建第 6 步“语音识别”页面。
  Widget _voicePage(Hue h) {
    return ListView(
      children: [
        _pageTitle(h, '第 6 步 · 语音识别'),
        _OnboardingVoiceSection(
          h: h,
          voiceReady: _voiceReady,
          voiceBusy: _voiceBusy,
          voiceMsg: _voiceMsg,
          onInstallLocal: () => unawaited(_installVoice()),
        ),
      ],
    );
  }
}
/// 标记已看过引导（与教程页共用一个键）。
Future<void> markOnboardingSeen() => TutorialSeenStore.markDone();

/// 引导页第 3 步：新增 / 编辑模型提供商的上拉配置抽屉。
class _OnboardingProviderSheet extends StatefulWidget {
  const _OnboardingProviderSheet({this.initial});

  final ModelProviderConfig? initial;

  /// 创建提供商配置抽屉状态实例。
  @override
  State<_OnboardingProviderSheet> createState() =>
      _OnboardingProviderSheetState();
}

class _OnboardingProviderSheetState extends State<_OnboardingProviderSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _keyCtrl;
  late ProviderProtocol _protocol;
  late List<String> _modelChoices;
  bool _fetchingModels = false;
  String? _modelsError;
  String? _error;

  /// 初始化表单控制器与初始模型列表。
  @override
  void initState() {
    super.initState();
    final p = widget.initial;
    _nameCtrl = TextEditingController(text: p?.name ?? '');
    _baseUrlCtrl = TextEditingController(text: p?.baseUrl ?? 'https://');
    _modelCtrl = TextEditingController(text: p?.model ?? '');
    _keyCtrl = TextEditingController(text: p?.apiKey ?? '');
    _protocol = p?.protocol ?? ProviderProtocol.openaiChat;
    final out = <String>{};
    if ((p?.model ?? '').trim().isNotEmpty) out.add(p!.model.trim());
    out.addAll(p?.modelCatalog ?? const <String>[]);
    _modelChoices =
        out.where((e) => e.trim().isNotEmpty).toList(growable: false);
  }

  /// 释放表单输入控制器。
  @override
  void dispose() {
    _nameCtrl.dispose();
    _baseUrlCtrl.dispose();
    _modelCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  /// 从服务端拉取可用模型列表并更新候选清单。
  Future<void> _fetchModels(StateSetter setSheet, BuildContext sheetCtx) async {
    if (_fetchingModels) return;
    setSheet(() {
      _fetchingModels = true;
      _modelsError = null;
    });
    try {
      final models = await AgentBridge().fetchModels(
        baseUrl: _baseUrlCtrl.text.trim(),
        apiKey: _keyCtrl.text.trim(),
      );
      if (!mounted || !sheetCtx.mounted) return;
      setSheet(() {
        _modelChoices = <String>{
          ..._modelChoices,
          ...models,
          if (_modelCtrl.text.trim().isNotEmpty) _modelCtrl.text.trim(),
        }.toList(growable: false);
        _fetchingModels = false;
      });
    } on AgentBridgeException catch (e) {
      if (!mounted || !sheetCtx.mounted) return;
      setSheet(() {
        _fetchingModels = false;
        _modelsError = e.message;
      });
    } catch (e) {
      if (!mounted || !sheetCtx.mounted) return;
      setSheet(() {
        _fetchingModels = false;
        _modelsError = '$e';
      });
    }
  }

  /// 打开 API 协议选择抽屉并更新所选协议。
  Future<void> _openProtocolPicker() async {
    final picked = await showModalBottomSheet<ProviderProtocol>(
      enableDrag: false,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      barrierColor: HSheet.defaultBarrierColor,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => BwSheetShell(
        title: tr('API 协议'),
        onDismissRequest: () => Navigator.of(ctx).pop(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            HSheet.horizontalPadding,
            4,
            HSheet.horizontalPadding,
            24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < ProviderProtocol.values.length; i++) ...[
                if (i > 0) const SizedBox(height: HSpace.sm),
                HRadioOptionCard(
                  key: Key(
                      'onboarding-protocol-${ProviderProtocol.values[i].name}'),
                  selected: _protocol == ProviderProtocol.values[i],
                  title: ProviderProtocol.values[i].label,
                  onTap: () => Navigator.of(ctx).pop(ProviderProtocol.values[i]),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() => _protocol = picked);
    }
  }

  /// 打开支持搜索和在线拉取的模型选择抽屉。
  Future<void> _openModelPicker() async {
    final searchCtrl = TextEditingController();
    var query = '';
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: HSheet.defaultBarrierColor,
      isScrollControlled: true,
      enableDrag: false,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final h = Hue.of(ctx);
          final filtered = query.isEmpty
              ? _modelChoices
              : _modelChoices
                  .where((m) => m.toLowerCase().contains(query))
                  .toList(growable: false);
          final fetchTrailing = _fetchingModels
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: h.accent),
                )
              : IosTap(
                  key: const Key('onboarding-model-fetch'),
                  onTap: () => unawaited(_fetchModels(setSheet, ctx)),
                  child: Text(
                    tr('获取可用模型'),
                    style: TextStyle(fontSize: kBodySize, color: h.accent),
                  ),
                );
          return BwSheetShell(
            title: tr('选择模型'),
            trailing: fetchTrailing,
            onDismissRequest: () => Navigator.of(ctx).pop(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  HSheetSearchField(
                    key: const Key('onboarding-model-search'),
                    controller: searchCtrl,
                    hint: tr('搜索模型'),
                    onChanged: (v) =>
                        setSheet(() => query = v.trim().toLowerCase()),
                  ),
                  if (_modelsError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: HSpace.sm),
                      child: Text(
                        _modelsError!,
                        key: const Key('onboarding-model-error'),
                        style: TextStyle(
                            fontSize: kBodySize,
                            color: HColors.errorOn(h.dark)),
                      ),
                    ),
                  const SizedBox(height: HSpace.sm),
                  if (filtered.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
                      child: Text(
                        query.isEmpty ? '还没有可选模型' : tr('未找到匹配模型'),
                        key: const Key('onboarding-model-empty'),
                        style: TextStyle(
                            fontSize: kBodySize, color: h.textFaint),
                      ),
                    )
                  else
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < filtered.length; i++) ...[
                              if (i > 0) const SizedBox(height: HSpace.sm),
                              HRadioOptionCard(
                                key: Key(
                                    'onboarding-model-option-${filtered[i]}'),
                                selected: filtered[i] == _modelCtrl.text.trim(),
                                title: filtered[i],
                                onTap: () =>
                                    Navigator.of(ctx).pop(filtered[i]),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
    searchCtrl.dispose();
    if (picked != null && mounted) {
      setState(() => _modelCtrl.text = picked);
    }
  }

  /// 校验输入内容并构造提供商配置返回给调用方。
  void _submit() {
    final baseUrl = _baseUrlCtrl.text.trim();
    final model = _modelCtrl.text.trim();
    final key = _keyCtrl.text.trim();
    final name = _nameCtrl.text.trim();
    if (baseUrl.isEmpty || baseUrl == 'https://' || model.isEmpty) {
      setState(() => _error = 'Base URL 和模型都要填');
      return;
    }
    final isLocal = AppSettings.isLocalConfig(
      ModelProviderConfig(id: '', name: '', baseUrl: baseUrl, model: model),
    );
    if (key.isEmpty && !isLocal) {
      setState(() => _error = '请填写 API Key');
      return;
    }

    final catalog = <String>{
      ..._modelChoices,
      model,
    }.where((e) => e.isNotEmpty).toList(growable: false);

    final base = widget.initial;
    final result = base == null
        ? ModelProviderConfig(
            id: 'p${DateTime.now().millisecondsSinceEpoch}',
            name: name.isEmpty ? model : name,
            baseUrl: baseUrl,
            model: model,
            apiKey: key,
            enabled: true,
            protocol: _protocol,
            modelCatalog: catalog,
          )
        : base.copyWith(
            name: name.isEmpty ? base.name : name,
            baseUrl: baseUrl,
            model: model,
            apiKey: key,
            enabled: true,
            protocol: _protocol,
            modelCatalog: catalog,
          );
    Navigator.of(context).pop(result);
  }

  /// 构建提供商新增或编辑抽屉表单界面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final isNew = widget.initial == null;
    return BwSheetShell(
      title: isNew ? tr('添加提供商') : tr('编辑提供商'),
      maxHeightFactor: 0.90,
      onDismissRequest: () => Navigator.of(context).pop(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: h.surfaceAlt,
                borderRadius: BorderRadius.circular(HRadius.xl),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  HTextField(
                    key: const Key('onboarding-provider-name'),
                    controller: _nameCtrl,
                    label: tr('名称'),
                    hint: tr('例如：我的中转站 / OpenAI'),
                  ),
                  const SizedBox(height: 10),
                  HTextField(
                    key: const Key('onboarding-base-url'),
                    controller: _baseUrlCtrl,
                    label: 'Base URL',
                    hint: 'https://api.deepseek.com/v1',
                    keyboardType: TextInputType.url,
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.only(left: 2, bottom: 6),
                    child: Text(
                      tr('API 协议'),
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight: FontWeight.w500,
                        color: h.textDim,
                      ),
                    ),
                  ),
                  GestureDetector(
                    key: const Key('onboarding-protocol'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(_openProtocolPicker()),
                    child: Container(
                      height: kHFieldHeight,
                      padding: const EdgeInsets.symmetric(horizontal: HSpace.md),
                      decoration: BoxDecoration(
                        color: h.surface,
                        borderRadius: BorderRadius.circular(HRadius.md),
                        border: Border.all(color: h.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _protocol.label,
                              style:
                                  TextStyle(fontSize: kBodySize, color: h.text),
                            ),
                          ),
                          Icon(
                            AppIcons.chevronDown,
                            size: 16,
                            color: h.textFaint,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  HTextField(
                    key: const Key('onboarding-model'),
                    controller: _modelCtrl,
                    label: tr('模型'),
                    hint: 'deepseek-chat',
                    suffix: IosTap(
                      key: const Key('onboarding-model-pick'),
                      onTap: () => unawaited(_openModelPicker()),
                      child: Padding(
                        padding:
                            const EdgeInsets.symmetric(horizontal: HSpace.sm),
                        child: Text(
                          tr('选择'),
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontWeight: FontWeight.w600,
                            color: h.accent,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  HTextField(
                    key: const Key('onboarding-api-key'),
                    controller: _keyCtrl,
                    label: 'API Key',
                    hint: 'sk-…',
                    obscureText: true,
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  _error!,
                  key: const Key('onboarding-key-error'),
                  style: TextStyle(
                    fontSize: kBodySize,
                    color: HColors.errorOn(h.dark),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            ProviderTestButton(
              h: h,
              getBaseUrl: () => _baseUrlCtrl.text.trim(),
              getApiKey: () => _keyCtrl.text.trim(),
              getModel: () => _modelCtrl.text.trim(),
              getProtocol: () => _protocol,
              pairedButton: HButton(
                key: const Key('onboarding-save-key'),
                label: tr('保存'),
                variant: HButtonVariant.primary,
                onPressed: _submit,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 引导页第 6 步：对齐 `VoiceSettingsScreen` 布局（识别服务商 3 张 BwOptionCard + 对应配置卡）。
class _OnboardingVoiceSection extends StatefulWidget {
  const _OnboardingVoiceSection({
    required this.h,
    required this.voiceReady,
    required this.voiceBusy,
    required this.voiceMsg,
    required this.onInstallLocal,
  });

  final Hue h;
  final bool voiceReady;
  final bool voiceBusy;
  final String? voiceMsg;
  final VoidCallback onInstallLocal;

  /// 创建语音识别引导区域状态实例。
  @override
  State<_OnboardingVoiceSection> createState() =>
      _OnboardingVoiceSectionState();
}

class _OnboardingVoiceSectionState extends State<_OnboardingVoiceSection> {
  VoiceAsrProviderConfig _asr = const VoiceAsrProviderConfig();
  final _qwenKeyCtrl = TextEditingController();
  final _qwenModelCtrl = TextEditingController();
  final _qwenEpCtrl = TextEditingController();
  final _doubaoAppIdCtrl = TextEditingController();
  final _doubaoTokenCtrl = TextEditingController();
  final _doubaoResCtrl = TextEditingController();
  final _doubaoEpCtrl = TextEditingController();
  bool _saving = false;
  String? _status;

  /// 初始化并加载已保存的语音识别服务商配置。
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// 从持久化存储加载语音识别服务商配置并回填表单。
  Future<void> _load() async {
    final cfg = await VoiceAsrProviderStore.load();
    if (!mounted) return;
    setState(() {
      _asr = cfg;
      _qwenKeyCtrl.text = cfg.qwenApiKey;
      _qwenModelCtrl.text = cfg.qwenModel;
      _qwenEpCtrl.text = cfg.qwenEndpoint;
      _doubaoAppIdCtrl.text = cfg.doubaoAppId;
      _doubaoTokenCtrl.text = cfg.doubaoAccessToken;
      _doubaoResCtrl.text = cfg.doubaoResourceId;
      _doubaoEpCtrl.text = cfg.doubaoEndpoint;
    });
  }

  /// 切换并保存当前选中的语音识别服务商类型。
  Future<void> _selectKind(VoiceAsrProviderKind kind) async {
    final next = _asr.copyWith(kind: kind);
    await VoiceAsrProviderStore.save(next);
    if (!mounted) return;
    setState(() {
      _asr = next;
      _status = null;
    });
  }

  /// 校验并持久化千问或豆包云端语音识别凭据。
  Future<void> _save() async {
    setState(() {
      _saving = true;
      _status = null;
    });
    try {
      final next = _asr.copyWith(
        qwenApiKey: _qwenKeyCtrl.text.trim(),
        qwenModel: _qwenModelCtrl.text.trim().isEmpty
            ? kDefaultQwenAsrModel
            : _qwenModelCtrl.text.trim(),
        qwenEndpoint: _qwenEpCtrl.text.trim().isEmpty
            ? kDefaultQwenAsrEndpoint
            : _qwenEpCtrl.text.trim(),
        doubaoAppId: _doubaoAppIdCtrl.text.trim(),
        doubaoAccessToken: _doubaoTokenCtrl.text.trim(),
        doubaoResourceId: _doubaoResCtrl.text.trim().isEmpty
            ? kDefaultDoubaoAsrResourceId
            : _doubaoResCtrl.text.trim(),
        doubaoEndpoint: _doubaoEpCtrl.text.trim().isEmpty
            ? kDefaultDoubaoAsrEndpoint
            : _doubaoEpCtrl.text.trim(),
      );
      await VoiceAsrProviderStore.save(next);
      if (!mounted) return;
      setState(() {
        _asr = next;
        _saving = false;
        _status = '${next.kind.label}配置已保存';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _status = '$e';
      });
    }
  }

  /// 释放所有语音配置输入控制器。
  @override
  void dispose() {
    _qwenKeyCtrl.dispose();
    _qwenModelCtrl.dispose();
    _qwenEpCtrl.dispose();
    _doubaoAppIdCtrl.dispose();
    _doubaoTokenCtrl.dispose();
    _doubaoResCtrl.dispose();
    _doubaoEpCtrl.dispose();
    super.dispose();
  }

  /// 构建语音识别服务商选择及对应配置卡片。
  @override
  Widget build(BuildContext context) {
    final h = widget.h;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsSectionLabel('识别服务商'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: HSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BwOptionCard(
                key: const Key('onboarding-asr-local'),
                h: h,
                selected: _asr.kind == VoiceAsrProviderKind.local,
                title: tr('本地离线'),
                subtitle: tr('内置流式 + SenseVoice（音频不出设备）'),
                onTap: () => unawaited(_selectKind(VoiceAsrProviderKind.local)),
              ),
              const SizedBox(height: HSpace.sm),
              BwOptionCard(
                key: const Key('onboarding-asr-qwen'),
                h: h,
                selected: _asr.kind == VoiceAsrProviderKind.qwen,
                title: tr('千问流式语音'),
                subtitle: tr('阿里云 DashScope 实时识别'),
                onTap: () => unawaited(_selectKind(VoiceAsrProviderKind.qwen)),
              ),
              const SizedBox(height: HSpace.sm),
              BwOptionCard(
                key: const Key('onboarding-asr-doubao'),
                h: h,
                selected: _asr.kind == VoiceAsrProviderKind.doubao,
                title: tr('豆包流式语音'),
                subtitle: tr('火山引擎 BigModel 流式识别'),
                onTap: () =>
                    unawaited(_selectKind(VoiceAsrProviderKind.doubao)),
              ),
            ],
          ),
        ),
        if (_asr.kind == VoiceAsrProviderKind.local) ...[
          const SettingsSectionLabel('语音模型'),
          Padding(
            padding: const EdgeInsets.fromLTRB(HSpace.lg, 0, HSpace.lg, 10),
            child: Container(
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
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: h.surface,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          widget.voiceReady ? Icons.check : AppIcons.mic,
                          size: 19,
                          color: h.text,
                        ),
                      ),
                      const SizedBox(width: HSpace.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr('流式识别（内置）'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: h.text,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.voiceReady
                                  ? '中文 streaming zipformer · 约 24 MB · 已就绪'
                                  : '中文 streaming zipformer · 约 24 MB',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: kBodySize,
                                color: h.textFaint,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: HSpace.sm),
                      HButton(
                        key: const Key('voice-install'),
                        label: widget.voiceBusy
                            ? tr('准备中…')
                            : (widget.voiceReady ? tr('已就绪') : tr('启用')),
                        variant: widget.voiceReady
                            ? HButtonVariant.secondary
                            : HButtonVariant.primary,
                        compact: true,
                        pill: true,
                        busy: widget.voiceBusy,
                        onPressed: (widget.voiceReady || widget.voiceBusy)
                            ? null
                            : widget.onInstallLocal,
                      ),
                    ],
                  ),
                  if (widget.voiceMsg != null) ...[
                    const SizedBox(height: HSpace.sm),
                    Text(
                      widget.voiceMsg!,
                      key: const Key('voice-state'),
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ] else ...[
          const SettingsSectionLabel('凭据'),
          Padding(
            padding: const EdgeInsets.fromLTRB(HSpace.lg, 0, HSpace.lg, 10),
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              decoration: BoxDecoration(
                color: h.surfaceAlt,
                borderRadius: BorderRadius.circular(HRadius.xl),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_asr.kind == VoiceAsrProviderKind.qwen) ...[
                    HTextField(
                      key: const Key('onboarding-asr-qwen-key'),
                      controller: _qwenKeyCtrl,
                      label: 'DashScope API Key',
                      hint: 'sk-…',
                      obscureText: true,
                    ),
                    const SizedBox(height: HSpace.sm),
                    HTextField(
                      key: const Key('onboarding-asr-qwen-model'),
                      controller: _qwenModelCtrl,
                      label: tr('模型'),
                      hint: kDefaultQwenAsrModel,
                    ),
                    const SizedBox(height: HSpace.sm),
                    HTextField(
                      key: const Key('onboarding-asr-qwen-endpoint'),
                      controller: _qwenEpCtrl,
                      label: 'WebSocket 地址',
                      hint: kDefaultQwenAsrEndpoint,
                    ),
                  ] else ...[
                    HTextField(
                      key: const Key('onboarding-asr-doubao-appid'),
                      controller: _doubaoAppIdCtrl,
                      label: 'App ID',
                      hint: '火山引擎 App ID',
                    ),
                    const SizedBox(height: HSpace.sm),
                    HTextField(
                      key: const Key('onboarding-asr-doubao-token'),
                      controller: _doubaoTokenCtrl,
                      label: 'Access Token',
                      hint: 'Access Key / Token',
                      obscureText: true,
                    ),
                    const SizedBox(height: HSpace.sm),
                    HTextField(
                      key: const Key('onboarding-asr-doubao-resource'),
                      controller: _doubaoResCtrl,
                      label: 'Resource ID',
                      hint: kDefaultDoubaoAsrResourceId,
                    ),
                    const SizedBox(height: HSpace.sm),
                    HTextField(
                      key: const Key('onboarding-asr-doubao-endpoint'),
                      controller: _doubaoEpCtrl,
                      label: 'WebSocket 地址',
                      hint: kDefaultDoubaoAsrEndpoint,
                    ),
                  ],
                  const SizedBox(height: HSpace.md),
                  HButton(
                    key: const Key('onboarding-voice-api-save'),
                    label: tr('保存配置'),
                    variant: HButtonVariant.primary,
                    expand: true,
                    busy: _saving,
                    onPressed: _saving ? null : () => unawaited(_save()),
                  ),
                  if (_status != null) ...[
                    const SizedBox(height: HSpace.sm),
                    Text(
                      _status!,
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}