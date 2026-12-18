import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../models/attachment.dart';
import '../models/settings.dart';
import 'image_viewer.dart';
import 'file_preview.dart';
import '../services/agent_bridge.dart';
import '../services/custom_mode_store.dart';
import '../services/voice_input.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import 'brand_icons.dart';
import '../theme/pressable.dart';
import 'bw_approval.dart';
import 'bw_model_sheet.dart';
import 'voice_draft.dart' as voice_draft;
import 'input_mention_menu.dart';

/// 排队条最大高度（约 3 行；超出内部滚动）。
///
/// ★ 2026-12-04（用户报「输入框上方的排队管理会挡住内容」）：不给上限时
/// 每多一条排队就多顶掉一截会话内容，真机上等于把内容挡住。固定 3 行是
/// 「看得见最新几条 + 不侵占阅读区」的折中；剩余条数仍可从每行的队列顺序
/// 与运行结束后的自动发送感知，不需要再加一条汇总行。
const double _kQueueMaxHeight = 150;

/// 底部输入区 —— 固定，始终可见。
///
/// 设计意图（ADR-014）：输入区是唯一"常驻交互"，不随消息流滚动。
///
/// ## 附件
///
/// 左侧 `+` 按钮添加文件/照片。附件以 chip 形式显示在输入框上方，
/// 发送时随请求一起带给 LLM。
///
/// ## 输入框上方那一行开关（2026-10-12，S4）
///
/// ```
/// [+]  ⚠ 完全权限 ▾          Auto ▾
///      ↑ 权限开关              ↑ 推理等级（新增）
/// ```
class InputBar extends StatefulWidget {
  const InputBar({
    super.key,
    required this.onSend,
    this.onPickAttachment,
    this.onRemoveAttachment,
    this.workspaceLabel,
    this.onWorkspaceTap,
    this.onGithubTap,
    this.onGitTap,
    this.githubAccount,
    this.githubRepoName,
    this.gitBranch,
    this.attachments = const [],
    this.enabled = true,
    this.busy = false,
    /// 回车键语义（2026-11-08 用户要求）：`true` = 插入换行（发送只走右下按钮），
    /// `false` = 回车即发送（旧行为）。设置项「使用独立发送按钮」控制。
    this.newlineOnEnter = true,
    this.stopLabel = true,
    this.permission = PermissionMode.workspaceAuto,
    this.onPermissionChanged,
    this.providerLabel,
    this.providers = const [],
    this.activeProviderId,
    this.currentProviderId,
    this.onProviderSelected,
    this.onOpenModelCatalog,
    this.onModelTap,
    this.onStop,
    this.inputController,
    this.queuedTexts = const [],
    this.onQueuedSendNow,
    this.onQueuedRemove,
    this.onQueuedPin,
    this.onQueuedEdit,
    this.reasoningLevel = ReasoningLevel.auto,
    this.onReasoningLevelChanged,
    this.runTierNotice,
    this.onDismissRunTierNotice,
    this.workspacePath,
    this.extraSlashCommands = const [],
    this.onSlashMenuOpened,
    this.minimalMode = false,
  });

  /// 简洁模式：未聚焦且无草稿/附件时收起为单行悬浮胶囊，聚焦后展开为完整输入栏。
  final bool minimalMode;

  final void Function(String text) onSend;

  /// 工作区绝对路径 —— @ 菜单据此列工作区文件（null = 还没选工作区）。
  final String? workspacePath;

  /// **动态斜杠命令**（2026-12-01）：技能清单 —— `/技能名` 直接调用。
  ///
  /// 由上层注入（InputBar 不负责加载技能）：用户要求「/调用 skill 不是 /skill，
  /// 而是 /skill名称」⇒ 菜单里必须直接列出每个技能名。
  final List<InputSlashCommand> extraSlashCommands;

  /// 用户第一次打开 / 菜单时回调（2026-12-01）。
  ///
  /// 技能列表**懒加载**：不要在 initState 里预加载 —— 那会起一个
  /// 通道超时计时器，纯 widget 测试会因 pending timer 失败。
  final VoidCallback? onSlashMenuOpened;

  /// 点 `+` —— 由上层弹选择器（相册 / 文件）
  final VoidCallback? onPickAttachment;

  final void Function(String attachmentId)? onRemoveAttachment;

  /// 已选附件
  final List<HAttachment> attachments;

  /// 底部信息条显示的工作区名（2026-10-26 TRAE 式输入区）；null 显示「工作区」
  final String? workspaceLabel;

  /// 点信息条的工作区项（外层打开抽屉换区）
  final VoidCallback? onWorkspaceTap;

  /// 点信息条的「连接 Github」。
  ///
  /// 2026-10-27（Step 3）：已接入真实 Device Flow
  /// （`widgets/github_connect_sheet.dart`）—— 不再是占位提示。
  final VoidCallback? onGithubTap;

  /// 点信息条的「选择分支」。
  ///
  /// 2026-10-27（Step 4）：接入 git 面板（`widgets/git_panel.dart`）。
  /// **传 null = 置灰**（工作区不是 git 仓库时由上层显式决定，
  /// 不在 widget 里偷偷探测 —— 探测要碰文件系统，那是上层的事）。
  final VoidCallback? onGitTap;

  /// 已连接的 GitHub 账号（`null` = 没连接）。
  ///
  /// ## 为什么需要这个（2026-10-28 真机发现的缺陷）
  ///
  /// 第一版把标签写死成「连接 Github」—— 结果用户**授权成功后**，
  /// 输入条下方**仍然显示「连接 Github」**，看起来像没连上（用户会再点一次）。
  /// 那是假信息：状态已经变了，UI 没跟上。
  ///
  /// 现在：`null` ⇒ 显示「连接 Github」；非空 ⇒ 显示 `@login`。
  final String? githubAccount;

  /// **已选中的 GitHub 仓库名**（`null` = 只连了账号、还没选仓库）。
  ///
  /// 2026-10-28 用户纠正：仓库名属于**第二格（GitHub）**，
  /// 不是第一格（工作区）—— 工作区是本机目录，与 GitHub 仓库是两个概念。
  final String? githubRepoName;

  /// **当前分支名**（`null` = 未知 ⇒ 第三格显示「选择分支」）。
  ///
  /// 2026-10-28 用户要求：第三格显示 `master` 这样的分支名，
  /// 用户要一眼看到自己在哪个分支，而不是每次点开才知道。
  final String? gitBranch;


  final bool enabled;

  /// 正在跑 —— 显示停止按钮
  final bool busy;

  /// 按钮是否显示**停止**语义（2026-10-11 t14）。
  ///
  /// ## 为什么要区分
  ///
  /// 只有**当前会话**在跑时，"停止"才有意义。
  /// 若在会话 B 显示停止按钮（实际跑的是会话 A），用户会以为
  /// "能停 B 的东西"或"B 卡住了" —— 那是误导。
  ///
  /// 所以别的会话在跑时按钮显示**等待**语义（沙漏），
  /// 并配一条说明横幅（`_RunningBanner`）。
  final bool stopLabel;

  // ---- 上方那一行开关（2026-10-12，S4）----

  /// 当前权限档位（`PermissionMode`）
  final PermissionMode permission;

  /// 用户改了权限 —— null 表示这一行只读展示（测试/预览时用）
  final ValueChanged<PermissionMode>? onPermissionChanged;

  /// 当前推理等级
  final ReasoningLevel reasoningLevel;

  /// 用户改了推理等级
  final ValueChanged<ReasoningLevel>? onReasoningLevelChanged;

  // 最大轮次不在输入区改（2026-10-25 用户定）：唯一入口在
  // 通用设置页，输入区不再透传 maxTurns。

  // ---- 模型选择框（2026-10-12，仿 llama.cpp Web UI）----

  /// 当前 provider 的展示名（如「本地模型 (llama.cpp)」→ 取短名）
  final String? providerLabel;

  /// 全部 provider（弹层列出）
  final List<ModelProviderConfig> providers;

  /// 当前选中的 provider id（用户显式点选过才有值）
  final String? activeProviderId;

  /// **当前实际生效的 provider id**（2026-10-31，T2-6）。
  ///
  /// 用户没显式点选时 [activeProviderId] 是 null，而模型胶囊显示的是
  /// `effectiveProvider`（自动选中的那个）—— 抽屉要靠这个值才能标出
  /// 「当前」，否则会出现「胶囊有模型名、抽屉里却没有『当前』」。
  final String? currentProviderId;

  /// 用户选中某个 provider
  final ValueChanged<String>? onProviderSelected;

  /// **点进中转站的模型目录**（2026-10-14，两层菜单结构）：
  /// 第一层里点配了目录的厂商 → 触发本回调 → 打开第二层（厂商的模型列表）
  /// → 点模型即切换成功。
  final ValueChanged<String>? onOpenModelCatalog;

  /// 点击模型框里「模型 ›」行 —— 跳设置页管理/新增
  final VoidCallback? onModelTap;

  /// **停止当前运行**（2026-10-13）—— 只在"当前会话在跑"时被点击。
  ///
  /// 与 `onSend` 分开：原来是同一个 `_send`，导致停止图标点下去
  /// 反而是再发一条（用户报的「暂停不了」）。
  final VoidCallback? onStop;

