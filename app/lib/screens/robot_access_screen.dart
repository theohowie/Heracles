// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **机器人接入页**（V0.6，2026-12-06：飞书扫码/长连接 · QQ 官方 v2 · 微信 ClawBot 扫码 · QQ OneBot 11）。
//
// 设计纪律：
// · 列表页只展示 4 条真实通道与实时状态胶囊，点按弹出统一 `HSheet` 配置抽屉；
// · 微信 ClawBot 与飞书默认直接展示可扫描二维码（`QrImageView`），扫码确认后自动保存并连接；
// · 全部交互控件走统一父组件库 `h_ui`（HSheet / HSwitch / HSegmentedControl / HTextField / HButton / HButtonRow / showHToast）；
// · 密钥一律通过 `BotService` 存入安全存储，绝不落配置文件或日志。

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:heracles/i18n/l10n.dart';

import '../services/bot_service.dart';
import '../theme/adaptive_layout.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../widgets/brand_icons.dart';
import '../widgets/h_ui/h_ui.dart';
import '../widgets/settings_kit.dart';

class RobotAccessScreen extends StatefulWidget {
  const RobotAccessScreen({super.key, this.service});

  /// 可注入服务实例（单测用；生产默认 [BotService.instance]）。
  final BotService? service;

  /// 创建机器人接入页对应的状态对象。
  @override
  State<RobotAccessScreen> createState() => _RobotAccessScreenState();
}

class _RobotAccessScreenState extends State<RobotAccessScreen> {
  /// 当前使用的机器人服务实例。
  BotService get _svc => widget.service ?? BotService.instance;

  /// 加载机器人通道配置与状态。
  @override
  void initState() {
    super.initState();
    if (!_svc.loaded) {
      unawaited(_svc.load());
    }
  }

