// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **首次引导向导（4 步）**（2026-11-26 用户口述）。
//
// 用户原话：
// > 启动页后点击开始，然后就是引导页第一页：沙箱激活，此页不可以跳过。
// > 第二页选择外观，有默认选择可以直接下一步。
// > 第三页是权限页开启，每开一项权限立马就去获取，不要假获取。
// > （包括获取文件访问、后台运行、无障碍、悬浮窗、自启动、电池无限制），可以跳过。
// > 第四页是语音识别，可以跳过。
//
// ## 铁律：**不要假获取**
//
// 每一项都必须是**真实动作**（拉起系统页 / 真的下载解压模型 / 真的 SAF 选目录），
// 状态必须来自**真实查询**（回到前台就重查），绝不用乐观 UI 假装已开启。
// 见各 `_on*` 方法的实现与注释。

import 'dart:async';

import 'package:flutter/cupertino.dart'
    show CupertinoButton, CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/settings.dart';
import '../services/agent_bridge.dart';
import '../services/device_capabilities.dart';
import '../services/sandbox_service.dart';
import '../services/settings_controller.dart';
import '../services/voice_service.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/theme_reveal.dart';
import '../widgets/bw_approval.dart';
import '../widgets/h_text_field.dart';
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

  @override
  State<OnboardingWizard> createState() => _OnboardingWizardState();
}