  /// **外部输入控制器**（2026-10-13，「编辑重发」用）——
  ///
  /// 长按用户消息 → 编辑 → 上层把原文写进这个控制器。
  /// 传了就用外部的（上层能读写输入框文本）；不传就内部自建
  /// （既有调用方零改动）。
  /// 回车=换行（`true`，默认）还是回车=发送（`false`）。
  final bool newlineOnEnter;

  final TextEditingController? inputController;

  // ---- ★ 排队待发（2026-10-13，用户参考图）----
  //
  // 排队内容显示在**输入框上方**的一条圆角栏里，每行：
  //   💬 文本            ⧉(置顶) 🗑(删除) ↑(立即发送)
  // 用户原话：「排队的消息要在输入框上面显示……
  //           不是在工作步骤里显示已排队」。

  /// **运行中切档提示条**（2026-10-29 第 5 条 P1）。
  ///
  /// 非 null 时在输入卡上方显示一条可关闭的提示（内容见
  /// [kRunTierNoticeText]）。为什么需要它：权限档位在 **run 开始那一刻**
  /// 就被快照进执行器（`services/local_agent.dart` 的档位快照），
  /// 运行中改档位**不会**影响正在跑的这一轮 —— 不告诉用户，用户会以为
  /// "我刚切成完全访问了，怎么还在问我"，那是假信息。
  final String? runTierNotice;

  /// 关闭提示条（点提示条右侧的 ✕）。
  final VoidCallback? onDismissRunTierNotice;

  /// 排队中消息的文本（按顺序，第一行最先发出）
  final List<String> queuedTexts;

  /// 立即发送某条（参考图的 ↑）—— 会打断当前运行
  final ValueChanged<int>? onQueuedSendNow;

  /// 删除某条（参考图的 🗑）
  final ValueChanged<int>? onQueuedRemove;

  /// 置顶某条（参考图的 ⧉）—— 当前运行结束后它先发，**不**打断
  final ValueChanged<int>? onQueuedPin;

  /// 编辑某条（2026-10-30 用户要求：正在排队的消息要能改）。
  ///
  /// 只把下标交出去 —— 编辑界面与"保存后替换队列项"的逻辑在上层
  /// （`chat_screen._editQueued`：抽屉预填原文、附件与队列位置不变）。
  final ValueChanged<int>? onQueuedEdit;

  /// 创建输入栏状态对象。
  @override
  State<InputBar> createState() => _InputBarState();
}