  /// 构建机器人接入通道列表与主动关怀入口界面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text(tr('机器人接入')),
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 21),
          onPressed: () => AdaptiveLayout.adaptivePop(context),
        ),
      ),
      body: AnimatedBuilder(
        animation: _svc,
        builder: (context, _) {
          final feishu = _svc.snapshotOf(BotChannelKind.feishu);
          final qqOfficial = _svc.snapshotOf(BotChannelKind.qqOfficial);
          final wechatClaw = _svc.snapshotOf(BotChannelKind.wechatClaw);
          final oneBot = _svc.snapshotOf(BotChannelKind.qqOneBot);

          return ListView(
            children: [
              const SettingsSectionLabel('通道'),
              SettingsGroupCard(
                children: [
                  _channelRow(
                    key: const Key('robot-channel-feishu'),
                    leading: FeishuIcon(size: 20, color: h.text),
                    title: '飞书',
                    subtitle: _subtitleFor(feishu),
                    snapshot: feishu,
                    onTap: () => unawaited(_openFeishuSheet()),
                  ),
                  _channelRow(
                    key: const Key('robot-channel-qq-official'),
                    leading: QqIcon(size: 20, color: h.text),
                    title: 'QQ 官方',
                    subtitle: _subtitleFor(qqOfficial),
                    snapshot: qqOfficial,
                    onTap: () => unawaited(_openQqOfficialSheet()),
                  ),
                  _channelRow(
                    key: const Key('robot-channel-wechat-claw'),
                    leading: WeChatIcon(size: 20, color: h.text),
                    title: '微信 ClawBot',
                    subtitle: _subtitleFor(wechatClaw),
                    snapshot: wechatClaw,
                    onTap: () => unawaited(_openWechatClawSheet()),
                  ),
                  _channelRow(
                    key: const Key('robot-channel-onebot'),
                    leading: QqIcon(size: 20, color: h.text),
                    title: 'QQ（OneBot）',
                    subtitle: _subtitleFor(oneBot),
                    snapshot: oneBot,
                    pillKey: const Key('robot-onbot-status'),
                    onTap: () => unawaited(_openOneBotSheet()),
                  ),
                ],
              ),
              const SizedBox(height: HSpace.md),
              SettingsGroupCard(
                children: [
                  SettingsRow(
                    key: const Key('robot-wechat-care'),
                    leading: Icon(
                      Icons.favorite_outline_rounded,
                      size: 20,
                      color: h.text,
                    ),
                    title: '微信主动关怀',
                    subtitle: _careSubtitle(_svc.wechatCareConfig),
                    trailing: SettingsPill(
                      _svc.wechatCareConfig.enabled ? '已开启' : '未开启',
                      filled: _svc.wechatCareConfig.enabled,
                      key: const Key('robot-wechat-care-status'),
                    ),
                    onTap: () => unawaited(_openWechatCareSheet()),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    HSpace.lg, HSpace.md, HSpace.lg, HSpace.xl),
                child: Text(
                  tr('· 手机离线时消息排队：Bot 收到的消息不会丢，回到 App 后按序处理。\n'
                      '· Bot 不能绕过审批：危险操作仍需手机确认。'),
                  key: const Key('robot-caveats'),
                  style: TextStyle(
                    fontSize: kBodySize,
                    height: 1.6,
                    color: h.textDim,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 根据通道快照生成失败原因或待处理消息副标题。
  String? _subtitleFor(BotChannelSnapshot snap) {
    if (snap.status == ContractBot.statusFailed &&
        snap.failureReason != null &&
        snap.failureReason!.isNotEmpty) {
      return snap.failureReason;
    }
    if (snap.queuedCount > 0) {
      return '待处理 ${snap.queuedCount} 条';
    }
    return null;
  }

  /// 构建单个机器人通道列表行及状态胶囊。
  Widget _channelRow({
    Key? key,
    required Widget leading,
    required String title,
    String? subtitle,
    required BotChannelSnapshot snapshot,
    Key? pillKey,
    required VoidCallback onTap,
  }) {
    final ready = snapshot.status == ContractBot.statusConnected;
    return SettingsRow(
      key: key,
      leading: leading,
      title: title,
      subtitle: subtitle,
      trailing: SettingsPill(
        snapshot.statusLabel,
        filled: ready,
        key: pillKey,
      ),
      onTap: onTap,
    );
  }

  /// 读取飞书配置并打开飞书绑定与设置抽屉。
  Future<void> _openFeishuSheet() async {
    final secret = await _svc.readFeishuSecret();
    final admins = await _svc.readFeishuAdminsRaw();
    if (!mounted) return;
    final saved = await showHSheet<bool>(
      context,
      title: '飞书',
      maxHeightFactor: 0.88,
      builder: (_) => _FeishuSheetBody(
        service: _svc,
        initialSecret: secret,
        initialAdmins: admins,
      ),
    );
    if (saved == true && mounted) {
      showHToast(context, '已绑定并保存飞书配置', kind: HToastKind.success);
    }
  }

  /// 读取 QQ 官方配置并打开设置抽屉。
  Future<void> _openQqOfficialSheet() async {
    final secret = await _svc.readQqOfficialSecret();
    final admins = await _svc.readQqOfficialAdminsRaw();
    if (!mounted) return;
    final saved = await showHSheet<bool>(
      context,
      title: 'QQ 官方机器人',
      maxHeightFactor: 0.85,
      builder: (_) => _QqOfficialSheetBody(
        service: _svc,
        initialSecret: secret,
        initialAdmins: admins,
      ),
    );
    if (saved == true && mounted) {
      showHToast(context, '已保存 QQ 官方配置', kind: HToastKind.success);
    }
  }

  /// 读取微信 ClawBot 配置并打开绑定与设置抽屉。
  Future<void> _openWechatClawSheet() async {
    final token = await _svc.readWechatClawToken();
    final admins = await _svc.readWechatClawAdminsRaw();
    if (!mounted) return;
    final saved = await showHSheet<bool>(
      context,
      title: '微信 ClawBot',
      maxHeightFactor: 0.88,
      builder: (_) => _WechatClawSheetBody(
        service: _svc,
        initialToken: token,
        initialAdmins: admins,
      ),
    );
    if (saved == true && mounted) {
      showHToast(context, '已绑定并保存微信 ClawBot', kind: HToastKind.success);
    }
  }

  /// 根据微信主动关怀配置生成心跳周期与勿扰时段副标题。
  String? _careSubtitle(WechatCareConfig cfg) {
    if (!cfg.enabled) return null;
    final iv = cfg.intervalMinutes >= 60
        ? '${cfg.intervalMinutes ~/ 60} 小时'
        : '${cfg.intervalMinutes} 分钟';
    if (cfg.quietStartHour == cfg.quietEndHour) {
      return '每 $iv';
    }
    final qs = cfg.quietStartHour.toString().padLeft(2, '0');
    final qe = cfg.quietEndHour.toString().padLeft(2, '0');
    return '每 $iv · $qs:00–$qe:00 勿扰';
  }

  /// 打开微信主动关怀配置抽屉并在保存后提示。
  Future<void> _openWechatCareSheet() async {
    if (!mounted) return;
    final saved = await showHSheet<bool>(
      context,
      title: '微信主动关怀',
      maxHeightFactor: 0.85,
      builder: (_) => _WechatCareSheetBody(service: _svc),
    );
    if (saved == true && mounted) {
      showHToast(context, '已保存主动关怀配置', kind: HToastKind.success);
    }
  }

  /// 读取 OneBot 配置并打开设置抽屉。
  Future<void> _openOneBotSheet() async {
    final token = await _svc.readOneBotToken();
    final selfId = await _svc.readOneBotSelfId();
    final admins = await _svc.readOneBotAdminsRaw();
    if (!mounted) return;
    final saved = await showHSheet<bool>(
      context,
      title: 'QQ（OneBot 11）',
      maxHeightFactor: 0.88,
      builder: (_) => _OneBotSheetBody(
        service: _svc,
        initialToken: token,
        initialSelfId: selfId,
        initialAdmins: admins,
      ),
    );
    if (saved == true && mounted) {
      showHToast(context, '已保存 OneBot 配置', kind: HToastKind.success);
    }
  }
}

// ============================================================================
// 5. 微信主动关怀（心跳推送）配置表单
// ============================================================================

class _WechatCareSheetBody extends StatefulWidget {
  const _WechatCareSheetBody({required this.service});

  final BotService service;

  /// 创建微信主动关怀表单状态对象。
  @override
  State<_WechatCareSheetBody> createState() => _WechatCareSheetBodyState();
}

class _WechatCareSheetBodyState extends State<_WechatCareSheetBody> {
  static const List<int> _intervals = <int>[30, 60, 120, 240];

  late bool _enabled;
  late int _intervalMinutes;
  late bool _quietNight;
  late final TextEditingController _customCtrl;
  bool _sending = false;

  /// 初始化微信主动关怀表单控件与默认配置。
  @override
  void initState() {
    super.initState();
    final cfg = widget.service.wechatCareConfig;
    _enabled = cfg.enabled;
    _intervalMinutes =
        _intervals.contains(cfg.intervalMinutes) ? cfg.intervalMinutes : 120;
    _quietNight = cfg.quietStartHour != cfg.quietEndHour;
    _customCtrl = TextEditingController(text: cfg.customMessage);
  }

  /// 释放自定义关怀提示文本控制器。
  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  /// 将心跳间隔分钟数格式化为分段控件显示标签。
  String _intervalLabel(int minutes) => switch (minutes) {
        30 => '30分',
        60 => '1小时',
        120 => '2小时',
        _ => '4小时',
      };

  /// 构建微信主动关怀开关、间隔、勿扰及保存操作表单。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _sheetSwitchTile(
          context,
          '开启心跳主动关怀',
          _enabled,
          (v) => setState(() => _enabled = v),
        ),
        const SizedBox(height: HSpace.md),
        Text(
          '心跳间隔',
          style: TextStyle(
            fontSize: kBodySize,
            fontWeight: FontWeight.w500,
            color: h.textDim,
          ),
        ),
        const SizedBox(height: HSpace.sm),
        HSegmentedControl<int>(
          key: const Key('wechat-care-interval-seg'),
          value: _intervalMinutes,
          options: _intervals,
          labelOf: _intervalLabel,
          onChanged: (v) => setState(() => _intervalMinutes = v),
        ),
        const SizedBox(height: HSpace.md),
        _sheetSwitchTile(
          context,
          '夜间勿扰（23:00–08:00）',
          _quietNight,
          (v) => setState(() => _quietNight = v),
        ),
        const SizedBox(height: HSpace.md),
        HTextField(
          key: const Key('wechat-care-custom-msg'),
          controller: _customCtrl,
          label: '关怀偏好提示（留空由智能体自动结合记忆与任务生成）',
          hint: '例如：多提醒天气变化、喝水和下班休息',
        ),
        const SizedBox(height: HSpace.lg),
        HButtonRow(
          children: [
            HButton(
              key: const Key('wechat-care-send-now'),
              label: '立即发送',
              variant: HButtonVariant.secondary,
              busy: _sending,
              onPressed: _sending
                  ? null
                  : () async {
                      setState(() => _sending = true);
                      await widget.service.saveWechatCareConfig(
                        WechatCareConfig(
                          enabled: _enabled,
                          intervalMinutes: _intervalMinutes,
                          quietStartHour: _quietNight ? 23 : 0,
                          quietEndHour: _quietNight ? 8 : 0,
                          customMessage: _customCtrl.text,
                        ),
                      );
                      final r = await widget.service.sendWechatCareNow();
                      if (!context.mounted) return;
                      setState(() => _sending = false);
                      showHToast(
                        context,
                        r.message,
                        kind: r.ok ? HToastKind.success : HToastKind.error,
                      );
                    },
            ),
            HButton(
              key: const Key('wechat-care-save'),
              label: '保存',
              variant: HButtonVariant.primary,
              onPressed: () async {
                await widget.service.saveWechatCareConfig(
                  WechatCareConfig(
                    enabled: _enabled,
                    intervalMinutes: _intervalMinutes,
                    quietStartHour: _quietNight ? 23 : 0,
                    quietEndHour: _quietNight ? 8 : 0,
                    customMessage: _customCtrl.text,
                  ),
                );
                if (context.mounted) Navigator.of(context).pop(true);
              },
            ),
          ],
        ),
      ],
    );
  }
}

// ============================================================================
// 共享组件：开关行 + 真实可扫描二维码卡片
// ============================================================================

/// 构建抽屉内带边框和标签的统一开关行组件。
Widget _sheetSwitchTile(
  BuildContext context,
  String label,
  bool value,
  ValueChanged<bool> onChanged,
) {
  final h = Hue.of(context);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: h.bg,
      borderRadius: BorderRadius.circular(HRadius.md),
      border: Border.all(color: h.border),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w500,
              color: h.text,
            ),
          ),
        ),
        HSwitch(value: value, onChanged: onChanged),
      ],
    ),
  );
}

