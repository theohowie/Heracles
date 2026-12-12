import 'dart:async';

import 'package:flutter/material.dart';

import '../services/voice_cloud_asr.dart';
import '../services/voice_service.dart';
import '../theme/adaptive_layout.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/pressable.dart';
import '../widgets/bw_approval.dart';
import '../widgets/h_text_field.dart';

import 'package:heracles/i18n/l10n.dart';

/// 语音识别说明（T1-2：从页面底部搬进 AppBar「?」抽屉，**文案保持原文三段**）。
///
/// 之前三段长文常驻页面底部 → 页面被说明淹没、且每次进来都占一大块；
/// 收进「?」抽屉后页面只留状态与操作，需要解释时再展开。
const kVoiceHelpP1 =
    '流式识别（内置）：14M 中文 streaming zipformer 已随 App 打包，'
    '约 24 MB，无需下载；点麦克风说话时会边说边出字，全程本机离线。';

const kVoiceHelpP2 =
    '整段识别（可选）：SenseVoiceSmall（阿里 FunASR）多语言模型，'
    '量化版约 231 MB，经 ModelScope 官方仓库下载，适合长句高精度转写。';

const kVoiceHelpP3 =
    '两套模型都存放在 App 私有目录，卸载 App 会一并删除；「卸载语音输入」'
    '会删掉两套模型并停用语音输入，可用「重新安装」重新解压内置模型。'
    '录音不上传。麦克风权限在「设置 → 设备权限」里统一开启。';

/// **语音识别设置页**（2026-10-29 用户定；2026-10-31 T0-1 重做）。
///
/// 语音有两套**互相独立**的模型，各有各的状态：
///
/// 1. **流式识别（内置 · 约 24 MB）** —— 14M 中文 streaming zipformer 随 App
///    打包，首次点麦克风时自动解压，边说边出字；开箱即用、不需要下载。
/// 2. **整段识别 SenseVoice（可选 · 231 MB）** —— 阿里 FunASR 多语言模型，
///    经 ModelScope 官方仓库下载，适合长句高精度转写（流式不可用时的回退）。
///
/// 页顶总状态只回答"语音输入能不能用"：**流式内置就绪就算可用**，绝不因为
/// SenseVoice 没下载就把整体判成"未下载/需重下"（那样会让用户以为要下
/// 231 MB 才能用语音）。卸载/重装是真操作：`deleteAllVoiceModels()` 删三个
/// 模型目录并落盘卸载标记，`installVoiceModels()` 清标记并重新解压内置模型。
///
/// 麦克风**权限不在这页管**（2026-10-29 用户定）：权限统一在
/// 设置 → 设备权限页申请，一处就够，这页不放第二份。
class VoiceSettingsScreen extends StatefulWidget {
  const VoiceSettingsScreen({super.key});

  /// 创建语音识别设置页状态对象。
  @override
  State<VoiceSettingsScreen> createState() => _VoiceSettingsScreenState();
}

class _VoiceSettingsScreenState extends State<VoiceSettingsScreen> {
  final _voice = VoiceModelController.shared();

  /// 最近一次卸载/安装/重试的结果（人话）—— 结果如实写在页面上，
  /// 不用 toast 一闪而过（卸载释放了多少、哪项失败，用户要能回看）。
  String? _actionNote;

  /// 动作进行中：防止重复点（解压/删除都要几秒）。
  bool _busy = false;

  VoiceAsrProviderConfig _asr = const VoiceAsrProviderConfig();
  final _qwenKeyCtrl = TextEditingController();
  final _qwenModelCtrl = TextEditingController();
  final _qwenEpCtrl = TextEditingController();
  final _doubaoAppIdCtrl = TextEditingController();
  final _doubaoTokenCtrl = TextEditingController();
  final _doubaoResCtrl = TextEditingController();
  final _doubaoEpCtrl = TextEditingController();

  /// 初始化状态并加载本地语音模型与云端 ASR 配置。
  @override
  void initState() {
    super.initState();
    unawaited(_voice.load());
    unawaited(_loadAsrProvider());
  }

  /// 释放所有云端 ASR 表单文本控制器。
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