class _InputBarState extends State<InputBar>
    with SingleTickerProviderStateMixin {
  /// 内部自建的控制器 —— 仅当上层**没有**传 [InputBar.inputController]
  /// 时才创建/销毁（外部控制器由上层持有，dispose 归上层管）
  TextEditingController? _ownController;
  late final TextEditingController _controller =
      widget.inputController ?? (_ownController = TextEditingController());
  final _focus = FocusNode();
  bool _focused = false;
  bool _hasText = false;

  // ---- 流式语音草稿（T0-1d）----
  //
  // `AgentBridge.voicePartials` 每 200–300ms 回一段**累积全文**；这里只把
  // 「草稿段」替换进输入框（前后缀与光标由 `VoiceDraft` 负责），
  // 停止时 final 转正式文本、取消时恢复录音前原文与选区。
  final voice_draft.VoiceDraft _draft = voice_draft.VoiceDraft();

  /// 草稿事件订阅（dispose 时取消；取消后 voice_input 会走"代填"回退，
  /// 但本组件常驻，正常路径下代填永不触发）。
  StreamSubscription<VoicePartial>? _partialSub;

  /// 我们自己写输入框时置 true ⇒ 监听器不把这次写入当成"用户手打"。
  bool _applyingVoice = false;

  /// 本次录音的会话 id（由第一条 partial 学到；迟到的旧会话一律丢弃）。
  String? _partialSessionId;

  /// 草稿态镜像（[voice_draft.VoiceDraft] 不是 Listenable，靠这两个标志重建）。
  bool _draftVisible = false;
  bool _draftHasText = false;

  /// 正在 dispose：监听器不再 setState、不再把写入当手打。
  bool _disposing = false;

  /// 生成中流光动画（6s 一圈）：旋转描边 + 呼吸光晕共用
  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );

  /// 当前会话正在生成时才发光（别的会话在跑不算）
  bool get _glowActive => widget.busy && widget.stopLabel;

  /// 简洁模式下是否应呈现单行收起态（未聚焦、无文本、无附件、无录音、非运行态）。
  bool get _showMinimalCollapsed =>
      widget.minimalMode &&
      !_focused &&
      !_hasText &&
      widget.attachments.isEmpty &&
      !_draftVisible &&
      !widget.busy;

  void _onFocusChanged() {
    if (_disposing || !mounted) return;
    if (_focus.hasFocus != _focused) {
      setState(() => _focused = _focus.hasFocus);
    }
  }

  /// 初始化状态、输入监听与语音草稿事件订阅。
  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
    if (_glowActive) _glow.repeat();
    _controller.addListener(() {
      if (_disposing) return;
      final has = _controller.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
      // ★ @ / 菜单：每次文本或光标变化都重算触发词（用户可能在 @abc 里移动光标）
      _refreshTrigger();
      if (_applyingVoice) return;
      // 录音中用户手打 ⇒ 先把草稿落为正式文本，之后迟到的 partial 一律丢弃
      // （用户接管了输入框，不能再用识别结果覆盖他的字）。
      if (_draft.active) {
        _draft.applyUserEdit(_controller.value);
        _partialSessionId = null;
        _syncDraftFlags();
      }
    });
    // 流式草稿：服务层解码泵把累积全文广播到这里，只替换草稿段。
    _partialSub = AgentBridge.voicePartials.listen(_onVoicePartial);
  }

  /// 根据运行状态同步流光动画的启停。
  @override
  void didUpdateWidget(InputBar old) {
    super.didUpdateWidget(old);
    if (_glowActive && !_glow.isAnimating) {
      _glow.repeat();
    } else if (!_glowActive && _glow.isAnimating) {
      _glow.stop();
    }
  }

  /// 释放订阅、动画控制器与输入焦点资源。
  @override
  void dispose() {
    _disposing = true;
    _partialSub?.cancel();
    _partialSub = null;
    // 页面销毁 = 放弃本次录音：把半成品草稿撤掉、恢复录音前原文与选区。
    if (_draft.active) _applyVoiceValue(_draft.cancel());
    _glow.dispose();
    _ownController?.dispose();
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    super.dispose();
  }

  // ---------------------------------------------------- 流式草稿（T0-1d）

  /// 把草稿算出来的值写进输入框 —— 这是我们自己写的，不算"用户手打"。
  void _applyVoiceValue(TextEditingValue value) {
    _applyingVoice = true;
    try {
      _controller.value = value;
    } finally {
      _applyingVoice = false;
    }
  }

  /// 草稿态变化 ⇒ 重建（「正在识别…」与下划线只在录音/草稿期间出现）。
  void _syncDraftFlags() {
    final visible = _draft.active;
    final hasText = visible && _draft.draft.isNotEmpty;
    if (visible == _draftVisible && hasText == _draftHasText) return;
    if (!mounted || _disposing) {
      _draftVisible = visible;
      _draftHasText = hasText;
      return;
    }
    setState(() {
      _draftVisible = visible;
      _draftHasText = hasText;
    });
  }

  /// 一条累积草稿事件。
  void _onVoicePartial(VoicePartial partial) {
    if (!_draft.active || _disposing) return;
    final session = _partialSessionId;
    if (session == null) {
      _partialSessionId = partial.sessionId;
    } else if (partial.sessionId != session) {
      return; // 迟到的旧会话（不串台）
    }
    if (partial.isFinal) {
      _applyVoiceValue(_draft.commitFinal(partial.text));
      _partialSessionId = null;
    } else {
      _applyVoiceValue(
        _draft.applyPartial(partial.text, selection: _controller.selection),
      );
    }
    _syncDraftFlags();
  }

  /// 麦克风点按（开始/停止）—— 行为仍在 [VoiceInputController]，
  /// 这里只负责"开始前记锚点、结束后收草稿"。
  Future<void> _onMicTap() async {
    final voice = VoiceInputController.shared();
    final starting = voice.phase == VoiceInputPhase.idle;
    if (starting) {
      // ★ 2026-12-01（用户报「键盘都呼出了，改用语音听写，键盘为什么不缩回」）：
      //   开始听写**先收起键盘** —— 否则键盘占着半屏，识别结果看不见，
      //   而且语音和打字本来就是互斥输入方式。
      _focus.unfocus();
      FocusScope.of(context).unfocus();
      // 录音开始前记下锚点与选区：partial 就地增长，取消时原样恢复。
      final sel = _controller.selection;
      final anchor = sel.isValid ? sel.start : _controller.text.length;
      _partialSessionId = null;
      _applyVoiceValue(
        _draft.start(
          _controller.text,
          anchor,
          selection:
              sel.isValid ? sel : TextSelection.collapsed(offset: anchor),
        ),
      );
      _syncDraftFlags();
    }
    await voice.onMicTap(
      target: _controller,
      toast: (m) {
        if (mounted) showIosToast(context, m, icon: AppIcons.mic);
      },
    );
    if (!mounted || _disposing) return;
    if (starting) {
      // 开录被拒/失败（权限、模型没备好）⇒ 放弃草稿，恢复原文与选区。
      if (voice.phase == VoiceInputPhase.idle && _draft.active) {
        _applyVoiceValue(_draft.cancel());
      }
    } else if (_draft.active) {
      // 停录：等不到 final partial（流式不可用/收尾兜底）⇒ 用最后一段草稿
      // 定稿；草稿为空则不写值（整段回退可能已经自己把识别文本插进输入框）。
      if (_draft.draft.isEmpty) {
        _draft.cancel();
      } else {
        _applyVoiceValue(_draft.commitFinal(_draft.draft));
      }
    }
    _partialSessionId = null;
    _syncDraftFlags();
  }

  // ---- ★ @ / 菜单（2026-11-27 用户要求）----
  //
  // 状态：当前触发词（null = 菜单收起）、工作区文件缓存（打开一次缓存 5s）。
  InputTrigger? _trigger;
  List<InputMenuEntry> _workspaceFiles = const [];
  DateTime _filesLoadedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _loadingFiles = false;

  /// 光标位置变了也要重算菜单（用户可能在 `@abc` 里左右移动）。
  void _refreshTrigger() {
    final text = _controller.text;
    final cursor = _controller.selection.baseOffset >= 0
        ? _controller.selection.baseOffset
        : text.length;
    final next = detectInputTrigger(text, cursor);
    if (next?.kind == _trigger?.kind &&
        next?.query == _trigger?.query &&
        next?.start == _trigger?.start) {
      return;
    }
    final wasCommand = _trigger?.isCommand ?? false;
    setState(() => _trigger = next);
    if (next != null && next.isFile) _loadWorkspaceFiles();
    // 第一次进入命令菜单 ⇒ 让上层刷新技能命令（懒加载）
    if (next != null && next.isCommand && !wasCommand) {
      widget.onSlashMenuOpened?.call();
    }
  }

  /// 读工作区文件（递归 2 层，跳过 .git / node_modules 这类噪音目录）。
  ///
  /// 缓存 5s：连打 `@` 不要每次都打通道。
  Future<void> _loadWorkspaceFiles() async {
    final ws = widget.workspacePath;
    if (ws == null || ws.isEmpty || _loadingFiles) return;
    final fresh = DateTime.now().difference(_filesLoadedAt) <
        const Duration(seconds: 5);
    if (fresh && _workspaceFiles.isNotEmpty) return;
    _loadingFiles = true;
    final out = <InputMenuEntry>[];
    try {
      Future<void> walk(String dir, String prefix, int depth) async {
        if (depth > 2 || out.length > 400) return;
        final list = await AgentBridge().listDir(dir);
        for (final e in list) {
          final name = (e['name'] as String?) ?? '';
          if (name.isEmpty ||
              name == '.git' ||
              name == 'node_modules' ||
              name == 'build' ||
              name == '.dart_tool') {
            continue;
          }
          final isDir = (e['isDir'] as bool?) ?? false;
          final rel = prefix.isEmpty ? name : '$prefix/$name';
          final size = (e['size'] as num?)?.toInt() ?? 0;
          out.add(InputMenuEntry(
            id: rel,
            label: rel,
            detail: isDir ? '' : _humanSize(size),
            isDir: isDir,
          ));
          if (isDir) await walk('$dir/$name', rel, depth + 1);
        }
      }

      await walk(ws, '', 1);
      out.sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        return a.label.compareTo(b.label);
      });
    } finally {
      _loadingFiles = false;
      if (mounted) {
        setState(() {
          _workspaceFiles = out;
          _filesLoadedAt = DateTime.now();
        });
      }
    }
  }

  /// 将字节数格式化为可读的文件大小文本。
  static String _humanSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// 当前菜单要显示的候选（已按触发词过滤）。
  List<InputMenuEntry> get _menuEntries {
    final trig = _trigger;
    if (trig == null) return const [];
    final q = trig.query.toLowerCase();
    if (trig.isCommand) {
      return [
        for (final c in [...kInputSlashCommands, ...widget.extraSlashCommands])
          if (q.isEmpty || c.id.contains(q) || c.label.toLowerCase().contains(q))
            InputMenuEntry(
              id: c.id,
              label: '/${c.id}  ${c.label}',
              detail: c.detail,
              icon: AppIcons.code,
            ),
      ];
    }
    return [
      for (final f in _workspaceFiles)
        if (q.isEmpty || f.label.toLowerCase().contains(q)) f,
    ];
  }

  /// 技能组在菜单里的起始下标（null = 不分段）。
  ///
  /// 只在**命令模式 + 无过滤词**时给值：此时列表 = 内置命令 + 技能，
  /// 分割线画在两者之间。用户没要求的情况下不加第三组。
  int? get _menuSectionStart {
    final trig = _trigger;
    if (trig == null || !trig.isCommand || trig.query.isNotEmpty) return null;
    if (widget.extraSlashCommands.isEmpty) return null;
    return kInputSlashCommands.length;
  }
  /// 选中候选项：把触发词区间替换成引用/命令文本。
  void _pickMenuEntry(InputMenuEntry e) {
    final trig = _trigger;
    if (trig == null) return;
    final text = _controller.text;
    final insert = trig.isCommand ? _commandInsert(e.id) : '@${e.id} ';
    final next = text.replaceRange(trig.start, trig.end, insert);
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(
        offset: (trig.start + insert.length).clamp(0, next.length),
      ),
    );
    setState(() => _trigger = null);
    _focus.requestFocus();
  }

  /// 根据命令标识查找对应的插入文本。
  String _commandInsert(String id) {
    for (final c in [...kInputSlashCommands, ...widget.extraSlashCommands]) {
      if (c.id == id) return c.insert;
    }
    return '/$id';
  }
  /// 提交当前输入文本并收起键盘。
  void _send() {
    final text = _controller.text.trim();
    // 允许「只发附件不发文字」
    if ((text.isEmpty && widget.attachments.isEmpty) || !widget.enabled) return;
    widget.onSend(text);
    _controller.clear();
    // 点击发送后一律收起键盘（2026-12-05 用户明确要求）。
    _focus.unfocus();
    FocusScope.of(context).unfocus();
  }


  /// 构建底部悬浮输入栏、排队列表、菜单与发光边框。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    // ★ 悬浮容器（2026-10-12，用户强调"悬浮悬浮悬浮"）：
    //   · **去掉顶部分隔线**（参考图输入框上方没有线 —— 那根线让容器
    //     看起来"焊死"在底部）
    //   · 底色透明（不自己垫一块底）—— 容器圆角+阴影浮在页面背景上
    //   · 容器四周留边距 —— 与参考图一致（离屏幕左右下都有距离）
    return Container(
      color: Colors.transparent,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ---- ★ 运行中切档提示（2026-10-29 第 5 条 P1）----
            //
            // 档位在 run 开始那一刻就被快照 ⇒ 运行中改档位只对**下一轮**生效。
            // 必须说清"本轮没变"，否则用户以为已经生效了（假信息）。
            if (widget.runTierNotice != null)
              _RunTierNotice(
                h: h,
                text: widget.runTierNotice!,
                onDismiss: widget.onDismissRunTierNotice,
              ),
            // ---- ★ 排队待发栏（2026-10-13，用户参考图）----
            //
            // 位置：**输入框正上方**。用户原话：
            // 「排队的消息要在输入框上面显示……不是在工作步骤里显示已排队」。
            //
            // 每行：💬 文本  +  右侧动作（编辑 / 置顶 / 删除 / 立即发送）
            // 视觉与输入容器同宽同圆角，看起来是"输入区的一部分"。
            // ★ 2026-12-04（用户报「输入框上方的排队管理会挡住内容」）：
            //   排队行以前**无上限**地堆在输入卡上方 —— 排 5 条就把会话内容
            //   顶掉一大截（真机上等于把内容挡住）。现在限高 **3 行**，超出
            //   在排队条内部滚动：输入区高度不再随队列变长而无限膨胀。
            if (widget.queuedTexts.isNotEmpty)
              Builder(builder: (context) {
                final view = View.of(context);
                final dpr = view.devicePixelRatio > 0 ? view.devicePixelRatio : 1.0;
                final kb = math.max(
                  MediaQuery.viewInsetsOf(context).bottom,
                  view.viewInsets.bottom / dpr,
                );
                final availH = MediaQuery.sizeOf(context).height - kb;
                // 小屏或软键盘弹出时按可用高度比例进一步压低上限，
                // 避免排队条把消息阅读区挤到看不见。
                final maxQueueH =
                    (availH * 0.22).clamp(48.0, _kQueueMaxHeight);
                return ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxQueueH),
                  child: ListView.builder(
                    key: const Key('queue-list'),
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    physics: const ClampingScrollPhysics(),
                    itemCount: widget.queuedTexts.length,
                    itemBuilder: (_, i) => _QueuedRow(
                      h: h,
                      text: widget.queuedTexts[i],
                      onSendNow: widget.onQueuedSendNow == null
                          ? null
                          : () => widget.onQueuedSendNow!(i),
                      onRemove: widget.onQueuedRemove == null
                          ? null
                          : () => widget.onQueuedRemove!(i),
                      onPin: widget.onQueuedPin == null
                          ? null
                          : () => widget.onQueuedPin!(i),
                      onEdit: widget.onQueuedEdit == null
                          ? null
                          : () => widget.onQueuedEdit!(i),
                      // 只有队首那条有"置顶"的意义（已在最前就不显示）
                      canPin: i > 0,
                    ),
                  ),
                );
              }),

            // ---- ★ 简洁模式单行胶囊（未聚焦态）⇄ 完整输入大卡（聚焦态）----
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: _showMinimalCollapsed
                  ? _buildMinimalCollapsedBar(context, h)
                  : Padding(
              padding: const EdgeInsets.fromLTRB(
                HSpace.md, HSpace.sm + 2, HSpace.md, HSpace.md,
              ),
              child: Stack(
                // 光晕要溢出本组边界（四周等宽），不能被裁
                clipBehavior: Clip.none,
                children: [
                  // ---- 生成中弥散光晕（卡背后，呼吸，彩虹）----
                  //
                  // ★ 四周等宽（2026-10-26 用户实报「四周光晕宽度
                  // 不一样」）：旧版是贴底的径向渐变（光集中在底部、
                  // 两侧宽度随位置变）。新版光源 = 白卡轮廓向外均匀
                  // 扩 12 的圆角矩形（填彩虹线性渐变），再做对称高斯
                  // 模糊 —— 模糊对四边一视同仁，晕带自然等宽。
                  Positioned(
                    left: -12,
                    right: -12,
                    top: -12,
                    // 白卡下沿在整组底部往上 44（信息条带）处
                    bottom: 44 - 12,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: _glowActive ? 1 : 0,
                        duration: const Duration(milliseconds: 350),
                        child: AnimatedBuilder(
                          animation: _glow,
                          builder: (context, _) {
                            final breathe =
                                0.55 + 0.30 * math.sin(_glow.value * 2 * math.pi);
                            return Opacity(
                              opacity: breathe,
                              child: ImageFiltered(
                                imageFilter: ui.ImageFilter.blur(
                                    sigmaX: 18, sigmaY: 18),
                                child: Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(36),
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        for (final c in kRainbowGlow)
                                          c.withValues(
                                              alpha: h.dark ? 0.50 : 0.38),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  // ★ 托盘 = 与白卡**等宽**的第二层卡片，整块垫底，
                  // 只露出卡下沿的信息条带（2026-10-26 用户看 TRAE
                  // 特写点破：人家是两层等宽卡片错位叠放——后面那层
                  // 往下错开，露出的部分就是托盘；我旧版让托盘左右
                  // 各宽 5px 出台阶，用户评「太胖了」）。圆角与卡同为
                  // 24，外轮廓就是一个完整的圆角矩形；先前数的 6 个
                  // 圆角 = 外轮廓 4 + 白卡下沿两角的内弧 2。
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: h.dark
                            ? h.surface
                            : Color.alphaBlend(
                                // 灰度：TRAE 特写实测约压 6%，但真机上
                                // 用户评「不明显」—— 加深到压 12% 黑
                                Colors.black.withValues(alpha: 0.12),
                                h.surface),
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          // 阴影只留一层很淡的：卡与托盘各挂一层时，
                          // 两层方形晕叠在托盘带上，用户连着两次看成
                          // 「圆角外面还有直角」——这次托盘靠填充色
                          // 本身立轮廓（对齐图二的灰度差），阴影退后。
                          BoxShadow(
                            color: Colors.black
                                .withValues(alpha: h.dark ? 0.30 : 0.05),
                            blurRadius: 18,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    // ★ 必须 stretch：Column 默认 center 按子项固有宽
                    // 度缩排 —— 底行内容只有 ~340 时整卡跟着缩，发送
                    // 键到不了右缘（用户真机报「发送按钮跑哪去了」、
                    // 胶囊封顶也算错了基数）。拉满后卡宽 = 本组宽。
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                    // ★ 2026-12-01（用户要求）：`@` 文件菜单 / `/` 命令菜单
                    //   **独立于输入卡**、位于其上方；宽度与卡片一致（同属这个
                    //   stretch Column），不再嵌在卡片的圆角容器里。
                    //   高度上限由 InputBar 保守控制（列表内部可滚动，不丢选项）。
                    if (_trigger != null)
                      InputMentionMenu(
                        entries: _menuEntries,
                        onPick: _pickMenuEntry,
                        // 用户要求：技能与内置命令之间有分割线，
                        // 分割线上方/左上角标 `skill`。
                        sectionStart: _menuSectionStart,
                        sectionLabel: 'skill',
                        // 真机键盘弹起时 240 会底部溢出 10px ⇒ 收紧到 190
                        maxHeight: 190,
                        emptyHint: _trigger!.isFile
                            ? (_loadingFiles
                                ? tr('正在读取工作区…')
                                : tr('工作区里没有匹配的文件'))
                            : tr('没有匹配的命令'),
                      ),

                      const SizedBox(width: double.infinity, height: 0),
                      Padding(
                        padding: EdgeInsets.zero, // 与托盘等宽（见托盘注释），不再左右让位
                        child: Container(
                          decoration: BoxDecoration(
                            // 图二的卡是纯白（浅色 surfaceAlt=#F0F0F0 显灰）；
                            // 深色沿用 surfaceAlt（比底色亮一档即是它的白）
                            color: h.dark ? h.surfaceAlt : Colors.white,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: h.border),
                            // 无阴影：见托盘处注释（双层方形晕的问题）
                            boxShadow: const [],
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                    // ★ 2026-11-27（用户要求）：`@` 文件菜单 / `/` 命令菜单
                    //   出现在**输入卡上方**（同一个 Column 里，卡片之前）。
                    // ★ 2026-12-01 真机修：菜单多了一行分割线后，
                    //   「输入卡 + 键盘」在 1080×2400 上底部溢出 10px。
                    //   包 Flexible(loose) 让菜单在空间不够时**自己收缩**
                    //   （内部仍是可滚动列表，不会丢选项）。
                    // ★ 2026-12-01（用户要求：菜单**独立出去**，不嵌在输入卡里）：
                    //   `@` / `/` 菜单现在是输入卡**外面**的兄弟节点（见下方
                    //   stretch Column 顶部），宽度与卡片一致，自己带边框圆角。
                    //   卡片内部只留附件区/文本区/底行。

                    // ---- 附件 tile 区（卡内顶部，图二形态）----
                    if (widget.attachments.isNotEmpty)
                      _AttachmentRow(
                        attachments: widget.attachments,
                        h: h,
                        onRemove: widget.onRemoveAttachment,
                      ),
    // ---- 文本区 ----
    // ★ ConstrainedBox maxHeight 130：maxLines:null 的
    //   TextField 会随内容无限长 —— 限高后多行内部滚动，
    //   容器高度封顶（不设上限会 BOTTOM OVERFLOWED）。
    ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 130),
      child: CupertinoTextField.borderless(
        controller: _controller,
        focusNode: _focus,
        enabled: widget.enabled,
        // ★ 2026-12-03（用户要求）：**点输入框外的地方收起键盘**。
        //   Flutter 在移动端对「触摸」默认**不**因 tap outside 失焦
        //   （桌面端才自动收），所以这里显式处理：点消息区/工具栏/
        //   任何别处 ⇒ 输入框失焦、系统键盘收回。
        //   输入卡内的按钮（发送/模型胶囊等）也在此列；发送后
        //   `_send()` 会重新 requestFocus，连续发消息的键盘不会丢。
        onTapOutside: (_) {
          if (_focus.hasFocus) _focus.unfocus();
        },
        maxLines: null,
        minLines: 1,
        // ★ 2026-11-08（用户反馈）：回车键语义可配置。
        //   `newlineOnEnter=true`（默认，配合「使用独立发送按钮」）⇒ 回车=换行，
        //   发送只走右下按钮；`false` ⇒ 旧行为（回车即发送）。
        textInputAction: widget.newlineOnEnter
            ? TextInputAction.newline
            : TextInputAction.send,
        onSubmitted:
            widget.newlineOnEnter ? null : (_) => _send(),
        style: TextStyle(
          fontSize: 15,
          height: 1.45,
          color: h.text,
        ),
        placeholder: widget.queuedTexts.isEmpty
            ? tr('给 Heracles 发消息…')
            : tr('发送将排在队尾；↑ 可插队立即发送'),
        placeholderStyle:
            TextStyle(color: h.textFaint, fontSize: 15),
        padding: const EdgeInsets.fromLTRB(
          HSpace.lg, HSpace.md, HSpace.lg, HSpace.sm,
        ),
      ),
    ),
    // ---- 录音中轻量「正在识别…」（T0-1d）----
    //
    // 用户明确要求"轻量、不要整屏 loading"：只在输入卡里加一行小字，
    // 状态复用 VoiceInputController.phase（recording/recognizing）。
    AnimatedBuilder(
      animation: VoiceInputController.shared(),
      builder: (context, _) {
        final voice = VoiceInputController.shared();
        final visible =
            voice.recording || voice.busy || (_draftVisible && _draft.active);
        if (!visible) return const SizedBox.shrink();
        return _VoiceDraftHint(h: h, recognizing: voice.busy);
      },
    ),
    // ---- 草稿下划线（只覆盖「草稿段存在且未定稿」的窗口）----
    //
    // 输入框用的是外部 TextEditingController（chat_screen 持有），
    // 没法给"草稿那一段"单独套 TextStyle ⇒ 用一条随草稿出现/消失的
    // 下划线表达"这段还是草稿"，final 后立即收起。
    Container(
      key: const Key('voice-draft-underline'),
      height: _draftHasText ? 1.5 : 0,
      margin: const EdgeInsets.symmetric(horizontal: HSpace.lg),
      decoration: BoxDecoration(
        color: h.textDim,
        borderRadius: BorderRadius.circular(999),
      ),
    ),
                    // ---- 底行：＋(小) / 模型胶囊 / 权限盾 / 发送 ----
                    //
                    // 2026-10-26 对图二（TRAE）再对齐：＋是小圆钮带灰底；
                    // 权限盾挪到发送键左边一带。麦克风 2026-10-28
                    // 用户改令：预留一枚占位钮在盾与发送之间，后面
                    // 接语音识别（此前「不做」的口径就此作废）。
                    //
                    // ★ 发送键语义与图标一致（2026-10-13 定）：
                    //   空闲 → 发送；忙 + 无内容 → 停止；忙 + 有内容 →
                    //   发送/排队（用户原话「有字时暂停按钮变发送」）。
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                      // ★ 2026-11-02 修：胶囊可用宽度改按**本行实际约束**算，
                      //   不再按 MediaQuery 屏宽。
                      //   旧写法拿屏宽当行长 ⇒ 输入条一旦装在比窗口窄的容器里
                      //   （分屏 / 平板侧栏 / 整屏测试的 surface），两者不等价：
                      //   本行实际只有 344 宽，却按 800 屏宽放出 308 的文字宽，
                      //   整行 391 ⇒ RenderFlex overflowed by 47 pixels
                      //   （session_guard / chat_screen_app_workspace 20 条全红）。
                      //   设计意图不变：胶囊右缘不越过输入框中线。
                      child: LayoutBuilder(
                        builder: (context, rowConstraints) {
                          // 行宽一半 − ＋(38) − 间距(4) − 胶囊内边距(24)；
                          // 下限 48：极窄容器下不能给负的 maxWidth（BoxConstraints 会断言）。
                          final halfBudget = rowConstraints.maxWidth * 0.5 - 66;
                          // ★ 还必须有硬上限：右侧固定件（10+38+8+38+8+38 = 140）
                          //   在窄屏上**本身就超过半行**（320dp ⇒ 行 274，半行 137）——
                          //   只按"半宽"给，刚修好的溢出会换成另一种溢出
                          //   （input_bar_overflow_test 的 320dp 用例就是这么抓到的）。
                          final hardBudget = rowConstraints.maxWidth - 206;
                          final raw = halfBudget < hardBudget ? halfBudget : hardBudget;
                          final pillTextMax =
                              raw.clamp(48.0, 240.0).toDouble();
                          return Row(
                        children: [
                          Tooltip(
                            message: tr('添加附件 / 技能 / 工具'),
                            child: _CircleButton(
                              icon: AppIcons.add,
                              h: h,
                              onTap:
                                  widget.enabled ? widget.onPickAttachment : null,
                            ),
                          ),
                          const SizedBox(width: 4),
                          _ModelSelector(
                              // 胶囊右缘不越过输入框中线（用户令）：
                              // 要算上胶囊前面的＋（38）+ 间距（4）+
                              // 胶囊自身内边距（24），一并从一半里扣；
                              // 宽度按**本行约束**算好（见上方 LayoutBuilder）
                              maxTextWidth: pillTextMax,
                              label: widget.providerLabel,
                              reasoningLevel: widget.reasoningLevel,
                              h: h,
                              onTap: widget.onModelTap,
                              onReasoningLevelChanged:
                                  widget.onReasoningLevelChanged,
                              providers: widget.providers,
                              activeProviderId: widget.activeProviderId,
                              currentProviderId: widget.currentProviderId,
                              onProviderSelected: widget.onProviderSelected,
                              onOpenModelCatalog: widget.onOpenModelCatalog,
                            ),
                          const Spacer(),
                          const SizedBox(width: 10),
                          Tooltip(
                            message: '${tr('权限模式')}：${widget.permission.label}',
                            child: _PermissionIconButton(
                              permission: widget.permission,
                              h: h,
                              enabled: widget.enabled,
                              onPicked: widget.onPermissionChanged,
                            ),
                          ),
                          const SizedBox(width: 8),
                          // ★ 麦克风（2026-10-28 用户令预留；2026-10-29 接真识别；
                          // 2026-10-31 接流式草稿）：点一次开始、再点一次停录。
                          // 自定义模式支持隐藏 builtin.voice_input 并在「已隐藏」恢复。
                          ListenableBuilder(
                            listenable: CustomModeStore.instance,
                            builder: (_, _) {
                              if (CustomModeStore.instance
                                  .isBuiltinHidden('builtin.voice_input')) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Tooltip(
                                  message: tr('语音输入'),
                                  child: _MicButton(
                                    h: h,
                                    enabled: widget.enabled,
                                    onMicTap: () => unawaited(_onMicTap()),
                                  ),
                                ),
                              );
                            },
                          ),
                                                    _SendButton(
                            enabled: (_hasText ||
                                    widget.attachments.isNotEmpty) &&
                                widget.enabled,
                            busy: widget.busy,
                            stopLabel: widget.stopLabel,
                            hasContent: _hasText ||
                                widget.attachments.isNotEmpty,
                            h: h,
                            onTap: (widget.busy &&
                                    !_hasText &&
                                    widget.attachments.isEmpty)
                                ? (widget.onStop ?? _send)
                                : _send,
                          ),
                        ],
                          );
                        },
                      ),
                    ),
                            ],
                          ),
                        ),
                      ),
                      // ---- 信息条（坐在托盘下沿带上）----
                      _EnvStrip(
                        h: h,
                        workspaceLabel: widget.workspaceLabel,
                        onWorkspaceTap: widget.onWorkspaceTap,
                        onGithubTap: widget.onGithubTap,
      onGitTap: widget.onGitTap,
      githubAccount: widget.githubAccount,
      githubRepoName: widget.githubRepoName,
      gitBranch: widget.gitBranch,
                      ),
                    ],
                  ),
                  // ---- 生成中旋转流光描边（贴白卡轮廓）----
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    bottom: 44,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: _glowActive ? 1 : 0,
                        duration: const Duration(milliseconds: 350),
                        child: CustomPaint(
                          painter: _FlowBorderPainter(
                            progress: _glow,
                            radius: 24,
                            colors: kRainbowGlow,
                          ),
                        ),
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
    );
  }

  /// 简洁模式未聚焦时的单行悬浮胶囊（点按即聚焦并平滑展开为完整输入栏）。
  Widget _buildMinimalCollapsedBar(BuildContext context, Hue h) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        HSpace.md,
        HSpace.sm,
        HSpace.md,
        HSpace.md,
      ),
      child: GestureDetector(
        key: const Key('minimal-input-collapsed'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() => _focused = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_disposing) _focus.requestFocus();
          });
        },
        child: Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: h.surface,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: h.border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: h.dark ? 0.35 : 0.08),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              if (widget.onPickAttachment != null)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onPickAttachment,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Icon(Icons.add_rounded, size: 24, color: h.text),
                  ),
                )
              else
                const SizedBox(width: 8),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  tr('问点什么…'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: kBodySize,
                    color: h.textFaint,
                  ),
                ),
              ),
              ListenableBuilder(
                listenable: CustomModeStore.instance,
                builder: (_, _) {
                  if (CustomModeStore.instance
                      .isBuiltinHidden('builtin.voice_input')) {
                    return const SizedBox.shrink();
                  }
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      setState(() => _focused = true);
                      unawaited(_onMicTap());
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(
                        Icons.mic_none_rounded,
                        size: 22,
                        color: h.textDim,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(width: 4),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: h.text,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.arrow_upward_rounded,
                  size: 19,
                  color: h.bg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 附件展示行（2026-10-25 晚按用户给的参考图定）：
///
/// · **图片** ⇒ 直接显示缩略图（圆角 + 右上角圆形 ×）—— 发之前能看清
///   发的是哪张图，而不是一个文件名 chip；
/// · **文件** ⇒ 文件卡（图标砖 + 文件名 + 大小 + 右上角圆形 ×）。
///
/// 横向滚动，多个附件不挤压输入框；参考图底部的「分析一下」快捷
/// 建议胶囊**不做**（用户明确说不需要）。
/// 输入大卡下沿的信息条（2026-10-26，用户按 TRAE 参考图定）：
/// 工作区 · 连接 Github · 选择分支。
///
/// - 工作区：显示当前工作区名，点按由外层打开抽屉换区；
/// - 连接 Github：功能未接入 —— 用户定「先把前端做好，后续不做再撤」，
///   点按由外层给占位提示，不假装已连通；
/// - 选择分支：未连 Github 前置灰不可用（与参考图一致）。
class _EnvStrip extends StatelessWidget {
  const _EnvStrip({
    required this.h,
    this.workspaceLabel,
    this.onWorkspaceTap,
    this.onGithubTap,
    this.onGitTap,
    this.githubAccount,
    this.githubRepoName,
    this.gitBranch,
  });

  final Hue h;
  final String? workspaceLabel;
  final VoidCallback? onWorkspaceTap;
  final VoidCallback? onGithubTap;
  final VoidCallback? onGitTap;

  /// 已连接的 GitHub 账号（`null` = 没连接）。详见 [InputBar.githubAccount]。
  final String? githubAccount;

  /// **已选中的 GitHub 仓库名**（`null` = 只连了账号、还没选仓库）。
  ///
  /// 2026-10-28 用户纠正：仓库名属于**第二格（GitHub）**，
  /// 不是第一格（工作区）—— 工作区是本机目录，与 GitHub 仓库是两个概念。
  final String? githubRepoName;

  /// 当前分支名（`null` ⇒ 第三格显示「选择分支」）。
  /// 详见 [InputBar.gitBranch]。
  final String? gitBranch;

  /// 构建输入卡底部的环境信息条。
  @override
  Widget build(BuildContext context) {
    // 透明：底色是身后的托盘（比卡宽一圈的灰盘），条带高 44 与
    // 输入卡 Stack 里托盘的高度常量（58 = 44 + 14 重叠）对应。
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      child: Row(
        children: [
          // 三段等分（中段更宽）：工作区左对齐、Github 居中、分支右对齐。
          // 标签都是 Flexible —— 窄屏先缩可变的工作区名，固定文案
          // （连接 Github / 选择分支）在 360dp 以上不截断（溢出回归守着）。
          Expanded(
            flex: 3,
            child: _item(
                Icon(CupertinoIcons.folder,
                    size: 15, color: h.textDim),
                workspaceLabel ?? tr('工作区'), onWorkspaceTap,
                dim: false, align: Alignment.centerLeft),
          ),
          Expanded(
            flex: 4,
            child: _item(
                GitHubIcon(
                    size: 15,
                    color: githubAccount == null ? h.textDim : h.text),
                // 三态：
                // · 没连 → 「连接 Github」
                // · 连了没选仓库 → 「@账号」
                // · 选了仓库 → 「仓库名」（用户要的：这里显示仓库名）
                githubAccount == null
                    ? tr('连接 Github')
                    : (githubRepoName ?? '@$githubAccount'),
                onGithubTap,
                dim: false,
                align: Alignment.center),
          ),
          Expanded(
            flex: 3,
            child: _item(
                GitBranchIcon(
                    size: 15,
                    color: onGitTap == null ? h.textFaint : h.textDim),
                // 已知分支就显示分支名（master），否则回退成「选择分支」
                gitBranch ?? tr('选择分支'),
                onGitTap,
                dim: onGitTap == null,
                align: Alignment.centerRight),
          ),
        ],
      ),
    );
  }

  /// 构建信息条中的单个可点击状态项。
  Widget _item(Widget icon, String label, VoidCallback? onTap,
      {required bool dim, required Alignment align}) {
    return Align(
      alignment: align,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: dim ? null : onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: kBodySize,
                      color: dim ? h.textFaint : h.text,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(AppIcons.chevronDown, size: 11, color: h.textFaint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AttachmentRow extends StatelessWidget {
  const _AttachmentRow({
    required this.attachments,
    required this.h,
    this.onRemove,
  });

  final List<HAttachment> attachments;
  final Hue h;
  final void Function(String id)? onRemove;

  /// 构建横向滚动的附件缩略图列表。
  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < attachments.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            if (attachments[i].isImage)
              _ImageThumb(a: attachments[i], h: h, onRemove: onRemove)
            else
              _FileTile(a: attachments[i], h: h, onRemove: onRemove),
          ],
        ],
      ),
    );
  }
}

/// 图片附件：缩略图本体（读不到文件时退回图标砖，绝不崩）
class _ImageThumb extends StatelessWidget {
  const _ImageThumb({required this.a, required this.h, this.onRemove});

  final HAttachment a;
  final Hue h;
  final void Function(String id)? onRemove;

  /// 构建带预览与删除按钮的图片缩略图。
  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // 点缩略图看大图（2026-10-29 用户令：输入框里的待发
        // 图片也要能点开看）；右上 × 仍是移除，互不干扰。
        GestureDetector(
          onTap: () => showImageViewer(context, a.path, name: a.name),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Image.file(
              File(a.path),
              width: 92,
              height: 92,
              fit: BoxFit.cover,
            // 未解码完先占位 88×88：否则宽度塌成 0，右上角的 × 会
            // 落到 Stack 边界外（画得出来但点不中 —— hitTest 先查边界）
            frameBuilder: (_, child, frame, _) => frame == null
                ? Container(
                    width: 92,
                    height: 92,
                    color: h.surface,
                    alignment: Alignment.center,
                    child: Icon(AppIcons.image, size: 26, color: h.textDim),
                  )
                : child,
            errorBuilder: (_, _, _) => Container(
              width: 92,
              height: 92,
              color: h.surface,
              alignment: Alignment.center,
              child: Icon(AppIcons.image, size: 26, color: h.textDim),
            ),
            ),
          ),
        ),
        if (onRemove != null)
          Positioned(
            top: 4,
            right: 4,
            child: _RemoveBadge(h: h, onTap: () => onRemove!(a.id)),
          ),
      ],
    );
  }
}