/// 真实可扫描二维码卡片（高对比纯白底 + 静默区 + 实时状态 + 刷新/直接打开）。
class _QrBindCard extends StatelessWidget {
  const _QrBindCard({
    super.key,
    required this.loading,
    required this.qrData,
    required this.statusText,
    required this.openAppLabel,
    required this.onRefresh,
  });

  final bool loading;
  final String? qrData;
  final String? statusText;
  final String openAppLabel;
  final VoidCallback onRefresh;

  /// 构建带二维码展示、状态提示与刷新按钮的绑定卡片。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Container(
      padding: const EdgeInsets.all(HSpace.lg),
      decoration: BoxDecoration(
        color: h.bg,
        borderRadius: BorderRadius.circular(HRadius.lg),
        border: Border.all(color: h.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 224,
            height: 224,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(HRadius.md),
            ),
            child: loading
                ? const CupertinoActivityIndicator(
                    radius: 14, color: Color(0xFF161616))
                : (qrData != null && qrData!.isNotEmpty)
                    ? QrImageView(
                        data: qrData!,
                        version: QrVersions.auto,
                        size: 196,
                        backgroundColor: Colors.white,
                        eyeStyle: const QrEyeStyle(
                          eyeShape: QrEyeShape.square,
                          color: Color(0xFF161616),
                        ),
                        dataModuleStyle: const QrDataModuleStyle(
                          dataModuleShape: QrDataModuleShape.square,
                          color: Color(0xFF161616),
                        ),
                      )
                    : Icon(AppIcons.warning, size: 32, color: h.textFaint),
          ),
          if (statusText != null && statusText!.isNotEmpty) ...[
            const SizedBox(height: HSpace.md),
            Text(
              statusText!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: kBodySize, color: h.textDim),
            ),
          ],
          const SizedBox(height: HSpace.md),
          HButtonRow(
            children: [
              HButton(
                label: '刷新二维码',
                variant: HButtonVariant.secondary,
                compact: true,
                onPressed: loading ? null : onRefresh,
              ),
              HButton(
                label: openAppLabel,
                variant: HButtonVariant.primary,
                compact: true,
                onPressed: (qrData == null || qrData!.isEmpty)
                    ? null
                    : () async {
                        final uri = Uri.tryParse(qrData!);
                        if (uri != null) {
                          final launched = await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                          if (!launched && context.mounted) {
                            await Clipboard.setData(
                                ClipboardData(text: qrData!));
                            if (context.mounted) {
                              showHToast(context, '已复制授权链接');
                            }
                          }
                        }
                      },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _BindMode { qr, manual }

// ============================================================================
// 1. 飞书配置表单（扫码直接绑定 / 手动配置）
// ============================================================================

class _FeishuSheetBody extends StatefulWidget {
  const _FeishuSheetBody({
    required this.service,
    required this.initialSecret,
    required this.initialAdmins,
  });

  final BotService service;
  final String initialSecret;
  final String initialAdmins;

  /// 创建飞书配置表单状态对象。
  @override
  State<_FeishuSheetBody> createState() => _FeishuSheetBodyState();
}

class _FeishuSheetBodyState extends State<_FeishuSheetBody> {
  late final TextEditingController _appIdCtrl;
  late final TextEditingController _secretCtrl;
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _adminsCtrl;
  late bool _enabled;
  late _BindMode _mode;
  bool _testing = false;
  bool _qrLoading = false;
  FeishuQrSession? _qrSession;
  String? _qrStatus;
  Timer? _pollTimer;

  /// 初始化飞书表单控制器并在未配置时自动发起扫码绑定。
  @override
  void initState() {
    super.initState();
    final cfg = widget.service.feishuConfig;
    _appIdCtrl = TextEditingController(text: cfg.appId);
    _secretCtrl = TextEditingController(text: widget.initialSecret);
    _baseUrlCtrl = TextEditingController(text: cfg.baseUrl);
    _adminsCtrl = TextEditingController(text: widget.initialAdmins);
    _enabled = cfg.enabled;
    final configured =
        cfg.appId.trim().isNotEmpty && widget.initialSecret.trim().isNotEmpty;
    _mode = configured ? _BindMode.manual : _BindMode.qr;
    if (_mode == _BindMode.qr) {
      unawaited(_startQrBind());
    }
  }

  /// 取消轮询定时器并释放飞书表单控制器。
  @override
  void dispose() {
    _pollTimer?.cancel();
    _appIdCtrl.dispose();
    _secretCtrl.dispose();
    _baseUrlCtrl.dispose();
    _adminsCtrl.dispose();
    super.dispose();
  }

  /// 请求飞书授权二维码并定时轮询扫码确认状态。
  Future<void> _startQrBind() async {
    _pollTimer?.cancel();
    setState(() {
      _qrLoading = true;
      _qrStatus = '正在生成飞书二维码…';
    });
    try {
      final session =
          await widget.service.requestFeishuQr(baseUrl: _baseUrlCtrl.text);
      if (!mounted) return;
      setState(() {
        _qrLoading = false;
        _qrSession = session;
        _qrStatus = '使用飞书扫描二维码确认绑定';
      });
      _pollTimer = Timer.periodic(
        Duration(seconds: session.intervalSec),
        (t) async {
          final res = await widget.service.pollFeishuQr(
            session.deviceCode,
            baseUrl: _baseUrlCtrl.text,
          );
          if (!mounted) {
            t.cancel();
            return;
          }
          if (res.isConfirmed) {
            t.cancel();
            _appIdCtrl.text = res.appId!;
            _secretCtrl.text = res.appSecret!;
            if (res.openId != null &&
                res.openId!.trim().isNotEmpty &&
                _adminsCtrl.text.trim().isEmpty) {
              _adminsCtrl.text = res.openId!.trim();
            }
            setState(() {
              _enabled = true;
              _qrStatus = '绑定成功，正在连接…';
            });
            await widget.service.saveFeishu(
              appId: _appIdCtrl.text,
              appSecret: _secretCtrl.text,
              baseUrl: _baseUrlCtrl.text,
              adminsRaw: _adminsCtrl.text,
              enabled: true,
            );
            if (mounted) Navigator.of(context).pop(true);
          } else if (res.status == 'expired') {
            t.cancel();
            setState(() => _qrStatus = '二维码已过期，请刷新');
          } else if (res.status == 'denied') {
            t.cancel();
            setState(() => _qrStatus = '已取消授权');
          }
        },
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _qrLoading = false;
        _qrStatus = '$e';
      });
    }
  }

  /// 构建飞书扫码绑定与手动配置切换表单。
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        HSegmentedControl<_BindMode>(
          key: const Key('feishu-mode-seg'),
          value: _mode,
          options: _BindMode.values,
          labelOf: (m) => m == _BindMode.qr ? '扫码绑定' : '手动配置',
          onChanged: (m) {
            setState(() => _mode = m);
            if (m == _BindMode.qr && _qrSession == null && !_qrLoading) {
              unawaited(_startQrBind());
            } else if (m == _BindMode.manual) {
              _pollTimer?.cancel();
            }
          },
        ),
        const SizedBox(height: HSpace.md),
        if (_mode == _BindMode.qr)
          _QrBindCard(
            key: const Key('feishu-qr-card'),
            loading: _qrLoading,
            qrData: _qrSession?.verificationUri,
            statusText: _qrStatus,
            openAppLabel: '打开飞书',
            onRefresh: () => unawaited(_startQrBind()),
          )
        else ...[
          _sheetSwitchTile(
              context, '启用飞书通道', _enabled, (v) => setState(() => _enabled = v)),
          const SizedBox(height: HSpace.md),
          HTextField(
            key: const Key('feishu-app-id'),
            controller: _appIdCtrl,
            label: 'App ID',
            hint: 'cli_xxxxxxxxxx',
          ),
          const SizedBox(height: HSpace.md),
          HTextField(
            key: const Key('feishu-app-secret'),
            controller: _secretCtrl,
            label: 'App Secret',
            hint: '飞书开放平台应用密钥',
            obscureText: true,
          ),
          const SizedBox(height: HSpace.md),
          HTextField(
            key: const Key('feishu-base-url'),
            controller: _baseUrlCtrl,
            label: '接口地址',
            hint: ContractBot.feishuDefaultBaseUrl,
          ),
          const SizedBox(height: HSpace.md),
          HTextField(
            key: const Key('feishu-admins'),
            controller: _adminsCtrl,
            label: '允许的用户 open_id（留空不限）',
            hint: 'ou_xxx，多个用逗号分隔',
          ),
          const SizedBox(height: HSpace.lg),
          HButtonRow(
            children: [
              HButton(
                key: const Key('feishu-test'),
                label: '测试连接',
                variant: HButtonVariant.secondary,
                busy: _testing,
                onPressed: _testing
                    ? null
                    : () async {
                        setState(() => _testing = true);
                        final r = await widget.service.testFeishu(
                          appId: _appIdCtrl.text,
                          appSecret: _secretCtrl.text,
                          baseUrl: _baseUrlCtrl.text,
                        );
                        if (!context.mounted) return;
                        setState(() => _testing = false);
                        showHToast(
                          context,
                          r.message,
                          kind: r.ok ? HToastKind.success : HToastKind.error,
                        );
                      },
              ),
              HButton(
                key: const Key('feishu-save'),
                label: '保存',
                variant: HButtonVariant.primary,
                onPressed: () async {
                  await widget.service.saveFeishu(
                    appId: _appIdCtrl.text,
                    appSecret: _secretCtrl.text,
                    baseUrl: _baseUrlCtrl.text,
                    adminsRaw: _adminsCtrl.text,
                    enabled: _enabled,
                  );
                  if (context.mounted) Navigator.of(context).pop(true);
                },
              ),
            ],
          ),
        ],
      ],
    );
  }
}