class _OnboardingWizardState extends State<OnboardingWizard>
    with WidgetsBindingObserver {
  OnboardingStep _step = OnboardingStep.sandbox;

  // ---- 第一步：沙箱 ----
  bool _sandboxChecking = true;
  bool _sandboxReady = false;
  bool _sandboxBusy = false;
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

  // ---- 第三步：模型 Key（2026-12-02 用户要求）----
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _keyCtrl;
  String _providerId = '';
  bool _savingKey = false;
  bool _keyVerified = false;
  String? _keyError;

  // ---- 第三步：模型选择（2026-12-03 用户报「第三步不能选模型」）----
  //
  // 以前「模型」只有一个自由文本框：用户不知道有哪些可用模型，只能手打，
  // 打错一个字符就 404。现在同设置页口径：从**模型目录**选；
  // 目录为空时可以让服务端 `GET /v1/models` 真拉一次（与设置页同一个
  // `AgentBridge.fetchModels`，不另造一套）。
  List<String> _modelChoices = const <String>[];
  bool _fetchingModels = false;
  String? _modelsError;

  /// **API 协议**（2026-12-03 用户追问「那不能选协议了？」）。
  ///
  /// 与设置 › 模型 › 编辑里的「API 协议」同源同字段；默认 OpenAI Chat。
  /// Anthropic / OpenAI Responses 的 wire 差别在 provider 层处理，
  /// 引导页只负责让用户选对。
  ProviderProtocol _protocol = ProviderProtocol.openaiChat;

  // ---- 第四步：操控手机确认方式 ----
  final VoiceModelController _voice = VoiceModelController.shared();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 预填当前生效的 provider（没有就当第一项）—— 用户不用从零开始敲
    final p = widget.settings.value.effectiveProvider ??
        (widget.settings.value.providers.isNotEmpty
            ? widget.settings.value.providers.first
            : null);
    _providerId = p?.id ?? '';
    _baseUrlCtrl = TextEditingController(text: p?.baseUrl ?? '');
    _modelCtrl = TextEditingController(text: p?.model ?? '');
    _keyCtrl = TextEditingController(text: p?.apiKey ?? '');
    _keyVerified = widget.settings.value.hasUsableProvider;
    _modelChoices = _choicesFor(p);
    _protocol = p?.protocol ?? ProviderProtocol.openaiChat;
    // 设置项变化（保存 Key / 选确认方式）后要重建本页 —— 否则勾选态不刷新
    widget.settings.addListener(_onSettingsChanged);
    unawaited(_loadSandbox());
    unawaited(_loadPerms());
    _voiceReady = _voice.bundledStreamingReady;
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.settings.removeListener(_onSettingsChanged);
    WidgetsBinding.instance.removeObserver(this);
    _baseUrlCtrl.dispose();
    _modelCtrl.dispose();
    _keyCtrl.dispose();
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

  Future<void> _loadSandbox() async {
    setState(() => _sandboxChecking = true);
    try {
      final st = await SandboxService().status();
      if (!mounted) return;
      setState(() {
        _sandboxReady = st.installed;
        _sandboxChecking = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sandboxChecking = false;
        _sandboxReady = false;
        _sandboxError = '$e';
      });
    }
  }

  Future<void> _activateSandbox() async {
    setState(() {
      _sandboxBusy = true;
      _sandboxError = null;
    });
    try {
      await SandboxService().activate();
      await _loadSandbox();
    } catch (e) {
      if (mounted) setState(() => _sandboxError = '$e');
    } finally {
      if (mounted) setState(() => _sandboxBusy = false);
    }
  }

  // ------------------------------------------------------------ 模型 Key

  /// 真实的「保存 Key」：写安全存储 + 设为当前 provider（不假成功）。
  Future<void> _saveKey() async {
    final baseUrl = _baseUrlCtrl.text.trim();
    final model = _modelCtrl.text.trim();
    final key = _keyCtrl.text.trim();
    if (baseUrl.isEmpty || model.isEmpty || key.isEmpty) {
      setState(() => _keyError = 'Base URL、模型、API Key 都要填');
      return;
    }
    setState(() {
      _savingKey = true;
      _keyError = null;
    });
    try {
      final cur = widget.settings.value.providers
          .where((p) => p.id == _providerId)
          .firstOrNull;
      final updated = (cur ?? _fallbackProvider()).copyWith(
        apiKey: key,
        baseUrl: baseUrl,
        model: model,
        enabled: true,
        // 把"选过的模型清单"随 provider 一起持久化（设置页的模型目录同源）；
        // 空清单不覆盖已有目录（copyWith 传 null 保持原值）。
        modelCatalog: _modelChoices.isEmpty ? null : _modelChoices,
        protocol: _protocol,
      );
      if (cur == null) {
        await widget.settings.addProvider(updated);
      } else {
        await widget.settings.updateProvider(updated);
      }
      // 设为当前 + 默认：引导页配好的那一条就是"开箱可用"的那条
      await widget.settings.setActiveProvider(updated.id);
      await widget.settings.setDefaultProvider(updated.id);
      if (!mounted) return;
      setState(() => _keyVerified = widget.settings.value.hasUsableProvider);
    } catch (e) {
      if (mounted) setState(() => _keyError = '保存失败：$e');
    } finally {
      if (mounted) setState(() => _savingKey = false);
    }
  }

  ModelProviderConfig _fallbackProvider() => ModelProviderConfig(
        id: 'onboarding-${DateTime.now().millisecondsSinceEpoch}',
        name: '自定义模型',
        baseUrl: _baseUrlCtrl.text.trim(),
        model: _modelCtrl.text.trim(),
      );

  /// 在已有 provider 之间切换（预填对应 Base URL / 模型 / Key）。
  void _pickProvider(ModelProviderConfig p) {
    setState(() {
      _providerId = p.id;
      _baseUrlCtrl.text = p.baseUrl;
      _modelCtrl.text = p.model;
      _keyCtrl.text = p.apiKey;
      _keyVerified = widget.settings.value.hasUsableProvider;
      _keyError = null;
      _modelChoices = _choicesFor(p);
      _modelsError = null;
      _protocol = p.protocol;
    });
  }

  /// 该 provider 已知的模型清单：当前模型 + 模型目录（去空、去重、保持顺序）。
  static List<String> _choicesFor(ModelProviderConfig? p) {
    final out = <String>{};
    final cur = (p?.model ?? '').trim();
    if (cur.isNotEmpty) out.add(cur);
    out.addAll(p?.modelCatalog ?? const <String>[]);
    return out.where((e) => e.trim().isNotEmpty).toList(growable: false);
  }

  /// 「获取可用模型」：与设置页**同一个** `AgentBridge.fetchModels`
  /// （`GET {baseUrl}/models`）。失败如实显示原因，不编清单。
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

  /// 选 API 协议（OpenAI Chat / Anthropic / OpenAI Responses）。
  Future<void> _openProtocolPicker() async {
    final picked = await showModalBottomSheet<ProviderProtocol>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => BwSheetShell(
        onDismissRequest: () => Navigator.of(ctx).pop(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              HSpace.lg, HSpace.sm, HSpace.lg, HSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('API 协议'),
                style: TextStyle(
                    fontSize: kTitleSize,
                    fontWeight: FontWeight.w700,
                    color: Hue.of(ctx).text),
              ),
              const SizedBox(height: HSpace.sm),
              for (final p in ProviderProtocol.values)
                SettingsRow(
                  key: Key('onboarding-protocol-${p.name}'),
                  icon: _protocol == p ? AppIcons.check : AppIcons.settings,
                  title: p.label,
                  onTap: () => Navigator.of(ctx).pop(p),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _protocol = picked);
  }

  /// 打开「选择模型」弹层：目录里的模型点选即填进模型框；
  /// 目录空/不全时可在弹层里「获取可用模型」。
  Future<void> _openModelPicker() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final h = Hue.of(ctx);
          return BwSheetShell(
            onDismissRequest: () => Navigator.of(ctx).pop(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  HSpace.lg, HSpace.sm, HSpace.lg, HSpace.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        tr('选择模型'),
                        style: TextStyle(
                            fontSize: kTitleSize,
                            fontWeight: FontWeight.w700,
                            color: h.text),
                      ),
                      const Spacer(),
                      if (_fetchingModels)
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: h.accent),
                        )
                      else
                        IosTap(
                          key: const Key('onboarding-model-fetch'),
                          onTap: () =>
                              unawaited(_fetchModels(setSheet, ctx)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: HSpace.sm),
                            child: Text(tr('获取可用模型'),
                                style: TextStyle(
                                    fontSize: kBodySize, color: h.accent)),
                          ),
                        ),
                    ],
                  ),
                  if (_modelsError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: HSpace.sm),
                      child: Text(
                        _modelsError!,
                        key: const Key('onboarding-model-error'),
                        style: TextStyle(
                            fontSize: kBodySize, color: HColors.errorOn(h.dark)),
                      ),
                    ),
                  const SizedBox(height: HSpace.sm),
                  if (_modelChoices.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: HSpace.sm),
                      child: Text('还没有可选模型',
                          key: const Key('onboarding-model-empty'),
                          style: TextStyle(
                              fontSize: kBodySize, color: h.textFaint)),
                    )
                  else
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final id in _modelChoices)
                              SettingsRow(
                                key: Key('onboarding-model-option-$id'),
                                icon: id == _modelCtrl.text.trim()
                                    ? AppIcons.check
                                    : AppIcons.settings,
                                title: id,
                                onTap: () => Navigator.of(ctx).pop(id),
                              ),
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
    if (picked == null || !mounted) return;
    setState(() => _modelCtrl.text = picked);
  }

  // ------------------------------------------------------------ 权限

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

  bool get _canGoNext {
    switch (_step) {
      case OnboardingStep.sandbox:
        // 用户裁定：**此页不可以跳过** —— 没激活就不许下一步。
        return _sandboxReady;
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

  bool get _canSkip {
    switch (_step) {
      case OnboardingStep.sandbox:
        return false; // 明确不可跳过
      case OnboardingStep.apiKey:
        return false; // 没 Key 用不了，跳过去只是把坑留到后面
      case OnboardingStep.appearance:
      case OnboardingStep.controlMode:
      case OnboardingStep.permissions:
      case OnboardingStep.voice:
        return true;
    }
  }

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

  Future<void> _finish() async {
    await markOnboardingSeen();
    if (mounted) widget.onDone();
  }

  // ------------------------------------------------------------ UI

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
              // ★ 2026-11-26（用户要求）：**上一步**与**下一步**并排。
              //   第 1 步没有上一步 ⇒ 按钮置灰（不隐藏，避免下一步忽然变宽）。
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 50,
                      child: CupertinoButton(
                        key: const Key('onboarding-back'),
                        padding: EdgeInsets.zero,
                        color: h.surface,
                        disabledColor: h.surface,
                        borderRadius: BorderRadius.circular(HRadius.md + 4),
                        onPressed: i == 0 ? null : _back,
                        child: Text(
                          tr('上一步'),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: i == 0 ? h.textFaint : h.text,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: HSpace.md),
                  Expanded(
                    flex: 3,
                    child: SizedBox(
                      height: 50,
                      child: CupertinoButton(
                        key: const Key('onboarding-next'),
                        padding: EdgeInsets.zero,
                        color: _canGoNext ? h.text : h.border,
                        borderRadius: BorderRadius.circular(HRadius.md + 4),
                        onPressed: _canGoNext ? _next : null,
                        child: Text(
                          i == OnboardingStep.values.length - 1
                              ? tr('进入 Heracles')
                              : tr('下一步'),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: _canGoNext ? h.bg : h.textDim,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // ★ 幽灵按钮区（主按钮正下方）：可跳过时是「跳过」。
            //   第 1 步（必做）**什么都不放** —— 2026-11-26 用户裁定：
            //   「避免不必要的辅助标语和说明……加这些说明纯粹是画蛇添足，
            //    反而让界面密密麻麻，不干净，不整洁，像说明书」。
            //   不可跳过这件事由**按钮态**（置灰/不存在）+ 步骤指示表达，不用文字解释。
            if (_canSkip)
              SizedBox(
                height: 40,
                child: TextButton(
                  key: const Key('onboarding-skip'),
                  onPressed: _skip,
                  style: TextButton.styleFrom(
                    foregroundColor: h.textDim,
                    minimumSize: const Size(120, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  child: Text(
                    tr('跳过'),
                    style: TextStyle(fontSize: kBodySize, color: h.textDim),
                  ),
                ),
              )
            else
              const SizedBox(height: 40),
            const SizedBox(height: HSpace.sm),
          ],
        ),
      ),
    );
  }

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

  // ===== 第 1 页：沙箱（设置页语言：分组标签 + 圆角卡 + 行）=====
  Widget _sandboxPage(Hue h) {
    return ListView(
      children: [
        _pageTitle(h, '第 1 步 · 激活沙箱'),
        const SettingsSectionLabel('沙箱'),
        SettingsGroupCard(
          children: [
            SettingsRow(
              icon: _sandboxReady ? AppIcons.check : AppIcons.warning,
              title: _sandboxChecking
                  ? '正在检查…'
                  : (_sandboxReady ? '已激活' : '未激活'),
              key: const Key('sandbox-state'),
              trailing: _sandboxReady
                  ? const SettingsPill('已开启', filled: true)
                  : SettingsPill(_sandboxBusy ? '激活中…' : '未开启'),
              onTap: (_sandboxReady || _sandboxBusy || _sandboxChecking)
                  ? null
                  : () => unawaited(_activateSandbox()),
            ),
            SettingsRow(
              icon: CupertinoIcons.arrow_down_doc,
              title: _sandboxBusy ? '正在激活…' : '激活沙箱',
              onTap: (_sandboxReady || _sandboxBusy || _sandboxChecking)
                  ? null
                  : () => unawaited(_activateSandbox()),
              key: const Key('sandbox-activate'),
              trailing: Icon(kSettingsChevron, size: 16, color: h.textFaint),
            ),
          ],
        ),
        if (_sandboxError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(HSpace.lg, HSpace.sm, HSpace.lg, 0),
            child: Text(tr('激活失败：$_sandboxError'),
                style: TextStyle(fontSize: kBodySize, color: h.accent)),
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
  // ===== 第 3 页：连接模型（2026-12-02 用户要求「引导页要设置 key」）=====
  //
  // 这条不是"说明页"：真的填、真的存（安全存储）、真的测连通。
  // 没有 Key 引导页过不去（见 `_canGoNext`）—— 否则用户进主界面只会得到 401。
  Widget _apiKeyPage(Hue h) {
    final providers = widget.settings.value.providers;
    final current = providers.where((p) => p.id == _providerId).firstOrNull;
    return ListView(
      children: [
        _pageTitle(h, '第 3 步 · 连接模型'),
        const SettingsSectionLabel('模型服务'),
        SettingsGroupCard(
          children: [
            SettingsRow(
              key: const Key('onboarding-provider'),
              icon: AppIcons.settings,
              title: current?.name ?? '自定义模型',
              onTap: providers.isEmpty
                  ? null
                  : () async {
                      final picked = await showModalBottomSheet<
                          ModelProviderConfig>(
                        context: context,
                        backgroundColor: Colors.transparent,
                        isScrollControlled: true,
                        builder: (ctx) => BwSheetShell(
                          onDismissRequest: () => Navigator.of(ctx).pop(),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(HSpace.lg,
                                HSpace.sm, HSpace.lg, HSpace.lg),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final p in providers)
                                  SettingsRow(
                                    key: Key('provider-option-${p.id}'),
                                    icon: p.id == _providerId
                                        ? AppIcons.check
                                        : AppIcons.settings,
                                    title: p.name,
                                    onTap: () =>
                                        Navigator.of(ctx).pop(p),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                      if (picked != null) _pickProvider(picked);
                    },
              trailing: (_keyVerified || widget.settings.value.hasUsableProvider)
                  ? const SettingsPill('已连接', filled: true)
                  : Icon(kSettingsChevron, size: 16, color: h.textFaint),
            ),
            SettingsRow(
              key: const Key('onboarding-protocol'),
              icon: AppIcons.settings,
              title: 'API 协议',
              subtitle: _protocol.label,
              onTap: () => unawaited(_openProtocolPicker()),
              trailing: Icon(kSettingsChevron, size: 16, color: h.textFaint),
            ),
          ],
        ),
        const SettingsSectionLabel('凭据'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: HSpace.lg),
          child: Column(
            children: [
              HTextField(
                key: const Key('onboarding-base-url'),
                controller: _baseUrlCtrl,
                label: 'Base URL',
                hint: 'https://api.deepseek.com/v1',
                keyboardType: TextInputType.url,
              ),
              const SizedBox(height: HSpace.md),
              HTextField(
                key: const Key('onboarding-model'),
                controller: _modelCtrl,
                label: '模型',
                hint: 'deepseek-chat',
                // ★ 2026-12-03（用户报「第三步不能选模型」）：
                //   模型可以**选**，不再只能手打。点「选择」打开可选项
                //   （provider 模型目录；目录空时可真拉 /v1/models）。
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
                          color: h.accent),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: HSpace.md),
              HTextField(
                key: const Key('onboarding-api-key'),
                controller: _keyCtrl,
                label: 'API Key',
                hint: 'sk-…',
                obscureText: true,
              ),
              const SizedBox(height: HSpace.md),
              // 「测试连接」只覆盖 OpenAI Chat 轨（它发的就是 /chat/completions）。
              // 选了 Anthropic / Responses 时**不显示**这个按钮 —— 用别的协议的
              // wire 去测等于给假结论（那两类端点/鉴权头都不一样）。
              if (_protocol == ProviderProtocol.openaiChat) ...[
                ProviderTestButton(
                  h: h,
                  getBaseUrl: () => _baseUrlCtrl.text.trim(),
                  getApiKey: () => _keyCtrl.text.trim(),
                  getModel: () => _modelCtrl.text.trim(),
                  onSuccess: () {
                    if (mounted) setState(() => _keyVerified = true);
                  },
                ),
                const SizedBox(height: HSpace.md),
              ],
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: CupertinoButton(
                        key: const Key('onboarding-save-key'),
                        padding: EdgeInsets.zero,
                        color: h.text,
                        borderRadius: BorderRadius.circular(HRadius.md + 4),
                        onPressed: _savingKey ? null : () => unawaited(_saveKey()),
                        child: Text(
                          _savingKey ? tr('保存中…') : tr('保存'),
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
              ),
              if (_keyError != null)
                Padding(
                  padding: const EdgeInsets.only(top: HSpace.sm),
                  child: Text(
                    _keyError!,
                    key: const Key('onboarding-key-error'),
                    style:
                        TextStyle(fontSize: kBodySize, color: h.accent),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  // ===== 第 4 页：操控手机确认方式（2026-12-02 用户要求）=====
  //
  // 三个选项 = `ConfirmMode`（每次都询问 / 本任务免确认 / 始终免确认）。
  // 默认"每次都询问"，所以本页可跳过；选中即真实落库。
  Widget _controlModePage(Hue h) {
    final cur = widget.settings.value.confirmMode;
    return ListView(
      children: [
        _pageTitle(h, '第 4 步 · 操控手机确认方式'),
        const SettingsSectionLabel('确认方式'),
        SettingsGroupCard(
          children: [
            for (final mode in ConfirmMode.values)
              SettingsRow(
                key: Key('confirm-mode-${mode.name}'),
                icon: cur == mode ? AppIcons.check : AppIcons.settings,
                title: mode.label,
                subtitle: mode.description,
                onTap: () => unawaited(widget.settings.setConfirmMode(mode)),
              ),
          ],
        ),
      ],
    );
  }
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
          icon: granted ? AppIcons.check : AppIcons.warning,
          title: title,
          subtitle: hint?.call(),
          trailing: SettingsPermissionSwitch(
            key: Key('perm-switch-$key'),
            value: granted,
            // 开 ⇒ 立刻去申请；关 ⇒ **真的跳到能关闭它的系统页**
            //（2026-11-27 用户指正：「已经打开的就不可以关闭了？」）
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
            // ★ 2026-11-27（用户指正）：文件访问 = **读取图片/视频/文件**的权限，
            //   不是"选一个工作区"。状态也取媒体权限的真实值。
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
            // ★ 2026-11-27（用户指正）：「自启动授权了，显示没有」。
            //   根因：**自启动状态在 Android/MIUI 上都查不到**（没有公开 API）。
            //   既然查不到，就**不能给开关** —— 否则授权后开关永远停在"关"，
            //   等于对用户撒谎、让人以为没生效。
            //   ⇒ 改成**纯导航行**：图标 + 名称 + 箭头，点了直接进系统自启动页，
            //     不显示任何"开/关"状态，也不写路径说明（用户要求去掉）。
            SettingsRow(
              key: const Key('perm-autostart'),
              icon: AppIcons.settings,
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
  // ===== 第 4 页：语音（设置页语言：分组卡 + 开关/胶囊）=====
  Widget _voicePage(Hue h) {
    return ListView(
      children: [
        _pageTitle(h, '第 6 步 · 语音识别'),
        const SettingsSectionLabel('语音识别'),
        SettingsCard(
          title: '离线语音模型',
          subtitle: '约 100 MB',
          trailing: SettingsPill(
            _voiceReady ? '已就绪' : (_voiceBusy ? '安装中…' : '未安装'),
            filled: _voiceReady,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsRow(
                icon: CupertinoIcons.mic,
                title: _voiceBusy
                    ? '正在准备…'
                    : (_voiceReady ? '已就绪' : '下载并启用'),
                key: const Key('voice-install'),
                onTap: (_voiceReady || _voiceBusy)
                    ? null
                    : () => unawaited(_installVoice()),
                trailing: Icon(kSettingsChevron, size: 16, color: h.textFaint),
              ),
              if (_voiceMsg != null)
                Padding(
                  padding: const EdgeInsets.only(top: HSpace.sm),
                  child: Text(_voiceMsg!,
                      key: const Key('voice-state'),
                      style: TextStyle(
                          fontSize: kBodySize, color: h.textDim)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
/// 标记已看过引导（与教程页共用一个键）。
Future<void> markOnboardingSeen() => TutorialSeenStore.markDone();