/// 文件附件：方形 tile（2026-10-26 TRAE 图二式）——
/// 顶部一行扩展名徽标 + 右上 ×，文件名沉到底部一行省略。
/// 不显大小：tile 就这么大，信息密度向参考图看齐。
class _FileTile extends StatelessWidget {
  const _FileTile({required this.a, required this.h, this.onRemove});

  final HAttachment a;
  final Hue h;
  final void Function(String id)? onRemove;

  /// 提取并格式化文件扩展名徽标文本。
  String get _ext {
    final dot = a.name.lastIndexOf('.');
    if (dot <= 0 || dot == a.name.length - 1) return 'FILE';
    final e = a.name.substring(dot + 1).toUpperCase();
    return e.length > 4 ? e.substring(0, 4) : e;
  }

  /// 构建带预览与删除按钮的文件附件卡片。
  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // ★ 2026-12-04（用户要求「发送出去的图片，文件可以点击打开预览」）：
        //   还没发出去的文件也能点开看一眼（图片早已可点）。右上 × 在
        //   Stack 更上层，点删除时不会误触发预览。
        GestureDetector(
          onTap: () => showFilePreview(context, a.path, name: a.name),
          child: Container(
            width: 92,
            height: 96,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: h.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: h.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    border: Border.all(color: h.border),
                    borderRadius: BorderRadius.circular(HRadius.pill),
                  ),
                  child: Text(
                    _ext,
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w700,
                      color: h.textDim,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  a.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: kBodySize, color: h.text),
                ),
              ],
            ),
          ),
        ),
        if (onRemove != null)
          Positioned(
            top: 4,
            right: 4,
            child: _RemoveBadge(h: h, onTap: () => onRemove!(a.id)),
          ),
      ],
    );
  }
}