// ============================================================================
// 2. QQ 官方机器人配置表单
// ============================================================================

class _QqOfficialSheetBody extends StatefulWidget {
  const _QqOfficialSheetBody({
    required this.service,
    required this.initialSecret,
    required this.initialAdmins,
  });

  final BotService service;
  final String initialSecret;
  final String initialAdmins;

  /// 创建 QQ 官方机器人配置表单状态对象。
  @override
  State<_QqOfficialSheetBody> createState() => _QqOfficialSheetBodyState();
}

class _QqOfficialSheetBodyState extends State<_QqOfficialSheetBody> {
  late final TextEditingController _appIdCtrl;
  late final TextEditingController _secretCtrl;
  late final TextEditingController _adminsCtrl;
  late bool _sandbox;
  late bool _enabled;
  bool _testing = false;

  /// 初始化 QQ 官方机器人表单输入框与开关状态。
  @override
  void initState() {
    super.initState();
    final cfg = widget.service.qqOfficialConfig;
    _appIdCtrl = TextEditingController(text: cfg.appId);
    _secretCtrl = TextEditingController(text: widget.initialSecret);
    _adminsCtrl = TextEditingController(text: widget.initialAdmins);
    _sandbox = cfg.sandbox;
    _enabled = cfg.enabled;
  }