  /// 加载已保存的云端 ASR 服务商配置并填充表单控制器。
  Future<void> _loadAsrProvider() async {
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

  /// 切换并持久化当前选中的语音识别服务商类型。
  Future<void> _selectAsrKind(VoiceAsrProviderKind kind) async {
    final next = _asr.copyWith(kind: kind);
    await VoiceAsrProviderStore.save(next);
    if (!mounted) return;
    setState(() => _asr = next);
  }

  /// 校验、持久化云端 ASR 凭据与端点配置并提示保存结果。
  Future<void> _saveCloudAsr() async {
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
      _actionNote = '${next.kind.label}配置已保存';
    });
    showIosToast(context, '已保存');
  }

  /// 已卸载（用户主动卸载或语音总开关被关）—— 之后绝不自动解压。
  bool get _uninstalled => _voice.voiceUninstalled || !_voice.voiceEnabled;

  /// 流式是否可用（内置已解压，或老用户下过双语模型）。
  bool get _streamingReady => !_uninstalled && _voice.streamingInstalled;

  /// 构建语音识别设置页，包含总状态、服务商选择与模型管理卡片。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text(tr('语音识别')),
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 21),
          onPressed: () => AdaptiveLayout.adaptivePop(context),
        ),
        // T1-2：说明收进「?」上拉抽屉（页面不再堆三段长文）。
        actions: [
          IconButton(
            key: const Key('voice-help'),
            tooltip: tr('语音识别说明'),
            icon: const Icon(AppIcons.info, size: 21),
            onPressed: () => unawaited(_showHelpSheet()),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: _voice,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(
              HSpace.lg,
              HSpace.md,
              HSpace.lg,
              HSpace.xl,
            ),
            children: [
              _groupLabel(h, tr('语音输入')),
              _totalStatusRow(h),
              if (_actionNote != null) ...[
                const SizedBox(height: HSpace.sm),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    _actionNote!,
                    key: const Key('voice-action-note'),
                    style: TextStyle(
                        fontSize: kBodySize, color: h.textDim, height: 1.5),
                  ),
                ),
              ],
              const SizedBox(height: HSpace.lg),
              _groupLabel(h, tr('识别服务商')),
              _providerSection(h),
              const SizedBox(height: HSpace.lg),
              _groupLabel(h, tr('语音模型')),
              _streamingCard(h),
              const SizedBox(height: HSpace.md),
              _senseVoiceCard(h),
            ],
          );
        },
      ),
    );
  }

  /// 构建本地与云端语音识别服务商选择及配置表单区块。
  Widget _providerSection(Hue h) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BwOptionCard(
          key: const Key('asr-provider-local'),
          h: h,
          selected: _asr.kind == VoiceAsrProviderKind.local,
          title: tr('本地离线'),
          subtitle: tr('内置流式 + SenseVoice（音频不出设备）'),
          onTap: () => unawaited(_selectAsrKind(VoiceAsrProviderKind.local)),
        ),
        const SizedBox(height: HSpace.sm),
        BwOptionCard(
          key: const Key('asr-provider-qwen'),
          h: h,
          selected: _asr.kind == VoiceAsrProviderKind.qwen,
          title: tr('千问流式语音'),
          subtitle: tr('阿里云 DashScope 实时识别'),
          onTap: () => unawaited(_selectAsrKind(VoiceAsrProviderKind.qwen)),
        ),
        const SizedBox(height: HSpace.sm),
        BwOptionCard(
          key: const Key('asr-provider-doubao'),
          h: h,
          selected: _asr.kind == VoiceAsrProviderKind.doubao,
          title: tr('豆包流式语音'),
          subtitle: tr('火山引擎 BigModel 流式识别'),
          onTap: () => unawaited(_selectAsrKind(VoiceAsrProviderKind.doubao)),
        ),
        if (_asr.kind == VoiceAsrProviderKind.qwen) ...[
          const SizedBox(height: HSpace.md),
          HTextField(
            key: const Key('asr-qwen-key'),
            controller: _qwenKeyCtrl,
            label: 'DashScope API Key',
            hint: 'sk-...',
            obscureText: true,
          ),
          const SizedBox(height: HSpace.sm),
          HTextField(
            key: const Key('asr-qwen-model'),
            controller: _qwenModelCtrl,
            label: '模型',
            hint: kDefaultQwenAsrModel,
          ),
          const SizedBox(height: HSpace.sm),
          HTextField(
            key: const Key('asr-qwen-endpoint'),
            controller: _qwenEpCtrl,
            label: 'WebSocket 地址',
            hint: kDefaultQwenAsrEndpoint,
          ),
          const SizedBox(height: HSpace.md),
          Align(
            alignment: Alignment.centerRight,
            child: _pillButton(
              h,
              key: const Key('asr-save'),
              label: tr('保存配置'),
              filled: true,
              onTap: () => unawaited(_saveCloudAsr()),
            ),
          ),
        ],
        if (_asr.kind == VoiceAsrProviderKind.doubao) ...[
          const SizedBox(height: HSpace.md),
          HTextField(
            key: const Key('asr-doubao-appid'),
            controller: _doubaoAppIdCtrl,
            label: 'App ID',
            hint: '火山引擎 App ID',
          ),
          const SizedBox(height: HSpace.sm),
          HTextField(
            key: const Key('asr-doubao-token'),
            controller: _doubaoTokenCtrl,
            label: 'Access Token',
            hint: 'Access Key / Token',
            obscureText: true,
          ),
          const SizedBox(height: HSpace.sm),
          HTextField(
            key: const Key('asr-doubao-resource'),
            controller: _doubaoResCtrl,
            label: 'Resource ID',
            hint: kDefaultDoubaoAsrResourceId,
          ),
          const SizedBox(height: HSpace.sm),
          HTextField(
            key: const Key('asr-doubao-endpoint'),
            controller: _doubaoEpCtrl,
            label: 'WebSocket 地址',
            hint: kDefaultDoubaoAsrEndpoint,
          ),
          const SizedBox(height: HSpace.md),
          Align(
            alignment: Alignment.centerRight,
            child: _pillButton(
              h,
              key: const Key('asr-save'),
              label: tr('保存配置'),
              filled: true,
              onTap: () => unawaited(_saveCloudAsr()),
            ),
          ),
        ],
      ],
    );
  }

  // ---------------------------------------------------------------- 总状态

  /// 页顶总状态文案（只回答"语音输入能不能用、要不要下载"）。
  ///
  /// T1-2（2026-10-31 用户定）：三档固定口径 ——
  /// 「语音输入可用（无需下载）」/「语音输入不可用（已卸载）」/「语音输入需准备」。
  /// **内置流式随包**这个事实必须写在脸上：SenseVoice 是可选高精度模型，
  /// 它没下载不能把整体说成"未下载/需重下"。
  String get _totalStatusText {
    if (_asr.isCloud) {
      return _asr.isConfigured
          ? '语音输入可用（${_asr.kind.label}）'
          : '语音输入需配置 · 请填写${_asr.kind.label}凭据';
    }
    if (!_voice.loaded) return '检测中…';
    if (_uninstalled) return '语音输入不可用（已卸载）';
    if (_voice.bundledStreamingProgress != null) {
      return '语音输入需准备 · 正在准备内置模型…';
    }
    // 内置流式已就绪，或整段识别已就绪（下载过 SenseVoice 的用户）⇒ 都能直接用，
    // 无需再下载任何东西。
    if (_voice.streamingInstalled || (_voice.installed && _voice.engineReady)) {
      return '语音输入可用（无需下载）';
    }
    if (_voice.bundledStreamingError != null) {
      return '语音输入需准备 · 内置模型准备失败（可重试）';
    }
    return '语音输入需准备';
  }

  /// 构建页顶语音输入总状态指示与卸载或重装操作行。
  Widget _totalStatusRow(Hue h) {
    final ready = _streamingReady || (!_uninstalled && _voice.installed && _voice.engineReady);
    final warn = _uninstalled || _voice.bundledStreamingError != null;
    final action = _uninstalled
        ? _pillButton(
            h,
            key: const Key('voice-install'),
            label: tr('重新安装'),
            filled: true,
            onTap: _busy ? null : () => unawaited(_install()),
          )
        : (_voice.streamingInstalled || _voice.installed)
            ? _pillButton(
                h,
                key: const Key('voice-uninstall'),
                label: tr('卸载'),
                filled: false,
                onTap: _busy ? null : () => unawaited(_confirmUninstall()),
              )
            : null;
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: ready
                ? h.text
                : (warn ? HColors.errorOn(h.dark) : h.textFaint),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: HSpace.sm),
        Expanded(
          child: Text(
            _totalStatusText,
            key: const Key('voice-total-status'),
            style: HTxt.body.copyWith(fontWeight: FontWeight.w600, height: 1.4),
          ),
        ),
        if (action != null) ...[
          const SizedBox(width: HSpace.sm),
          action,
        ],
      ],
    );
  }

  // ------------------------------------------------------------ 流式（内置）

  /// 返回内置流式识别模型的单行状态描述文案。
  String get _streamingStatusLine {
    const base = '中文 streaming zipformer · 约 24 MB';
    if (_uninstalled) return '$base · 已卸载';
    if (_voice.bundledStreamingReady) return '$base · 已就绪';
    if (_voice.streamingInstalled) return '$base · 已就绪（使用已下载的双语模型）';
    if (_voice.bundledStreamingError != null) return '$base · 准备失败';
    return '$base · 首次使用时自动准备';
  }

  /// 构建内置流式识别模型卡片及进度或错误重试区域。
  Widget _streamingCard(Hue h) {
    final ready = _streamingReady;
    final error = _uninstalled ? null : _voice.bundledStreamingError;
    return _card(
      h,
      key: const Key('voice-streaming-card'),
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
                ready ? Icons.check : AppIcons.mic,
                size: 19,
                color: h.text,
              ),
            ),
            const SizedBox(width: HSpace.md),
            Expanded(
              // 固定两行块（与 SenseVoice 卡同规格）：下载/解压时进度文字
              // 变长也不会改卡片高度。
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 38),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('流式识别（内置）'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HTxt.body.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      _streamingStatusLine,
                      key: const Key('voice-streaming-status'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: kBodySize,
                        color: h.textFaint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (error != null) ...[
              const SizedBox(width: HSpace.sm),
              _pillButton(
                h,
                key: const Key('voice-streaming-retry'),
                label: tr('重试'),
                filled: true,
                onTap: _busy ? null : () => unawaited(_retryBundled()),
              ),
            ],
          ],
        ),
        if (_voice.bundledStreamingProgress != null &&
            !_uninstalled &&
            error == null) ...[
          const SizedBox(height: HSpace.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(HRadius.pill),
            child: LinearProgressIndicator(
              value: _voice.bundledStreamingProgress,
              minHeight: 6,
              backgroundColor: h.border,
              color: h.text,
            ),
          ),
        ],
        if (error != null) ...[
          const SizedBox(height: HSpace.sm),
          Text(
            error,
            key: const Key('voice-streaming-error'),
            style: const TextStyle(
              fontSize: kBodySize,
              color: Color(0xFFDC2626),
              height: 1.5,
            ),
          ),
        ],
      ],
    );
  }

  // -------------------------------------------------- 整段识别（SenseVoice）

  /// 构建 SenseVoice 可选整段识别模型卡片。
  Widget _senseVoiceCard(Hue h) {
    return _card(
      h,
      key: const Key('voice-sensevoice-card'),
      children: [_modelRow(h)],
    );
  }

  /// 构建 SenseVoice 模型信息行、操作按钮与下载状态展示。
  Widget _modelRow(Hue h) {
    final state = _voice.download;
    final installed = _voice.installed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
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
                installed ? Icons.check : AppIcons.mic,
                size: 19,
                color: h.text,
              ),
            ),
            const SizedBox(width: HSpace.md),
            Expanded(
              // ★ 固定两行块（2026-10-29 用户反馈"下载时卡片抖"）：
              //   行 1 文件名、行 2 「已下载 X / Y」；两行都 maxLines:1
              //   ⇒ 行数被钉死，字节数变长/变短都改不了高度。
              //   高度用 minHeight:38（与左侧图标同高）而不是写死 SizedBox：
              //   字体放大时块会变高，不会被裁字（写死 2.0 缩放下必溢出）。
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 38),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'SenseVoiceSmall',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HTxt.body.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      _statusLine(state),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      // ★ tabular figures：数字等宽 ⇒ 位数变化也不挤动文本
                      style: TextStyle(
                        fontSize: kBodySize,
                        color: h.textFaint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: HSpace.sm),
            _modelAction(h, state),
          ],
        ),
        // T1-2：副标题点明 SenseVoice 是**可选**的 —— "未下载"不是故障，
        // 内置流式随包就能用语音输入（不让用户以为必须下 231MB）。
        // 固定单行 + ellipsis：不随下载字节数/屏宽变行数（沿用卡片防抖动口径）。
        const SizedBox(height: HSpace.sm),
        Text(
          _senseVoiceOptionalLine(state, installed),
          key: const Key('voice-sensevoice-optional'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: kBodySize, color: h.textFaint),
        ),
        if (state.phase == VoiceModelPhase.downloading) ...[
          const SizedBox(height: HSpace.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(HRadius.pill),
            child: LinearProgressIndicator(
              value: state.fraction,
              minHeight: 6,
              backgroundColor: h.border,
              color: h.text,
            ),
          ),
          // 进度文案（原「正在下载 · X / Y」）已上收到行 2 的固定两行块里：
          // 放在进度条下面时它的折行会改变卡片高度 —— 这正是抖动的根因。
        ],
        if (state.phase == VoiceModelPhase.error && state.error != null) ...[
          const SizedBox(height: HSpace.sm),
          Text(
            state.error!,
            style: const TextStyle(
              fontSize: kBodySize,
              color: Color(0xFFDC2626),
              height: 1.5,
            ),
          ),
        ],
        if (_voice.prepareError != null) ...[
          const SizedBox(height: HSpace.sm),
          Text(
            _voice.prepareError!,
            style: const TextStyle(
              fontSize: kBodySize,
              color: Color(0xFFDC2626),
              height: 1.5,
            ),
          ),
        ],
      ],
    );
  }

  /// 行 2 文案（固定一行）：
  /// · 下载中 ⇒ 「已下载 X / Y」（数值固定 1 位小数，配 tabular figures）；
  /// · 其它   ⇒ 「ONNX 量化版 · 230.4 MB · 未下载/已就绪…」。
  ///
  /// 为什么不把 `state.note`（'正在下载 model_quant.onnx'）放进来：文件名长度
  /// 会变，且它会跟字节数抢同一行的宽度预算 —— 抖动的两个来源都在这行。
  String _statusLine(VoiceDownloadState state) {
    if (state.phase == VoiceModelPhase.downloading) {
      return '已下载 ${_fmtFixed(state.received)} / ${_fmtFixed(state.total)}';
    }
    return 'ONNX 量化版 · ${voiceFormatBytes(kVoiceModelTotalBytes)} · '
        '${_statusText(state)}';
  }

  /// 固定 1 位小数的字节数（**宽度稳定**优先于单位语义）：
  /// 0 B 也写「0.0 KB」而不换回 B —— 保证「X.Y 单位」形状恒定；
  /// 再配 tabular figures，数字本身也等宽。
  String _fmtFixed(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
  }

  /// 根据引擎与下载阶段返回简短的模型状态文本。
  String _statusText(VoiceDownloadState state) {
    if (_voice.engineReady) return '已就绪';
    if (_voice.preparing) return '正在准备模型…';
    if (_voice.installed) return '已下载';
    return switch (state.phase) {
      VoiceModelPhase.downloading => '下载中',
      VoiceModelPhase.error => '下载失败',
      _ => '未下载',
    };
  }

  /// SenseVoice 卡副标题（T1-2）。
  ///
  /// · 未下载 ⇒ 明确"不影响语音输入"（它是可选的高精度模型）；
  /// · 下载中 ⇒ 说明下载中同样不影响流式；
  /// · 已下载 ⇒ 说清它的用途（长句高精度整段转写），避免"未下载"假信息。
  String _senseVoiceOptionalLine(VoiceDownloadState state, bool installed) {
    if (installed) return '可选 · 已下载，用于长句高精度整段转写';
    if (state.phase == VoiceModelPhase.downloading) {
      return '可选 · 下载中，不影响语音输入';
    }
    return '可选 · 未下载不影响语音输入';
  }

  /// 根据模型当前下载与安装状态构建右侧操作按钮。
  Widget _modelAction(Hue h, VoiceDownloadState state) {
    if (state.phase == VoiceModelPhase.downloading) {
      return _pillButton(
        h,
        label: tr('取消'),
        filled: false,
        onTap: _voice.cancelDownload,
      );
    }
    if (_voice.installed) {
      return _pillButton(
        h,
        label: tr('删除'),
        filled: false,
        onTap: () => unawaited(_confirmDelete()),
      );
    }
    return _pillButton(
      h,
      label: tr('下载'),
      filled: true,
      onTap: _voice.profile == null
          ? null
          : () => unawaited(_voice.startDownload()),
    );
  }

  // ------------------------------------------------------------ 卸载 / 重装

  /// 弹窗确认后卸载全部本地语音模型并记录释放空间结果。
  Future<void> _confirmUninstall() async {
    final ok = await showBwConfirmSheet(
      context,
      title: tr('卸载语音输入？'),
      message: tr('会删除内置流式模型（约 24 MB）与 SenseVoice（若已下载），'
          '语音输入随即不可用；可随时在本页「重新安装」。'),
      confirmLabel: tr('确认卸载'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final result = await _voice.deleteAllVoiceModels();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _actionNote = result.ok
          ? '已卸载 · 已释放 ${voiceFormatBytes(result.freedBytes)}'
          : '已卸载，但有 ${result.failures.length} 项删除失败：'
              '${result.failures.first}';
    });
  }

  /// 重新安装内置流式语音模型并更新页面操作提示。
  Future<void> _install() async {
    setState(() => _busy = true);
    final result = await _voice.installVoiceModels();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _actionNote = result.ok
          ? tr('已重新安装 · 流式识别可用')
          : '安装失败：${result.message ?? tr('未知原因')}';
    });
  }

  /// 重试解压准备内置流式语音模型并更新状态提示。
  Future<void> _retryBundled() async {
    setState(() => _busy = true);
    final result = await _voice.ensureStreamingReady();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _actionNote = result.ok
          ? tr('内置流式模型已就绪')
          : '准备失败：${result.message ?? tr('未知原因')}';
    });
  }

  // ------------------------------------------------------------ 说明抽屉

  /// AppBar「?」→ 语音识别说明（[BwSheetShell] 上拉抽屉；统一抓手由壳渲染，
  /// 这里**不自绘抓手**，否则会出现双抓手）。
  ///
  /// T1-2：原来常驻页面底部的三段长文搬到这里；内容封顶 60% 屏高 +
  /// `SingleChildScrollView` ⇒ 矮屏/大字号下可滚动不溢出。关掉（知道了 /
  /// 下滑 / 点遮罩）回原页。
  Future<void> _showHelpSheet() {
    return showModalBottomSheet<void>(
      enableDrag: false,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(),
      builder: (sheetCtx) {
        final h = Hue.of(sheetCtx);
        return BwSheetShell(
          onDismissRequest: () => Navigator.of(sheetCtx).pop(),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(tr('语音识别说明'),
                    key: const Key('voice-help-title'),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.6,
                    ),
                    child: SingleChildScrollView(
                      key: const Key('voice-help-scroll'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            kVoiceHelpP1,
                            key: const Key('voice-help-p1'),
                            style: _helpTextStyle(h),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            kVoiceHelpP2,
                            key: const Key('voice-help-p2'),
                            style: _helpTextStyle(h),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            kVoiceHelpP3,
                            key: const Key('voice-help-p3'),
                            style: _helpTextStyle(h),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  _sheetPrimaryButton(
                    h,
                    key: const Key('voice-help-close'),
                    label: tr('知道了'),
                    onTap: () => Navigator.of(sheetCtx).pop(),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 返回说明抽屉正文使用的统一文本样式。
  TextStyle _helpTextStyle(Hue h) =>
      TextStyle(fontSize: kBodySize, height: 1.5, color: h.textDim);

  /// 构建底部抽屉的主操作胶囊按钮。
  Widget _sheetPrimaryButton(
    Hue h, {
    required Key key,
    required String label,
    required VoidCallback onTap,
  }) {
    return Pressable(
      key: key,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: h.text,
            borderRadius: BorderRadius.circular(HRadius.pill),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: h.bg,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 弹窗确认后删除可选的 SenseVoice 模型文件。
  Future<void> _confirmDelete() async {
    final ok = await showBwConfirmSheet(
      context,
      title: tr('删除语音模型？'),
      message: tr('删除 SenseVoice 后仍可用内置流式识别；需要时可重新下载。'),
      confirmLabel: tr('删除'),
      destructive: true,
    );
    if (ok) await _voice.deleteModel();
  }

  /// 构建可配置实心或描边风格的胶囊样式按钮。
  Widget _pillButton(
    Hue h, {
    Key? key,
    required String label,
    required bool filled,
    required VoidCallback? onTap,
  }) {
    return Pressable(
      key: key,
      enabled: onTap != null,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: filled ? h.text : h.surface,
            borderRadius: BorderRadius.circular(HRadius.pill),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w600,
              color: onTap == null ? h.textFaint : (filled ? h.bg : h.text),
            ),
          ),
        ),
      ),
    );
  }

  /// 构建设置区块的小组标题文本。
  Widget _groupLabel(Hue h, String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(text,
          style: TextStyle(
            fontSize: kBodySize,
            fontWeight: FontWeight.w600,
            color: h.textDim,
          )),
    );
  }

  /// 构建统一圆角与背景色的设置项容器卡片。
  Widget _card(Hue h, {Key? key, required List<Widget> children}) {
    return Container(
      key: key,
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.xl),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}