/// 附件右上角的圆形删除钮（深底白叉，与参考图同式；深色主题自动反色）
class _RemoveBadge extends StatelessWidget {
  const _RemoveBadge({required this.h, required this.onTap});

  final Hue h;
  final VoidCallback onTap;

  /// 构建附件右上角的圆形删除按钮。
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(color: h.text, shape: BoxShape.circle),
        child: Icon(AppIcons.close, size: 12, color: h.bg),
      ),
    );
  }
}


/// **麦克风按钮**（2026-10-28 预留占位；2026-10-29 接真识别）——
/// 与 ＋ 同规格的 38 圆钮（深色提亮一档、浅色沉一档），位置在
/// 权限盾与发送之间。点一次开始录音（变红停止键），再点一次
/// 停录并离线识别、文本填进输入框；行为全在
/// [VoiceInputController]，这里只管长相与状态呈现。生成中禁用
/// （与从前一致），但录音中允许点（那是停录键）。
class _MicButton extends StatelessWidget {
  const _MicButton({
    required this.h,
    required this.enabled,
    required this.onMicTap,
  });

  final Hue h;
  final bool enabled;

  /// 由输入条状态层接管（要抓锚点/收草稿），本组件只管长相与可点性。
  final VoidCallback onMicTap;

  /// 构建随语音输入状态变化的麦克风按钮。
  @override
  Widget build(BuildContext context) {
    final voice = VoiceInputController.shared();
    return AnimatedBuilder(
      animation: voice,
      builder: (context, _) {
        final recording = voice.recording;
        final recognizing = voice.busy;
        final tappable = (enabled || recording) && !recognizing;
        return Pressable(
          borderRadius: BorderRadius.circular(999),
          enabled: tappable,
          child: SizedBox(
            width: 38,
            height: 38,
            child: Material(
              color: recording
                  ? const Color(0xFFFF3B30)
                  : (h.dark ? const Color(0xFF2C2C2E) : h.surfaceAlt),
              shape: const CircleBorder(
                side: BorderSide(color: Colors.transparent),
              ),
              child: InkWell(
                onTap: tappable ? onMicTap : null,
                customBorder: const CircleBorder(),
                child: recognizing
                    ? CupertinoActivityIndicator(
                        radius: 9,
                        color: h.textDim,
                      )
                    : Icon(
                        recording ? AppIcons.stop : AppIcons.mic,
                        size: 19,
                        color: recording ? Colors.white : h.textDim,
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// **录音中的轻量提示**（T0-1d）—— 输入卡内一行小字，不是整屏 loading。
///
/// 红点 = 正在收音（与麦克风按钮的录音红同一个色值 `#FF3B30`，取自
/// 现有录音态样式）；识别收尾时换成弱化点，文字始终是「正在识别…」。
class _VoiceDraftHint extends StatelessWidget {
  const _VoiceDraftHint({required this.h, required this.recognizing});

  final Hue h;
  final bool recognizing;

  /// 构建录音与语音识别中的轻量提示条。
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.lg, HSpace.sm, HSpace.lg, 0),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: recognizing ? h.textFaint : const Color(0xFFFF3B30),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(tr('正在识别…'), style: HTxt.body.copyWith(color: h.textDim)),
        ],
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.enabled,
    required this.busy,
    required this.stopLabel,
    required this.h,
    required this.onTap,
    this.hasContent = false,
  });

  final bool enabled;
  final bool busy;

  /// true = 显示**停止**（当前会话在跑）；false = 显示**等待**（别的会话在跑）
  final bool stopLabel;

  final Hue h;
  final VoidCallback onTap;

  /// **输入框里有没有内容**（2026-10-13 用户要求）。
  ///
  /// 用户原话：「上面消息在处理的时候，我要发送第二轮消息，
  /// 但是这个发送按钮还是暂停按钮，所以要有一个逻辑，
  /// **输入框里有字的时候，暂停按钮变成发送按钮**」。
  ///
  /// 忙 + 有内容 = 用户在**排队**，不是想停 → 显示**发送**；
  /// 忙 + 无内容 = 用户想**停止** → 显示**停止**。
  /// 视觉与点击行为必须一致 —— 图标说了什么，点下去就做什么。
  final bool hasContent;

  /// 构建兼顾发送、停止与等待语义的操作按钮。
  @override
  Widget build(BuildContext context) {
    final active = enabled || busy;
    return Pressable(
      borderRadius: BorderRadius.circular(999),
      enabled: active,
      child: AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      // 图二的发送圆与 ＋/麦克风同量级；46 在小底行里
      // 明显抢眼（用户实报「怎么还这么大」）
      width: 38,
      height: 38,
      // ★ 圆形 + 恒黑底白箭头（2026-10-26 对图二定）：不再随可用态
      // 变灰 —— 图二的发送键永远是主色实心圆。深色下 h.text 是白，
      // 即白底黑箭头（反色），同样恒定。
      decoration: BoxDecoration(
        color: h.text,
        shape: BoxShape.circle,
        border: Border.all(color: h.text),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Icon(
            // ★ 三态（2026-10-13，用户要求"有字时变发送"）：
            //   · 忙 + 输入框有内容 → **发送**（这条会排队/插话，不是停止）
            //   · 忙 + 无内容 + 当前会话在跑 → **停止**
            //   · 忙 + 无内容 + 别的会话在跑 → **沙漏**（不是这里在跑）
            //   · 空闲 → 发送
            busy && !hasContent
                ? (stopLabel
                    ? AppIcons.stop
                    : CupertinoIcons.hourglass)
                : AppIcons.send,
            size: 19,
            color: h.dark ? const Color(0xFF0A0A0B) : Colors.white,
          ),
        ),
      ),
    ),
    );
  }
}

/// **圆形按钮**（`+`）—— 参考图：加号是圆的。
class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.icon,
    required this.h,
    this.onTap,
  });