  /// 释放 QQ 官方机器人表单文本控制器。
  @override
  void dispose() {
    _appIdCtrl.dispose();
    _secretCtrl.dispose();
    _adminsCtrl.dispose();
    super.dispose();
  }

  /// 构建 QQ 官方机器人参数输入、连接测试与保存表单。
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _sheetSwitchTile(
            context, '启用 QQ 官方通道', _enabled, (v) => setState(() => _enabled = v)),
        const SizedBox(height: HSpace.sm),
        _sheetSwitchTile(
            context, '沙箱环境', _sandbox, (v) => setState(() => _sandbox = v)),
        const SizedBox(height: HSpace.md),
        HTextField(
          key: const Key('qq-official-app-id'),
          controller: _appIdCtrl,
          label: 'AppID',
          hint: 'QQ 开放平台机器人 AppID',
        ),
        const SizedBox(height: HSpace.md),
        HTextField(
          key: const Key('qq-official-secret'),
          controller: _secretCtrl,
          label: 'ClientSecret',
          hint: 'QQ 开放平台机器人密钥',
          obscureText: true,
        ),
        const SizedBox(height: HSpace.md),
        HTextField(
          key: const Key('qq-official-admins'),
          controller: _adminsCtrl,
          label: '允许的用户 openid（留空不限）',
          hint: '多个用逗号分隔',
        ),
        const SizedBox(height: HSpace.md),
        HButton(
          label: '前往 QQ 开放平台扫码创建机器人',
          variant: HButtonVariant.outlined,
          compact: true,
          expand: true,
          onPressed: () async {
            await launchUrl(
              Uri.parse('https://q.qq.com/'),
              mode: LaunchMode.externalApplication,
            );
          },
        ),
        const SizedBox(height: HSpace.md),
        HButtonRow(
          children: [
            HButton(
              key: const Key('qq-official-test'),
              label: '测试连接',
              variant: HButtonVariant.secondary,
              busy: _testing,
              onPressed: _testing
                  ? null
                  : () async {
                      setState(() => _testing = true);
                      final r = await widget.service.testQqOfficial(
                        appId: _appIdCtrl.text,
                        clientSecret: _secretCtrl.text,
                        sandbox: _sandbox,
                      );
                      if (!context.mounted) return;
                      setState(() => _testing = false);
                      showHToast(
                        context,
                        r.message,
                        kind: r.ok ? HToastKind.success : HToastKind.error,
                      );
                    },
            ),
            HButton(
              key: const Key('qq-official-save'),
              label: '保存',
              variant: HButtonVariant.primary,
              onPressed: () async {
                await widget.service.saveQqOfficial(
                  appId: _appIdCtrl.text,
                  clientSecret: _secretCtrl.text,
                  sandbox: _sandbox,
                  adminsRaw: _adminsCtrl.text,
                  enabled: _enabled,
                );
                if (context.mounted) Navigator.of(context).pop(true);
              },
            ),
          ],
        ),
      ],
    );
  }
}

// ============================================================================
// 3. 微信 ClawBot（iLink）配置表单（扫码直接绑定 / 手动配置）
// ============================================================================

class _WechatClawSheetBody extends StatefulWidget {
  const _WechatClawSheetBody({
    required this.service,
    required this.initialToken,
    required this.initialAdmins,
  });

  final BotService service;
  final String initialToken;
  final String initialAdmins;

  /// 创建微信 ClawBot 配置表单状态对象。
  @override
  State<_WechatClawSheetBody> createState() => _WechatClawSheetBodyState();
}

class _WechatClawSheetBodyState extends State<_WechatClawSheetBody> {
  late final TextEditingController _tokenCtrl;
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _adminsCtrl;
  late bool _enabled;
  late _BindMode _mode;
  bool _testing = false;
  bool _qrLoading = false;
  WechatQrSession? _qrSession;
  String? _qrStatus;
  Timer? _pollTimer;

  /// 初始化微信 ClawBot 表单控制器并在未绑定时发起扫码登录。
  @override
  void initState() {
    super.initState();
    final cfg = widget.service.wechatClawConfig;
    _tokenCtrl = TextEditingController(text: widget.initialToken);
    _baseUrlCtrl = TextEditingController(text: cfg.baseUrl);
    _adminsCtrl = TextEditingController(text: widget.initialAdmins);
    _enabled = cfg.enabled;
    _mode = widget.initialToken.trim().isNotEmpty
        ? _BindMode.manual
        : _BindMode.qr;
    if (_mode == _BindMode.qr) {
      unawaited(_startQrLogin());
    }
  }