  final IconData icon;
  final Hue h;
  final VoidCallback? onTap;

  /// 构建通用圆形图标按钮。
  @override
  Widget build(BuildContext context) {
    final active = onTap != null;
    return Pressable(
      borderRadius: BorderRadius.circular(999),
      enabled: active,
      child: SizedBox(
      // 图二的 ＋ 是小圆钮（38）带浅灰底，与白色卡面拉开层次
      width: 38,
      height: 38,
      child: Material(
        // 深色卡面本身就是 surfaceAlt，钮底同色会消失 → 提亮一档
        color: h.dark ? const Color(0xFF2C2C2E) : h.surfaceAlt,
        shape: const CircleBorder(
          side: BorderSide(color: Colors.transparent),
        ),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Icon(
            icon,
            size: 19,
            color: active ? h.textDim : h.textFaint,
          ),
        ),
      ),
    ),
    );
  }
}

/// **权限图标按钮** —— 参考图：只显示图标，点击弹权限选择框。
///
/// 图标随档位变化（盾牌 / 警告），需要提权的档位用警示色 ——
/// 一眼看出"当前状态要不要小心"，不用点开才知道。
class _PermissionIconButton extends StatelessWidget {
  const _PermissionIconButton({
    required this.permission,
    required this.h,
    required this.enabled,
    required this.onPicked,
  });

  final PermissionMode permission;
  final Hue h;
  final bool enabled;
  final ValueChanged<PermissionMode>? onPicked;

  /// 打开权限审批模式选择抽屉。
  Future<void> _open(BuildContext context) async {
    // ★ 审批模式抽屉（原型 10，2026-10-25 重做）：三档自定义行 +
    //   点「完全访问」在同一位置叠出二次确认抽屉（不先关再开）。
    //   实现在 bw_approval.dart 的 showApprovalModeSheet —— 安全
    //   语义不变：确认前不回调、取消 = 什么都不改。
    await showApprovalModeSheet(
      context,
      current: permission,
      onPicked: (m) => onPicked?.call(m),
    );
  }

  /// 构建当前权限档位对应的图标按钮。
  @override
  Widget build(BuildContext context) {
    return Pressable(
      borderRadius: BorderRadius.circular(999),
      enabled: enabled,
      child: SizedBox(
      width: 38,
      height: 38,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? () => _open(context) : null,
          customBorder: const CircleBorder(),
          child: Icon(
            // 三档三枚图标（用户指定）—— 与权限菜单每行的图标一致。
            // 完全访问额外用警示色：一眼看出"当前状态要小心"。
            permission.icon,
            size: 22,
            color: permission.requiresElevation
                ? HColors.warnOn(h.dark)
                : h.textDim,
          ),
        ),
      ),
    ),
    );
  }
}

/// **模型选择框** —— 两枚并排胶囊（原型 01）：[模型名 ▾] [思考 · 高]，
/// 点任意一枚都打开模型与思考半抽屉（原型 09，见 bw_model_sheet.dart）。
class _ModelSelector extends StatelessWidget {
  const _ModelSelector({
    required this.label,
    required this.reasoningLevel,
    required this.h,
    required this.onTap,
    required this.onReasoningLevelChanged,
    required this.providers,
    required this.activeProviderId,
    this.currentProviderId,
    required this.onProviderSelected,
    this.onOpenModelCatalog,
    this.maxTextWidth = 200,
  });

  /// 模型名最大宽度（由底行按「不超过输入框一半」传入，2026-10-26
  /// 用户令：胶囊自适应长度、超长走省略号）
  final double maxTextWidth;

  final String? label;
  final ReasoningLevel reasoningLevel;
  final Hue h;
  final VoidCallback? onTap;

  /// 用户在弹出列表里改了推理等级
  final ValueChanged<ReasoningLevel>? onReasoningLevelChanged;


  /// 全部 provider（弹层里列出；已配置的才可选中）
  final List<ModelProviderConfig> providers;

  /// 当前选中的 provider id（用户显式点选过才有值）
  final String? activeProviderId;

  /// 当前**实际生效**的 provider id（见 [InputBar.currentProviderId]）
  final String? currentProviderId;

  /// 用户选中了某个 provider
  final ValueChanged<String>? onProviderSelected;

  /// **点进 provider 的模型目录选模型**（2026-10-14，用户要求：
  /// 「选择基元律动来当模型用是可以点进去选择模型的」）——
  /// 弹层里点配了目录的 provider 时触发
  final ValueChanged<String>? onOpenModelCatalog;

  /// 点击模型框 → 模型与思考半抽屉（原型 09，实现在
  /// bw_model_sheet.dart 的 showModelSheet）。旧版弹层是服务商
  /// Cupertino 列表 + 内嵌分段，与原型不是同一套版式，2026-10-25
  /// 按用户「严格按原型图」整体迁出重做；选择语义（点选即生效、
  /// 同档不回调、目录两层、未配置不渲染）一条不变。
  Future<void> _open(BuildContext context) async {
    await showModelSheet(
      context,
      providers: providers,
      activeProviderId: activeProviderId,
      currentProviderId: currentProviderId,
      reasoningLevel: reasoningLevel,
      onProviderSelected: onProviderSelected,
      onOpenModelCatalog: onOpenModelCatalog,
      onReasoningLevelChanged: onReasoningLevelChanged,
    );
  }

  /// 构建显示当前模型名称的选择胶囊按钮。
  @override
  Widget build(BuildContext context) {
    final name = (label == null || label!.isEmpty) ? tr('模型') : label!;
    // ★ 结构对齐盾牌按钮（_PermissionIconButton —— 真机已验证可点）：
    //   SizedBox > Material(transparent) > InkWell > 内容。
    //   之前 GestureDetector(opaque)+Container(带 boxShadow) 在真机上
    //   tap 无响应（连 onTapDown 都没到 —— 有透明遮挡/竞技场差异），
    //   widget 测试却通过。改用与**对照组（盾牌）完全相同**的结构。
    // 胶囊外形（2026-10-26 TRAE 式）：浅灰实心、无边框无投影 ——
    // 卡面是 surfaceAlt，胶囊用 surface 正好沉一档。
    BoxDecoration pillDeco() => BoxDecoration(
          // 深色卡面 = surfaceAlt，胶囊同色看不见 → 提亮一档（2C2C2E）
          color: h.dark ? const Color(0xFF2C2C2E) : h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.pill),
        );
    // 单枚胶囊：模型名 + ⌄（思考等级在模型抽屉里调，胶囊上不再显）。
    // 名字躺在 Flexible 里才能真收缩，宽度不足走省略号。
    return Pressable(
      borderRadius: BorderRadius.circular(999),
      child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _open(context),
        borderRadius: BorderRadius.circular(HRadius.pill),
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: pillDeco(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxTextWidth),
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: kBodySize, color: h.text),
                  ),
                ),
              ),
              // （⌄ 已去掉 —— 2026-10-26 用户令：胶囊就纯粹包裹住
              // 模型名，像 TRAE 那样，不带下拉箭头）
            ],
          ),
        ),
      ),
    ),
    );
  }
}