  /// 取消微信扫码轮询并释放表单控制器。
  @override
  void dispose() {
    _pollTimer?.cancel();
    _tokenCtrl.dispose();
    _baseUrlCtrl.dispose();
    _adminsCtrl.dispose();
    super.dispose();
  }

  /// 获取微信登录二维码并持续轮询扫码与确认结果。
  Future<void> _startQrLogin() async {
    _pollTimer?.cancel();
    setState(() {
      _qrLoading = true;
      _qrStatus = '正在生成微信二维码…';
    });
    try {
      final session =
          await widget.service.requestWechatQr(baseUrl: _baseUrlCtrl.text);
      if (!mounted) return;
      setState(() {
        _qrLoading = false;
        _qrSession = session;
        _qrStatus = '使用微信扫描二维码确认绑定';
      });
      _pollTimer = Timer.periodic(const Duration(seconds: 2), (t) async {
        final res = await widget.service.pollWechatQr(
          session.qrcode,
          baseUrl: _baseUrlCtrl.text,
        );
        if (!mounted) {
          t.cancel();
          return;
        }
        if (res.isConfirmed) {
          t.cancel();
          _tokenCtrl.text = res.botToken!;
          if (res.baseUrl != null && res.baseUrl!.trim().isNotEmpty) {
            _baseUrlCtrl.text = res.baseUrl!.trim();
          }
          setState(() {
            _enabled = true;
            _qrStatus = '绑定成功，正在连接…';
          });
          await widget.service.saveWechatClaw(
            botToken: _tokenCtrl.text,
            baseUrl: _baseUrlCtrl.text,
            adminsRaw: _adminsCtrl.text,
            enabled: true,
          );
          if (mounted) Navigator.of(context).pop(true);
        } else if (res.status == 'scaned') {
          setState(() => _qrStatus = '已扫码，请在微信点确认');
        } else if (res.status == 'expired') {
          t.cancel();
          setState(() => _qrStatus = '二维码已过期，请刷新');
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _qrLoading = false;
        _qrStatus = '$e';
      });
    }
  }

  /// 构建微信 ClawBot 扫码绑定与手动配置切换表单。
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        HSegmentedControl<_BindMode>(
          key: const Key('wechat-claw-mode-seg'),
          value: _mode,
          options: _BindMode.values,
          labelOf: (m) => m == _BindMode.qr ? '扫码绑定' : '手动配置',
          onChanged: (m) {
            setState(() => _mode = m);
            if (m == _BindMode.qr && _qrSession == null && !_qrLoading) {
              unawaited(_startQrLogin());
            } else if (m == _BindMode.manual) {
              _pollTimer?.cancel();
            }
          },
        ),
        const SizedBox(height: HSpace.md),
        if (_mode == _BindMode.qr)
          _QrBindCard(
            key: const Key('wechat-claw-qr-card'),
            loading: _qrLoading,
            qrData: _qrSession?.qrContent,
            statusText: _qrStatus,
            openAppLabel: '打开微信',
            onRefresh: () => unawaited(_startQrLogin()),
          )
        else ...[
          _sheetSwitchTile(
              context, '启用微信 ClawBot', _enabled, (v) => setState(() => _enabled = v)),
          const SizedBox(height: HSpace.md),
          HTextField(
            key: const Key('wechat-claw-token'),
            controller: _tokenCtrl,
            label: 'Bot Token',
            hint: 'ilink_bot_token',
            obscureText: true,
          ),
          const SizedBox(height: HSpace.md),
          HTextField(
            key: const Key('wechat-claw-base-url'),
            controller: _baseUrlCtrl,
            label: 'iLink 地址',
            hint: ContractBot.wechatClawDefaultBaseUrl,
          ),
          const SizedBox(height: HSpace.md),
          HTextField(
            key: const Key('wechat-claw-admins'),
            controller: _adminsCtrl,
            label: '允许的微信用户 ID（留空不限）',
            hint: '多个用逗号分隔',
          ),
          const SizedBox(height: HSpace.lg),
          HButtonRow(
            children: [
              HButton(
                key: const Key('wechat-claw-test'),
                label: '测试连接',
                variant: HButtonVariant.secondary,
                busy: _testing,
                onPressed: _testing
                    ? null
                    : () async {
                        setState(() => _testing = true);
                        final r = await widget.service.testWechatClaw(
                          botToken: _tokenCtrl.text,
                          baseUrl: _baseUrlCtrl.text,
                        );
                        if (!context.mounted) return;
                        setState(() => _testing = false);
                        showHToast(
                          context,
                          r.message,
                          kind: r.ok ? HToastKind.success : HToastKind.error,
                        );
                      },
              ),
              HButton(
                key: const Key('wechat-claw-save'),
                label: '保存',
                variant: HButtonVariant.primary,
                onPressed: () async {
                  _pollTimer?.cancel();
                  await widget.service.saveWechatClaw(
                    botToken: _tokenCtrl.text,
                    baseUrl: _baseUrlCtrl.text,
                    adminsRaw: _adminsCtrl.text,
                    enabled: _enabled,
                  );
                  if (context.mounted) Navigator.of(context).pop(true);
                },
              ),
            ],
          ),
        ],
      ],
    );
  }
}