/// **权限三档的图标**（2026-10-12，用户给的三张参考小图）：
/// - 手动审批 = 纯盾牌（逐条确认，最安全）
/// - 工作区内修改 = 盾牌+月牙（半自动）
/// - 完全访问 = 感叹号（无拦截，风险）
///
/// 放展示层而非 `models/`：图标是 UI 概念，
/// `models/` 不 import Flutter（与 `:core` 不 import android 同理）。
extension PermissionModeIcon on PermissionMode {
  /// 用户给的三张参考小图（盾+勾 / 盾+管理 / 盾+叹号）——
  /// Cupertino 化后仍用同族盾牌图形（2026-10-22）：
  /// · 手动审批  = checkmark_shield（盾+勾）—— 逐条人工批准，图形完全一致
  /// · 工作区内  = lock_shield（盾+锁）—— Cupertino 无"盾+笔"，
  ///   这是语义最近的（受控放行），已向用户说明是近似
  /// · 完全访问  = exclamationmark_shield（盾+叹号）—— 与参考图3完全一致
  IconData get icon => switch (this) {
        PermissionMode.manual => CupertinoIcons.checkmark_shield,
        PermissionMode.workspaceAuto => AppIcons.shield,
        PermissionMode.fullAccess => CupertinoIcons.exclamationmark_shield,
      };
}


/// **一条排队待发的消息**（2026-10-13，按用户参考图）。
///
/// ```
/// ╭────────────────────────────────────────────────╮
/// │ 💬 这是排队任务            ⧉      🗑      ↑    │
/// ╰────────────────────────────────────────────────╯
/// ```
///
/// ## 三个动作的语义（不能混）
///
/// | 图标 | 语义 | 是否打断当前运行 |
/// |---|---|---|
/// | ⧉ | **置顶**（让它下一个发） | ❌ 不打断，等当前跑完 |
/// | 🗑 | 删除这条 | ❌ |
/// | ↑ | **立即发送** | ✅ **打断当前运行**再发 |
///
/// 置顶与立即发送必须区分：前者是"排到最前"，后者是"现在就插话"。
/// 参考图把它们并列放，但含义不同 —— 实现里分成两个回调。
class _QueuedRow extends StatelessWidget {
  const _QueuedRow({
    required this.h,
    required this.text,
    required this.onSendNow,
    required this.onRemove,
    required this.onPin,
    required this.onEdit,
    required this.canPin,
  });

  final Hue h;
  final String text;
  final VoidCallback? onSendNow;
  final VoidCallback? onRemove;
  final VoidCallback? onPin;

  /// 编辑本条（2026-10-30）：点 ✎ 打开上层编辑抽屉
  final VoidCallback? onEdit;

  /// 已在队首时"置顶"没有意义 —— 不画那个按钮
  final bool canPin;

  /// 构建单条排队待发消息及其操作按钮行。
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.md, 0, HSpace.md, HSpace.xs),
      child: Container(
        decoration: BoxDecoration(
          color: h.surface,
          borderRadius: BorderRadius.circular(HRadius.xl),
          border: Border.all(color: h.border),
          boxShadow: [
            // 与输入容器同款投影 —— 看起来是输入区的一部分
            BoxShadow(
              color: Colors.black.withValues(alpha: h.dark ? 0.30 : 0.08),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            const SizedBox(width: HSpace.md),
            // 💬 —— 用「排队」语义的图标，不是聊天气泡（避免与消息混淆）
            Icon(AppIcons.clock, size: 16, color: h.textFaint),
            const SizedBox(width: HSpace.sm),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: HSpace.md),
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: kBodySize, color: h.text),
                ),
              ),
            ),
            if (canPin && onPin != null)
              _iconBtn(
                  CupertinoIcons.arrow_up_to_line, tr('置顶（下一个发）'), onPin!),
            if (onEdit != null)
              _iconBtn(CupertinoIcons.pencil, tr('编辑'), onEdit!),
            if (onRemove != null)
              _iconBtn(AppIcons.trash, tr('删除'), onRemove!),
            if (onSendNow != null)
              _iconBtn(AppIcons.send, tr('立即发送（打断当前任务）'),
                  onSendNow!, accent: true),
            const SizedBox(width: HSpace.xs),
          ],
        ),
      ),
    );
  }

  /// 构建排队行右侧的带提示图标按钮。
  Widget _iconBtn(IconData icon, String tip, VoidCallback onTap,
      {bool accent = false}) {
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(
            icon,
            size: 18,
            color: accent ? h.accent : h.textDim,
          ),
        ),
      ),
    );
  }
}
/// **旋转流光描边**（2026-10-26，用户定：输入框在会话生成时带
/// 动态弥散光晕边框）：一条渐变光弧沿圆角矩形边框缓慢旋转
/// （SweepGradient + GradientRotation），黑白主题下是单色微光，
/// 极光/活力主题下用主题的光晕色组。
/// 生成中流光描边 + 弥散光晕共用的彩虹色带（2026-10-26 用户指定
/// 试彩虹色：原单色/主题色「看不清」）。首尾同色，SweepGradient
/// 整圈旋转时接缝不跳。
const List<Color> kRainbowGlow = [
  Color(0xFFFF3B30),
  Color(0xFFFF9500),
  Color(0xFFFFCC00),
  Color(0xFF34C759),
  Color(0xFF32ADE6),
  Color(0xFF007AFF),
  Color(0xFFAF52DE),
  Color(0xFFFF2D92),
  Color(0xFFFF3B30),
];

class _FlowBorderPainter extends CustomPainter {
  _FlowBorderPainter({
    required this.progress,
    required this.radius,
    required this.colors,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final double radius;
  final List<Color> colors;

  /// 绘制输入卡边缘的旋转流光渐变描边。
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final c0 = colors.first;
    final sweep = colors.length >= 2
        ? [
            c0.withValues(alpha: 0),
            c0.withValues(alpha: 0.55),
            colors[1].withValues(alpha: 0.55),
            colors[1].withValues(alpha: 0),
            c0.withValues(alpha: 0.30),
            c0.withValues(alpha: 0),
          ]
        : [
            c0.withValues(alpha: 0),
            c0.withValues(alpha: 0.50),
            c0.withValues(alpha: 0),
            c0.withValues(alpha: 0.26),
            c0.withValues(alpha: 0),
          ];
    final gradient = SweepGradient(
      transform: GradientRotation(progress.value * 2 * math.pi),
      colors: sweep,
    );
    final paint = Paint()
      ..shader = gradient.createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius)),
      paint,
    );
  }

  /// 判断流光圆角或颜色变化时是否需要重绘。
  @override
  bool shouldRepaint(_FlowBorderPainter old) =>
      old.radius != radius || old.colors != colors;
}

// ============================================================================
// 运行中切档提示（2026-10-29 第 5 条 P1）
// ============================================================================

/// 提示条文案。
///
/// ⚠️ 措辞要求（用户原话）：**不许说"已生效"** —— 档位在 run 开始时就快照了，
/// 这一轮用的还是旧档位，只有下一轮才是新档位。
const String kRunTierNoticeText = '本轮已开始，新档位从下次运行生效';

/// 运行中切档**要不要提示**（纯函数，便于单测）。
///
/// 三条同时成立才提示：
/// 1. 档位**真的变了**（`from != to`）—— 重复选同一档不打扰用户；
/// 2. 当前会话**确实有 run 在跑**（`runInFlight`）—— 没在跑就是"立即生效"，
///    提示反而是假信息；
/// 3. 调用方只在档位**确认生效之后**才调它（"完全访问"的二次确认取消 ⇒
///    `onPicked` 根本不会触发 ⇒ 不会走到这里）。
bool shouldShowRunTierNotice({
  required PermissionMode from,
  required PermissionMode to,
  required bool runInFlight,
}) =>
    from != to && runInFlight;

/// 输入卡上方的「运行中切档」提示条：一条可关闭的浅色横幅。
class _RunTierNotice extends StatelessWidget {
  const _RunTierNotice({
    required this.h,
    required this.text,
    required this.onDismiss,
  });

  final Hue h;
  final String text;
  final VoidCallback? onDismiss;

  /// 构建输入卡上方可关闭的切档提示横幅。
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        HSpace.md,
        HSpace.xs,
        HSpace.md,
        0,
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(HSpace.sm + 2, 6, 4, 6),
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.md),
          border: Border.all(color: h.border),
        ),
        child: Row(
          children: [
            Icon(CupertinoIcons.info_circle, size: 14, color: h.textFaint),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                // ★ v0.5.1：切档提示的文案由上层传（常量 kRunTierNoticeText
                //   仍保持中文原文，作词条 key），这里按词条翻译。
                tr(text),
                style: TextStyle(
                  fontSize: kBodySize,
                  height: 1.35,
                  color: h.textDim,
                ),
              ),
            ),
            // 关闭键：可点区域给足（真机手指），视觉仍克制
            SizedBox(
              width: 30,
              height: 26,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onDismiss,
                  child: Icon(
                    CupertinoIcons.xmark,
                    size: 13,
                    color: h.textFaint,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