// ============================================================================
// 4. QQ（OneBot 11）配置表单
// ============================================================================

class _OneBotSheetBody extends StatefulWidget {
  const _OneBotSheetBody({
    required this.service,
    required this.initialToken,
    required this.initialSelfId,
    required this.initialAdmins,
  });

  final BotService service;
  final String initialToken;
  final String initialSelfId;
  final String initialAdmins;

  /// 创建 OneBot 配置表单状态对象。
  @override
  State<_OneBotSheetBody> createState() => _OneBotSheetBodyState();
}

class _OneBotSheetBodyState extends State<_OneBotSheetBody> {
  late final TextEditingController _hostCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _tokenCtrl;
  late final TextEditingController _selfIdCtrl;
  late final TextEditingController _adminsCtrl;
  late bool _enabled;

  /// 初始化 OneBot 服务器、鉴权及白名单控制器。
  @override
  void initState() {
    super.initState();
    final cfg = widget.service.oneBotConfig;
    _hostCtrl = TextEditingController(text: cfg.host);
    _portCtrl = TextEditingController(text: '${cfg.port}');
    _tokenCtrl = TextEditingController(text: widget.initialToken);
    _selfIdCtrl = TextEditingController(text: widget.initialSelfId);
    _adminsCtrl = TextEditingController(text: widget.initialAdmins);
    _enabled = cfg.enabled;
  }

  /// 释放 OneBot 表单文本控制器。
  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _tokenCtrl.dispose();
    _selfIdCtrl.dispose();
    _adminsCtrl.dispose();
    super.dispose();
  }

  /// 构建 OneBot 11 连接参数配置与保存表单。
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _sheetSwitchTile(
            context, '启用 OneBot 11', _enabled, (v) => setState(() => _enabled = v)),
        const SizedBox(height: HSpace.md),
        HTextField(
          key: const Key('onebot-host'),
          controller: _hostCtrl,
          label: '主机地址',
          hint: '192.168.1.10',
        ),
        const SizedBox(height: HSpace.md),
        HTextField(
          key: const Key('onebot-port'),
          controller: _portCtrl,
          label: '端口',
          hint: '3001',
          keyboardType: TextInputType.number,
        ),
        const SizedBox(height: HSpace.md),
        HTextField(
          key: const Key('onebot-token'),
          controller: _tokenCtrl,
          label: 'Access Token',
          hint: '必填（Bearer 鉴权）',
          obscureText: true,
        ),
        const SizedBox(height: HSpace.md),
        HTextField(
          key: const Key('onebot-self-id'),
          controller: _selfIdCtrl,
          label: '机器人 QQ 号',
          hint: '用于群聊 @ 识别',
          keyboardType: TextInputType.number,
        ),
        const SizedBox(height: HSpace.md),
        HTextField(
          key: const Key('onebot-admins'),
          controller: _adminsCtrl,
          label: '管理员 QQ 白名单',
          hint: '必填，多个用逗号分隔',
        ),
        const SizedBox(height: HSpace.lg),
        HButtonRow(
          children: [
            HButton(
              label: '取消',
              variant: HButtonVariant.secondary,
              onPressed: () => Navigator.of(context).pop(false),
            ),
            HButton(
              key: const Key('onebot-save'),
              label: '保存',
              variant: HButtonVariant.primary,
              onPressed: () async {
                await widget.service.saveQqOneBot(
                  host: _hostCtrl.text,
                  port: int.tryParse(_portCtrl.text.trim()) ?? 3001,
                  accessToken: _tokenCtrl.text,
                  selfId: _selfIdCtrl.text,
                  adminsRaw: _adminsCtrl.text,
                  enabled: _enabled,
                );
                if (context.mounted) Navigator.of(context).pop(true);
              },
            ),
          ],
        ),
      ],
    );
  }
}
