import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
// 只为 `ScrollPosition.userScrollDirection` 的类型（[ScrollDirection]）——
// 判断"用户手势是否在途"用（见 [_ChatScreenState._scrollToBottom]）。
// material/cupertino 都不导出它，不 import 就是 undefined_identifier。
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:heracles_backend/heracles_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/attachment.dart';
import '../models/pet_sprite.dart';
import '../models/jev.dart';
import '../models/message.dart';
import '../models/session_usage.dart';
import '../models/settings.dart';
import '../models/view_options.dart';
import '../models/workspace.dart';
import '../services/agent_bridge.dart';
import '../services/custom_mode_store.dart';
import '../services/perf_baseline_telemetry.dart';
import '../services/friendly_error.dart';
import '../services/goal_service.dart';
import '../services/usage_math.dart';
import '../services/skills_service.dart';
import '../services/device_capabilities.dart';
import '../services/jev_service.dart';
import '../services/model_context_table.dart';
import '../services/session_store.dart';
import '../services/settings_controller.dart';
import '../services/pet_pixelizer.dart';
import '../services/workspace_checkpoint.dart';
import '../theme/adaptive_layout.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/pressable.dart';
import 'settings_screen.dart';
import 'automation_screen.dart';
import 'custom_mode_screen.dart';
import 'group_chat_screen.dart';
import 'mcp_screen.dart';
import 'skills_screen.dart';
import 'archived_sessions_screen.dart';
import 'jev_settings_screen.dart';
import '../widgets/bw_topbar.dart';
import '../widgets/declarative_feature_view.dart';
import '../services/sub_agent_controller.dart';
import '../widgets/sub_agent_bar.dart';
import '../widgets/decision_panel.dart';
import '../widgets/background_tasks_sheet.dart';
import '../widgets/bw_usage_sheet.dart';
import '../widgets/github_connect_sheet.dart';
import '../widgets/git_panel.dart';
import '../widgets/git_branch_sheet.dart';
import '../widgets/github_repo_sheet.dart';
import '../services/github_auth.dart';
import '../services/git_service.dart';
import '../services/github_config.dart';
import '../widgets/bw_approval.dart';
import '../widgets/bw_model_sheet.dart' show showModelCatalogSheet;
import '../widgets/subagent_card.dart';
import '../widgets/terminal_sheet.dart';
import '../widgets/workbench_drawer.dart';
import '../widgets/workbench_pane.dart';
import '../widgets/pixel_pet_overlay.dart';
import '../widgets/chat_plus_sheet.dart';
import '../services/voice_tts.dart';
import 'voice_call_screen.dart';
import '../widgets/in_app_browser_sheet.dart';
import '../widgets/run_stop_banner.dart';
import '../widgets/themed_background.dart';
import '../widgets/input_bar.dart';
import '../widgets/h_bubble_notice.dart';
import '../widgets/h_text_field.dart';
import '../widgets/input_mention_menu.dart';
import '../widgets/message_row.dart';
import '../widgets/tool_call_card.dart'
    show
        MarkdownImageScope,
        ToolGroupRow,
        friendlyToolName,
        kStepRowHPad;
import '../widgets/workspace_files_sheet.dart';
import '../widgets/workspace_drawer.dart';

import 'package:heracles/i18n/l10n.dart';

/// 会话主屏 —— 默认首屏（`06-UI界面设计.md` §6.1）。
///
/// ## 概念模型（2026-10-10 修正）
///
/// ```
/// 工作区 = 用户【选择的一个已有文件夹】
///    ├── 在里面直接发消息 → 自动新建会话
///    └── 会话 ⋯重命名 / 🗑删除 / ⭐收藏 / 📦归档
/// ```
///
/// 核心逻辑全部在 Kotlin（`15-前端选型与通道协议.md` §2 的硬约束）。
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.settings,
    this.autoBootstrapDefaultWorkspace = true,
  });

  final SettingsController settings;

  /// P1（开箱免选工作区）：首次启动且尚无工作区时自动静默创建内置默认工作区。
  /// 用户主动删除后不再重建；特定单测可显式置 false 以测空工作区手动路径。
  final bool autoBootstrapDefaultWorkspace;

  /// 创建聊天主屏对应的状态实例。
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _scroll = ScrollController();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _chatBodyKey = GlobalKey();
  final _bridge = AgentBridge();
  final _privacyRedactor = PrivacyRedactor();

  // ---- 平板多栏工作台状态（仅 Medium / Expanded 生效，手机 Compact 零侵入）----
  /// null 表示跟随断点默认：Expanded 常驻展开、Medium 默认收起。
  bool? _tabletLeftOpen;
  bool _tabletWorkbenchOpen = false;
  bool _tabletWorkbenchSwapped = false;
  WorkbenchTool _tabletWorkbenchTool = WorkbenchTool.files;
  double _tabletWorkbenchFraction = AdaptiveLayout.defaultWorkbenchFraction;

  bool _isTabletLeftVisible(LayoutTier tier) {
    if (tier == LayoutTier.compact) return false;
    return _tabletLeftOpen ?? (tier == LayoutTier.expanded);
  }

  void _toggleTabletLeft(LayoutTier tier, {bool forceOpen = false}) {
    final currentlyOpen = _isTabletLeftVisible(tier);
    final next = forceOpen ? true : !currentlyOpen;
    setState(() {
      _tabletLeftOpen = next;
      // Medium 档左右互斥：打开左栏时自动收起右栏
      if (tier == LayoutTier.medium && next && _tabletWorkbenchOpen) {
        _tabletWorkbenchOpen = false;
        _tabletWorkbenchSwapped = false;
      }
    });
    if (next && !_loading) {
      _reload(silent: true);
    }
  }

  void _toggleTabletWorkbench(LayoutTier tier, {bool? forceOpen}) {
    final next = forceOpen ?? !_tabletWorkbenchOpen;
    setState(() {
      _tabletWorkbenchOpen = next;
      if (!next) {
        _tabletWorkbenchSwapped = false;
      } else if (tier == LayoutTier.medium) {
        // Medium 档左右互斥：打开右栏时自动收起左栏
        _tabletLeftOpen = false;
      }
    });
  }

  void _toggleTabletSwap() {
    setState(() {
      _tabletWorkbenchSwapped = !_tabletWorkbenchSwapped;
    });
  }

  /// **已连接的 GitHub 账号**（`null` = 没连）。
  ///
  /// ## 为什么这个状态必须在这个层（2026-10-28 真机发现的缺陷）
  ///
  /// 第一版把「连接 Github」这个标签**写死在 input_bar 里**。真机上
  /// 授权成功、token 也存进 secure storage 了，**但底部仍然显示
  /// 「连接 Github」** —— 用户以为没连上，会再点一次。
  ///
  /// 那是典型的**假信息**：状态变了，UI 没跟上。
  ///
  /// 现在的数据流：
  /// ```
  /// 启动时  GitHubAuth.readLogin()  → _githubAccount
  /// 连接成功 showGitHubConnectSheet 返回 true → fetchUser() → setState
  /// 断开    signOut() → _githubAccount = null
  /// ```
  String? _githubAccount;

  /// **当前选中的 GitHub 仓库名**（`null` = 没选，底部显示"工作区"）。
  ///
  /// 2026-10-28 用户要求：「选择仓库……然后下面的显示仓库名」。
  /// 选了仓库之后底部第一格显示它，用户才知道自己正在操作哪个仓库。
  String? _githubRepoName;

  /// **当前分支名**（`null` = 未知，底部第三格显示「选择分支」）。
  ///
  /// 2026-10-28 用户要求：底部第三格应该显示 `master` 这样的**分支名**，
  /// 而不是固定文案「选择分支」—— 用户需要一眼看到自己在哪个分支上。
  String? _gitBranch;

  /// 缓存的工作区根路径（避免每次点第三格都过通道，2026-10-28 提速）。
  String? _wsRootCached;

  /// 远端分支缓存（`owner/repo` → 分支名 + 取到的时间）。
  ///
  /// 60 秒内重复打开「选择分支」直接用缓存 —— 否则每次都要打一次
  /// GitHub API，网络一慢面板就像卡住。
  final Map<String, ({List<String> names, DateTime at})> _remoteBranchCache =
      {};


  /// **当前 git 操作的目标路径**（2026-10-28）。
  ///
  /// 默认 null = 用工作区根。选了某个 GitHub 仓库并克隆之后指向
  /// `<工作区>/<仓库名>` —— 否则「选择分支」「提交」会作用在工作区根上，
  /// 而用户刚选的是那个仓库，看起来就像"点了没反应"。
  String? _gitRepoPath;

  /// GitHub 认证门面（**会话级单例**：它只是 secure storage + dio 的薄封装，
  /// 无状态；每次 new 也没问题，但复用能少建几个 dio 实例）。
  final _githubAuth = GitHubAuth(clientId: GitHubConfig.clientId);

  /// 点信息条的「连接 Github」/「@用户名」。
  ///
  /// ## 为什么是"先判连接状态再决定弹什么"（2026-10-28 用户指出）
  ///
  /// > 我现在已经连上了，我点击 github，怎么还要跳授权码？
  ///
  /// 第一版只有一个动作：弹连接面板。于是**已连上的用户点它就又看到一个
  /// 8 位验证码** —— 完全莫名其妙。
  ///
  /// 现在两个分支：
  /// · 未连接 → 连接面板（Device Flow）
  /// · 已连接 → **选择仓库面板**（搜索框 + 仓库列表 + 点选克隆）
  ///
  /// ## 为什么抽成 State 方法而不是内联闭包
  ///
  /// 内联闭包里的 `context` 会被分析器当成 build 的局部变量，
  /// 于是 `mounted` 被判为"unrelated check"（`use_build_context_synchronously`）。
  /// 抽成方法后 `context` 就是 `State.context`，检查关系成立 —— 这不是
  /// 为了消 lint，是因为**语义确实更清楚**。
  Future<void> _onGithubTap() async {
    final connected = await _githubAuth.isConnected();
    if (!mounted) return;

    // ---------- 分支 1：还没连 ----------
    if (!connected) {
      final ok = await showGitHubConnectSheet(context);
      if (!ok || !mounted) return;
      final user = await _githubAuth.fetchUser();
      if (!mounted) return;
      final cached = await _githubAuth.readLogin();
      if (!mounted) return;
      setState(() {
        _githubAccount =
            user?.login ?? (cached.isNotEmpty ? cached : '已连接');
      });
      return;
    }

    // ---------- 分支 2：已连接 ⇒ 选仓库 ----------
    final ws = await _bridge.ensureAppWorkspace();
    final path = (ws?['path'] as String?) ?? '';
    if (!mounted) return;
    if (path.isEmpty) {
      // 不弹气泡（2026-10-28 用户要求）；极端情况，留日志排查
      debugPrint('GITHUB| 拿不到工作区路径');
      return;
    }
    final choice =
        await showGitHubRepoSheet(context, workspacePath: path);
    if (choice == null || !mounted) return;

    // 选中即生效 —— **这里不克隆**（2026-10-28 用户纠正）。
    //
    // 之前这段的文案是「已克隆 X，已切换到这个仓库」，但代码里根本没有克隆，
    // 只是在设 `_gitRepoPath` ⇒ **文案撒谎**。用户看到"已克隆"会以为
    // 文件已经下来了，去文件管理器里找不到。
    //
    // 现在：
    // · `_githubRepoName` ⇒ 底部第一格显示仓库名（用户要求）
    // · `_gitRepoPath`    ⇒ git 面板作用于这个仓库
    // · 文案如实说明「还没下载」时该怎么办
    setState(() {
      _githubRepoName = choice.repo.name;
      _gitRepoPath = choice.localPath;
    });
    // 持久化：否则每次开 App 都得重选一次（2026-10-28）
    unawaited(_saveSelectedRepo(choice.repo.name, choice.localPath));
    // ⚠️ **不自动下载**（2026-10-28 用户裁定：让用户自己下载克隆）。
    // 选择是选择，下载是下载 —— 下载入口在仓库列表行尾的 ↓，
    // 以及「版本控制」面板里的「下载到手机」。
    unawaited(_refreshGitBranch());
    // ⚠️ **这里刻意不弹 toast**（2026-10-28 用户反馈「上面怎么还有气泡通知」）。
    //
    // 选中仓库的效果**已经直接显示在界面上了**：顶部标题栏和底部信息条
    // 第一格都变成仓库名。再弹一个顶部气泡是重复告知，而且挡住内容。
    //
    // 唯一需要额外说明的是"本地还没有下载" —— 那件事放在「选择分支」面板里
    // 说（用户点进去才需要知道能不能操作），不在这里打断他。
  }

  // ---- 已选仓库的持久化（2026-10-28）----
  //
  // 为什么存：选中仓库是**跨会话的用户意图**，不是临时状态。
  // 不存的话每次冷启动都退回「工作区」，用户以为自己的选择丢了。
  //
  // 存两个值（名字 + 路径）：名字给 UI 显示，路径给 git 面板用。
  // 路径为空的旧数据直接忽略，不让它产生半残状态。
  static const _kRepoName = 'github.selectedRepo.name';
  static const _kRepoPath = 'github.selectedRepo.path';

  /// 持久化保存当前选中的 GitHub 仓库名与本地路径。
  Future<void> _saveSelectedRepo(String name, String path) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kRepoName, name);
      await sp.setString(_kRepoPath, path);
    } catch (_) {
      // 存不下不影响本次使用（只是下次要重选）
    }
  }

  /// 从本地存储恢复上次选中的 GitHub 仓库并刷新分支信息。
  Future<void> _restoreSelectedRepo() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final name = sp.getString(_kRepoName);
      final path = sp.getString(_kRepoPath);
      if (name == null || name.isEmpty) return;
      if (path == null || path.isEmpty) return;
      if (!mounted) return;
      setState(() {
        _githubRepoName = name;
        _gitRepoPath = path;
      });
      // ★ 必须**等 setState 铺开之后**再读分支（2026-10-28 真机 bug）
      //
      // 之前在 initState 里并发调 `_restoreSelectedRepo()` 和
      // `_refreshGitBranch()` —— 两个 async 函数没有先后保证，刷新先跑时
      // `_gitRepoPath` 还是 null ⇒ 第三格永远显示「选择分支」，
      // 即使仓库已经下载好了（真机现象：磁盘上 HEAD 已经是 main）。
      //
      // 现在把刷新挂在恢复**之后**，顺序确定。
      await _refreshGitBranch();
    } catch (_) {
      // 读不到就当没选过
    }
  }

  /// 点底部第三格：**直接弹「选择分支」面板**（Trae 样式）。
  ///
  /// ## 分支来源（按优先级）
  ///
  /// 1. 仓库已下载到手机 ⇒ 本地分支（真实可切）
  /// 2. 仓库没下载 ⇒ 远端分支（只读，点了会先提示下载）
  ///
  /// 没选定仓库时用工作区根。
  Future<void> _onGitTap() async {
    // ★ 一切为了让面板**立刻出现**（2026-10-28 用户反馈"弹抽屉有点慢"）
    //
    // 旧顺序：过通道拿工作区 → 判断是不是仓库 → 读分支 → 打 GitHub API
    //        → 才弹面板。仓库没下载时中间有网络请求，用户看到"点了没反应"。
    //
    // 新顺序：能立刻确定目标路径就直接弹面板，分支数据交给面板里的
    //        `loader` 异步加载（面板骨架先出来，列表位显示"读取分支…"）。
    final target = _gitRepoPath ?? _wsRootCached;
    if (target != null) {
      await _showBranchPicker(target);
      return;
    }
    // 只有「不知道工作区路径」这一种情况才需要先过通道（且只发生一次）
    final ws = await _bridge.ensureAppWorkspace();
    final wsRoot = (ws?['path'] as String?) ?? '';
    if (!mounted) return;
    if (wsRoot.isEmpty) {
      debugPrint('GIT| 拿不到工作区路径');
      return;
    }
    _wsRootCached = wsRoot;
    await _showBranchPicker(_gitRepoPath ?? wsRoot);
  }

  /// 弹「选择分支」面板（数据在面板内异步加载）。
  Future<void> _showBranchPicker(String target) async {
    final full = (_githubRepoName != null && _githubAccount != null)
        ? '$_githubAccount/$_githubRepoName'
        : null;
    const git = GitService();

    // 先判"是不是本地仓库"很快（一次 stat），但仍放进 loader —— 保证
    // 面板先出来。判断结果决定去读本地分支还是远端分支。
    final picked = await showGitBranchSheet(
      context,
      // 当前分支从状态里同步拿：✓ 不用等加载就显示
      current: _gitBranch,
      // 「提交与推送」出口：面板返回哨兵后由本方法开版本控制面板
      onAdvanced: () {},
      loader: () async {
        var local = false;
        try {
          local = await git.isRepository(target);
        } catch (_) {
          local = false;
        }
        if (local) {
          final out = <String>[];
          final br = await git.branches(target);
          if (br is CapabilitySuccess) {
            for (final line in br.data.split('\n')) {
              final t = line.trim();
              if (!t.startsWith('- ')) continue;
              out.add(t.substring(2).split('  ').first.trim());
            }
          }
          return out;
        }
        // 本地没有：列远端分支（缓存 60s，重复打开不再等网络）
        if (full == null) return const <String>[];
        final cached = _remoteBranchCache[full];
        if (cached != null &&
            DateTime.now().difference(cached.at) <
                const Duration(seconds: 60)) {
          return cached.names;
        }
        final remote = await _githubAuth.listRemoteBranches(full);
        final names = remote ?? const <String>[];
        if (names.isNotEmpty) {
          _remoteBranchCache[full] =
              (names: names, at: DateTime.now());
        }
        return names;
      },
    );
    if (!mounted) return;
    if (picked == null) return;
    // 「提交与推送」：面板已关闭，现在开版本控制面板（顺序确定）
    if (picked == gitBranchSheetAdvanced) {
      await showGitPanel(
        context,
        workspacePath: target,
        repoFullName: full,
      );
      if (mounted) unawaited(_refreshGitBranch());
      return;
    }

    // 「新建分支」：弹文本输入（复用既有 showBwTextInputSheet）
    if (picked == gitBranchSheetCreate) {
      var local2 = false;
      try {
        local2 = await git.isRepository(target);
      } catch (_) {}
      if (!mounted) return;
      if (!local2) {
        showIosToast(context, tr('这个仓库还没下载到手机'));
        return;
      }
      final name = await showBwTextInputSheet(
        context,
        title: tr('新建分支'),
        placeholder: tr('分支名，例如 feature/login'),
        confirmLabel: tr('创建并切换'),
      );
      if (name == null || name.trim().isEmpty || !mounted) return;
      final r2 = await git.checkout(target, branch: name.trim(), create: true);
      if (!mounted) return;
      if (r2 is CapabilityFailure) {
        showIosToast(context, r2.reason);
      } else {
        showIosToast(context, '已创建并切到 ${name.trim()}');
      }
      unawaited(_refreshGitBranch());
      return;
    }

    // 本地仓库才真切换；远端分支只提示先下载
    var local = false;
    try {
      local = await git.isRepository(target);
    } catch (_) {
      local = false;
    }
    if (!mounted) return;
    if (!local) {
      // 不弹气泡：直接开「版本控制」面板，那里内联写着"还没下载到手机"
      // 并给出「下载到手机」按钮 —— 比一闪而过的气泡有用
      if (full != null) {
        await showGitPanel(context, workspacePath: target, repoFullName: full);
        if (mounted) unawaited(_refreshGitBranch());
      }
      return;
    }
    if (picked == _gitBranch) return;
    final r = await git.checkout(target, branch: picked);
    if (!mounted) return;
    if (r is CapabilitySuccess) {
      // 面板已关闭 ⇒ 用轻提示确认（2026-10-28 起 showIosToast 是毛玻璃胶囊）
      showIosToast(context, '已切换到 $picked');
    }
    if (r is CapabilityFailure) {
      // 不弹气泡：打开版本控制面板，把原因内联显示在那里
      // （切分支失败通常是"有未提交改动"，面板里正好能看到脏状态）
      await showGitPanel(
        context,
        workspacePath: target,
        repoFullName: full,
        initialNotice: r.reason,
      );
    }
    if (mounted) unawaited(_refreshGitBranch());
  }
  /// 读当前分支名（用于底部第三格显示）。
  ///
  /// 读不到就保持 null（UI 回退成「选择分支」）—— 不猜一个假分支名。
  Future<void> _refreshGitBranch() async {
    final p = _gitRepoPath;
    if (p == null) {
      if (mounted && _gitBranch != null) setState(() => _gitBranch = null);
      return;
    }
    try {
      const git = GitService();
      if (!await git.isRepository(p)) {
        if (mounted && _gitBranch != null) setState(() => _gitBranch = null);
        return;
      }
      final r = await git.status(p);
      if (!mounted) return;
      final b = r is CapabilitySuccess
          ? (r.metadata?['branch'] as String?)
          : null;
      setState(() => _gitBranch = (b == null || b.isEmpty) ? null : b);
    } catch (_) {
      // 读不到就保持原值
    }
  }

  /// 读已连接的账号（启动时 / 下拉刷新时调）。
  /// ## 为什么先读缓存再拉网络
  ///
  /// `readLogin()` 是本地 secure storage（微秒级）；`fetchUser()` 要打
  /// GitHub API（几百毫秒，还可能被限流）。启动时先用缓存把 UI 点亮，
  /// **不阻塞首帧**；网络那次失败就失败（状态仍然"已连接"，只是没头像）。
  Future<void> _loadGitHubAccount() async {
    try {
      final connected = await _githubAuth.isConnected();
      if (!connected) {
        if (mounted && _githubAccount != null) {
          setState(() => _githubAccount = null);
        }
        return;
      }
      final cached = await _githubAuth.readLogin();
      if (mounted && cached.isNotEmpty && cached != _githubAccount) {
        setState(() => _githubAccount = cached);
      }
      // 后台补拉（拿到就更新；失败静默 —— 见上）
      final user = await _githubAuth.fetchUser();
      if (mounted && user != null && user.login != _githubAccount) {
        setState(() => _githubAccount = user.login);
      }
    } catch (_) {
      // 读失败当"没连接"处理？**不** —— 那会让已连接用户看到"未连接"。
      // 保持现状（null 或旧值），下一次进页面再试。
    }
  }

  final List<HMessage> _messages = [];
  final Map<String, TurnMetrics> _metrics = {};
  final List<HAttachment> _attachments = [];

  /// **输入框控制器**（2026-10-13，「编辑重发」用）——
  /// 长按用户消息 → 编辑 → 原文写进这里，InputBar 用同一个控制器渲染。
  final TextEditingController _inputCtrl = TextEditingController();
  // 通话模式实时 TTS 播报状态（默认关闭，进入通话页后按句流式朗读正文）。
  bool _voiceCallActive = false;
  final SentenceStreamBuffer _voiceSentenceBuf = SentenceStreamBuffer();
  final ValueNotifier<VoiceCallPhase> _voiceCallPhase =
      ValueNotifier<VoiceCallPhase>(VoiceCallPhase.listening);
  final ValueNotifier<String> _voiceCallCaption = ValueNotifier<String>('');

  // ---- JEV 决策模式（2026-10-27 用户定）----
  final List<SubAgentRunItem> _liveSubAgents = <SubAgentRunItem>[];
  final ValueNotifier<List<SubAgentRunItem>> _liveSubAgentsNotifier =
      ValueNotifier<List<SubAgentRunItem>>(const <SubAgentRunItem>[]);

  /// 当前在主页中直接查看的子智能体 ID（null = 主会话；非空 = 直接在主页内渲染该子会话，
  /// 完整保留主页顶栏指标、左右侧边栏、MessageRow/Diff/工具卡与 InputBar）。
  String? _viewingSubAgentId;

  /// `InputBar` 实测总高度，供桌面像素宠物把脚部精准内嵌到输入框上边框线上。
  final ValueNotifier<double> _inputBarHeight = ValueNotifier<double>(0);

  /// 任务完成时递增，触发桌面像素宠物执行「任务完成庆祝动作」。
  final ValueNotifier<int> _petCelebrateTick = ValueNotifier<int>(0);

  /// 工作区文件检查点服务（每轮用户发送前自动快照，用于「撤销到此消息」回滚 AI 改动）。
  final WorkspaceCheckpointService _checkpoints =
      const WorkspaceCheckpointService();

  /// 获取当前正在主页中查看的子智能体运行项。
  SubAgentRunItem? get _activeSubAgent {
    final id = _viewingSubAgentId;
    if (id == null) return null;
    for (final item in _liveSubAgents) {
      if (item.id == id) return item;
    }
    return null;
  }

  /// 同步子智能体列表到可监听通知器以刷新界面。
  void _syncSubAgentsNotifier() {
    if (!mounted) return;
    _liveSubAgentsNotifier.value = List<SubAgentRunItem>.unmodifiable(
      _liveSubAgents,
    );
  }
  //
  /// 点顶栏 H 图标在工作模式 ⇄ 决策模式间切换（同一主界面变形，
  /// 不是单独页面）。抽屉改走既有的 200dp 边缘拖动与信息条
  /// 工作区名点按，不受影响。决策状态由 App 级单例持有，
  /// 切走切回不丢；会话与决策历史各自独立。
  final _jev = JevController.shared();
  final TextEditingController _jevInputCtrl = TextEditingController();
  bool _decisionMode = false;
  bool _drawerOpen = false;
  bool _endDrawerOpen = false;

  /// **用户对每条回答的反馈**（2026-10-13）—— 消息 id → 赞/踩。
  ///
  /// 只存内存：这是**本条会话内的一次性态度**，不落盘也不上报。
  /// 发行版若要接云端评价，在写这个 Map 的地方加一次网络调用即可。
  final Map<String, AnswerFeedback?> _feedback = {};

  /// **已展开的工具折叠组**（2026-10-23）。
  ///
  /// ## 为什么默认是"收起"
  ///
  /// 用户原话：「调用工具太多了，我往下翻全是调用工具，导致观感不好，
  /// 所以要你做一个折叠。**就是默认是图片这样合并**」——
  /// 默认合并是这条需求的**主体**，展开是补充。
  ///
  /// ## 存的是"锚点下标"
  ///
  /// 值 = 该组**第一条消息在 `_messages` 里的下标**。
  /// 会话严格 append-only ⇒ 老消息的下标不会变，所以这个 key 在会话内稳定；
  /// 换会话/重载消息时清空（展开态本来就只对当前视图有意义）。

  /// 每条回答的时间戳 —— 操作行右侧那个 `14:32`。
  /// 消息模型本身没带时间（`HAssistantMessage` 只有 id/text），
  /// 用"进入列表的时刻"记一份，够用且不改模型。
  final Map<String, DateTime> _answerTs = {};

  // ---- ★ 任务计划状态（2026-10-14，harness）----
  //
  // 用户原话：「顶部显示任务计划（1.查看结构 ✓ 2.写HTML ←进行中 3.验证）」
  //
  // 为什么放 chat_screen 而不是塞进 _messages：
  // 计划是**当前任务的进度**，不是对话历史的一条 —— 它常驻列表顶部
  // （随任务推进更新），而不是像消息那样随滚动流走。

  /// 当前任务的待办清单（null = 模型没给计划，或已清）
  List<String>? _planSteps;

  /// 已完成步数（由**真实工具执行**推进，非模型自报）
  int _planDone = 0;

  /// 当前进行中的步（0 起）；-1 = 全部完成
  int _planActive = 0;

  /// 已取消步骤的下标（plan_updated 帧的 cancelled 状态，N4 追加值）
  Set<int> _planCancelled = const {};

  /// 用户收起了清单
  bool _planCollapsed = false;

  /// **计划是否真正达成目标**（2026-10-15，BUG-1）。
  ///
  /// `null` = 还没收尾 / 老版本 Kotlin 没发该字段。
  /// `false` = 中断（循环硬停 / 熔断 / 轮次耗尽）——
  /// UI 必须显示成"已中断"，**不能画成完成**（H-1 的教训：
  /// 把失败画成成功比失败本身更糟）。
  bool? _planReachedGoal;

  /// 中断原因（`_planReachedGoal == false` 时显示给用户）
  String? _planClosedReason;

  // ---- ★ 灵动岛自动消失（2026-10-30 P0：任务完成后不许常驻）----
  //
  // 用户实测：7 步任务跑完后，灵动岛会一直挂在屏幕上（收起/展开都在），
  // 直到下一轮或切会话才变。根因是显示条件只有"有计划"这一条，
  // 完成/中断事件只改状态、从不清空。
  //
  // 现在的行为（与需求逐条对应）：
  //   · 成功完成 ⇒ 先给完成态看 4 秒，然后淡出 + 清空；
  //   · **完成后的 4 秒窗口内**点过灵动岛 ⇒ 取消自动隐藏（保持到下一轮/切会话）；
  //   · **运行中**点岛只是展开/收起 —— 不阻断完成后的自动消失（T1-3：旧实现
  //     把"看过一眼"记成永久常驻，用户实测完成态永不消失）；
  //   · 失败/中断 ⇒ **不隐藏**（用户要知道为什么），10 秒后只自动收起成一行，
  //     原因保留；
  //   · 新 run / 新计划 / 计划被空帧收起 / 切会话 ⇒ 计时器作废。

  /// 完成态停留多久后自动淡出（用户定：4 秒）。
  static const Duration _kPlanAutoHideAfter = Duration(seconds: 4);

  /// 淡出动画时长（AnimatedOpacity 同值；动画走完才真正清空，避免闪跳）。
  static const Duration _kPlanFadeOut = Duration(milliseconds: 220);

  /// 中断/失败态：多久后自动收起成一行（不清原因）。
  static const Duration _kPlanAutoCollapseAfter = Duration(seconds: 10);

  /// 完成态自动隐藏计时器（按下发送/新计划时作废）。
  Timer? _planAutoHideTimer;

  /// 中断态自动收起计时器。
  Timer? _planAutoCollapseTimer;

  /// 用户点过灵动岛 = 正在查看 ⇒ 取消自动隐藏（保持到下一轮）。
  ///
  /// ★ 2026-10-30 P0（T1-3）：**只有"完成后 4 秒窗口内"的点击**才会置它
  ///   （见 [_planHideWindowOpen] 与 onToggle）。运行中点岛不置 —— 否则完成
  ///   时的 [_schedulePlanAutoHide] 会直接 return，完成态永久常驻。
  bool _planUserInspecting = false;

  /// "完成后的 4 秒自动隐藏窗口"是否开着。
  ///
  /// 完成 ⇒ [_schedulePlanAutoHide] 打开窗口并排计时；4 秒到点开始淡出时关窗。
  /// 只有窗口内的点岛才允许取消自动隐藏（用户明确说"别消失"）；
  /// 窗口外/完成前的点岛都只是展开/收起，不许阻断自动消失。
  bool _planHideWindowOpen = false;

  /// 正在淡出（opacity → 0）；动画结束才清空计划字段。
  bool _planFadingOut = false;

  /// **排队中的消息**（2026-10-13，按用户参考图改为**列表**）。
  ///
  /// 设置里 `BusySendBehavior.queue`（"排队发送 —— 等当前任务结束再发"）
  /// 是默认值但从未接线，用户报「会话有在工作时，点不了输入框发送消息」。
  ///
  /// ## 为什么是列表而不是"只留一条"
  ///
  /// 我第一版做成"最多一条，后来的替换先来的"。用户给的参考图里
  /// 排队区是一个**可容纳多条**的列表（每行一条 + 置顶/删除/立即发送），
  /// 且输入框提示写着「插话发送全部排队消息」—— 显然支持多条。
  ///
  /// 队列**仍然不产生并行**：只在 `_busy == false` 时逐条出队，
  /// 前一条跑完后才发下一条（`_drainQueue` 每次只取队首）。
  final List<_QueuedMsg> _queue = [];

  /// **待回答的提问**（2026-10-30 P0）。
  ///
  /// 弹层被收起后**不再按"全部未回答"回传** —— 它留在这里，输入卡上方
  /// 显示常驻气泡，可随时重新呼出（选中项与「其他…」自填原文都不丢）。
  /// 只有三种结局会清掉它：用户提交/跳过、后端 `ask_closed`（超时/中止）、
  /// run 结束/失败/用户停止。
  _PendingAsk? _pendingAsk;

  /// 会话内「自定义模式」开关与当前正在修改的功能 ID（08-customization.md C01/C05）。
  bool _customModeActive = false;
  String? _customModeEditingFeatureId;

  /// 提问抽屉此刻是否开着（开着时不重复弹，气泡先隐藏）。
  bool _askSheetOpen = false;

  // ---- ★ V0.4 长任务续跑（#1，2026-11-02）----
  //
  // 任务被中断时后端发 `run_stopped`；这里存下来渲染「任务被中断」卡。
  // 续跑固定自动 3 轮（2026-11-02 用户裁定，不开放设置）。
  RunStopInfo? _runStop;

  /// 事件流 `kFailed` 带回来的原始失败原因（V0.4 T0）。
  /// 即使 `run()` 正常返回，也要靠它把原因写进会话流。
  String? _lastFailureMessage;

  /// 忙时输入框是否仍可用 —— 由用户的 `BusySendBehavior` 决定。
  ///
  /// `queue`（默认）与 `interrupt` 都让输入框保持可用：
  /// 前者把消息排队，后者点发送时先停当前任务。
  /// 只有"当前会话在跑"且**没有**任何发送策略时才会禁用。
  bool get _queuedSendEnabled {
    if (!_inputBlocked) return true; // 本来就没在跑
    final b = widget.settings.value.busySend;
    // 两种策略都允许用户继续输入/发送
    return b == BusySendBehavior.queue || b == BusySendBehavior.interrupt;
  }

  bool _busy = false;

  /// **运行中切档提示条是否显示**（2026-10-29 第 5 条 P1）。
  ///
  /// 只在"档位确认生效 + 当前会话确有 run 在跑"时置位。显示条件里还带着
  /// [_currentSessionRunning] ⇒ run 一结束提示自动消失，不必在每条收尾
  /// 路径上清理；新一轮开始时显式清掉（那一轮要用的是刚选的新档位）。
  bool _runTierNotice = false;

  bool _loading = true;
  String? _error;

  /// **目标模式状态**（2026-12-01）：null = 没设目标。持久化在 GoalStore（按会话）。
  SessionGoal? _goal;

  /// 目标完成后的状态条是否已退场。
  ///
  /// 2026-12-01 用户反馈两次相反意见：「完成后不自己消失」→ 我改成立即隐藏后
  /// 又说「任务完成了，气泡没了」。折中：**完成后保留 4 秒**（看得到「已完成」），
  /// 再自动淡出；新目标 / 编辑 / 恢复时重置。
  bool _goalDoneHidden = false;

  /// 已经用气泡提示过的错误（避免同一错误每帧重复弹）。
  String? _lastBubbledError;

  // ---- ★ 逐字渲染：buffer + 16ms flush（2026-10-12，`docs/25` §5.3）----
  //
  // ## 为什么必须缓冲，而不是每来一个字就 setState
  //
  // 本地模型满载时约 **250 token/s**（`docs/25` §5.4）。每 token 一次
  // `setState` = 每秒 250 次整棵树重建 —— 结果就是用户要的"逐字"
  // 变成"卡顿"，比一次性显示还难受。
  //
  // 16ms ≈ 60fps 的一帧：**一帧最多重建一次**，不管这一帧里到了多少 token。
  //
  // ⚠️ 这里与 `StreamCoalescer`（Kotlin 侧）**不是重复劳动**：
  //   · Kotlin 侧合并省的是 MethodChannel 与主线程 post 的开销
  //   · 这里省的是 Flutter 的 build/layout 开销
  // 两端都不能省（对方管不到对方那一层）。另外 `docs/25` §13.4 已实测：
  // 真机 chunk 间隔中位数可能到 6 秒，那时压缩比必然是 1.0× ——
  // **不要为了追求压缩比去"优化"这里**，那不是缺陷。
  //
  // key = `stepId + 通道`（`'r'` 思考 / `'t'` 正文）—— 两个通道各攒各的。
  final Map<String, StringBuffer> _deltaBuffer = {};

  /// 流式刷新节流定时器（50ms 基准；大思考体量自动隔拍至 100ms，减少高频全屏重建）。
  Timer? _flushTimer;
  int _flushSkipTicks = 0;
  int _lastFollowScrollAtMs = 0;

  /// 是否还有**没刷出去的**缓冲内容（测试与诊断用）。
  bool get hasPendingDeltas => _deltaBuffer.isNotEmpty;

  /// 16ms 帧定时器**当前是否活着**。
  ///
  /// 暴露它不是为了 UI，而是为了**可测**：`Timer.periodic` 不受 widget
  /// 生命周期管理，泄漏了也不会立刻报错（要等它下一次触发才崩）。
  /// 把状态摊开，测试才能直接断言"dispose 之后它已经不在了"。
  /// 见 `test/stream_render_test.dart` 的「dispose 之后 16ms 定时器必须已取消」。
  @visibleForTesting
  bool get hasFlushTimer => _flushTimer?.isActive ?? false;

  List<HWorkspace> _workspaces = [];

  /// 当前会话（null = 还没开始，发第一条消息时由 Kotlin 自动创建）
  String? _activeSessionId;

  /// 视图选项（分组/排序/筛选）—— 持久化，重启后保留
  ViewOptions _view = const ViewOptions();

  /// 会话搜索关键词
  String _search = '';

  /// 正在从磁盘读会话历史
  bool _loadingHistory = false;

  /// 当前会话还有**更早的消息没加载**（T0-2，2026-10-31）。
  ///
  /// ## 为什么需要这个状态
  ///
  /// 长会话（文件 > 通道 1MB 文本上限）不可能一次全读：`SessionStore` 在
  /// `limit:0` 时自动读**尾部**（`ContractSession.tailLoadLines` 行），并在
  /// 返回列表**头插**一条 `_synthetic:"paging"` 的 `role:system` 行（带
  /// `hasEarlier`/`truncatedAtHead`）。
  ///
  /// 那条合成行**不是会话内容**：旧实现把它画成一条 assistant 气泡
  ///（用户看到"会话记录超过通道 1MB 上限…"，像是模型说的话）。现在它只
  /// 负责置这个标记 ⇒ 列表顶部显示「更早消息未加载」横幅。
  ///
  /// ## 翻页（2026-10-31 已接）
  ///
  /// 点横幅用 `SessionStore.loadMessages(limit, offset)` 取上一窗口：
  /// `offset` = 已加载的**文件行数**（合成提示行不计），`limit` = 每页行数。
  /// 桥接 `AgentBridge.loadMessages` 还没转发这两个参数（已移交后端线），
  /// 所以这里**临时直连** `SessionStore`（纯 Dart，同一 `heracles/device`
  /// 通道；桥接补齐后把 `_pagingStore` 换成 `_bridge` 调用即可）。
  bool _historyHasEarlier = false;

  /// 已加载的会话**文件行数**（= 下一次翻页的 `offset`）。
  ///
  /// 只数真实落盘行：合成分页行、读取失败提示行都不算 —— 否则 offset
  /// 会虚高，翻页时漏掉/重复一行。
  int _historyLinesLoaded = 0;

  /// 每页行数（T0-2）。200 行 ≈ 一屏半到两屏，翻一次就有明显内容。
  static const int _kHistoryPageLines = 200;

  /// 正在加载更早消息（按钮态：转圈 + 防连点）。
  bool _historyLoadingEarlier = false;

  // ---- 会话列表缓存（2026-10-23）----
  //
  // ## 为什么需要（task 3：减少 `_reload` 的串行 IPC）
  //
  // `_reload` 原来对**每个**工作区串行 `await listSessions()`；而抽屉每次
  // 打开都会 `_reload(silent: true)` ⇒ N 个工作区 = N 次串行 MethodChannel
  // 往返，工作区一多，侧边栏明显变慢。
  //
  // 现在：reload 仍先打一次 `listWorkspaces`（工作区本身很轻，且
  // `exists` / `writable` 必须实时），会话列表能命中缓存就不再发请求。
  // **任何会话变更路径都会清空缓存**（见 [_invalidateSessionCache]），
  // 所以侧边栏不会读到旧数据。

  /// `工作区路径\u0000treeUri` → 该工作区的会话列表（**不含 active 标记**）。
  ///
  /// ⚠️ 不缓存 active：active 是"当前视图"的投影，由 [_markActive]
  /// 在每次读取时按 `_activeSessionId` 重算 —— 缓存了会在切会话后高亮错。
  final Map<String, List<HSession>> _sessionCache = {};

  /// 生成工作区会话缓存的唯一键值。
  String _sessionCacheKey(String path, String treeUri) => '$path\u0000$treeUri';

  /// 缓存代次 —— 每次失效 +1（2026-10-23）。
  ///
  /// 防一种竞态：`_reload` 正在逐个 `await listSessions()` 时，用户删/建了会话
  /// ⇒ 失效清空；旧 `_reload` 随后把**变更前**拿到的列表写回缓存 ⇒ 之后抽屉
  /// 一直读到脏数据。写缓存前比对代次，变了就**不写**。
  int _sessionCacheEpoch = 0;

  /// 清空会话列表缓存 —— **所有会话增删改、以及换上下文之后必须调**。
  ///
  /// 宁可多清一次（下次多一次 IPC），也不允许侧边栏读到旧列表：
  /// 用户看到"刚建的会话没出现 / 删掉的还在"会直接判定功能坏了。
  void _invalidateSessionCache() {
    _sessionCacheEpoch++;
    _sessionCache.clear();
  }

  // ---- 实时流式状态（2026-10-10）----

  /// `heracles/events` 的订阅。
  ///
  /// **必须取消**（见 [dispose] 与 [_startLive]）—— 不取消的话
  /// 平台侧会一直持有 sink，每次进页面都多一条订阅。
  StreamSubscription<AgentEvent>? _eventSub;
  StreamSubscription<Map<String, String>>? _openSessionSub;
  /// 宿主"刚登记了一个新工作区"的推送（SAF 期间 Activity 被回收时靠它刷新）。
  StreamSubscription<Map<String, dynamic>>? _workspaceAddedSub;
  StreamSubscription<Map<String, dynamic>>? _sharedPayloadSub;

  /// 当前「正在生成…」占位行的 id（同一轮复用，不重复插入）
  String? _progressId;

  /// 本轮已通过事件流插入的工具卡片：`"轮次:工具名"` → 消息 id。
  ///
  /// ## 为什么按这个键去重
  ///
  /// 事件流给的是 `ToolStarted`（无 id），而 `await run()` 返回的
  /// `result.turns` 是一次性的完整列表。两条路会**各插一张同样的卡片** ——
  /// 用户看到重复。
  ///
  /// 用「轮次 + 工具名 + 参数」做键：同轮同工具同参数视为同一张卡片。
  /// 不用轮次顺序去猜（事件流断了就错位）。
  final Map<String, String> _liveToolIds = {};

  /// 待归属的模型原始输出：`轮次` → `raw`。
  ///
  /// 收到 `ModelOutput` 时先放这里，等这一轮**有没有工具调用**确定后
  /// 再决定挂到卡片上还是单独成条 —— 保证原话在界面上只出现一次。
  ///
  /// 只在「完全展开」档位会往里写；其它档位这个 map 恒为空。
  final Map<int, String> _pendingRaw = {};

  // ---- 会话守卫（2026-10-10，修复"结果串进新会话"）----
  //
  // ## 问题
  //
  // 真机实测本地模型**稳态单轮约 20 秒**（冷启动可达 132.8 秒 ——
  // 见 `docs/23-时延实测更正.md`，注意别再把冷启动当稳态引用），
  // 多轮任务近 3 分钟。用户等不及就会
  // 开抽屉切会话 —— 而 `await _bridge.run(...)` 返回时**没有检查
  // 当前会话是否还是发起时那个**，于是 A 的整轮记录被插进 B 的列表。
  //
  // 用户此前说过"切换会话记录没了，这个很恐怖啊" —— 这是同一类问题。
  //
  // ## 为什么用"上下文代号"而不只比 sessionId
  //
  // 首条消息时 `_activeSessionId` 是 null（由 Kotlin 自动建会话），
  // 只比 id 会漏掉"换工作区""新建会话"等路径。
  // 代号在**每条换上下文的路径**上自增，与会话 id 双保险。

  /// 会话上下文代号 —— 每次换上下文（切会话 / 新建 / 换工作区 / 删当前会话）自增。
  int _ctxGen = 0;

  /// 运行序号 —— 每次 `runAgent` 发起时自增（见 [_RunOrigin.runSeq]）。
  int _runSeq = 0;

  /// 已被用户停止、但运行还没收尾的那一轮的 runSeq —— 「已停止」
  /// 提示**等它收尾后**再补在最末尾（见 [_stopRun] 的 2026-10-27 修复）。
  int? _stopNoteRunSeq;

  // ---- 会话用量累计（2026-10-11，t13；需求 `docs/24`）----

  /// **按会话**存的累计用量：`sessionId` → 用量。
  ///
  /// ## 为什么是按会话的 Map，而不是一个"当前会话"的字段
  ///
  /// 一开始我打算用单个字段 + `_switchContext` 里清零。但那样
  /// **A→B→A 会丢掉 A 已经累计的量** —— 而 t11 刚刚才修好"切回原会话
  /// 结果照常出现"，用量却在切回来时归零，同一类不一致会立刻被用户发现。
  ///
  /// 用 Map 后：
  /// - **显示**的永远是**当前会话**那一本账（满足"不是全局统计"）
  /// - 切来切去**不丢**（A 的量还在 A 的 key 下）
  ///
  /// 仍然**不跨重启**（Map 在内存里）—— 与 `docs/24` §7.1 的明确决定一致：
  /// `.jsonl` 没有各轮 token 数据，从磁盘恢复会严重少算。
  ///
  /// key 用 `''` 表示"还没建会话"（首条消息时 `_activeSessionId` 为 null）；
  /// Kotlin 建好会话返回 id 后会把这份量**迁移**到真实 id 下
  /// （见 [_runAgent] 里迁移那段）。
  final Map<String, SessionUsage> _usageBySession = {};

  /// 上下文上限（token）；`<= 0` = 未知
  int _contextLimit = -1;

  /// 上限的**来源说明**（诊断用）—— 让用户知道这个数字从哪来：
  /// 「服务端上报」/「DeepSeek-V4 系列 1M」/「按后端默认值」
  String _contextLimitSource = '';

  /// 自动获取能力**进行中**（防重入 —— 面板打开时可能连续触发）
  bool _autoFetchingCaps = false;

  /// 冻结区估算 token（系统提示词 + 工具定义）；`-1` = 还没跑过
  int _frozenTokens = -1;

  /// **上下文构成**（C5，2026-10-24）：system/tools/history 估算 token。
  /// 空 = 没有 run 过（侧栏退回两行旧图例）。
  Map<String, int> _contextBreakdown = const <String, int>{};

  /// 用量半抽屉（2026-10-24 黑白改版）：点圆环打开，替代右侧边栏。
  ///
  /// 打开时先静默刷新上下文占用（原来挂在 onEndDrawerChanged 上）。
  void _openUsageSidebar() {
    unawaited(_refreshContextUsage());
    showUsageSheet(
      context,
      _usage,
      _contextUsage,
      modelName: widget.settings.value.effectiveProvider?.model,
      developerMode: widget.settings.value.developerMode,
    );
  }

  /// 当前会话的累计用量（没有则零元）。
  /// **本次运行已到但尚未落账的轮**（2026-12-02 实时命中率）。
  ///
  /// 用户报「命中缓存率不实时同步」：旧实现只在**整轮 run 结束**时才把
  /// `result.turns` 并进 `_usageBySession` ⇒ 跑动中的顶栏一直停在上一轮的数字。
  /// 现在 `model_output` 事件（每轮都带 `cache`）一到就记进这里，
  /// 由 [_usage] 与历史累计**叠加**展示；run 结束时清空（
  /// `_accrueRunUsage` 会把整批 turns 正式入账，不清空就会双算）。
  final List<EventCacheStats> _liveTurnCache = <EventCacheStats>[];

  /// 获取当前会话的累计用量并叠加运行中的实时缓存统计。
  SessionUsage get _usage {
    final base = _usageBySession[_activeSessionId ?? ''] ?? SessionUsage.empty;
    if (_liveTurnCache.isEmpty) return base;
    // 只有"正在看的就是发起运行的那个会话"才叠加，避免把 A 的进行中数据
    // 显示到 B 头上。
    final liveSid = _liveOrigin?.sessionId;
    if (liveSid != null && liveSid != _activeSessionId) return base;
    return mergeLiveTurnCache(base, _liveTurnCache);
  }

  /// 顶栏右列双指标（2026-10-25 晚用户定的两层 topbar）：
  /// 上行上下文占用率、下行缓存命中率，各带一个同色小圆环；
  /// 点整列打开用量抽屉（同旧圆环）。未知/未上报显示「—」灰字，
  /// 不画假数（命中率口径与用量抽屉一致：SessionUsage.hitRate）。
  Widget _topMetrics(Hue h) {
    final cu = _contextUsage;
    final cRatio = cu.limit > 0 ? cu.used / cu.limit : null;
    final hit = _usage.hitRate;
    return GestureDetector(
      onTap: _openUsageSidebar,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 108,
        padding: const EdgeInsets.only(right: 14),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          // ★ 左对齐（2026-10-26 用户指正）：右对齐时两行按各自
          // 文字宽度收尾，短行（命中）的圆环被推得更靠右，两个圈
          // 上下对不齐 —— 改左对齐后两个圈成一列、文字跟在圈后。
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TopMetricLine(
              label: tr('上下文'),
              valueText:
                  cRatio == null ? '—' : '${(cRatio * 100).round()}%',
              ratio: cRatio,
              color: cRatio == null
                  ? h.textFaint
                  : usageStatusColor(h, cRatio),
            ),
            const SizedBox(height: 6),
            TopMetricLine(
              label: tr('命中'),
              // ★ 2026-11-08：区分「还没有数据」和「上游压根不上报缓存字段」。
              //   `—` 太含糊：换了 provider（例如某些中转站不回
              //   `prompt_tokens_details.cached_tokens`）时，用户会以为命中率坏了。
              valueText: hit != null
                  ? '${(hit * 100).round()}%'
                  : (_usage.unreportedTurns > 0 && _usage.reportedTurns == 0
                      ? tr('未上报')
                      : '—'),
              ratio: hit,
              color: hit == null ? h.textFaint : hitStatusColor(h, hit),
            ),
          ],
        ),
      ),
    );
  }

  /// **切换工作/决策模式**（顶栏 H 图标，2026-10-27 用户定）。
  void _toggleDecisionMode() {
    setState(() => _decisionMode = !_decisionMode);
    if (_decisionMode) unawaited(_jev.load());
  }

  /// 打开 JEV 配置页；回来后刷新顶栏状态行（来源/就绪状态可能变了）。
  Future<void> _openJevSettings() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => JevSettingsScreen(jev: _jev),
    ));
    if (mounted) setState(() {});
  }

  /// 决策模式的顶栏右列：引擎来源 + 就绪状态（与 [_topMetrics]
  /// 同版式）。状态口径：云端地址（已预置）与密钥都齐 = 就绪，
  /// 缺密钥写「待填密钥」；本地引擎未接入如实写「未接入」，
  /// 不假装能跑。
  Widget _jevTopStatus(Hue h) {
    final source = _jev.config.source;
    final (statusText, ready) = switch (source) {
      JevSource.cloud => !_jev.config.cloudReady
          ? ('未配置', false)
          : !_jev.cloudKeyPresent
              ? ('待填密钥', false)
              : ('就绪', true),
      JevSource.local08 || JevSource.local2b => ('未接入', false),
    };
    return Container(
      width: 108,
      padding: const EdgeInsets.only(right: 14),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TopMetricLine(
            label: tr('引擎'),
            valueText: source.shortLabel,
            ratio: null,
            color: h.textFaint,
          ),
          const SizedBox(height: 6),
          TopMetricLine(
            label: tr('状态'),
            valueText: statusText,
            ratio: ready ? 1.0 : null,
            color: ready ? const Color(0xFF16A34A) : h.textFaint,
          ),
        ],
      ),
    );
  }

  /// 当前实时订阅归属的运行。`null` = 没有正在收事件的运行。
  _RunOrigin? _liveOrigin;

  /// **在途运行**（正在跑的那次 `run()`）。`null` = 没有运行在途。
  ///
  /// ## 与 [_liveOrigin] 的关键区别（2026-10-11 修复 t11 的 B1）
  ///
  /// | | 含义 | 切会话时 |
  /// |---|---|---|
  /// | [_liveOrigin] | "这条**事件订阅**属于谁" | **清空**（旧会话的事件不该进新列表） |
  /// | `_inflightRun` | "有没有一次运行**还在跑**" | **保留**，直到 `run()` 真正返回 |
  ///
  /// 少了这个字段，切走就等于"忘记还有活没干完" ——
  /// 用户切回来时界面既没有进度、也不知道该不该等（B1-b）。
  _RunOrigin? _inflightRun;

  // ---- 拦截卡片的 per-run 去重（2026-10-10 修复 N-1 / N-2）----
  //
  // ## 为什么需要它（N-1）
  //
  // 拦截轮次有**两条**路径会画 `HBlocked`：
  //   ① 实时 `Blocked` 事件（`_onAgentEvent`）
  //   ② `run()` 返回后的兜底循环（`_runAgent`）
  //
  // 两条都可能画同一张，所以必须去重。但 t8 最初写的去重是
  // **遍历整个 `_messages`** 按 `index + tool` 找 —— 那是**跨运行**的：
  // `_messages.clear()` 只在切会话/新建/删会话时发生，同一会话内
  // 连续两次运行之间**不清空**；而 `AgentLoop` 每次运行的 `turnIndex`
  // 都**从 1 开始**。于是第二次运行的拦截卡会被误判成"已画过" →
  // **静默吞掉**（用户少看到一次拦截 —— 正是本轮要消灭的"看不到过程"）。
  //
  // ## 为什么用 key 集合而不是"记录本次起始 _messages.length"
  //
  // 长度基线那种做法很脆：一轮里 `_messages` 会被插入/删除多次
  // （占位行、原始输出、助手回答…），任何一次插入都会让基线漂移。
  // key 集合与既有的 [_liveToolIds] 同构，语义直接：**本次运行已画过的**。
  //
  // ## 顺带把 N-2 也关掉
  //
  // N-2：`Blocked` 事件在**兜底渲染之后**到达 → 又画一张（重复）。
  // 用同一个 key 集合即可收敛：**事件路径也登记 key**，
  // 兜底路径见到就跳过（反之亦然）。两个路径共享同一份"已画"事实，
  // 无论谁先谁后都只画一张。
  //
  // 每次运行开始（[_startLive]）清空；运行结束（[_stopLive]）一并清理。
  final Set<String> _drawnBlockedKeys = {};

  /// token 级事件 → 正在流式生成的那条步骤消息：`stepId` → 消息 id。
  ///
  /// ## 为什么按 stepId 而不是"最后一条消息"
  ///
  /// 多轮时会有多个步骤，且工具卡片会插在中间。把增量堆到"最后一条"
  /// 上必然错位（`AgentEvent.StepStarted.stepId` 的 KDoc 记的正是这条）。
  ///
  /// 每次运行开始（[_startLive]）清空；运行结束（[_stopLive]）一并清理。
  final Map<String, String> _streamStepIds = {};

  /// 当前仍在逐字生成的步骤（用于在控制台/测试里判断状态）。
  bool get hasActiveStreamStep =>
      _streamStepIds.values.any((id) => _stepIndexOf(id) >= 0);

  /// ★ **是否跟随底部** —— 新内容到达时要不要自动滚到最新（2026-10-23 修）。
  ///
  /// ## 用户报的现象（原话）
  ///
  /// > 「我在往上滑的时候，下方输出了新内容，就会立马回到新内容位置」
  ///
  /// ## 根因
  ///
  /// 旧实现有一个 `_autoScrollPaused`，但**只有逐字增量（[_flushDeltas]）那条路**
  /// 看它；工具卡片 / 拦截 / 插话 / 运行收尾等 8 处仍然无条件 `_scrollToBottom()`
  /// —— 用户上滑回看时，下面一有事件，视口立刻被拽回底部。
  ///
  /// ## 现在的语义（唯一的自动滚动判据）
  ///
  /// · `true`  = 视口贴着底部 → 新内容到达自动跟随（默认）
  /// · `false` = 用户上滑离开了底部（离底超过 [_followBottomSlack]）
  ///   ⇒ **不再自动滚**，右下角出现「回到底部」按钮
  ///
  /// 由 [_onScroll] 维护；用户回到底部附近、发送新消息、点「回到底部」时恢复。
  /// **所有流式/新消息路径都必须走 [_followBottomIfNeeded]**，不得直接调
  /// [_scrollToBottom] —— 否则这条规则又会被绕过去。
  bool _stickToBottom = true;
  double _lastKeyboardInset = 0;
  bool _keyboardStickLock = false;

  /// 打开/切换会话正在多帧贴底校准中：期间不因懒加载 maxScrollExtent 增长而
  /// 误判用户上滑，并暂隐列表避免先闪一下顶部/中部内容。
  bool _anchoringSessionBottom = false;

  /// 不跟随时是否**确实**来了新内容 —— 只影响「回到底部」按钮的文案。
  ///
  /// **只在 [`_stickToBottom`] == false 时才有意义**：跟随时视口本来就在底部，
  /// 提示"有新内容"只会让人以为漏看了什么。
  bool _hasNewContent = false;

  /// **「上下文已压缩」提示**（2026-10-23，用户要求压缩机制可见）。
  ///
  /// ## 为什么是独立列表，而不是往 `_messages` 里插一条
  ///
  /// `_messages` 里每一条都会被 `MessageRow` 渲染成**对话内容**（气泡 / 工具卡 /
  /// 步骤卡）。压缩提示是"系统刚做过什么"的**轻量告知**，不是对话的一部分 ——
  /// 塞进去会抢"最终回答"的视觉权重，也会进 `_estimateConversationTokens`
  /// 之类的上下文估算里。
  ///
  /// ## 为什么不落盘（本轮的明确选择）
  ///
  /// 它是**实时流里的一次系统动作**，不是历史事实：
  /// · 落盘后重开会话会看到一条"曾压缩过"的提示，用户会以为**现在**也在压缩；
  /// · 而压缩前后 token 数都是当时的估算值，隔天再看毫无意义。
  /// 所以它跟着实时流走：切会话/换上下文即丢弃（见 [_switchContext]），
  /// **重载后历史里没有它** —— 不会误导。
  ///
  /// ## 顺序
  ///
  /// 事件在 run 的**中间**随时可能到达（框架在每轮循环开头检查），
  /// 所以按到达顺序插在"当时的对话末尾" —— 用 [anchor]（事件到达时
  /// `_messages.length`）定位，见 [_displayRows]。
  final List<_ContextCompressedNote> _compressedNotes = [];

  int _seq = 0;
  /// 生成单调递增的页面内消息唯一标识。
  String _nextId() => 'm${_seq++}';

  /// 初始化事件订阅、恢复状态并加载工作区与会话数据。
  @override
  void initState() {
    // 2026-12-01：技能清单**懒加载** —— 第一次打开 / 菜单时才拉（见 InputBar.onSlashMenuOpened）。
    // 不在 initState 预热：那会起一个通道超时计时器，纯 widget 测试会 pending timer 失败。
    // 2026-11-08：冷启动读回「独立发送按钮」开关（默认开）
    unawaited(AgentBridge.loadSeparateSendButton());
    unawaited(CustomModeStore.instance.ensureLoaded());
    super.initState();
    // ★ 监听手动滚动 —— 用户上滑即暂停自动滚动（`docs/25` §5.3 第 3 条）
    _scroll.addListener(_onScroll);
    // ★ 通知点击定位会话（2026-10-19）：热启动走广播流，冷启动走 pending 兜底
    _openSessionSub = AgentBridge.openSessionRequests.listen(_onOpenSessionRequest);
    // ★ 2026-11-02（T0）：SAF 期间 Activity 被系统回收 ⇒ Flutter 引擎一起重建，
    //   本页面是**全新的一份**。新目录要等 Kotlin 在 onActivityResult 里登记完才
    //   存在，而那时首屏的 `listWorkspaces()` 早跑过了。宿主登记成功会推一条，
    //   收到就重载 —— 否则用户会以为"又没选上"。
    _workspaceAddedSub = AgentBridge.workspaceAdded.listen((_) {
      unawaited(_reload(silent: true));
    });
    _sharedPayloadSub = AgentBridge.sharedPayloads.listen(_onSharedPayload);
    unawaited(_consumePendingShare());
    // ★ 2026-10-28：读 GitHub 连接状态（见 _githubAccount 的注释 ——
    //   不读的话底部永远显示「连接 Github」，即使已经连上了）
    unawaited(_loadGitHubAccount());
    unawaited(_restoreSelectedRepo());
    unawaited(_refreshGitBranch());
    _restoreView();
    // ★ 2026-12-02（双 Engine）：订阅后台任务事件 —— 进度实时显示，
    //   终态刷新消息（权威内容在会话 JSONL，事件只用于及时性）。
    // ignore: avoid_print
    // ★ 2026-12-02（用户报「退出前台就中断」）：冷启动时把**上次被系统回收**这件事
    //   如实说出来 —— 否则用户只会看到"任务莫名其妙停了"。
    //   真机日志已确认前台服务是启动成功的（`HERC-FGS 前台服务已启动`），
    //   所以中断=系统回收进程（MIUI 省电策略），不是我们没做保活。
    unawaited(_reportKilledOnColdStart());
    unawaited(_jev.load());
    // ★ 2026-11-02（T0）：冷启动（含"进程被系统杀掉后重开"）要回到**上次那个
    //   工作区的那个会话**，而不是第一个工作区的空态。顺序很重要：
    //   先 `_reload` 拿到工作区与会话，再恢复选中，最后才处理通知点进来的请求
    //   （外部请求优先级更高，不能被本地记录盖掉）。
    unawaited(
      _reload()
          .then((_) => _restoreActiveSession())
          .then((_) => _consumePendingOpenSession()),
    );
    // ★ V0.4（#1）：续跑固定自动 3 轮，不读设置。
    // ★ T1-1（2026-10-31）：首屏进入就刷一次上下文占用 —— 冷启动时用户
    //   可能直接落在"上次的会话"上，不刷新顶栏就是「上下文 —」。
    unawaited(_refreshContextUsage());
  }

  /// **完成通知点击 → 打开对应会话**（2026-10-19）。
  ///
  /// 找不到工作区（已被移除/换了路径）时**安静忽略** —— 通知是"顺手一看"，
  /// 不该弹错误打断用户。工作区还没加载完时先存起来，`_reload` 后补处理。
  Map<String, String>? _pendingOpenRequest;

  /// 处理通知点击传入的定位并打开指定会话请求。
  Future<void> _onOpenSessionRequest(Map<String, String> req) async {
    final sid = req['sessionId'] ?? '';
    if (kDebugMode) {
      debugPrint('HERC-OPEN dart request sid=$sid ws=${req['workspacePath']} '
          'workspaces=${_workspaces.length}');
    }
    if (sid.isEmpty) return;
    if (_workspaces.isEmpty) {
      _pendingOpenRequest = req;
      return;
    }
    final wsPath = req['workspacePath'] ?? '';
    String? wsId;
    for (final w in _workspaces) {
      if (w.path == wsPath) {
        wsId = w.id;
        break;
      }
    }
    // 路径对不上（/sdcard vs /storage/emulated/0 这类别名）⇒ 按**会话 id** 反查。
    // 会话 id 全局唯一，比路径可靠。
    if (wsId == null) {
      for (final w in _workspaces) {
        if (w.sessions.any((s) => s.id == sid)) {
          wsId = w.id;
          break;
        }
      }
    }
    // 最后兜底：用当前工作区（用户至少能看到那个会话）
    wsId ??= _activeWorkspace?.id;
    if (wsId == null) return;
    await _selectSession(wsId, sid);
  }

  /// 消费待处理的打开会话请求并跳转到目标会话。
  /// P6：消费冷启动暂存的系统分享内容。
  Future<void> _consumePendingShare() async {
    final payload = await _bridge.consumePendingShare();
    if (payload != null && mounted) {
      _onSharedPayload(payload);
    }
  }

  /// P6：将系统分享进来的文本填入输入框、将文件加入待发送附件列表。
  void _onSharedPayload(Map<String, dynamic> payload) {
    if (!mounted) return;
    final sharedText = (payload['text'] as String?)?.trim() ?? '';
    final rawFiles = payload['files'];
    final files = <Map<String, dynamic>>[];
    if (rawFiles is List) {
      for (final item in rawFiles) {
        if (item is Map) {
          files.add(item.cast<String, dynamic>());
        }
      }
    }
    if (sharedText.isEmpty && files.isEmpty) return;
    setState(() {
      if (sharedText.isNotEmpty) {
        final cur = _inputCtrl.text.trim();
        _inputCtrl.text = cur.isEmpty ? sharedText : '$cur\n$sharedText';
        _inputCtrl.selection = TextSelection.collapsed(
          offset: _inputCtrl.text.length,
        );
      }
      if (files.isNotEmpty) {
        _addPickedAttachments(files);
      }
    });
    showIosToast(
      context,
      files.isNotEmpty
          ? '已接收 ${files.length} 个分享文件'
          : tr('已接收分享内容'),
    );
  }

  Future<void> _consumePendingOpenSession() async {
    final p = await _bridge.consumePendingOpenSession();
    if (p != null && mounted) {
      await _onOpenSessionRequest(p);
      return;
    }
    final queued = _pendingOpenRequest;
    if (queued != null && mounted) {
      _pendingOpenRequest = null;
      await _onOpenSessionRequest(queued);
    }
  }

  /// 恢复视图选项。
  ///
  /// 失败就用默认值 —— **不能因为一条脏设置让侧边栏打不开**。
  Future<void> _restoreView() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString('view_options');
      if (raw == null) return;
      final m = jsonDecode(raw);
      if (m is Map<String, dynamic> && mounted) {
        setState(() => _view = ViewOptions.fromJson(m));
      }
    } catch (_) {
      // 忽略 —— 用默认值
    }
  }

  // ------------------------------------------------ 上次会话的落盘与恢复（T0）

  /// 「上次停在哪个会话」的存储键。
  ///
  /// 为什么需要它：进程被系统杀掉（`onDestroy`/`onCreate` 都可能没走全）后
  /// 冷启动，`_activeSessionId` 是 null ⇒ 界面回到"第一个工作区 + 空聊天"。
  /// 用户刚选完文件夹、以为工作没了，就会以为"是刚才那个 bug 又来了"。
  static const _kLastSession = 'last_session_v1';

  /// 记下"当前停在哪个工作区的哪个会话"。
  ///
  /// ⚠️ 没有选中会话时**什么都不做**（不是清除）。因为 `_reload()` 结束时会调
  /// 它，而冷启动第一次 `_reload` 时 `_activeSessionId` 本来就是 null ——
  /// 那时若"顺手清掉记录"，就永远恢复不了。清除只走显式的 [_clearLastSession]。
  Future<void> _persistActiveSession() async {
    final id = _activeSessionId;
    if (id == null) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        _kLastSession,
        jsonEncode({'workspace': _activeWorkspace?.path ?? '', 'sessionId': id}),
      );
    } catch (_) {
      // 落盘失败不该影响任何功能
    }
  }

  /// 用户主动切到"没有会话"的状态（换工作区 / 删掉当前会话）时清记录。
  Future<void> _clearLastSession() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_kLastSession);
    } catch (_) {
      // 同上
    }
  }

  /// 冷启动后恢复上次的会话。
  ///
  /// 三道校验，任一不满足就**安静放弃**（回到默认的空态，不弹错）：
  /// 1. 已经有选中的会话（通知点进来等外部请求优先）；
  /// 2. 记录里的工作区还在、且会话真的存在于该工作区（目录可能被删/被移除）；
  /// 3. 恢复过程本身不抛（脏记录不该让首页打不开）。
  Future<void> _restoreActiveSession() async {
    if (_activeSessionId != null) return;
    if (_pendingOpenRequest != null) return;
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_kLastSession);
      if (raw == null) return;
      final m = jsonDecode(raw);
      if (m is! Map) return;
      final sid = (m['sessionId'] as String?) ?? '';
      final wsPath = (m['workspace'] as String?) ?? '';
      if (sid.isEmpty) return;
      for (final w in _workspaces) {
        if (wsPath.isNotEmpty && w.path != wsPath) continue;
        if (!w.exists) continue;
        if (!w.sessions.any((s) => s.id == sid)) continue;
        if (!mounted) return;
        // popFirst: false —— 这里是首页自己恢复，不是从抽屉点进来的
        await _selectSession(w.id, sid, popFirst: false);
        return;
      }
    } catch (_) {
      // 忽略 —— 用默认（不选会话）状态
    }
  }

  /// 更新并持久化保存侧边栏视图选项。
  Future<void> _saveView(ViewOptions v) async {
    setState(() => _view = v);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('view_options', jsonEncode(v.toJson()));
    } catch (_) {
      // 存不下来不影响本次使用
    }
  }

  // ------------------------------------------------------------ 数据加载

  /// 重新读取工作区与会话。
  ///
  /// @param silent true = 不显示加载圈（用于抽屉打开时的静默刷新）。
  ///   不静默的话，每次滑出侧边栏都会闪一下转圈，很难看。
  ///
  /// ## 会话列表走内存缓存（2026-10-23）
  ///
  /// 之前每个工作区都 `await listSessions()` —— N 个工作区 = N 次**串行**
  /// IPC，抽屉每次打开都跑一遍。现在命中 [_sessionCache] 就直接用，
  /// 只有首次/失效后才读。缓存失效点见 [_invalidateSessionCache] 的调用处。
  static const _kDefaultWsBootstrappedKey = 'heracles_default_ws_bootstrapped';

  Future<void> _reload({bool silent = false}) async {
    // ignore: avoid_print
    if (mounted && !silent) setState(() => _loading = true);
    // 本轮开始时记下缓存代次：遍历途中若有失效（用户删/建会话），
    // 本次读到的东西就不要再写进缓存了（见 [_sessionCacheEpoch]）。
    final epoch = _sessionCacheEpoch;
    try {
      var raw = await _bridge.listWorkspaces();
      if (!mounted) return;

      // ★ P1：首次启动且没有任何工作区时，自动静默创建内置默认工作区（删后不重建）。
      if (raw.isEmpty && widget.autoBootstrapDefaultWorkspace) {
        final prefs = await SharedPreferences.getInstance();
        final bootstrapped =
            prefs.getBool(_kDefaultWsBootstrappedKey) ?? false;
        if (!bootstrapped) {
          await prefs.setBool(_kDefaultWsBootstrappedKey, true);
          try {
            final ws = await _bridge.ensureAppWorkspace();
            if (!mounted) return;
            final wsPath = (ws?['path'] as String?) ?? '';
            if (wsPath.isNotEmpty) {
              raw = await _bridge.listWorkspaces();
              if (!mounted) return;
              if (raw.isEmpty && ws != null) {
                raw = <Map<String, dynamic>>[
                  Map<String, dynamic>.from(ws),
                ];
              }
            }
          } catch (_) {
            // 首次自动创建失败时静默降级回空态页，不阻断也不建假会话
          }
        }
      }

      // 保留用户当前的展开状态 —— 否则每次刷新都会重置
      final prevExpanded = {for (final w in _workspaces) w.id: w.expanded};

      final list = <HWorkspace>[];
      for (final m in raw) {
        final path = (m['path'] as String?) ?? '';
        if (path.isEmpty) continue;
        final treeUri = (m['treeUri'] as String?) ?? '';
        // ★ 失效的工作区**照样列出来**（2026-10-20）：
        //   Kotlin 侧保留了记录并标 exists=false，这里只读它、不再自行过滤。
        //   原来"目录不在就整条跳过"会让工作区在侧边栏凭空消失（用户报的 bug）。
        final exists = (m['exists'] as bool?) ?? true;
        // 读该工作区里的真实会话（必须带 treeUri，否则 SAF 下读不到）。
        // 失效的不去读（读它必然抛，且没有意义），也**不缓存空结果** ——
        // 目录之后可能恢复，下次应重新探测。
        List<HSession> sessions;
        if (!exists) {
          sessions = const <HSession>[];
        } else {
          final key = _sessionCacheKey(path, treeUri);
          final cached = _sessionCache[key];
          if (cached != null) {
            sessions = cached;
          } else {
            sessions = await _bridge.listSessions(path, treeUri: treeUri);
            // 代次没变才写缓存 —— 变了说明遍历途中发生过失效
            if (epoch == _sessionCacheEpoch) {
              _sessionCache[key] = sessions;
            }
          }
        }
        list.add(HWorkspace(
          id: path,
          name: (m['name'] as String?) ?? path.split('/').last,
          path: path,
          // 首次加载时默认展开第一个；之后保留用户的选择
          expanded: prevExpanded[path] ?? list.isEmpty,
          writable: (m['writable'] as bool?) ?? true,
          treeUri: treeUri,
          exists: exists,
          sessions: _markActive(sessions),
        ));
      }
      // 排序后再决定"默认展开哪一个"：重排后第一个（默认工作区）应当展开
      var ordered = sortWorkspacesForDisplay(list);
      if (prevExpanded.isEmpty && ordered.isNotEmpty) {
        ordered = [
          ordered.first.copyWith(expanded: true),
          ...ordered.skip(1).map((w) => w.copyWith(expanded: false)),
        ];
      }
      if (!mounted) return;
      setState(() {
        // ★ 2026-12-02（用户报「默认工作区不是在最上面」）：
        //   宿主登记表的顺序不可控，这里按展示规则重排 —— 内置默认工作区置顶。
        _workspaces = ordered;
        _loading = false;
      });
      // 列表刷新后顺手记下"当前停在哪个会话"—— 进程被杀后冷启动靠它恢复
      // （`_persistActiveSession` 在没有选中会话时是 no-op，不会清掉记录）。
      unawaited(_persistActiveSession());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取工作区失败：$e';
      });
    }
  }

  /// 按当前活动会话 ID 为会话列表标注选中态。
  List<HSession> _markActive(List<HSession> sessions) =>
      sessions.map((s) => s.copyWith(active: s.id == _activeSessionId)).toList();

  /// 获取当前展示用的活动工作区，无选中时回退到首个工作区。
  HWorkspace? get _activeWorkspace {
    for (final w in _workspaces) {
      if (w.sessions.any((s) => s.active)) return w;
    }
    return _workspaces.isNotEmpty ? _workspaces.first : null;
  }

  /// **当前所在工作区**（用于"新建会话"归属）—— 只认"选中会话所在的
  /// 那个工作区"，**不确定就是 `null`**。
  ///
  /// 与 [_activeWorkspace] 的分工（两者故意不同）：
  ///   · [_activeWorkspace] 是**显示用**的（顶栏标题、底部信息条），末尾会
  ///     静默回退到 `workspaces.first`，保证界面上永远有个名字可看；
  ///   · 本 getter 是**动作归属用**的，绝不回退 —— 没有选中会话、或会话
  ///     所在工作区已被移除/删除时返回 `null`，让侧边栏去问用户
  ///     （2026-11-03 用户报"点 + 建到了别的工作区"就是回退惹的祸）。
  String? get _currentWorkspaceId =>
      currentWorkspaceIdForSession(_workspaces, _activeSessionId);

  /// 获取当前处于选中状态的会话对象。
  HSession? get _activeSession {
    for (final w in _workspaces) {
      for (final s in w.sessions) {
        if (s.active) return s;
      }
    }
    return null;
  }

  /// 顶部标题栏的名字（无会话时显示）。
  ///
  /// ⚠️ **这里只显示工作区名，不显示仓库名**（2026-10-28 用户纠正）。
  ///
  /// 我一度让它优先显示 GitHub 仓库名，那是错的：**工作区和 GitHub 仓库
  /// 是两个独立概念** —— 工作区是本机的一个目录（有自己的名字），
  /// GitHub 连接是另一个槽位。混在一起用户会以为"工作区被换掉了"。
  ///
  /// 仓库名显示在**底部信息条的第二格（GitHub）**，那里才是它的位置。
  String get _workspaceName => _activeWorkspace?.name ?? tr('未选择工作区');

  // ------------------------------------------------------------ 工作区操作

  /// 仅当侧边抽屉确实处于打开态时才关闭它，绝不盲调 `Navigator.pop()`
  /// 误把根路由 `ChatScreen` 自身弹掉（导致从系统文件夹选择器返回时黑屏）。
  bool _closeDrawerIfOpen() {
    final st = _scaffoldKey.currentState;
    if (st != null && st.isDrawerOpen) {
      st.closeDrawer();
      return true;
    }
    return false;
  }

  /// **选一个已有文件夹**作为工作区（不是"新建目录"）
  Future<void> _pickWorkspace() async {
    // ★ 若从抽屉触发，先关抽屉并等它关完再拉起 SAF 选择器（2026-10-20 真机 bug）；
    //   若从空态页等非抽屉入口触发，绝不能调 `Navigator.pop()` —— 否则会把
    //   根路由 `ChatScreen` 弹空，返回 Heracles 时直接黑屏。
    final wasOpen = _closeDrawerIfOpen();
    if (wasOpen) {
      await Future<void>.delayed(const Duration(milliseconds: 260));
      if (!mounted) return;
    }
    await _openWorkspacePicker();
  }

  /// **真正拉起 SAF 选择器并处理结果**（2026-10-23 从 [_pickWorkspace] 拆出）。
  ///
  /// ## 为什么要拆成两层
  ///
  /// 选到受限目录后的提示弹窗里，「改选子文件夹」要**再拉一次选择器** ——
  /// 而那时抽屉早已关闭。若直接再调 [_pickWorkspace]，它会再
  /// `Navigator.pop()` 一次，把**聊天页本身**弹掉。
  /// 所以「关抽屉 + 让出一帧」与「拉选择器 + 处理结果」必须分开。
  ///
  /// ## 结果三态（2026-10-23 设备组新契约）
  ///
  /// | `pickWorkspace()` 返回 | 处理 |
  /// |---|---|
  /// | `null` | 用户取消（旧行为：一句错误提示，不改工作区） |
  /// | `{ok:false, error, reasonCode, suggest?}` | 弹**可操作的失败提示**（见 [_showPickWorkspaceFailure]） |
  /// | 其它（旧成功 Map，没有 `ok` 键） | **行为一字不变**：切上下文 + 重新加载 |
  Future<void> _openWorkspacePicker() async {
    try {
      final ws = await _bridge.pickWorkspace();
      if (!mounted) return;
      if (ws == null) {
        setState(() => _error = '未选择文件夹（或这个位置无法读写，请换一个）');
        return;
      }
      // ★★ 2026-10-23：设备组新契约 —— 受限目录/网盘不再回 null 装没事，
      //   而是回 `ok:false` + 人话原因 + 两条出路。UI 必须把原因与出路
      //   都摆出来，否则用户只会再撞一次同样的墙。
      if (ws['ok'] == false) {
        await _showPickWorkspaceFailure(ws);
        return;
      }
      // ★ 换工作区 = 换上下文 —— 必须让在途运行的结果失效，
      //   否则上一个工作区某会话的结果会串进新工作区的列表。
      _switchContext();
      setState(() => _activeSessionId = null);
      unawaited(_clearLastSession());
      await _reload();
    } catch (e) {
      if (!mounted) return;
      // ★ 2026-11-02（T0 SAF 黑屏）：**不许**只挂一行红字就完事。
      //
      // 两条路会走到这里：
      // · 超时 —— 选择器期间 Activity 被系统回收，结果丢了（Kotlin 已用
      //   进程级登记 + requestId 尽力找回，找不回才是这里）；
      // · 桥接异常 —— 插件没就绪等。
      //
      // 两种都需要"下一步能点"，所以复用「可操作的失败提示」抽屉：
      // 它自带两条出路（重试 / 改用默认工作区），比一句错误文本有用得多。
      await _showPickWorkspaceFailure({
        'ok': false,
        'reasonCode': 'pick_failed',
        'error': '$e',
        'suggest': [
          {
            'action': 'pick_subfolder',
            'title': '重试选择文件夹',
            'detail': '再打开一次系统选择器。若仍被系统回收，改用「默认工作区」最稳。',
          },
          {
            'action': 'use_app_workspace',
            'title': '使用「默认工作区」',
            'detail': 'App 自带目录，不经过系统选择器，不会再被回收。',
          },
        ],
      });
    }
  }

  /// **「这个文件夹用不了」的可操作提示**（2026-10-23，设备组新契约）。
  ///
  /// ## 输入形状（Kotlin `FolderPickerBridge` / `MainActivity`）
  ///
  /// ```json
  /// {"ok": false,
  ///  "reasonCode": "restricted" | "no_local_path",
  ///  "error": "中文解释（可含 \n）",
  ///  "suggest": [{"action":"pick_subfolder","title":"…","detail":"…"},
  ///              {"action":"use_app_workspace","title":"…","detail":"…"}]}
  /// ```
  ///
  /// ## 为什么必须做成"可点的出路"
  ///
  /// 这是 **Android 11+ 的系统限制**（根目录 / Download / Android 目录不给
  /// 授权），系统自己弹的三行字没有任何指导性。只回一句"请换一个"，
  /// 用户只会再撞一次；把"下一步该点什么"直接做成按钮才是有效提示。
  ///
  /// 两条出路都是**真的能用**：
  /// 1. 改选**子文件夹** ⇒ 重新拉起选择器（走 [_openWorkspacePicker]）
  /// 2. 「默认工作区」⇒ App 私有目录（[ensureAppWorkspace]，完全不经过 SAF）
  ///
  /// 视觉：2026-10-27 起与全 App 统一走底部抽屉（BwSheetShell）——
  /// 此前与 [_editQueued] 共用一套"屏宽 88% 居中宽弹窗"规格，
  /// 居中弹窗退役后一并迁移，内容（原因正文 + 出路卡片）不变。
  Future<void> _showPickWorkspaceFailure(Map<String, dynamic> ws) async {
    final error = (ws['error'] as String?)?.trim() ?? '';
    final reason = (ws['reasonCode'] as String?)?.trim() ?? '';
    // 标题按原因分：网盘（无本地路径）、系统受限、选择结果没回来，是三回事。
    final title = switch (reason) {
      'no_local_path' => '这个位置没有本地文件夹',
      // 超时/桥接失败：不是"文件夹不行"，而是"根本没拿到文件夹"
      'pick_failed' => '没能收到选择结果',
      _ => '这个文件夹不能用作工作区',
    };

    // Kotlin 给的出路；老版本/`no_local_path` 分支没带 ⇒ 用同样的两条兜底。
    final suggestions = <({String action, String title, String detail})>[];
    final raw = ws['suggest'];
    if (raw is List) {
      for (final it in raw) {
        if (it is! Map) continue;
        final t = (it['title'] as String?)?.trim() ?? '';
        if (t.isEmpty) continue;
        suggestions.add((
          action: (it['action'] as String?)?.trim() ?? '',
          title: t,
          detail: (it['detail'] as String?)?.trim() ?? '',
        ));
      }
    }
    if (suggestions.isEmpty) {
      suggestions.addAll([
        (
          action: 'pick_subfolder',
          title: tr('改选子文件夹'),
          detail: tr('点进去选一个具体的项目文件夹（子文件夹可以正常授权）。'),
        ),
        (
          action: 'use_app_workspace',
          title: tr('使用「默认工作区」'),
          detail: tr('App 自带的目录，不受这个限制，创建后可以直接开始干活。'),
        ),
      ]);
    }

    /// 第 [i] 条出路对应哪个动作（Kotlin 没给 action 时按位置兜底）。
    String actionOf(int i) {
      final a = suggestions[i].action;
      if (a.isNotEmpty) return a;
      return i == 0 ? 'pick_subfolder' : 'use_app_workspace';
    }

    final action = await showModalBottomSheet<String>(
      enableDrag: false,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(),
      builder: (dlgCtx) {
        final h = Hue.of(dlgCtx);
        // 键盘此时一般不在，但仍按"剩余高度"算，避免大字号时溢出
        final insets = MediaQuery.viewInsetsOf(dlgCtx).bottom;
        final available = MediaQuery.sizeOf(dlgCtx).height - insets;
        return BwSheetShell(
          onDismissRequest: () => Navigator.of(dlgCtx).pop(),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                  HSpace.lg, HSpace.md, HSpace.lg, HSpace.md + insets),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(AppIcons.warning,
                          size: 20, color: HColors.warnOn(h.dark)),
                      const SizedBox(width: HSpace.sm),
                      Expanded(
                        child: Text(
                          title,
                          textAlign: TextAlign.left,
                          style: TextStyle(
                            color: h.text,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: HSpace.md),
                  // 原因正文：左对齐、行高 1.5、不截断；过长时内部滚动
                  // （错误文案由 Kotlin 给定，可能带换行 —— 原样展示，不裁剪）
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: available * 0.35),
                    child: SingleChildScrollView(
                      child: Text(
                        error.isEmpty ? tr('这个位置不能用作工作区。') : error,
                        textAlign: TextAlign.left,
                        style: TextStyle(
                          fontSize: kBodySize,
                          height: 1.5,
                          color: h.textDim,
                        ),
                      ),
                    ),
                  ),
                  // 出路：纵向排列的可点按钮（标题 + 一句说明）
                  if (suggestions.isNotEmpty) ...[
                    const SizedBox(height: HSpace.lg),
                    for (var i = 0; i < suggestions.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: HSpace.sm),
                        child: CupertinoButton(
                          padding: EdgeInsets.zero,
                          onPressed: () =>
                              Navigator.of(dlgCtx).pop(actionOf(i)),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                                horizontal: HSpace.md, vertical: HSpace.sm + 2),
                            decoration: BoxDecoration(
                              color: h.surface,
                              borderRadius: BorderRadius.circular(HRadius.md),
                              border: Border.all(color: h.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  suggestions[i].title,
                                  textAlign: TextAlign.left,
                                  style: TextStyle(
                                    fontSize: kBodySize,
                                    fontWeight: FontWeight.w600,
                                    color: h.accent,
                                  ),
                                ),
                                if (suggestions[i].detail.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    suggestions[i].detail,
                                    textAlign: TextAlign.left,
                                    style: TextStyle(
                                      fontSize: kBodySize,
                                      height: 1.35,
                                      color: h.textFaint,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                  // 关掉 = 什么都不改（安全默认）
                  Align(
                    alignment: Alignment.centerRight,
                    child: CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                          horizontal: HSpace.lg, vertical: 6),
                      onPressed: () => Navigator.of(dlgCtx).pop(),
                      child: Text(tr('取消'),
                          style: TextStyle(fontSize: 15, color: h.textDim)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (!mounted || action == null) return;
    if (action == 'pick_subfolder') {
      // ★ 等弹窗退场再拉系统选择器（同 [_pickWorkspace] 对抽屉的处理）。
      //   `startActivityForResult` 在 route 过渡的那一帧发起有被系统吞掉
      //   的历史（2026-10-20 真机 bug）—— 这里让出 ~0.2s，成本可忽略。
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (!mounted) return;
      // 抽屉已关，不能再走 _pickWorkspace（那会多 pop 一次聊天页）
      await _openWorkspacePicker();
    } else if (action == 'use_app_workspace') {
      // 直接走拆分出来的内层（不 pop 路由）—— 语义与 _addAppWorkspace 一致
      await _ensureAppWorkspace();
    }
  }

  /// **登记并使用内置「应用工作区」**（2026-10-17）—— 一个"能构建"的工作区。
  ///
  /// ## 为什么需要第二个入口（而不是让 [_pickWorkspace] 兜底）
  ///
  /// 编码层（构建 APK / 逆向）要求工作区**同时**能被 App 与 shell 写：
  /// 中间产物由 shell（Shizuku/Stellar）产出，插 dex / 进程内对齐 / 读产物由 App 自己写。
  /// 真机实测（`测试机`，2026-10-17）同时满足的只有
  /// `Android/data/<pkg>/files/**`，而 SAF 选择器**选不到**那里。
  /// 用户若选了 `/sdcard` 上的项目，构建会跑到一半才因写权限失败。
  ///
  /// 所以两个入口**互不兜底**：用户必须知道自己在选"我自己的项目"
  /// 还是"能构建的内置目录"。
  ///
  /// ## 为什么要顺手建一个会话
  ///
  /// ~~侧边栏的列表**只渲染有会话的工作区**（分组视图过滤掉 `sessions.isEmpty`）~~
  ///
  /// **【2026-10-20 已修】** 那句话描述的正是本轮的 bug 根因 ——
  /// 侧边栏曾把空工作区整个过滤掉（用户选了文件夹却**看不到任何工作区**）。
  /// 现在 `workspace_drawer` 会列出所有工作区，空工作区也显示（带"新建会话"入口）。
  /// 所以"顺手建会话"不再是**可见性**的前提，只是让用户点完就能直接开始聊。
  ///
  /// ⚠️ 但仍保留这段逻辑：用户点「使用默认工作区」的意图就是"我要开始干活"，
  ///    直接给他一个能发消息的会话比让他再点一次「新会话」更顺。
  Future<void> _addAppWorkspace() async {
    // ★ 同 [_pickWorkspace]：仅在抽屉打开时关闭并让出过渡帧，绝不误弹根路由
    final wasOpen = _closeDrawerIfOpen();
    if (wasOpen) {
      await Future<void>.delayed(const Duration(milliseconds: 260));
      if (!mounted) return;
    }
    await _ensureAppWorkspace();
  }

  /// **真正登记默认工作区**（2026-10-23 从 [_addAppWorkspace] 拆出）。
  ///
  /// 拆出的原因与 [_openWorkspacePicker] 相同：选文件夹失败的提示弹窗里，
  /// 「使用「默认工作区」」要**直接调它** —— 那时抽屉已关，
  /// 不能再 `Navigator.pop()` 一次（会把聊天页弹掉）。
  Future<void> _ensureAppWorkspace() async {
    try {
      final ws = await _bridge.ensureAppWorkspace();
      if (!mounted) return;
      final path = (ws?['path'] as String?) ?? '';
      if (path.isEmpty) {
        // 建不出来就如实报 —— 不假装成功、不留一个点不动的空工作区
        setState(() => _error = '无法创建默认工作区');
        return;
      }
      final treeUri = (ws?['treeUri'] as String?) ?? '';

      // ★ 换工作区 = 换上下文 —— 必须让在途运行的结果失效，
      //   否则上一个工作区某会话的结果会串进新工作区的列表（同 [_pickWorkspace]）。
      _switchContext();

      final id = await _bridge.createSession(path, '新会话', treeUri: treeUri);
      if (!mounted) return;
      setState(() {
        _activeSessionId = id;
        _messages.clear();
        // 目标是**会话级且持久**的：切会话时换成该会话自己的目标
        unawaited(_loadSessionGoal());
        _metrics.clear();
        // ★ T1-4：新建会话 = 新账本（见 _newSession）。
        _usageBySession.remove(id);
        _error = null;
      });
      await _reload();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  /// #14：在 App 私有目录克隆 Git 仓库（天然兼容沙箱命令与原生 git）。
  Future<void> _cloneRepoToPrivateWorkspace() async {
    final urlCtrl = TextEditingController();
    final url = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: HSheet.defaultBarrierColor,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      builder: (ctx) {
        final h = Hue.of(ctx);
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
          child: BwSheetShell(
            title: '克隆 Git 仓库',
            onDismissRequest: () => Navigator.of(ctx).pop(),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: urlCtrl,
                      autofocus: true,
                      style: TextStyle(fontSize: kBodySize, color: h.text),
                      decoration: InputDecoration(
                        hintText: 'https://github.com/user/repo.git',
                        hintStyle: TextStyle(
                          fontSize: kBodySize,
                          color: h.textFaint,
                        ),
                      ),
                    ),
                    const SizedBox(height: HSpace.lg),
                    BwActionCard(
                      h: h,
                      icon: CupertinoIcons.arrow_down_doc,
                      label: '克隆到私有工作区',
                      onTap: () => Navigator.of(ctx).pop(urlCtrl.text.trim()),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    urlCtrl.dispose();
    if (url == null || url.isEmpty || !mounted) return;

    final repoName = url
        .split('/')
        .where((s) => s.isNotEmpty)
        .lastOrNull
        ?.replaceAll(RegExp(r'\.git$'), '') ??
        'git-repo';
    final ws = await AgentBridge.createPrivateWorkspace(repoName);
    if (!mounted) return;
    final path = (ws?['path'] as String?) ?? '';
    if (path.isEmpty) {
      showIosToast(context, '无法创建私有工作区');
      return;
    }
    _switchContext();
    final sid = await _bridge.createSession(path, repoName);
    if (!mounted) return;
    setState(() {
      _activeSessionId = sid;
      _messages.clear();
      unawaited(_loadSessionGoal());
      _metrics.clear();
      _usageBySession.remove(sid);
      _error = null;
    });
    await _reload();
    if (!mounted) return;
    _scaffoldKey.currentState?.closeDrawer();
    _onSend('请把仓库 $url 克隆到当前工作区目录，并检查目录结构。');
  }

  /// #14：SAF 外部目录 ↔ App 私有沙箱镜像目录增量同步。
  Future<void> _syncSafWorkspace(HWorkspace workspace, String direction) async {
    final res = await AgentBridge.syncSafMirror(
      safPath: workspace.path,
      direction: direction,
    );
    if (!mounted) return;
    if (!res.ok) {
      showIosToast(context, res.error ?? '同步失败');
      return;
    }
    await _reload();
    if (!mounted) return;
    final label = direction == 'to_saf' ? '已回写外部目录' : '已同步到私有沙箱';
    showIosToast(context, '$label（更新 ${res.copied}，跳过 ${res.skipped}）');
  }

  /// 从列表移除一个工作区。
  ///
  /// ★ **这是第 5 条换上下文路径**（2026-10-10 修复 M-1）。
  ///
  /// 移除后 [_reload] 会让 [`_activeWorkspace`] **静默回退**到
  /// `_workspaces.first` —— 即"当前在看的工作区"变了。
  /// 若这里不自增代号，在途运行的守卫仍返回 true，
  /// 那个运行的结果就会渲染进**另一个工作区**的列表。
  ///
  /// 所以必须调 [_switchContext]（自增代号 + 停实时流）。
  ///
  /// ⚠️ 注意：即使移除的**不是**当前工作区，也照样自增 ——
  /// 判断"哪个是当前"依赖 `_workspaces` 的顺序，而 `_reload` 之后
  /// 那个顺序可能变。**无条件作废更安全**：代价只是丢弃一次
  /// 已经落盘的运行结果，切回去还能看到。
  Future<void> _removeWorkspace(String workspaceId) async {
    _switchContext();
    await _bridge.removeWorkspace(workspaceId);
    await _reload();
  }

  /// **在系统文件管理里打开工作区文件夹**（抽屉工作区菜单点路径）。
  /// 打不开（系统限制/无文件管理器）时 toast 如实提示，不假装成功。
  HWorkspace? _workspaceById(String id) {
    for (final w in _workspaces) {
      if (w.id == id) return w;
    }
    return null;
  }

  /// **浏览文件**（App 内）：任何位置都能看内容（含 `Android/data` 下的默认工作区）。
  Future<void> _browseWorkspaceFiles(String workspaceId) async {
    final ws = _workspaceById(workspaceId);
    if (ws == null) return;
    await showWorkspaceFilesSheet(
      context,
      workspaceName: ws.name,
      rootPath: ws.path,
    );
  }

  /// **用手机文件管理打开**（2026-12-03 用户要求）。
  ///
  /// MIUI/HyperOS 的文件管理不认目录 URI（实测 ACTION_VIEW 无法 resolve、
  /// 路径 extras 被忽略），只能被显式拉起并停在内部存储根；
  /// 能「直接停在某个文件夹」的是 `_openWorkspaceInFiles`。
  Future<void> _openWorkspaceWithFileManager(String workspaceId) async {
    final ws = _workspaceById(workspaceId);
    if (ws == null) return;
    final err = await const FolderOpener()
        .open(ws.path, treeUri: ws.treeUri, mode: 'fileManager');
    if (err != null && mounted) {
      showIosToast(context, err);
    }
  }
  /// **在资源管理器中打开**（外部）：交给系统文件管理器，像电脑那样浏览。
  ///
  /// ⚠️ 平台限制（如实说明，不假装成功）：内置「默认工作区」位于
  /// `/storage/emulated/0/Android/data/<pkg>/files/app-workspace` ——
  /// Android 11+ **禁止**任何第三方（含系统文件管理器）浏览 `Android/data`，
  /// 这一条打不开是系统行为。用户自己选的工作区（共享存储）可以正常打开。
  Future<void> _openWorkspaceInFiles(String workspaceId) async {
    final ws = _workspaceById(workspaceId);
    if (ws == null) return;
    final err = await const FolderOpener().open(ws.path, treeUri: ws.treeUri);
    if (err != null && mounted) {
      showIosToast(context, err);
    }
  }

  /// 切换指定工作区在侧边栏中的展开或收起状态。
  void _toggleWorkspace(String workspaceId) {
    setState(() {
      _workspaces = _workspaces
          .map((w) => w.id == workspaceId ? w.copyWith(expanded: !w.expanded) : w)
          .toList();
    });
  }

  // ------------------------------------------------------------ 会话操作

  /// 在指定工作区下新建会话并切换为当前上下文。
  Future<void> _newSession(String workspaceId) async {
    // ★ 2026-11-03：**不许猜**。原先这里是
    //   `_workspaces.firstWhere((w) => w.id == workspaceId,
    //                            orElse: () => _workspaces.first)`
    //   —— 传入的 workspaceId 若已不存在（工作区被移除/文件夹被删），
    //   它会拿**第一个工作区**的 `treeUri` 去给一个**不存在的 id** 建会话：
    //   id 与 treeUri 张冠李戴，要么报错要么把会话落到别处。
    //   现在：认定不了就**明确告诉用户**并停手（不猜、不兜底）。
    HWorkspace? ws;
    for (final w in _workspaces) {
      if (w.id == workspaceId) ws = w;
    }
    if (ws == null) {
      showIosToast(context, tr('这个工作区已经不在了，请重新选一个'));
      return;
    }
    if (!ws.exists) {
      showIosToast(context, '「${ws.name}」的文件夹已失效，先修好或换一个工作区');
      return;
    }
    _closeDrawerIfOpen();
    // 新建会话 = 换上下文：让在途运行失效，并停掉实时流
    _switchContext();
    final id = await _bridge.createSession(workspaceId, '新会话', treeUri: ws.treeUri);
    if (!mounted) return;
    setState(() {
      _activeSessionId = id;
      _messages.clear();
        // 目标是**会话级且持久**的：切会话时换成该会话自己的目标
        unawaited(_loadSessionGoal());
      _metrics.clear();
      // ★ T1-4（2026-10-31）：新建会话 = 新的一本用量账 —— 防御性清掉同 id
      //   的旧累计（正常不会有），保证显示的一定是这个会话自己的数。
      _usageBySession.remove(id);
      _error = null;
    });
    await _reload(silent: true);
  }

  /// ★★ 切换会话（2026-10-10 严重 bug 修复）
  ///
  /// ## 曾经的 bug
  ///
  /// 首版切换会话时直接 `_messages.clear()` —— 而消息**只存在内存里**，
  /// 所以切走再切回来，记录**永久消失**。
  ///
  /// 用户反馈原话：
  /// > "切换会话，会话之前的记录没了，这个很恐怖啊！！"
  ///
  /// ## 现在
  ///
  /// 消息在**发送的瞬间**就写进 `<工作区>/.heracles/sessions/<id>.jsonl`，
  /// 切换时从磁盘**读回来**。
  ///
  /// ## 与 ADR-015 的关系
  ///
  /// ADR-015 说"不同会话的缓存语义不兼容"—— 那讲的是**发送给模型的前缀**，
  /// 不是**用户可见的历史**。两者是不同层次的东西，之前我混淆了。
  Future<void> _selectSession(String workspaceId, String sessionId,
      {bool popFirst = true}) async {
    // popFirst：从抽屉点进来时先关抽屉；从「已归档对话」页打开时
    // 路由已由调用方退干净，这里再 pop 会把聊天页自己弹掉。
    if (popFirst) _closeDrawerIfOpen();

    // ★ 切会话 = 换上下文：让在途运行的结果失效（否则 A 的结果会串进 B），
    //   并停掉实时流（旧会话的事件不该再进来）
    _switchContext();

    setState(() {
      _activeSessionId = sessionId;
      _workspaces = _workspaces
          .map((w) => w.copyWith(
                sessions: w.sessions
                    .map((s) => s.copyWith(active: s.id == sessionId))
                    .toList(),
              ))
          .toList();
      // 先清空显示，随后用磁盘内容填满（避免看到上一个会话的残留）
      _messages.clear();
        // 目标是**会话级且持久**的：切会话时换成该会话自己的目标
        unawaited(_loadSessionGoal());
      _metrics.clear();
      _error = null;
      _loadingHistory = true;
      // ★ T1-1（2026-10-31）：上下文占用属于**上一个会话**，切换/加载前先复位，
      //   否则顶栏会短暂显示上个会话的环数（甚至把「—」拖到新会话）。
      _contextLimit = -1;
      _frozenTokens = -1;
      _contextBreakdown = const <String, int>{};
    });

    try {
      final raw = await _bridge.loadMessages(
        workspaceId,
        sessionId,
        treeUri: _treeUriOf(workspaceId),
      );
      // 防止快速切换会话时，旧会话较慢的异步加载结果回写覆盖当前会话状态
      if (!mounted || _activeSessionId != sessionId) return;
      // ★ T1-4（2026-10-31）：从落盘行恢复"本会话累计用量"。
      //
      // 用户报的现象：切会话/重启后顶栏命中率变回「—」—— 因为 `_usageBySession`
      // 只在 run 收尾时写内存，`_toMessages` 对 `role:"usage"` 行又直接 break。
      // 现在后端每 run 收尾追加一条 `role:"session_usage"` 累计汇总行，这里读它。
      //
      // 规则全在 [sessionUsageFromRows]（有汇总行**只认汇总**，绝不与旧累计行
      // 叠加；旧会话没有汇总行才用 assistant/usage 行降级累计；无数据 ⇒ 清掉
      // 旧 key，UI 显示「—」，不编 0%）。
      final restoredUsage = sessionUsageFromRows(raw);
      // 历史里的内部驱动行要还原成 `/goal <目标>` —— 先把该会话的目标读出来。
      final goalForHistory = await _goalStore.load(sessionId);
      if (!mounted || _activeSessionId != sessionId) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(_toMessages(raw,
              goalObjective: goalForHistory?.objective));
        _viewingSubAgentId = null;
        _liveSubAgents.clear();
        for (final msg in _messages) {
          if (msg is HToolCall &&
              (msg.tool == 'spawn_agents' || msg.tool == 'delegate_task')) {
            _liveSubAgents.addAll(
              parseSubAgentsFromToolResult(msg.result, args: msg.args),
            );
          }
        }
        _syncSubAgentsNotifier();
        // ★ T0-2：记下这次读了多少**文件行** —— 翻页 offset 从这里起算。
        _historyLinesLoaded = _sessionLinesOf(raw);
        _historyLoadingEarlier = false;
        if (restoredUsage != null) {
          _usageBySession[sessionId] = restoredUsage;
        } else {
          // 没有可恢复的数据 = 这个会话真的没有用量账本（新建/清空过）——
          // 不能留着上一轮切走前的内存旧值冒充它。
          _usageBySession.remove(sessionId);
        }
        _loadingHistory = false;
        _stickToBottom = true;
        _hasNewContent = false;
        _anchoringSessionBottom = _messages.isNotEmpty;
      });

      // ★ T1-1（2026-10-31）：会话加载完成立刻刷新上下文占用 ——
      //   旧实现只在"打开用量抽屉 / run 结束"时刷新，冷启动直接进历史会话时
      //   `_contextLimit` 还是初值 -1 ⇒ 顶栏永远「上下文 —」，直到用户点开
      //   用量抽屉才突然有数（真机复现）。刷新失败保持「—」，不编 0%。
      unawaited(_refreshContextUsage());

      // ★ 切回一个**仍在运行**的会话 → 重连事件订阅（2026-10-11，t11 的 #3）
      //
      // 不重连的话，用户只能干等 `run()` 返回（一轮 5–20 秒，多轮近 3 分钟）
      // 且界面看不出任何在跑的迹象 —— 那正是 B1-b「切回来像坏了」。
      //
      // 放在 `loadMessages` **之后**：先把磁盘上的历史铺好，
      // 再让实时事件往后追加，顺序才对（否则新事件会被随后的 clear 冲掉）。
      final r = _inflightRun;
      if (r != null && _isViewingRun(r)) {
        _reconnectLive(r);
        // 重连后可能在等第一个事件 —— 先给一句"正在运行"，
        // 别让用户在两次事件之间以为又停了
        setState(() {
          final id = _progressId ?? _nextId();
          _progressId = id;
          _upsertProgress(id, tr('正在运行…（等待模型输出）'));
        });
      }

      // 切会话 = 显式动作：多帧校准贴底（ListView.builder 懒加载首帧估算 maxScrollExtent 偏小）
      _scrollToBottom(force: true, settle: true, anchorSession: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingHistory = false;
        _anchoringSessionBottom = false;
        _error = '读取会话记录失败：$e';
      });
    }
  }

  /// 把磁盘上的消息行转成 UI 模型。
  ///
  /// 磁盘格式见 `docs/22-会话持久化.md`：
  /// ```json
  /// {"role":"user","text":"...","ts":123}
  /// {"role":"tool","tool":"write_file","args":{...},"result":"...","ok":true}
  /// {"role":"assistant","text":"...","cached":1024,"prompt":1200,"out":50,"ms":6530}
  /// ```
  /// 内部驱动轮的请求文本（不是用户说的话）。
  ///
  /// 宿主会把**每次 run 的请求**落盘，所以"目标自动开工/自动续轮"这几轮也会
  /// 在会话记录里留下一条 `role:user` 行。这些不是用户发的消息：
  /// 读回时不能显示成用户气泡，而要**还原成 `/goal <目标>`**
  /// （2026-12-01 用户报「目标完成后用户气泡没了」的根因就在这）。
  static const Set<String> _internalRunTexts = {
    '开始执行目标。',
    '继续执行目标。',
    '继续执行目标（自动续轮）。',
  };

  /// 读回历史时把内部驱动行还原成命令气泡（返回 null = 跳过该行）。
  String? _restoreUserText(String raw, {String? goalObjective}) {
    final recovered = recoverUserText(raw);
    if (recovered == null) return null;
    if (!_internalRunTexts.contains(recovered.trim())) return recovered;
    if (goalObjective == null || goalObjective.isEmpty) return null;
    return '/goal $goalObjective';
  }


  /// 将持久化读取的原始消息行列表转换为 UI 消息模型列表。
  List<HMessage> _toMessages(List<Map<String, dynamic>> raw,
      {String? goalObjective}) {
    // ★ T0-2（2026-10-31）：分页状态由本批行决定 —— 每次重放先复位
    //   （合成分页行只在"还有更早"时出现，见下面的 case 'system'）。
    _historyHasEarlier = false;
    // ★ 计划恢复（M2，2026-10-24 / T1-3 2026-10-31 修正）：只认**最后一条**
    //   `role:"plan"` 行。
    //
    // ## 旧实现为什么让"已完成任务"的岛复活
    //
    // 旧代码逐行 `restoredPlanFromRow(m)` 并 `continue`：同一 run 的 JSONL 里
    // 常见「4/5 未完成」→「5/5 reachedGoal:true」两帧；最后那帧返回 null 时
    // 只是 continue，**前面 4/5 的快照就留在了字段里** ⇒ 切会话/杀进程重开后
    // 顶上一个"4/5 进行中"的岛常驻，而任务其实早完成了。
    //
    // 现在：先找最后一条 plan 行，只应用它；它是已完成/空计划 ⇒ 清空状态。
    final restored = restoredPlanFromRows(raw);
    if (restored == null) {
      // 最后一条是"已完成/全 cancelled/空计划"，或这批行没有任何 plan
      // （新会话/纯对话）⇒ 不恢复，并清空旧快照
      _planSteps = null;
      _planDone = 0;
      _planActive = 0;
      _planCancelled = const {};
      _planReachedGoal = null;
      _planClosedReason = null;
    } else {
      _planSteps = restored.steps;
      _planDone = restored.done;
      _planActive = restored.active;
      _planReachedGoal = restored.reachedGoal;
      _planClosedReason = restored.closedReason;
    }
    final out = <HMessage>[];
    for (final m in raw) {
      final role = (m['role'] as String?) ?? '';
      final text = (m['text'] as String?) ?? '';
      final id = _nextId();

      switch (role) {
        case 'user':
          // ★ 2026-12-01（用户报「目标完成后，用户发的气泡没了」）：
          //   会话落盘的是**发给模型的 wire 文本**（含目标/技能/plan 注入块），
          //   读回时必须**还原成用户原话**；还原不出（老脏数据）就跳过这条，
          //   而不是显示一整段注入模板、也不是整条藏掉。
          final recovered =
              _restoreUserText(text, goalObjective: goalObjective);
          if (recovered == null) break;
          final atts = attachmentsFromRow(m['attachments'], id);
          final attach = m['attach'] as String?;
          out.add(HUserMessage(
            id: id,
            text: atts.isNotEmpty || attach == null || attach.isEmpty
                ? recovered
                : '$recovered\n\n📎 $attach',
            attachments: atts,
          ));
        case 'tool':
          final argsRaw = m['args'];
          final args = <String, String>{};
          if (argsRaw is Map) {
            argsRaw.forEach((k, v) => args[k.toString()] = v.toString());
          }
          // ★★ 读回时还原三态（2026-10-10 修复 H-1）★★
          //
          // 新记录带 `state`（succeeded / failed / blocked）；
          // `blocked` 必须还原成 `HBlocked`，**绝不能**画成工具卡片 ——
          // 否则切会话/重启后又变回那张假的绿色成功卡。
          //
          // 老记录没有 `state`，只有 `ok`：**不追溯**，按 `ok` 落地。
          // 那几条历史记录仍会显示成功 —— 这是如实的结果，
          // 我们不用不可靠的规则去改写用户的历史（见 SessionStore 的说明）。
          final state = m['state'] as String?;
          if (state == 'blocked') {
            // 原因优先用落盘的 `reason`（用户要知道**为什么**被拦），
            // 老记录没有就退到 result，再不行给个通用文案
            final reason = (m['reason'] as String?)?.trim();
            final res = (m['result'] as String?)?.trim();
            out.add(HBlocked(
              id: id,
              reason: (reason != null && reason.isNotEmpty)
                  ? reason
                  : ((res != null && res.isNotEmpty)
                      ? res
                      // 老记录没存原因 —— 给一句**不与标题重复**的话，
                      // 否则标题与正文都写"已拦截，未执行"，看起来像 bug
                      : '本轮请求未被执行（原因未记录）'),
              tool: m['tool'] as String?,
              args: args.isEmpty ? null : args,
            ));
          } else {
            out.add(HToolCall(
              id: id,
              tool: (m['tool'] as String?) ?? tr('未知工具'),
              args: args,
              result: m['result'] as String?,
              status: state != null
                  // 新记录：只认 state
                  ? (state == 'succeeded'
                      ? ToolStatus.success
                      : ToolStatus.failure)
                  // 老记录：按 ok 回落（不会误报成功以外的状态）
                  : ((m['ok'] as bool?) == true
                      ? ToolStatus.success
                      : ToolStatus.failure),
            ));
          }
        case 'assistant':
          // ★ 变更报告挂在助手行自己的 `changes` 字段上（2026-10-22），
          //   重开会话时卡片位置与实时一致（总结下面、操作行上面）。
          final changes = (m['changes'] as List? ?? const [])
              .map(HChangeFile.fromMap)
              .whereType<HChangeFile>()
              .toList();
          out.add(HAssistantMessage(
            id: id,
            text: text,
            changes: changes.isEmpty ? null : changes,
          ));
          // ★ 完成时间从记录 ts 恢复（2026-10-27 用户报「几点几分不显示」）：
          //   实时路径在 _runAgent 里给 _answerTs 打点，但重放历史时
          //   _toMessages 给每行换了新 id、又没人恢复时间戳 ⇒ 操作行
          //   右侧的时间永远为空。记录里 ts 现成，顺手恢复。
          final tsMs = (m['ts'] as num?)?.toInt();
          if (tsMs != null && tsMs > 0) {
            _answerTs[id] = DateTime.fromMillisecondsSinceEpoch(tsMs);
          }
          // ★ 2026-12-03（用户报「会话结束下方 Token 用量不对」）：
          //   新落盘行是**整次运行**的合计（`prompt`/`out`/`cached`）+ 模型用时
          //   `modelMs`。旧行（这次修复之前写的）只有最后一轮 + 整场墙钟 `ms`：
          //   token 只能按旧值显示（不追溯改写历史）；`ms` 是含工具的墙钟，
          //   **不能**再冒充「模型耗时」⇒ 旧行 `wallMs=0`，面板隐藏该行。
          final modelMs = (m['modelMs'] as num?)?.toInt();
          _metrics[id] = TurnMetrics(
            cachedTokens: (m['cached'] as num?)?.toInt(),
            promptTokens: (m['prompt'] as num?)?.toInt() ?? 0,
            outputTokens: (m['out'] as num?)?.toInt() ?? 0,
            wallMs: modelMs ?? 0,
          );
        case 'system':
          // ★ T0-2（2026-10-31）：SessionStore 的**合成分页提示行**
          //   （`_synthetic:"paging"`，尾部读取时插在列表头）不是会话内容
          //   —— 不产出气泡。旧实现把它画成 assistant 气泡，用户看到
          //   「会话记录超过通道 1MB 上限…」会以为是模型说的话。
          //   现在只置分页状态，由列表顶部的「更早消息未加载」横幅承载。
          if (m['_synthetic'] == 'paging') {
            _historyHasEarlier = true;
            break;
          }
          // 读取出错时的提示 —— 必须显示，否则用户以为记录真的没了
          out.add(HAssistantMessage(id: id, text: text));
          final sysTs = (m['ts'] as num?)?.toInt();
          if (sysTs != null && sysTs > 0) {
            _answerTs[id] = DateTime.fromMillisecondsSinceEpoch(sysTs);
          }

        // ---- ★ `role=usage`：失败 run 的记账行（2026-10-19）----
        //
        // Kotlin 侧在一次 run **没跑出最终回答**（出错 / 中断 / 撞预算）时会追加一行
        // `{"role":"usage","cached":…,"prompt":…,"out":…}`：那些请求真的发出去了、
        // 真的花了钱，不记的话「一次失败 = 整次 run 的 usage 蒸发」。
        //
        // 这里是**纯记账**行，不是对话：**不产出任何气泡**（`finalText` 是空的，
        // 落成 assistant 会多一个空气泡）。将来若要给用户看，应挂到用量面板而不是聊天流。
        case 'usage':
          break;

        // ---- ★★ 工作步骤（2026-10-12，S5 修复「切会话步骤消失」）★★ ----
        //
        // ## 用户报的 bug
        //
        // > "我从会话1切换会话2，前面几轮输出的工作步骤不见了……
        // >  但是它已经生成的步骤会消失"
        //
        // ## 根因
        //
        // `HStepStream`（逐字步骤）**过去根本不落盘** ——
        // 切会话 → `_messages.clear()` → 从磁盘重读 → 磁盘上没有步骤
        // ⇒ 消失。见 `models/message.dart` 顶部被推翻的旧设计说明。
        //
        // ## 现在
        //
        // Kotlin 侧在**每个步骤结束时**追加一行 `{"role":"step",...}`
        // （`SessionStore.appendStep`），这里把它**还原成同一张步骤卡片**
        // —— 用的就是实时路径那个 `HStepStream`，所以「实时看到的」与
        // 「切回来读到的」长得一样（同一套渲染代码，不会两处漂移）。
        //
        // ⚠️ 未知 role 必须**静默跳过**而不是崩 —— `.jsonl` 是长期存在的
        // 用户数据，将来加 role 时旧版本 App 仍要能读出其余消息
        // （本 switch 无 `default:`，正是这个语义：不认识就什么都不做）。
        case 'step':
          out.add(HStepStream(
            id: id,
            // 落盘时 stepId 可能缺失（兜底路径）—— 补一个稳定的占位 id
            stepId: (m['stepId'] as String?) ?? 'disk-$id',
            title: (m['title'] as String?) ?? '',
            index: (m['i'] as num?)?.toInt(),
            reasoning: (m['think'] as String?) ?? '',
            text: text,
            // ★ 读回来的都是**已结束**的步骤：不能再画成"正在生成"，
            //   否则用户切回来会看到一堆永远转圈的卡片。
            finished: true,
            status: (m['stage'] as String?) ?? StepStage.ok.wire,
            durationMs: (m['ms'] as num?)?.toInt(),
            // ★ 落盘时被上限截断过 —— 如实告知，不假装完整
            truncated: (m['truncated'] as bool?) == true,
          ));

        // ---- ★ `role=changes`：变更报告（2026-10-22）----
        //
        // 与实时路径同一份数据（run 收尾时落盘），所以"当时看到的"
        // 与"重开读回的"完全一致。坏条目逐条容错跳过，不崩整条会话。
        case 'changes':
          final files = (m['files'] as List? ?? const [])
              .map(HChangeFile.fromMap)
              .whereType<HChangeFile>()
              .toList();
          if (files.isNotEmpty) {
            out.add(HChanges(id: id, files: files));
          }
      }
    }
    return out;
  }

  /// ★ 重命名 —— 之前是空实现
  Future<void> _renameSession(String workspaceId, String sessionId) async {
    final s = _findSession(workspaceId, sessionId);
    // 2026-10-25：居中弹窗改上拉输入抽屉（与全 App 弹层语言统一）
    final name = await showBwTextInputSheet(
      context,
      title: tr('重命名会话'),
      initial: s?.title ?? '',
      placeholder: tr('会话名称'),
      confirmLabel: tr('保存'),
    );
    if (name == null || name.isEmpty) return;
    await _bridge.renameSession(workspaceId, sessionId, name,
        treeUri: _treeUriOf(workspaceId));
    // 改了会话标题 ⇒ 缓存失效，否则侧边栏还显示旧名
    _invalidateSessionCache();
    await _reload();
  }

  /// ★ 删除 —— 之前是空实现
  /// 返回 true = 真删了（「已归档对话」页据此决定行要不要消失；
  /// 抽屉那条路不关心返回值）。
  Future<bool> _deleteSession(String workspaceId, String sessionId) async {
    // 2026-10-25：居中弹窗改上拉确认抽屉
    final ok = await showBwConfirmSheet(
      context,
      title: tr('删除会话'),
      message: '这会删除该会话的记录。\n工作区里的文件不会被删除。',
      confirmLabel: tr('删除'),
      destructive: true,
    );
    if (!ok) return false;

    await _bridge.deleteSession(workspaceId, sessionId,
        treeUri: _treeUriOf(workspaceId));
    // ★ T1-4：会话被删 ⇒ 它的用量账本也从内存里清掉（删的可能是非当前会话）。
    _usageBySession.remove(sessionId);
    // 会话被删 ⇒ 缓存失效（删的可能是**非当前**会话，不会经过 _switchContext）
    _invalidateSessionCache();
    if (sessionId == _activeSessionId) {
      // ★ 删掉的正是当前会话 = 换上下文：
      //   在途运行的结果绝不能插进"已经不存在的会话"的列表
      _switchContext();
      setState(() {
        _activeSessionId = null;
        _messages.clear();
        // 目标是**会话级且持久**的：切会话时换成该会话自己的目标
        unawaited(_loadSessionGoal());
        _metrics.clear();
      });
    }
    await _reload();
    return true;
  }

  /// ★ 收藏 —— 之前是空实现
  Future<void> _toggleStar(String workspaceId, String sessionId) async {
    // 乐观更新：先改 UI 再落盘（失败会被 reload 纠正）
    setState(() {
      _workspaces = _workspaces.map((w) {
        if (w.id != workspaceId) return w;
        return w.copyWith(
          sessions: w.sessions
              .map((s) => s.id == sessionId ? s.copyWith(starred: !s.starred) : s)
              .toList(),
        );
      }).toList();
    });
    await _bridge.toggleStar(workspaceId, sessionId,
        treeUri: _treeUriOf(workspaceId));
    // 星标改了会话字段 ⇒ 缓存失效（侧边栏"收藏"筛选依赖它）
    _invalidateSessionCache();
    await _reload(silent: true);
  }

  /// ★ 归档（2026-10-10 新增，配合「筛选会话」）
  Future<void> _toggleArchive(String workspaceId, String sessionId) async {
    setState(() {
      _workspaces = _workspaces.map((w) {
        if (w.id != workspaceId) return w;
        return w.copyWith(
          sessions: w.sessions
              .map((s) =>
                  s.id == sessionId ? s.copyWith(archived: !s.archived) : s)
              .toList(),
        );
      }).toList();
    });
    await _bridge.toggleArchive(workspaceId, sessionId,
        treeUri: _treeUriOf(workspaceId));
    // 归档改了会话字段 ⇒ 缓存失效（侧边栏"已归档"筛选依赖它）
    _invalidateSessionCache();
    await _reload(silent: true);
  }

  /// **批量归档 / 取消归档**（抽屉多选）：只对状态真需要变的那几条调
  /// toggle（toggle 是翻转语义），最后统一失效缓存 + 刷新一次。
  Future<void> _batchArchiveSessions(
      List<(String, String)> items, bool archive) async {
    if (items.isEmpty) return;
    for (final (wid, sid) in items) {
      HSession? target;
      for (final w in _workspaces) {
        if (w.id != wid) continue;
        for (final x in w.sessions) {
          if (x.id == sid) target = x;
        }
      }
      if (target == null || target.archived == archive) continue;
      await _bridge.toggleArchive(wid, sid, treeUri: _treeUriOf(wid));
    }
    _invalidateSessionCache();
    await _reload(silent: true);
  }

  /// **批量删除**（抽屉多选）：确认只弹一次（带数量），然后逐条删；
  /// 若删中当前会话，按单删同口径切走上下文，最后一并处理。
  Future<void> _batchDeleteSessions(List<(String, String)> items) async {
    if (items.isEmpty) return;
    final ok = await showBwConfirmSheet(
      context,
      title: '删除 ${items.length} 个会话',
      message: '这会删除所选会话的记录。\n工作区里的文件不会被删除。',
      confirmLabel: tr('删除'),
      destructive: true,
    );
    if (!ok) return;

    var deletedActive = false;
    for (final (wid, sid) in items) {
      await _bridge.deleteSession(wid, sid, treeUri: _treeUriOf(wid));
      // ★ T1-4：删掉的会话不再留着用量账本。
      _usageBySession.remove(sid);
      if (sid == _activeSessionId) deletedActive = true;
    }
    _invalidateSessionCache();
    if (deletedActive) {
      _switchContext();
      setState(() {
        _activeSessionId = null;
        _messages.clear();
        // 目标是**会话级且持久**的：切会话时换成该会话自己的目标
        unawaited(_loadSessionGoal());
        _metrics.clear();
      });
      // 当前会话被删 ⇒ 上次会话的记录也要一起清，否则下次冷启动会去恢复一个
      // 已经不存在的会话（虽然会被校验挡住，但留脏数据没意义）。
      unawaited(_clearLastSession());
    }
    await _reload();
  }

  /// 取某个工作区的 treeUri（SAF 下必须有）
  String _treeUriOf(String workspaceId) {
    for (final w in _workspaces) {
      if (w.id == workspaceId) return w.treeUri;
    }
    return '';
  }

  /// 取某个工作区的**绝对路径**（`SessionStore` 与文件操作都要它）
  String? _workspacePathOf(String workspaceId) {
    for (final w in _workspaces) {
      if (w.id == workspaceId) return w.path;
    }
    return null;
  }

  /// 本次读回的**真实文件行数**（T0-2 翻页 offset 的度量）。
  ///
  /// 排除两类**不是会话内容**的行：
  /// · `_synthetic:"paging"` —— SessionStore 头插的分页提示行；
  /// · 读取失败时尾插的 `role:system` 提示行（`…后面的消息没有显示。`）。
  /// 不排除的话 offset 虚高，翻页会漏行或重复。
  static int _sessionLinesOf(List<Map<String, dynamic>> rows) {
    var n = 0;
    for (final m in rows) {
      if (m['_synthetic'] == 'paging') continue;
      final text = (m['text'] as String?) ?? '';
      if (m['role'] == 'system' && text.endsWith('后面的消息没有显示。')) {
        continue;
      }
      n++;
    }
    return n;
  }

  /// **加载更早消息**（T0-2，2026-10-31）。
  ///
  /// 取上一页（`limit: 每页行数 + 1`、`offset: 已加载行数`）：
  /// · 多要 1 行是为了判断"还有没有更早" —— 返回 > 每页行数 ⇒ 还有；
  ///   正好 <= 每页行数 ⇒ 到头了，横幅消失；
  /// · 合并时**插到最前**并保持滚动位置：记下插入前后的 `maxScrollExtent`
  ///   差值，插完把 `pixels` 同步加上差值 —— 用户眼里的内容不跳；
  /// · 去重靠 offset 连续性（窗口不重叠），不靠文本比对（消息可以重复）。
  Future<void> _loadEarlierMessages() async {

    final wsId = _activeWorkspace?.id;
    final sid = _activeSessionId;
    final path = wsId == null ? null : _workspacePathOf(wsId);
    if (sid == null || path == null || path.isEmpty) return;

    setState(() => _historyLoadingEarlier = true);
    try {
      // 直连 SessionStore（桥接未转发 limit/offset；见 `_historyHasEarlier` 注释）。
      final store = SessionStore(workspaceRoot: path);
      final rows = await store.loadMessages(
        sid,
        limit: _kHistoryPageLines + 1,
        offset: _historyLinesLoaded,
      );
      if (!mounted) return;
      final lines = _sessionLinesOf(rows);
      if (lines <= 0) {
        // 窗口空了 = 确实没有更早的了
        setState(() {
          _historyHasEarlier = false;
          _historyLoadingEarlier = false;
        });
        return;
      }
      final older = _toMessages(rows); // 内部会按合成行临时改 _historyHasEarlier
      final before = _scroll.hasClients ? _scroll.position.pixels : null;
      final beforeMax =
          _scroll.hasClients ? _scroll.position.maxScrollExtent : null;
      setState(() {
        _messages.insertAll(0, older);
        _historyLinesLoaded += lines;
        // 多要了 1 行还拿到 > 每页 ⇒ 前面还有
        _historyHasEarlier = lines > _kHistoryPageLines;
        _historyLoadingEarlier = false;
      });
      if (before != null && beforeMax != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients) return;
          final delta = _scroll.position.maxScrollExtent - beforeMax;
          final target = (before + delta)
              .clamp(0.0, _scroll.position.maxScrollExtent);
          if (target.isFinite) _scroll.jumpTo(target);
        });
      }
    } catch (_) {
      if (mounted) setState(() => _historyLoadingEarlier = false);
    }
  }

  /// 在指定工作区中按 ID 查找对应的会话对象。
  HSession? _findSession(String workspaceId, String sessionId) {
    for (final w in _workspaces) {
      if (w.id != workspaceId) continue;
      for (final s in w.sessions) {
        if (s.id == sessionId) return s;
      }
    }
    return null;
  }

  /// 打开设置页面并传入收藏与归档统计回调。
  void _openSettings() {
    // ★ 2026-11-03 用户裁定（返回导航）：从抽屉进的页面，返回要回到
    //   「抽屉打开」状态 —— 所以 push 时**不再先 pop 抽屉**：二级页全屏
    //   盖住抽屉，返回时抽屉原样还在。从提示条/横幅进来时抽屉本来就
    //   关着，同样不需要 pop（2026-10-19 首启引导的坑：pop 会把聊天页
    //   自己弹掉 —— 现在两处都不 pop，坑不复存在）。
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SettingsScreen(
        controller: widget.settings,
        starredCountLoader: () => _workspaces
            .expand((w) => w.sessions)
            .where((s) => s.starred && !s.archived)
            .length,
        onOpenStarred: _openStarredPage,
        starredBuilder: _buildStarredPage,
        archivedCountLoader: () => _workspaces
            .expand((w) => w.sessions)
            .where((s) => s.archived)
            .length,
        onOpenArchived: _openArchivedPage,
        archivedBuilder: _buildArchivedPage,
        onCustomizePet: _startCustomizePetFlow,
      ),
    ));
  }

  /// 从设置页「桌面宠物 → 自定义样式」跳回主页，关闭设置与抽屉并在输入框预填引导语。
  void _startCustomizePetFlow() {
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (_scaffoldKey.currentState?.isDrawerOpen == true) {
      Navigator.of(context).pop();
    }
    if (_viewingSubAgentId != null) {
      setState(() => _viewingSubAgentId = null);
    }
    const prompt =
        '帮我调用 create_pet_sprite 工具设计一只像素风桌面宠物（如果我附带了参考图请直接传 use_latest_image: true 精准像素化）：';
    _inputCtrl.value = const TextEditingValue(
      text: prompt,
      selection: TextSelection.collapsed(offset: prompt.length),
    );
    showIosToast(context, tr('可附带参考图或补充描述后发送'));
  }

  /// **自动化任务页**（2026-11-02：入口从设置页移到抽屉 —— 用户裁定三个
  /// 智能体入口放主页侧边栏，单一入口避免两处维护）。
  void _openAutomation() => _openFromDrawer(const AutomationScreen());

  /// 从侧边栏打开技能管理页面。
  void _openSkills() => _openFromDrawer(const SkillsScreen());

  /// 从侧边栏打开 MCP 服务配置页面。
  void _openMcp() => _openFromDrawer(const McpScreen());

  /// 从抽屉进二级页的共用路径（2026-11-03 用户裁定）：**不先关抽屉** ——
  /// 二级页全屏盖住抽屉，返回时抽屉原样还在（"返回回到抽屉打开状态"）。
  void _openFromDrawer(Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  /// **收藏对话页**（从设置「工作区」组打开）。
  Widget _buildStarredPage() {
    final items = <(HWorkspace, HSession)>[
      for (final w in _workspaces)
        for (final s in w.sessions)
          if (s.starred && !s.archived) (w, s),
    ];
    return ArchivedSessionsScreen(
      starredMode: true,
      items: items,
      onOpen: (wid, sid) {
        Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
        _selectSession(wid, sid, popFirst: false);
      },
      onUnarchive: _toggleStar,
      onDelete: _deleteSession,
    );
  }

  Future<void> _openStarredPage() async {
    await Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => _buildStarredPage(),
      ),
    );
  }

  Widget _buildArchivedPage() {
    final items = <(HWorkspace, HSession)>[
      for (final w in _workspaces)
        for (final s in w.sessions)
          if (s.archived) (w, s),
    ];
    return ArchivedSessionsScreen(
      items: items,
      onOpen: (wid, sid) {
        Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
        _selectSession(wid, sid, popFirst: false);
      },
      onUnarchive: _toggleArchive,
      onDelete: _deleteSession,
    );
  }

  /// **已归档对话页**（从设置打开）：快照取当前工作区列表里的
  /// 已归档会话；打开某条 = 退回聊天页并切换过去（仍保持已归档，
  /// 与抽屉里点开已归档会话同口径）。
  Future<void> _openArchivedPage() async {
    await Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => _buildArchivedPage(),
      ),
    );
  }

  /// **模型是否真的能用**（2026-10-19 首启引导）。
  ///
  /// 判据集中在 [AppSettings.hasUsableProvider]（与 `AgentBridge` 发送前校验同源），
  /// 避免 UI 与发送路径各写一份、久了漂移。
  bool get _modelReady => widget.settings.value.hasUsableProvider;

  // ------------------------------------------------------------ 附件

  Future<void> _openVoiceCall() async {
    _voiceSentenceBuf.clear();
    _voiceCallCaption.value = '';
    _voiceCallPhase.value = VoiceCallPhase.listening;
    _voiceCallActive = true;
    await Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => VoiceCallScreen(
          phaseListenable: _voiceCallPhase,
          captionListenable: _voiceCallCaption,
          onUtterance: (text) {
            _voiceSentenceBuf.clear();
            _voiceCallCaption.value = text;
            _voiceCallPhase.value = VoiceCallPhase.thinking;
            _onSend(text);
          },
          onInterrupt: () {
            _voiceSentenceBuf.clear();
            _voiceCallPhase.value = VoiceCallPhase.listening;
            unawaited(_stopRun(silent: true));
          },
          onHangUp: () {
            _voiceCallActive = false;
            _voiceSentenceBuf.clear();
            unawaited(VoiceTtsService.shared.stop());
          },
        ),
      ),
    );
    _voiceCallActive = false;
    _voiceSentenceBuf.clear();
    await VoiceTtsService.shared.stop();
  }

  /// 打开加号扩展面板并处理附件、拍照、技能或内置浏览器操作。
  Future<void> _pickAttachment() async {
    final action = await showChatPlusSheet(
      context,
      workspacePath: _activeWorkspace?.path ?? '',
      workspaceName: _workspaceName,
      permission: widget.settings.value.permission,
      onPermissionChanged: _onPermissionChanged,
    );
    if (action == null || !mounted) return;

    if (action.openBrowser) {
      await showInAppBrowserSheet(context);
      return;
    }

    if (action.openVoiceCall) {
      await _openVoiceCall();
      return;
    }

    if (action.skillName != null) {
      final prefix = _inputCtrl.text.trim().isEmpty
          ? ''
          : '${_inputCtrl.text.trimRight()} ';
      _inputCtrl.text = '$prefix/${action.skillName} ';
      _inputCtrl.selection = TextSelection.collapsed(
        offset: _inputCtrl.text.length,
      );
      return;
    }
    if (action.mcpName != null) {
      final prefix = _inputCtrl.text.trim().isEmpty
          ? ''
          : '${_inputCtrl.text.trimRight()}\n';
      _inputCtrl.text = '$prefix使用 MCP ${action.mcpName}：';
      _inputCtrl.selection = TextSelection.collapsed(
        offset: _inputCtrl.text.length,
      );
      return;
    }

    final source = action.mediaSource;
    if (source == null) return;

    try {
      if (source == 'camera') {
        // ★ 先查相机权限（2026-10-29 真机实证的根因）：这台机器
        // 的系统相机入口要求调用方**持有** CAMERA 权限，没授权
        // 时 startActivity 直接抛 SecurityException（revoked
        // permission CAMERA），五级兜底全过不了。没授权先拉起
        // 系统申请，用户允许后再点一次拍照即可。权限页
        // （设置 → 设备权限 → 相机）是同一条申请链。
        final perms = await _bridge.devicePermissions();
        if (!mounted) return;
        if (perms['camera'] != 'granted') {
          await _bridge.requestPermission('camera');
          if (!mounted) return;
          setState(() => _error = '请先允许相机权限，再点一次拍照');
          return;
        }
        final shot = await _bridge.takePhoto();
        if (!mounted || shot == null) return;
        setState(() => _addPickedAttachments([shot]));
        return;
      }
      final picked = await _bridge.pickFiles(
        imagesOnly: source == 'image',
        multiple: true,
      );
      if (!mounted || picked.isEmpty) return;
      setState(() => _addPickedAttachments(picked));
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = source == 'camera' ? '拍照失败：$e' : '选择文件失败：$e');
    }
  }

  /// 把宿主回的 {path, name, size} 列表并进附件（去重、空路径跳过）。
  void _addPickedAttachments(List<Map<String, dynamic>> picked) {
    for (final f in picked) {
      final path = (f['path'] as String?) ?? '';
      final name = (f['name'] as String?) ?? '';
      if (path.isEmpty) continue;
      if (_attachments.any((a) => a.path == path)) continue;
      _attachments.add(HAttachment(
        id: 'att-${DateTime.now().microsecondsSinceEpoch}-$name',
        name: name.isEmpty ? path.split('/').last : name,
        path: path,
        kind: HAttachment.kindOf(name),
        sizeBytes: (f['size'] as num?)?.toInt() ?? 0,
      ));
    }
  }

  /// 从当前待发送附件列表中移除指定 ID 的附件。
  void _removeAttachment(String id) {
    setState(() => _attachments.removeWhere((a) => a.id == id));
  }

  // ------------------------------------------------------------ 运行

  /// 订阅 `heracles/events`，开始边跑边显示。
  ///
  /// ## 这条路径是「增强」，不是「唯一」
  ///
  /// [run] 仍然 `await` 到完整 `AgentRunResult` —— 事件流断了、
  /// 平台侧没起来、甚至整条 EventChannel 失效，最终结果**照样**会
  /// 由 [run] 的返回值补齐（见 [_runAgent] 的兜底段）。
  ///
  /// 这一点是刻意的：流式是体验改进，**不是数据通路**。
  /// 让显示依赖一条可能断掉的实时通道，会把"看不到过程"变成"看不到结果"。
  void _startLive(_RunOrigin origin) {
    // 先取消旧的：连发两条消息时不能有两条订阅同时改 _messages
    // ★ 2026-12-02（实时命中率）：新一轮开始 ⇒ 清掉上一轮「进行中」缓存
    //   （它们已随上一轮 run 结束正式入账，不清会双算）
    _liveTurnCache.clear();
    _eventSub?.cancel();
    // ★ 2026-12-02：后台任务事件订阅也要停（否则事件打到已卸载的 State）
    // ignore: avoid_print
    _progressId = null;
    _liveToolIds.clear();
    _viewingSubAgentId = null;
    _liveSubAgents.clear();
    _syncSubAgentsNotifier();
    _pendingRaw.clear();
    // ★ 新的运行 = 新的一次"已画过"事实（修复 N-1：跨运行去重会吞卡）
    _drawnBlockedKeys.clear();
    // ★ 新的运行 = 新的逐字状态（旧的缓冲绝不能并进这一轮的步骤）
    _clearStreamState();
    // ★ 归属先设好 —— 事件可能**立刻**到达，那时它必须已经被认可
    _liveOrigin = origin;
    // 在途运行登记：切会话时**不清**它（见 _inflightRun 的说明）
    _inflightRun = origin;

    _eventSub = _bridge.events.listen(
      _onAgentEvent,
      onError: (Object e) {
        // 事件流出错**不能**影响本轮运行 —— 只记一条诊断。
        // 不做 setState(_error = ...)：那会在界面上弹一个红条，
        // 让用户以为任务失败了，而其实它还在正常跑。
        if (kDebugMode) {
          debugPrint('HERC-EVENT 事件流异常（不影响结果）：$e');
        }
      },
    );
  }

  // ------------------------------------------------------------ ★ 逐字渲染

  /// 启动 16ms 帧定时器（幂等）。
  ///
  /// ## 为什么是 `Timer.periodic` 而不是"每次收到 delta 就起一个 Timer"
  ///
  /// 前者是**固定帧率**：无论一来来了 1 个字还是 50 个字，
  /// 每秒最多重建 60 次。后者在满载时（250 tok/s）会退化成
  /// "每个 token 重建一次"—— 正是缓冲要防的那件事。
  void _ensureFlushTimer() {
    _flushTimer ??= Timer.periodic(
      const Duration(milliseconds: 50),
      (_) => _flushDeltas(),
    );
  }

  /// 把缓冲里的增量**一次性**并进 `_messages`，然后只 `setState` 一次。
  /// 当思考体量较大（> 4000 字符）时自动隔拍合并（~100ms），避免高频大文本排版卡顿。
  /// [force] 为 true 时（停止/异常/断流收尾）跳过隔拍节流，确保已收余量绝不丢失（P04）。
  void _flushDeltas({bool force = false}) {
    if (_deltaBuffer.isEmpty) return;
    if (!mounted) {
      _deltaBuffer.clear();
      return;
    }

    if (!force) {
      // 检查当前是否有大体量思考流正在进行；有则隔一拍再刷，降低大思考流式重建频率
      var heavyThinking = false;
      for (final key in _deltaBuffer.keys) {
        if (!key.endsWith('|$_trackReasoning')) continue;
        final sep = key.indexOf('|');
        if (sep <= 0) continue;
        final msgId = _streamStepIds[key.substring(0, sep)];
        if (msgId == null) continue;
        final idx = _stepIndexOf(msgId);
        if (idx >= 0 && (_messages[idx] as HStepStream).reasoning.length > 4000) {
          heavyThinking = true;
          break;
        }
      }
      if (heavyThinking && _flushSkipTicks < 1) {
        _flushSkipTicks++;
        return;
      }
    }
    _flushSkipTicks = 0;

    final pending = <String, String>{};
    var batchChars = 0;
    _deltaBuffer.forEach((k, buf) {
      if (buf.isNotEmpty) {
        final s = buf.toString();
        pending[k] = s;
        batchChars += s.length;
      }
    });
    final bufferKeys = pending.length;
    _deltaBuffer.clear();
    if (pending.isEmpty) return;

    PerfBaselineTelemetry.instance.recordUiBatchCommit(
      batchChars: batchChars,
      bufferKeys: bufferKeys,
    );

    setState(() {
      pending.forEach((key, chunk) {
        final sep = key.indexOf('|');
        if (sep < 0) return;
        final stepId = key.substring(0, sep);
        final track = key.substring(sep + 1);

        final msgId = _streamStepIds[stepId];
        if (msgId == null) return;
        final i = _stepIndexOf(msgId);
        if (i < 0) return;
        final cur = _messages[i] as HStepStream;

        _messages[i] = track == _trackReasoning
            ? cur.copyWith(reasoning: cur.reasoning + chunk)
            : cur.copyWith(text: cur.text + chunk);
      });
    });

    _followBottomIfNeeded(throttled: true);
  }

  /// 缓冲 key 的两条轨。
  ///
  /// ★ **必须是两个 key** —— 思考流与正文流是两个独立通道，
  /// 混进一个 buffer 之后 `delta` 会被按到达顺序拼成一串，
  /// 思考和正文就粘死了（`docs/25` §5.3：两条轨分开）。
  static const _trackReasoning = 'r';
  static const _trackText = 't';

  /// 生成步骤流式增量缓冲的复合键。
  String _bufKey(String stepId, String track) => '$stepId|$track';

  /// 某条步骤消息在 `_messages` 里的下标；找不到返回 -1。
  int _stepIndexOf(String msgId) =>
      _messages.indexWhere((m) => m.id == msgId && m is HStepStream);

  /// 找到（或新建）某个 `stepId` 的逐字步骤消息。
  ///
  /// ## 为什么 `step_started` 缺失时也要能建
  ///
  /// `step_started` 是**增强**：万一它丢了（事件流在建立订阅前就开始吐字），
  /// 只要收到 `delta` 就补建一条 —— 否则用户看到的是"字全丢了"。
  /// 标题退化成「正在生成…」，不影响可读性。
  String _ensureStep(String stepId, {String? title}) {
    final existing = _streamStepIds[stepId];
    if (existing != null) {
      final i = _stepIndexOf(existing);
      if (i >= 0) {
        if (title != null && title.isNotEmpty) {
          _messages[i] = (_messages[i] as HStepStream).copyWith(title: title);
        }
        return existing;
      }
    }
    final id = _nextId();
    _streamStepIds[stepId] = id;
    _messages.add(HStepStream(
      id: id,
      stepId: stepId,
      // 2026-12-03（用户要求）：**不要把轮次数字画给用户**
      // （「不要这个什么第几轮的」）。缺标题时给中性词，真实标题由
      // `step_started.title` 提供（分析需求 / 本轮输出）。
      title: title ?? '执行中',
    ));
    return id;
  }

  /// 把某条缓冲区内容并入步骤（**逐字路径**，不经 `_messages` 重建）。
  void _bufferDelta(AgentEvent e) {
    final stepId = e.stepId;
    final delta = e.delta;
    // stepId 缺失 / delta 缺失 = 版本不一致（老 Kotlin 不发这些字段）。
    // 静默忽略 —— 绝不伪造内容，也绝不崩。
    if (stepId == null || stepId.isEmpty) return;
    if (delta == null || delta.isEmpty) return;

    final track =
        e.type == AgentEvent.kReasoningDelta ? _trackReasoning : _trackText;
    final key = _bufKey(stepId, track);
    (_deltaBuffer[key] ??= StringBuffer()).write(delta);
  }

  /// `step_ended` —— 收口：用**最终完整文本**替换逐字草稿，并格式化。
  void _finishStep(AgentEvent e) {
    final stepId = e.stepId;
    if (stepId == null || stepId.isEmpty) return;

    // ★★ 先把这条步骤的缓冲**刷掉**（顺序不能反）★★
    //
    // 若先 `finished = true` 再 flush，最后那截还在缓冲里的增量会被追加到
    // "已格式化"的文本后面 —— 用户看到结尾突然多出一段没格式化的字。
    _flushStepBuffers(stepId);

    final i = _stepIndexOf(_streamStepIds[stepId] ?? '');
    if (i < 0) return;
    final cur = _messages[i] as HStepStream;

    // 最终文本优先用 `summary`（Kotlin 侧给的完整生成结果）；
    // **但要防退步**：本地后端确实出现过 summary 比逐字累积更短的情况
    // （思考吃光预算被截断，见 `docs/25` §13.3）——此时保留累积文本，
    // 否则用户会看到内容"变少"。
    final summary = e.summary ?? '';
    final raw = summary.length >= cur.text.length ? summary : cur.text;
    // ★ 协议剥壳（2026-10-13，用户截图暴露）：
    //   步骤正文在流式期间裸渲染原始输出（要快，这是设计），
    //   但 StepEnded 后**必须**剥掉 `{"final":…}` / `{"tool":…}`
    //   的协议外壳 —— 那是给 AgentLoop 解析用的，不是给人看的。
    //   用户原话：「我想知道工作步骤里面，{}里面的输出是表示什么」
    //   答案：是模型输出协议；用户不该看到它。
    //   剥壳失败（非法 JSON）保持原文 —— 诚实优先，不伪造内容。
    final text = stripProtocolShell(raw);

    setState(() {
      _messages[i] = cur.copyWith(
        text: text,
        finished: true,
        status: e.status,
        durationMs: e.durationMs,
      );
    });
    _streamStepIds.remove(stepId);
  }

  /// 只针对某一个 stepId 的缓冲做 flush（`step_ended` 前用）。
  void _flushStepBuffers(String stepId) {
    if (_deltaBuffer.isEmpty) return;
    final pending = <String, String>{};
    for (final track in [_trackReasoning, _trackText]) {
      final key = _bufKey(stepId, track);
      final v = _deltaBuffer.remove(key);
      if (v != null && v.isNotEmpty) pending[key] = v.toString();
    }
    if (pending.isEmpty) return;
    pending.forEach((key, chunk) {
      final sep = key.indexOf('|');
      if (sep < 0) return;
      final sid = key.substring(0, sep);
      final track = key.substring(sep + 1);
      final i = _stepIndexOf(_streamStepIds[sid] ?? '');
      if (i < 0) return;
      final cur = _messages[i] as HStepStream;
      _messages[i] = track == _trackReasoning
          ? cur.copyWith(reasoning: cur.reasoning + chunk)
          : cur.copyWith(text: cur.text + chunk);
    });
  }

  /// 清掉所有逐字状态（切会话 / 运行结束）。
  ///
  /// ## 为什么连 `_deltaBuffer` 一起清
  ///
  /// 缓冲里是**上一个上下文**的字。切会话后不清，下一次 flush 会把它
  /// 并进新会话的步骤里 —— 那正是"别的会话的内容串进来"这类最吓人的 bug。
  void _clearStreamState() {
    _deltaBuffer.clear();
    _streamStepIds.clear();
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  // ------------------------------------------------------------ 自动滚动

  /// 监听滚动 —— 离底部超过阈值即**停止跟随**；回到阈值内恢复跟随。
  ///
  /// ## 判据：`maxScrollExtent - pixels > 阈值`
  ///
  /// 不用 `userScrollDirection`：那个字段在惯性与回弹期间会乱跳，
  /// 会把"贴底但正在回弹"误判成上滑，于是**一直暂停**，用户再也看不到新内容。
  /// 比位置更稳，且语义直白：**离底部够远 = 用户在看上面的东西**。
  ///
  /// ## 阈值为什么是 80（2026-10-23）
  ///
  /// 原来是 24px，只够覆盖惯性回弹：一行内容（约 70–90px）就能让跟随
  /// 误停/误开，用户手指稍微动一下，"跟/不跟"就来回抖。
  /// 80 ≈ 一行多一点：**还停在最后一行时仍算在看最新内容**，
  /// 真的往上翻了一屏才停 —— 与用户「往回看别被打断」的意图一致。
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.userScrollDirection != ScrollDirection.idle) {
      _keyboardStickLock = false;
      if (_anchoringSessionBottom) {
        setState(() => _anchoringSessionBottom = false);
      }
    }
    // 打开会话贴底校准中，懒加载扩展 maxScrollExtent 不是用户上滑。
    if (_anchoringSessionBottom) return;
    final away = pos.maxScrollExtent - pos.pixels;
    final stick = away <= _followBottomSlack || _keyboardStickLock;

    if (stick != _stickToBottom) {
      setState(() {
        _stickToBottom = stick;
        // 回到底部 = 用户重新跟上了，提示按钮该消失
        if (stick) _hasNewContent = false;
      });
    }
  }

  /// 「离底部多近仍算跟随」的阈值（px）。
  ///
  /// **只在这一个地方定义** —— 判定与按钮显示都读它，避免两处阈值漂移。
  static const _followBottomSlack = 80.0;

  /// 用户点了「回到底部」→ 回到底部并恢复自动跟随。
  void _resumeAutoScroll() {
    setState(() {
      _stickToBottom = true;
      _hasNewContent = false;
    });
    // 用户已明确点击「回到底部」⇒ 强制贴底
    _scrollToBottom(force: true);
  }

  /// 有新内容到达时，**按跟随状态**决定滚不滚（2026-10-23）。
  ///
  /// 所有「流式增量 / 新消息 / 工具事件」触发的滚动都必须走这里，
  /// **不要**再直接调 [_scrollToBottom] —— 那正是「上滑回看时被拽回底部」
  /// 的根因（用户原话见 [_stickToBottom] 的 KDoc）。
  ///
  /// · 跟随中 ⇒ 滚到底（视口始终贴着最新内容）
  /// · 不跟随 ⇒ **绝不碰滚动位置**，只亮「回到底部」按钮
  void _followBottomIfNeeded({bool throttled = false}) {
    if (!_stickToBottom) {
      if (!_hasNewContent && mounted) setState(() => _hasNewContent = true);
      return;
    }
    if (throttled) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastFollowScrollAtMs < 80) return;
      _lastFollowScrollAtMs = now;
    }
    _scrollToBottom();
  }

  /// **重连**一个仍在运行的会话的事件订阅（2026-10-11，t11 的 #3）。
  /// ## 为什么需要它
  ///
  /// 切会话时 [_stopLive] 取消了订阅（正确 —— 旧会话的事件不该进新列表）。
  /// 但**后端仍在跑**。用户切回来时如果不重连，就只能干等
  /// `run()` 返回（本地模型一轮 5–20 秒，多轮近 3 分钟）——
  /// 那正是"看不到过程"的老问题，也正是本轮要消灭的东西。
  ///
  /// ## 单 sink 约束（为什么**不能**并行运行）
  ///
  /// `MainActivity.eventSink` 是**单个**字段，且 `toEventMap` 的事件里
  /// **只有 `index`、没有 session id** —— 若两个运行并行，
  /// 它们的事件会混进同一条流，UI **在原理上无法分辨**哪个属于哪个会话。
  ///
  /// 所以"一次只允许一个运行"是**结构性约束**，不是偷懒。
  /// 要做多会话并行，必须先给事件加 session id + sink 多路复用
  /// （设计层面改动，见 `docs/` 讨论），**不要**在 UI 层硬塞。
  ///
  /// 也正因如此，重连是安全的：任何时刻最多只有一次运行在途。
  void _reconnectLive(_RunOrigin origin) {
    // 已经有订阅（用户没切走过）→ 不必重连
    if (_eventSub != null) return;
    // 这次运行已经不在途了（跑完/失败）→ 不该重连
    if (_inflightRun?.runSeq != origin.runSeq) return;

    _liveOrigin = origin;
    _eventSub = _bridge.events.listen(
      _onAgentEvent,
      onError: (Object e) {
        if (kDebugMode) {
          debugPrint('HERC-EVENT 事件流异常（不影响结果）：$e');
        }
      },
    );
  }

  /// 收事件 —— **每个事件都只做增量更新**，不重建整个列表。
  ///
  /// ## 会话守卫（2026-10-10）—— 这是**纵深防御**，不是主要机制
  ///
  /// 防止事件串会话的**主要机制**是 [_stopLive] 取消订阅：
  /// `EventChannel.receiveBroadcastStream()` 在最后一个监听者取消时
  /// 会 `setMessageHandler(name, null)`，此后平台侧发来的消息
  /// **在通道层就被丢弃**，根本不会调用到这里。
  ///
  /// ⚠️ 换句话说：**这个守卫目前无法被测试覆盖到**。
  /// 我用 mock 的 sink 在取消后推事件，实测证明 `_onAgentEvent`
  /// **不会被调用**（探针打印为空）；把守卫改成恒真，测试照样全绿。
  /// 所以请不要以为"有测试保护着这一行"。
  ///
  /// 那为什么还留着？它防的是**将来**可能出现的窗口：
  /// 订阅取消是异步的（`cancel()` 返回 Future），不同 Flutter 版本
  /// 对"取消期间已入队消息"的处理不保证一致；而这里只多一次
  /// 整数比较，代价可忽略。**宁可留一层不会错判的检查。**
  // ==========================================================================
  // 计划（灵动岛）自动消失 —— 2026-10-30 P0
  //
  // 需求逐条对应：
  //   ① 成功完成 ⇒ 完成态 4 秒 → 淡出 → 清空；
  //   ② 4 秒内点岛 ⇒ 取消自动隐藏（保持到下一轮/切会话，本实现选"保持"）；
  //   ③ 失败/中断 ⇒ 不隐藏，10 秒后仅收起成一行（原因保留）；
  //   ④ 新 run ⇒ 先清上一轮已完成计划；
  //   ⑤ 历史会话恢复 ⇒ 已完成计划不渲染（见 _toMessages 的 shouldRestorePlanIsland）；
  //   ⑥ 后端 plan_updated{steps:[]} ⇒ 立即隐藏（原分支，只是顺手作废计时器）。
  // ==========================================================================

  /// 作废所有计划计时器（新计划/新 run/用户点击/切上下文都要调）。
  ///
  /// 顺带关闭"完成后的 4 秒窗口"：计时器没了，就没有可被取消的自动隐藏了。
  void _cancelPlanTimers() {
    _planAutoHideTimer?.cancel();
    _planAutoHideTimer = null;
    _planAutoCollapseTimer?.cancel();
    _planAutoCollapseTimer = null;
    _planHideWindowOpen = false;
  }

  /// 彻底清空计划状态（调用方负责 setState；内部会顺手作废计时器）。
  void _resetPlanState() {
    _cancelPlanTimers();
    _planSteps = null;
    _planDone = 0;
    _planActive = 0;
    _planCancelled = const {};
    _planReachedGoal = null;
    _planClosedReason = null;
    _planUserInspecting = false;
    _planFadingOut = false;
  }

  /// 成功完成 ⇒ 4 秒后淡出并清空。
  ///
  /// ★ 2026-10-30 P0（T1-3）：**完成时无条件安排**。旧实现开头
  ///   `if (_planUserInspecting) return;` 把"运行中点过岛"也当成取消条件，
  ///   于是完成态永不消失（用户实测的 bug 真身）。现在 [_planUserInspecting]
  ///   只可能在"完成后 4 秒窗口内"被置（见 onToggle），所以这里不会误伤；
  ///   运行中点岛只是展开/收起，挡不住完成后的自动消失。
  void _schedulePlanAutoHide() {
    _cancelPlanTimers();
    if (_planSteps == null || _planSteps!.isEmpty) return;
    // 只在"完成后窗口内点过岛"时为 true —— 那是用户明确要求别再自动消失。
    if (_planUserInspecting) return;
    _planHideWindowOpen = true;
    _planAutoHideTimer = Timer(_kPlanAutoHideAfter, () {
      if (!mounted) return;
      // 4 秒已过 ⇒ 窗口关闭：此刻起（淡出中）点岛不再能取消。
      _planHideWindowOpen = false;
      setState(() => _planFadingOut = true);
      // 淡出动画走完（AnimatedOpacity 同值）再清空 —— 不要闪跳。
      // 这一拍也挂在同一个字段上，保证 dispose / 新计划能把它取消掉。
      _planAutoHideTimer = Timer(_kPlanFadeOut, () {
        if (!mounted) return;
        setState(_resetPlanState);
      });
    });
  }

  /// 失败/中断 ⇒ **不隐藏**，10 秒后只收起成一行（原因保留在字段里）。
  void _schedulePlanAutoCollapse() {
    _cancelPlanTimers();
    if (_planSteps == null || _planSteps!.isEmpty) return;
    if (_planUserInspecting) return;
    _planAutoCollapseTimer = Timer(_kPlanAutoCollapseAfter, () {
      if (!mounted || _planSteps == null) return;
      setState(() => _planCollapsed = true);
    });
  }

  /// 运行收尾时对计划做最终处置（kFinished / kFailed 共用）。
  ///
  /// 成功 = `reachedGoal == true`，或"步骤全完成且没有中断标记"；
  /// 其余（含 kFailed）都按中断处理：不隐藏，只允许 10 秒后收起。
  void _settlePlanOnRunEnd({required bool failed}) {
    final steps = _planSteps;
    if (steps == null || steps.isEmpty) return;
    final allDone = _planDone >= steps.length && _planActive < 0;
    final success = !failed &&
        (_planReachedGoal == true || (allDone && _planReachedGoal != false));
    if (success) {
      _schedulePlanAutoHide();
    } else {
      _schedulePlanAutoCollapse();
    }
  }

  /// 新一轮开始前：上一轮**已完成**的计划立即撤掉（避免旧计划盖住新任务）；
  /// 未完成/已中断的计划作废计时器并清除中断标记，让新 run 恢复推进时灵动岛立刻回到进行态。
  void _clearCompletedPlanOnNewRun() {
    final steps = _planSteps;
    if (steps == null || steps.isEmpty) {
      _cancelPlanTimers();
      return;
    }
    final allDone = _planDone >= steps.length && _planActive < 0;
    if (_planReachedGoal == true || allDone) {
      if (mounted) setState(_resetPlanState);
    } else {
      _cancelPlanTimers();
      if (mounted) {
        setState(() {
          _planReachedGoal = null;
          _planClosedReason = null;
          _planFadingOut = false;
          _planUserInspecting = false;
        });
      }
    }
  }

  /// 处理智能体实时事件流并增量更新消息与界面状态。
  void _onAgentEvent(AgentEvent e) {
    if (!mounted) return;
    // 事件不属于当前上下文 → 丢弃（见 [_hasLiveOrigin] 的说明）
    if (!_hasLiveOrigin) {
      PerfBaselineTelemetry.instance.recordLateEvent(
        affectedOperationId:
            _liveOrigin?.sessionId ?? PerfBaselineTelemetry.instance.activeOperationId ?? 'orphan',
        activeOperationId: _activeSessionId ?? '',
        eventType: e.type,
        stepId: e.stepId,
        reason: 'origin_mismatch_or_closed',
      );
      return;
    }

    // ---- ★★ token 级事件：**先拦一道**（2026-10-12）★★
    //
    // 后端（S2）已在发 `step_started` / `reasoning_delta` / `step_delta` /
    // `step_ended`。**未知类型必须降级忽略，不能崩** ——
    // 这是跨进程弱契约的必然情况（`AgentEvent` 的 KDoc 与 `docs/25` §13.5
    // 都点名要求 Dart 侧先加降级分支）。
    //
    // 下面 switch 的 `default:` 分支负责"不认识就忽略"，
    // 这里负责"认识的走逐字路径"。
    if (e.type == AgentEvent.kStepStarted ||
        e.type == AgentEvent.kReasoningDelta ||
        e.type == AgentEvent.kStepDelta ||
        e.type == AgentEvent.kStepEnded) {
      _onTokenEvent(e);
      return;
    }

    switch (e.type) {
      // ---- 宿主/执行器给用户的运行提示（2026-12-02）----
      //   例：后台保护（前台服务）没起来 ⇒ 如实提醒「切后台可能被暂停」。
      case AgentEvent.kAgentNotice:
        final notice = (e.message ?? '').trim();
        if (notice.isNotEmpty) {
          showIosToast(context, notice);
        }

      // ---- 一轮开始 ----
      //
      // ★ 2026-12-03（用户要求）：「我不想要这个正在生成（第xx轮）……
      //   我要的是工具调用信息、思考信息……要把每一轮做的事全部展示出来」。
      //   所以这里**不再画**「正在生成…（第 N 轮）」占位：
      //   真正的内容来自 `step_started`（策略/输出标题）、`reasoning_delta`（思考）、
      //   `step_delta`（正文逐字）与 `tool_started/finished`（工具卡片）。
      //   后台 Engine 那几条事件现在也已透传（见 `encodeUiAgentEvent`）。
      case AgentEvent.kTurnStarted:
        break;

      // ---- 模型原始输出 ----
      //
      // 只有「完全展开」档位收集它。收起档位**根本不存** ——
      // 省内存，也避免切档位时突然冒出一堆旧原话。
      //
      // 这里**不直接**插一条 HRawOutput：先暂存到 _pendingRaw，
      // 因为马上就会知道这一轮**有没有工具调用** ——
      //   · 有 → 挂到那张工具卡片上（见 kToolStarted）
      //   · 没有 → 在轮末补一条独立的 HRawOutput（见 _flushPendingRaw）
      // 这样原始输出在界面上**只出现一次**，不重复。
      case AgentEvent.kModelOutput:
        // ★ 2026-12-02（用户报「命中缓存率不实时同步」）：
        //   每轮 `model_output` 都带 `cache`，到了就记进"进行中"列表 ——
        //   顶栏的命中率随轮次立刻变化，而不是等整轮 run 结束。
        final liveCache = e.cache;
        if (liveCache != null) {
          setState(() => _liveTurnCache.add(liveCache));
        }
        if (_showRaw) {
          final raw = e.raw ?? '';
          if (raw.trim().isNotEmpty) {
            _pendingRaw[e.index ?? -1] = raw;
          }
        }
        // 拿到输出了 → 占位可以撤掉（马上会有工具卡片或最终回答接上）
        _removeProgress();

      // ---- 多智能体子代理实时进度（2026-12-09 / 2026-12-10 全流式升级）----
      case AgentEvent.kSubAgentStarted:
        final sid = (e.subagentId ?? '').trim();
        if (sid.isEmpty) break;
        setState(() {
          _liveSubAgents.removeWhere((x) => x.id == sid);
          _liveSubAgents.add(
            SubAgentRunItem(
              id: sid,
              role: e.subagentRole ?? 'researcher',
              title: e.subagentTitle ?? '子任务',
              model: e.subagentModel ?? '',
              running: true,
              currentAction: '正在分析任务…',
            ),
          );
          _syncSubAgentsNotifier();
        });
        PerfBaselineTelemetry.instance.recordActiveSubAgents(
          activeCount: _liveSubAgents.where((x) => x.running).length,
        );

      case AgentEvent.kSubAgentProgress:
        final sid = (e.subagentId ?? '').trim();
        if (sid.isEmpty) break;
        setState(() {
          final idx = _liveSubAgents.indexWhere((x) => x.id == sid);
          if (idx < 0) return;
          final prev = _liveSubAgents[idx];
          final st = e.status ?? 'tool_start';
          final msg = e.message ?? '';
          if (st == 'thought_delta') {
            final nextThought = '${prev.thoughtText}$msg';
            _liveSubAgents[idx] = prev.copyWith(
              thoughtText: nextThought,
              currentAction: prev.steps.isEmpty && prev.streamText.isEmpty
                  ? '正在思考…'
                  : prev.currentAction,
            );
          } else if (st == 'text_delta') {
            final nextStream = '${prev.streamText}$msg';
            final tail = nextStream
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim();
            final preview = tail.length > 48
                ? '…${tail.substring(tail.length - 47)}'
                : tail;
            _liveSubAgents[idx] = prev.copyWith(
              streamText: nextStream,
              currentAction: preview.isNotEmpty ? preview : prev.currentAction,
            );
          } else {
            final step = SubAgentStepLog(
              status: st,
              tool: e.tool ?? '',
              detail: msg,
              args: e.args ?? const <String, String>{},
              result: e.result,
            );
            final nextSteps = <SubAgentStepLog>[...prev.steps, step];
            if (nextSteps.length > 60) {
              nextSteps.removeRange(0, nextSteps.length - 60);
            }
            _liveSubAgents[idx] = prev.copyWith(
              toolCalls: e.subagentToolCalls ?? prev.toolCalls,
              handoffCount:
                  st == 'handoff' ? prev.handoffCount + 1 : prev.handoffCount,
              currentAction: step.displayLine,
              steps: nextSteps,
            );
          }
          _syncSubAgentsNotifier();
        });
        PerfBaselineTelemetry.instance.recordActiveSubAgents(
          activeCount: _liveSubAgents.where((x) => x.running).length,
        );

      case AgentEvent.kSubAgentFinished:
        final sid = (e.subagentId ?? '').trim();
        if (sid.isEmpty) break;
        setState(() {
          final idx = _liveSubAgents.indexWhere((x) => x.id == sid);
          final prev = idx >= 0 ? _liveSubAgents[idx] : null;
          final updated = SubAgentRunItem(
            id: sid,
            role: e.subagentRole ?? 'researcher',
            title: e.subagentTitle ?? '子任务',
            model: e.subagentModel ?? '',
            running: false,
            ok: e.ok ?? true,
            elapsedMs: e.durationMs ?? 0,
            toolCalls: e.subagentToolCalls ?? 0,
            handoffCount: prev?.handoffCount ?? 0,
            currentAction: (e.ok ?? true)
                ? '已完成 · ${e.subagentToolCalls ?? 0} 次工具'
                : '执行失败',
            thoughtText: prev?.thoughtText ?? '',
            streamText: prev?.streamText ?? '',
            steps: prev?.steps ?? const <SubAgentStepLog>[],
            summary: e.summary ?? '',
          );
          if (idx >= 0) {
            _liveSubAgents[idx] = updated;
          } else {
            _liveSubAgents.add(updated);
          }
          _syncSubAgentsNotifier();
        });
        PerfBaselineTelemetry.instance.recordActiveSubAgents(
          activeCount: _liveSubAgents.where((x) => x.running).length,
        );

      // ---- 工具开始：立刻插一张 pending 卡片 ----
      case AgentEvent.kToolStarted:
        final tool = e.tool ?? '';
        if (tool.isEmpty) break;
        setState(() {
          final id = _nextId();
          _liveToolIds[_toolKey(e.index, tool, e.args)] = id;
          _messages.add(HToolCall(
            id: id,
            tool: tool,
            args: e.args ?? const {},
            status: ToolStatus.running,
            // 「完全展开」档位：把这一轮的模型原话挂到卡片上
            rawOutput: _pendingRaw.remove(e.index ?? -1),
              // ★ 2026-10-29：执行面（预判）——卡片标题据此写「在沙箱/在手机执行」
              surface: e.surface,
              exitCode: e.exitCode,
              command: e.command,
          ));
        });
        // ★ 跟随时才滚（2026-10-23）—— 用户上滑回看时不许被拽回底部
        _followBottomIfNeeded();

      // ---- 工具结束：把那张卡片改成成功/失败 ----
      case AgentEvent.kToolFinished:
        final tool = e.tool ?? '';
        String? finishedToolMsgId;
        setState(() {
          final id = _liveToolIds[_toolKey(e.index, tool, e.args)];
          finishedToolMsgId = id;
          if (id != null) {
            final i = _messages.indexWhere((m) => m.id == id);
            if (i >= 0 && _messages[i] is HToolCall) {
              // ok 为 null 时按失败处理是**刻意的保守**：真的执行成功
              // Kotlin 侧一定会带 ok=true（见 AgentBridge.toEventMap）。
              _messages[i] = (_messages[i] as HToolCall).copyWith(
                result: e.result,
                status: e.ok == true ? ToolStatus.success : ToolStatus.failure,
              // ★ 执行面以**实际**为准（预判可能因并发/状态变化而不同）
              surface: e.surface,
              exitCode: e.exitCode,
              command: e.command,
              );
            }
          }
        });
        if (tool == 'create_pet_sprite' && e.ok == true) {
          unawaited(_applyCreatedPetSprite(
            e.result,
            toolMessageId: finishedToolMsgId,
          ));
        }
        _followBottomIfNeeded();

      // ---- 被拦截：**不是**工具失败，单独一类 ----
      case AgentEvent.kBlocked:
        setState(() {
          // ★ per-run 去重（修复 N-1 / N-2）
          //
          // 若兜底路径**先**画了同一张（窗口窄但要防），这里就不再画。
          // 两条路径共用 [_drawnBlockedKeys]，谁先谁后都只出一张。
          final key = _toolKey(e.index, e.tool ?? '', e.args);
          if (_drawnBlockedKeys.contains(key)) return;
          _drawnBlockedKeys.add(key);

          // 这一轮没有工具卡片可挂 —— 原话单独成条，且排在拦截卡片之前：
          // 先看到"模型说了什么"，再看到"为什么被拦"
          _appendPendingRaw(e.index ?? -1);
          _messages.add(HBlocked(
            id: _nextId(),
            reason: e.reason ?? tr('已拦截'),
            // ★ tool 可能为 null（Unparseable 分支）
            tool: e.tool,
            args: e.args,
            index: e.index,
          ));
        });
        _followBottomIfNeeded();

      // ★ 思考间隙引导（2026-10-13）——
      //   到达时机 = 上一轮已完整结束、插话刚被 append。
      //   渲染成**用户消息**（本来就是用户说的话）——
      //   模型在下一轮看到它，自行比对原任务并调整。
      case AgentEvent.kInterrupted:
        setState(() {
          _appendAllPendingRaw();
          final pid = _progressId;
          if (pid != null) {
            _messages.removeWhere((m) => m.id == pid);
            _progressId = null;
          }
          _messages.add(HUserMessage(id: _nextId(), text: e.message ?? ''));
        });
        _followBottomIfNeeded();

      // ---- ★ 任务计划（2026-10-14，harness）----
      //
      // 用户原话：「先拿到问题先分析，做一个待办，按照待办完成任务」
      //          「顶部显示任务计划（1.查看结构 ✓ 2.写HTML ←进行中 3.验证）」
      //
      // 两个事件：产生/变化（`plan_created`：steps + **真实进度**）与
      // 推进（`plan_advanced`：doneCount / activeIndex）。
      // 进度由后端依据**真实工具执行记录**推导 —— UI 只管显示，不自己猜。
      //
      // ★ 2026-10-23（「待办不更新」）：Dart 后端**只发 `plan_created`**
      //   （每次 `write_todos` 重发计划时把 doneCount / activeIndex 一起带上），
      //   所以主路径是下面 `kPlanCreated` 分支；`kPlanAdvanced` 分支
      //   保留只为兼容仍会发它的老后端（不要删）。
      case AgentEvent.kPlanCreated:
        // ★ 2026-10-30 P0：新计划 = 新的一轮进度 —— 上一轮的自动隐藏/收起
        //   计时与"用户正在查看"标记全部作废，否则旧计时器会把新计划清掉。
        _cancelPlanTimers();
        setState(() {
          _planFadingOut = false;
          _planUserInspecting = false;
          _planSteps = e.planSteps;
          // ★ 2026-10-23 修「待办不更新」：
          //   后端每次 `write_todos` **重发计划**时是带着真实进度
          //   （`doneCount` / `activeIndex`）的 —— 必须采用事件里的值。
          //   原来这里硬清 0：重发一次计划，进度条就退回去，
          //   「已完成 / 进行中」看起来永远不刷新。
          //   老版本后端不带这两个字段 ⇒ 按 0 兜底（与旧行为一致，向后兼容）。
          final total = e.planSteps?.length ?? 0;
          final done = e.doneCount ?? 0;
          _planDone =
              done < 0 ? 0 : (total > 0 && done > total ? total : done);
          _planActive = e.activeIndex ?? 0;
        });

      case AgentEvent.kPlanAdvanced:
        setState(() {
          _planDone = e.doneCount ?? _planDone;
          _planActive = e.activeIndex ?? _planActive;
        });

      // ★ 计划收尾（2026-10-15，修 BUG-1）——
      //
      // 用户实测：任务结束（模型给了最终回答），计划却永远停在
      // 「4/5 · 确认功能完整后给出最终说明  进行中」。
      //
      // 根因：计划推进只认"工具成功"，而**最后一步通常不需要工具**
      //（"汇报结果"这类）—— 模型直接输出 final 就结束了。
      //
      // 现在 Kotlin 侧在收尾时明确发本事件，UI 据此把剩余步骤置为终态：
      //   · reachedGoal = true  → 全部标完成（画绿勾）
      //   · reachedGoal = false → **中断**（不能画成成功）
      //   · null                → 老版本 Kotlin，保持原样（不猜）
      case AgentEvent.kPlanClosed:
        setState(() {
          if (e.reachedGoal == true) {
            _planDone = _planSteps?.length ?? _planDone;
            _planActive = -1;
            _planReachedGoal = true;
          } else if (e.reachedGoal == false) {
            // 中断：保留已完成的部分，标记"已中断"（不假装完成）
            _planActive = -1;
            _planReachedGoal = false;
            _planClosedReason = e.planClosedReason;
          }
        });
        // ★ 2026-10-30 P0：完成 ⇒ 4 秒后淡出清空；中断 ⇒ 不隐藏（10 秒后仅收起）
        if (e.reachedGoal == true) {
          _schedulePlanAutoHide();
        } else if (e.reachedGoal == false) {
          _schedulePlanAutoCollapse();
        }

      // ---- ★ 计划完整帧（N4，2026-10-25 后端升级形状）----
      //
      // `plan_updated` 是计划的**唯一权威帧**：只读最后一帧，不做增量
      // 拼接（契约 N4）。空数组 = 无计划（灵动岛收起）；status 含追加值
      // `cancelled`，未知值按 pending 渲染。上面的 plan_created /
      // plan_advanced 是老后端的兼容路径，保留不删。
      case AgentEvent.kPlanUpdated:
        final detailed = e.planStepsDetailed;
        if (detailed != null) {
          _cancelPlanTimers();
          setState(() {
            if (detailed.isEmpty) {
              // 契约 N4：空数组 = 无计划 ⇒ 立即隐藏；顺手作废自动隐藏计时器，
              // 免得旧计时器把下一份计划清掉（2026-10-30 P0）。
              _resetPlanState();
            } else {
              // ★ 2026-12-10：收到新计划帧（含中断后用户说“继续”的续跑帧）必须清掉
              //   上一轮的 _planReachedGoal=false / _planClosedReason / _planFadingOut，
              //   否则灵动岛会永远卡在“已中断”且完成后无法自动消失。
              _planReachedGoal = null;
              _planClosedReason = null;
              _planFadingOut = false;
              _planUserInspecting = false;
              _planSteps = [for (final s in detailed) s['title'] ?? ''];
              _planDone = detailed
                  .where((s) =>
                      s['status'] == 'done' || s['status'] == 'cancelled')
                  .length;
              _planActive =
                  detailed.indexWhere((s) => s['status'] == 'active');
              _planCancelled = {
                for (var i = 0; i < detailed.length; i++)
                  if (detailed[i]['status'] == 'cancelled') i,
              };
            }
          });
          // ★ 2026-10-30 P0（T1-3）兜底：这份权威帧已经是"全终态"
          //   （done/cancelled 覆盖全部步骤、且没有 active 步），说明任务
          //   已经跑完了；但收尾可能只发 plan_updated、没有 plan_closed
          //   （老后端/异常收尾）—— 这时也必须安排自动隐藏，否则完成态
          //   会像以前一样常驻。
          //   ⚠️ 明确中断（plan_closed reachedGoal:false）不走这里：那时
          //      原因必须留给用户看，仍由 _schedulePlanAutoCollapse 走 10 秒收起。
          final allTerminal = detailed.isNotEmpty &&
              _planDone >= detailed.length &&
              _planActive < 0;
          if (allTerminal && _planReachedGoal != false) {
            _schedulePlanAutoHide();
          }
        }

      // ---- ★ 上下文分项帧（N2，2026-10-25 后端升级形状）----
      //
      // `context_updated` 每轮一帧：breakdown（7 固定键）+ limit /
      // limitSource。用量抽屉的环图直接吃这里存下的分项；打开抽屉时
      // 的刷新拉取保留为兜底（还没跑过时帧还没到）。
      case AgentEvent.kContextUpdated:
        setState(() {
          if (e.breakdown != null) _contextBreakdown = e.breakdown!;
          final lim = e.limit;
          if (lim != null && lim > 0) {
            _contextLimit = lim;
            if (e.limitSource != null) {
              _contextLimitSource = e.limitSource!;
            }
          }
        });

      // ---- ★ 上下文压缩（2026-10-23，用户要求「压缩机制要可见」）----
      //
      // 用户原话：「上下文压缩机制这个要做一下，如果上下文达到了 80% 必须先
      // 自动压缩，然后继续任务，哪怕任务跑到了一半」。
      //
      // ## 为什么必须让用户看见
      //
      // 压缩是**有损**的（老消息被摘要、细节丢了）。静默发生的后果只有两种：
      // 模型"突然忘了前面说的事"，或者用户压根不知道发生过 —— 前者会被当成
      // "模型变笨"。如实回告是本仓库的一贯做法。
      //
      // ## 到达时机
      //
      // 框架在**每一轮循环的最开头、请求发出之前**检查并压缩 ⇒ 事件可能出现在
      // 一次 run 的**中间**。所以按到达位置插进对话流（锚点 = 当时消息数），
      // 不堆到最后。数字字段可能缺失/为 0（老后端）⇒ [_compressedText] 降级。
      case AgentEvent.kContextCompressed:
        setState(() {
          _compressedNotes.add(_ContextCompressedNote(
            anchor: _messages.length,
            beforeMessages: e.beforeMessages,
            afterMessages: e.afterMessages,
            beforeTokens: e.beforeTokens,
            afterTokens: e.afterTokens,
          ));
        });
        // 提示也是"新内容"：跟随状态下滚到底；用户上滑回看时不许拽回去
        _followBottomIfNeeded();

      // ---- ★ ask_user：模型向用户提问（2026-10-16）----
      //
      // 用户需求：「ask 功能」—— agent 卡住/信息不足时**问用户**
      // 而不是瞎猜、放弃或谎称完成（`实测-08` 的教训）。
      //
      // ## 到达时机
      //
      // `ask_user` 工具**已挂起等待** —— 此刻弹窗，用户提交的回答
      // 经 `replyAsk` 回到工具，模型下一轮拿到。
      //
      // ## 为什么用弹窗而不是插一条消息
      //
      // 提问是**模态**的：任务停在这里等回答（有超时兜底）。
      // 弹窗明确了"现在需要你回答"，比混进消息流更不易被忽略。
      case AgentEvent.kAskUser:
        // ★ 2026-10-21：选项式多题 —— 题目结构由 Kotlin 解析好随事件带来。
        //   第三参数 `message` 只作**降级**用（老版本 Kotlin 没有 questions）。
        unawaited(_showAskDialog(context, e.questions, e.message ?? ''));

      // ★ 2026-10-30 P0（后端已落地 `8e6d496`）：后端判定提问结束
      //   `ask_closed{outcome: timeout|aborted}` —— 清气泡与待答，
      //   **绝不提交假答案**（超时由后端按"未回答"回传，前端不掺和）。
      case AgentEvent.kAskClosed:
        _onAskClosed(e.outcome);

      // ★ V0.4（2026-11-02，对应 #1）：长任务被中断。
      //   `run_stopped`（只增事件）—— 字段见 `RunStopInfo.fromEvent` 的契约适配。
      //   收到后显示「任务被中断：<人话原因>」+ 继续按钮（canContinue 决定可用）。
      case RunStopInfo.kRunStoppedEvent:
        unawaited(_onRunStopped(e));

      // ---- ★ 危险工具审批（2026-10-19）----
      //
      // 到达时机：Kotlin 侧已经**挂起**在审批队列上（工具返回 NeedsApproval）。
      // 允许 ⇒ 重新执行该工具；拒绝/关弹窗 ⇒ 作为失败回填，模型不会以为做成了。
      // 不弹窗的后果：队列等 10 分钟后超时 —— 用户只看到任务卡死。
      case AgentEvent.kApprovalRequired:
        unawaited(_showApprovalDialog(
          context,
          callId: e.callId ?? '',
          tool: e.tool,
          args: e.args,
          reason: e.reason ?? e.message ?? '',
          message: e.message,
          workspaceInside: e.workspaceInside ?? true,
        ));

      // ★ 2026-11-26（用户反馈「岛上答完，回 App 面板还在」）：
      //   审批已在浮动小岛上答复 ⇒ 关掉 App 侧正在等待的抽屉。
      //   只关 `callId` 对得上的那一个（别的新弹窗不会被误关）。
      case AgentEvent.kApprovalClosed:
        if (shouldCloseApprovalSheet(
          openCallId: _openApprovalCallId,
          eventCallId: e.callId,
        )) {
          // 标记"这次是被岛上答复关掉的"：await 返回 null 会走"按拒绝处理"的
          // 老路径，那会在岛上已允许之后又补一条 deny —— 必须跳过。
          _approvalClosedByIsland = e.callId;
          final nav = Navigator.of(context, rootNavigator: true);
          if (nav.canPop()) nav.pop();
        }

      // ---- 收尾：撤掉占位 ----
      //
      // Finished / Failed 都只负责"把转圈的占位撤掉" + 把还没归属的
      // 原始输出补出来（例如只有最终回答、没有任何工具调用的那一轮）。
      // 最终回答**不在这里插** —— 由 run() 的返回值统一插入，
      // 避免同一条回答出现两次。
      case AgentEvent.kFinished:
      case AgentEvent.kFailed:
        if (e.type == AgentEvent.kFinished) {
          _petCelebrateTick.value++;
        }
        _lastFailureMessage = e.message;
        setState(() {
          _appendAllPendingRaw();
          final pid = _progressId;
          if (pid != null) {
            _messages.removeWhere((m) => m.id == pid);
            _progressId = null;
          }
          // ★ 2026-10-30 P0：run 收尾 = 这次提问已经没意义了（兜底清气泡；
          //   正常路径由 ask_closed / 提交 先清）。
          _pendingAsk = null;
          // ★ 折叠"与最终回答重复"的步骤正文（2026-10-13，用户反馈
          //   "final 的内容展示给用户看了，与真正发出来的又是一样的，
          //   观感不好"）—— 最终回答由 run() 返回值统一插一条，
          //   步骤卡里不再重复同一句话。折叠 ≠ 丢内容：展开仍可见。
          final ft = e.finalText;
          if (ft != null && ft.isNotEmpty) {
            for (var i = 0; i < _messages.length; i++) {
              final m = _messages[i];
              if (m is! HStepStream || !m.finished) continue;
              final stripped = stripProtocolShell(m.text).trim();
              if (stripped.isNotEmpty && stripped == ft.trim()) {
                _messages[i] = m.copyWith(bodyCollapsed: true);
              }
            }
          }
        });
        // 运行收尾 —— 逐字状态里可能还有没结束的步骤（事件流断了、
        // `step_ended` 丢了）。留一条永远转圈的步骤会让用户以为还活着。
        _settleOrphanSteps(e.type == AgentEvent.kFailed);
        // ★ 2026-10-30 P0：计划收尾处置 —— 完成则 4 秒后消失，失败则保留原因。
        _settlePlanOnRunEnd(failed: e.type == AgentEvent.kFailed);

      // ---- 变更报告（2026-10-22）----
      //
      // 曾经在这里收 `kChanges` 事件独立插一条消息 ⇒ 卡片排在总结**上面**。
      // 用户指正后改为**挂在助手消息的 changes 字段**上（见 run 结果处理处），
      // 事件流里不再有这条事件；`role:"changes"` 的独立行只作为
      // "失败但动了文件"的兜底格式被 `_toMessages` 读取。

      default:
        // ★★ 未知类型（后端比 Dart 新）—— 忽略而不是崩 ★★
        //
        // 这正是 S2 交接里点名的"第一优先级"：后端已经在发新事件，
        // 若这里抛异常，用户一发消息 App **直接崩**。
        //
        // 唯一的行为是记一条诊断 —— 不 setState、不报错弹窗：
        // 用户不需要知道"有个他不认识的事件类型"，
        // 那既不影响结果、也不影响他能做的事。
        if (kDebugMode) {
          debugPrint('HERC-EVENT 未知事件类型「${e.type}」已忽略'
              '（Dart 侧比 Kotlin 侧旧，请更新前端；不影响运行结果）');
        }
        break;
    }
  }

  /// token 级事件的落地（`step_started` / `*_delta` / `step_ended`）。
  ///
  /// ## 与轮级路径的关系
  ///
  /// 两者**并存**，粒度不同（`AgentEvent` 的 KDoc：不是新旧替代）：
  ///   · 轮级（`turn_started` / `model_output` …）承载**结果与统计**
  ///   · token 级承载**正在吐字的过程**
  ///
  /// ## 这里为什么大部分不 `setState`
  ///
  /// `*_delta` 只往缓冲里塞（见 [_deltaBuffer]）—— 真正重建由 16ms 帧
  /// 定时器统一做。`step_started` / `step_ended` 是**低频关键帧**
  /// （一轮各一次），必须立刻可见，所以直接 setState。
  void _onTokenEvent(AgentEvent e) {
    switch (e.type) {
      case AgentEvent.kStepStarted:
        final stepId = e.stepId;
        if (stepId == null || stepId.isEmpty) return;
        setState(() {
          _ensureStep(stepId, title: e.title);
          // 逐字开始了 —— 「正在生成…」占位让位给真正的步骤卡片
          final pid = _progressId;
          if (pid != null) {
            _messages.removeWhere((m) => m.id == pid);
            _progressId = null;
          }
        });
        _ensureFlushTimer();

      case AgentEvent.kReasoningDelta:
      case AgentEvent.kStepDelta:
        // ★ 补建：万一 `step_started` 丢了，字也不能丢
        if (e.stepId != null && e.stepId!.isNotEmpty) {
          final missing = _streamStepIds[e.stepId!] == null;
          if (missing) {
            setState(() => _ensureStep(e.stepId!));
          }
        }
        _bufferDelta(e);
        if (_voiceCallActive &&
            e.type == AgentEvent.kStepDelta &&
            (e.delta ?? '').isNotEmpty) {
          final delta = e.delta!;
          final cap = '${_voiceCallCaption.value}$delta';
          _voiceCallCaption.value =
              cap.length > 160 ? cap.substring(cap.length - 160) : cap;
          final sentences = _voiceSentenceBuf.push(delta);
          if (sentences.isNotEmpty) {
            _voiceCallPhase.value = VoiceCallPhase.speaking;
            for (final s in sentences) {
              unawaited(VoiceTtsService.shared.speak(s));
            }
          }
        }
        _ensureFlushTimer();

      case AgentEvent.kStepEnded:
        _finishStep(e);

      default:
        break;
    }
  }

  /// 运行收尾时把**没有 `step_ended`** 的逐字步骤收口。
  ///
  /// 不这么做的话，事件流中断（或 `step_ended` 丢失）会让界面永远停在
  /// "转圈 + 生成中" —— 用户看着一个早就结束的运行以为它还活着。
  /// `docs/25` §13.2 那条"必须成对出现"的约束在**线上**是可能被违反的
  /// （流断了就不成对），所以 UI 侧必须能自愈。
  void _settleOrphanSteps(bool failed) {
    if (_voiceCallActive) {
      final tail = _voiceSentenceBuf.flush();
      if (tail != null) {
        _voiceCallPhase.value = VoiceCallPhase.speaking;
        unawaited(VoiceTtsService.shared.speak(tail));
      } else {
        _voiceCallPhase.value = VoiceCallPhase.listening;
      }
    }
    if (_streamStepIds.isEmpty) {
      _clearStreamState();
      return;
    }
    _flushDeltas(force: true);
    _flushSkipTicks = 0;
    final ids = _streamStepIds.values.toList();
    setState(() {
      for (final msgId in ids) {
        final i = _stepIndexOf(msgId);
        if (i < 0) continue;
        // ⚠️ 用 `as?` 而不是 `as`（2026-10-21）：本方法现在会被
        //    `_stopRun` 直接调用，而 `_streamStepIds` 与实际 `_messages`
        //    在异常路径上可能**不同步**（例如步骤已被移除、或列表被换掉）。
        //    硬转会在"点停止"这个动作上抛异常 ⇒ 用户看到的是"点了没反应"，
        //    正是本 bug 最糟的失败模式。**收尾是尽力而为，不能反过来搞崩 UI。**
        final cur = _messages[i] as HStepStream?;
        if (cur == null) continue;
        _messages[i] = cur.copyWith(
          finished: true,
          status: failed ? AgentEvent.kStatusError : AgentEvent.kStatusOk,
        );
      }
    });
    _streamStepIds.clear();
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  /// 当前档位是否显示模型原始输出（「完全展开」）。
  ///
  /// 命名换成 [_showRaw] 而不是 `_fullSteps`：t3 时我用它表示
  /// 「详细及以上」，但那与 `StepDetail.fullResult` 语义重叠、容易混淆。
  /// 现在这个 getter **只**表示"要不要显示原话"，与档位表一一对应。
  bool get _showRaw => widget.settings.value.stepDetail.showRawOutput;

  /// 把某一轮的待显示原话**单独**插成一条消息（工具卡片接不上时用）。
  void _appendPendingRaw(int index) {
    final raw = _pendingRaw.remove(index);
    if (raw == null) return;
    _messages.add(HRawOutput(
      id: _nextId(),
      index: index < 0 ? 0 : index,
      raw: raw,
    ));
  }

  /// 把**所有**没归属的原话插出来（轮次结束时兜底）。
  void _appendAllPendingRaw() {
    if (_pendingRaw.isEmpty) return;
    final keys = _pendingRaw.keys.toList()..sort();
    for (final k in keys) {
      _appendPendingRaw(k);
    }
  }

  /// 同一张工具卡片的去重键。
  ///
  /// 事件的 `index` 与 `result.turns` 的轮次能对上（都来自 `AgentLoop`）。
  /// 不加 index 会误合并"不同轮、同名同参"的两次合法调用。
  String _toolKey(int? index, String tool, Map<String, String>? args) {
    final a = args == null
        ? ''
        : (args.entries.toList()..sort((x, y) => x.key.compareTo(y.key)))
            .map((e) => '${e.key}=${e.value}')
            .join(',');
    return '${index ?? -1}:$tool:$a';
  }

  /// 插入或更新「正在生成…」占位（同一轮只保留一行）。
  void _upsertProgress(String id, String label) {
    final i = _messages.indexWhere((m) => m.id == id);
    if (i >= 0) {
      _messages[i] = HProgress(id: id, label: label);
    } else {
      _messages.add(HProgress(id: id, label: label));
    }
  }

  /// 撤掉占位行（一轮结束 / 拿到输出后）。
  void _removeProgress() {
    final id = _progressId;
    if (id == null) return;
    _progressId = null;
    setState(() => _messages.removeWhere((m) => m.id == id));
  }

  /// 未忽略电池优化时，**每个 App 会话提醒一次**（2026-12-02）。
  ///
  /// 为什么必须提示：前台服务能防住普通系统冻结，但 MIUI 的省电策略仍会在
  /// 后台回收进程（真机已复现）。用户不知道要去开「无限制」，
  /// 就会一直以为「任务自己断了」。
  bool _batteryNoticeShown = false;

  /// 检查后台电池优化豁免并在未开启时提醒一次。
  Future<void> _warnBatteryOnceIfNeeded() async {
    if (_batteryNoticeShown) return;
    _batteryNoticeShown = true;
    try {
      final exempt =
          await const DevicePhoneAutomationCapability().batteryExempt();
      if (!mounted || exempt == true) return;
      showIosToast(
        context,
        '未忽略电池优化：切到后台的长任务可能被系统暂停（设置 › 设备权限 › 后台运行）',
        icon: AppIcons.warning,
      );
    } catch (_) {
      // 通道缺失：不提示（不编状态）
    }
  }

  /// 冷启动时如实报告「上次任务被系统回收」（2026-12-02）。
  ///
  /// 用户报「退出前台就中断」。真机日志证明前台服务起来了
  /// （`Background started FGS: Allowed` + `HERC-FGS 前台服务已启动`），
  /// 所以中断来自系统回收进程（MIUI 省电策略）—— 这不是 App 能单方面消除的，
  /// 能做的是**别让它看起来像"任务自己断了"**：
  /// · 冷启动读到 `processKilled` 标记 ⇒ 在会话流里留一条 bare 系统说明；
  /// · 读完清标记（避免每次打开都提示）。
  Future<void> _reportKilledOnColdStart() async {
    try {
      final st = await AgentBridge().processKilled();
      if (!mounted || !st.killed) return;
      await AgentBridge().consumeProcessKilled();
      if (!mounted) return;
      setState(() {
        _messages.add(HAssistantMessage(
          id: _nextId(),
          bare: true,
          text: '上次任务被系统停止了（后台进程被回收）。'
              '继续的话再发一次；想减少这种情况：设置 › 设备权限 › 后台运行。',
        ));
      });
      _followBottomIfNeeded();
    } catch (_) {
      // 通道缺失/旧宿主：什么也不做（不影响主链路）
    }
  }
  /// **后台 Engine 跑完后从落盘行补回「本次用量」**（2026-12-03）。
  ///
  /// ## 为什么要这一手
  ///
  /// 后台 Engine 只回 `finalText`（`backgroundOutcomeToRunResult` 的
  /// `totalPrompt/Output/CachedTokens` 全是 0，`turns` 为空 —— 这是刻意的
  /// 不编数）。但**真正的合计已经落在同一次收尾的 assistant 行**里
  /// （`prompt/out/cached/modelMs`），`session_usage` 汇总行也在。
  /// 以前 UI 跑完不读它 ⇒ 用户点开操作行看到「本次未上报」，只有重开/切会话
  /// 才恢复 —— 那正是用户报的「会话结束下方 Token 用量不对」。
  ///
  /// ## 为什么重试
  ///
  /// 结果事件与落盘是两条路径（后台 Engine 写文件 → 事件回推 UI），可能差
  /// 几十毫秒。这里最多等 ~600ms；读不到就保持「本次未上报」（不编数）。
  Future<void> _hydrateRunUsageFromDisk(
    String? answerId,
    String? sessionId,
  ) async {
    final wsId = _currentWorkspaceId;
    if (answerId == null) return;
    if (wsId == null || wsId.isEmpty) return;
    if (sessionId == null || sessionId.isEmpty) return;
    List<Map<String, dynamic>> rows = const <Map<String, dynamic>>[];
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        rows = await _bridge.loadMessages(
          wsId,
          sessionId,
          treeUri: _treeUriOf(wsId),
        );
      } catch (_) {
        rows = const <Map<String, dynamic>>[];
      }
      final hasUsage = rows.any((r) =>
          r['role'] == 'assistant' &&
          (((r['prompt'] as num?)?.toInt() ?? 0) > 0 ||
              ((r['out'] as num?)?.toInt() ?? 0) > 0));
      if (hasUsage) break;
      if (!mounted) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (!mounted || rows.isEmpty) return;
    // 最后一条 assistant 行 = 刚结束的这次 run 的回答。
    Map<String, dynamic>? last;
    for (var i = rows.length - 1; i >= 0; i--) {
      if (rows[i]['role'] == 'assistant') {
        last = rows[i];
        break;
      }
    }
    if (last == null) return;
    final prompt = (last['prompt'] as num?)?.toInt() ?? 0;
    final out = (last['out'] as num?)?.toInt() ?? 0;
    if (prompt <= 0 && out <= 0) return;
    final metrics = TurnMetrics(
      cachedTokens: (last['cached'] as num?)?.toInt(),
      promptTokens: prompt,
      outputTokens: out,
      wallMs: (last['modelMs'] as num?)?.toInt() ?? 0,
    );
    final restored = sessionUsageFromRows(rows);
    if (!mounted) return;
    setState(() {
      _metrics[answerId] = metrics;
      if (restored != null) _usageBySession[sessionId] = restored;
    });
    _checkSessionBudgetAlert(sessionIdOverride: sessionId);
  }

  /// 把一次运行的结果**并入**当前会话的累计用量（2026-10-11，t13）。  ///
  /// ## 三条规则（全部来自 `docs/24` §4 的真实教训）
  ///
  /// 1. **`cachedTokens == null` 不参与累计** —— 由 [SessionUsage.ofTurn] 保证：
  ///    未上报的轮次只计入 `unreportedTurns` / `unreportedPromptTokens`，
  ///    **绝不**把 `null` 当 0 加进命中率的分子分母。
  /// 2. 分子分母**配对**（都只来自已上报轮次），否则命中率被稀释。
  /// 3. 每次运行算一次 `runs`（不是每轮）。
  ///
  /// 只并入 `result.turns`：那是**这次真正发出去的**每一轮，且每轮都带 `cache`。
  /// 把一次运行的用量记到**发起它的那个会话**头上（2026-10-11，t13）。
  ///
  /// ## 为什么按 `origin.sessionId` 而不是"当前会话"
  ///
  /// token 是**真花掉的**。用户切走再切回，A 的用量不该少算 ——
  /// 所以账记在**发起方**，而不是"当前正在看的会话"。
  /// （对比：**渲染**才只看当前会话 —— 那是 t7 的语义，两者不同。）
  ///
  /// `origin.sessionId == null`（首条消息自动建会话）时先记在 `''` 下，
  /// Kotlin 返回真实 id 后由 [_migrateUsageKey] 迁移过去。
  void _accrueRunUsage(_RunOrigin origin, AgentRunResult result) {
    final key = origin.sessionId ?? '';
    var acc = _usageBySession[key] ?? SessionUsage.empty;
    for (final t in result.turns) {
      acc = acc.add(SessionUsage.ofTurn(
        cachedTokens: t.cachedTokens,
        promptTokens: t.promptTokens,
        outputTokens: t.outputTokens,
        wallMs: t.wallMs,
        // 「步数」= 请求了工具的次数（含被拦截的 —— 那也是一步，
        // 用户看到的是"agent 尝试过"）
        requestedTool: t.tool != null,
      ));
    }
    // runs 是"运行次数"，逐轮累加里不含它，单独加。
    //
    // ★ 2026-10-21（BUG-5，Lead 授权跨 scope 的唯一一行）：把这次 run 的
    //   **任务总耗时**与**稳态命中率**一起记进来。
    //   两者都是**运行级**数据（`AgentRunResult` 一次 run 一个），
    //   而上面那个循环是逐轮的 —— 放到循环里会算错（重复累加 / 分不到工具时间）。
    final next = acc.add(SessionUsage().copyRuns(
      1,
      taskWallMs: result.taskWallMs,
      steadyHitRate: result.steadyHitRate,
    ));

    // 自动建会话的就地迁移：这次运行刚拿到 sessionId
    final created = result.sessionId;
    if (origin.sessionId == null && created != null && created.isNotEmpty) {
      _usageBySession[created] =
          (_usageBySession[created] ?? SessionUsage.empty).add(next);
      _usageBySession.remove('');
    } else {
      _usageBySession[key] = next;
    }

    // 冻结区规模随运行更新（供上下文分项）—— 与 setState 一起做
    unawaited(_refreshContextUsage());
  }

  /// **自动获取模型能力**（2026-10-14，第三版核心修复）。
  ///
  /// ## 为什么必须自动
  ///
  /// 第二版把能力获取绑在设置页的「获取可用模型」按钮上 —— 后果：
  /// · 用户不点 → 永远显示兜底值（`⚠️ 未从服务端获取`）
  /// · 用户点了但 App 重启 → 内存缓存丢失 → 又回到兜底
  ///
  /// 用户实测截图正是这个。**这是设计缺陷，不是用户操作问题**：
  /// harness 必须自己知道模型能力（上下文管理职责），
  /// 而不是等用户去点某个按钮。
  ///
  /// ## 行为
  ///
  /// 后台拉一次 → 成功则**写回 provider 配置**（持久化）→
  /// 下次打开面板或发消息时就是准确值。
  ///
  /// 失败静默（拿不到只影响显示精度，不影响功能）。
  Future<void> _autoFetchCapabilities(
    ModelProviderConfig p,
    String modelName,
  ) async {
    _autoFetchingCaps = true;
    try {
      final caps = await _bridge.fetchCapabilitiesOnly(
        baseUrl: p.baseUrl,
        apiKey: p.apiKey,
      );
      if (caps == null || caps.isEmpty) return;
      // 写回 provider 配置（持久化）
      final merged = <String, ModelCapability>{
        ...p.modelCapabilities,
        for (final e in caps.entries)
          if (e.value.contextWindow != null && e.value.contextWindow! > 0)
            e.key: ModelCapability(
              contextWindow: e.value.contextWindow!,
              maxOutputTokens: e.value.maxOutputTokens,
              supportsTools: e.value.supportsTools,
              supportsReasoning: e.value.supportsReasoning,
              reasoningLevelsEffective: p.protocol.reasoningLevelsEffective,
            ),
      };
      await widget.settings.updateProvider(
        p.copyWith(modelCapabilities: merged),
      );
      // 拉到后刷新面板
      if (mounted) unawaited(_refreshContextUsage());
    } catch (_) {
      // 静默 —— 拿不到能力不影响任何功能
    } finally {
      _autoFetchingCaps = false;
    }
  }

  /// 刷新上下文上限与冻结区（调用 Kotlin 侧的只读接口）。
  ///
  /// 失败/桥接未就绪时保持 `-1` ⇒ UI 显示"未知"，
  /// **不猜**、也不显示 `~0`（那会让人以为上下文是空的）。
  Future<void> _refreshContextUsage() async {
    // ★ 上下文上限**从服务端获取**（2026-10-14，第三版）
    //
    // ## 前两版都错，用户的批评逐步逼近真相
    //
    // | 版本 | 做法 | 用户批评 |
    // |---|---|---|
    // | 1 | 让用户手填 | 「1M 就是 1M，不用自己选的」 |
    // | 2 | 我凭印象编内置表 | 「deepseek-flash 是 1M，kimi-k3 也是 1M，结果呢？」|
    //
    // 第二版实测**错了 2/25**。结论：内置表这条路**方法上就不成立** ——
    // 中转站的模型名是它自己起的别名，任何快照表都会错。
    //
    // **能问就不要猜**（服务端有权威值，实测基元律动 /api/models
    // 返回 29 个模型的 contextWindow）。
    final p = widget.settings.value.effectiveProvider;
    // ★ 2026-10-18（ADR-035 S4）：本地后端已删除 ⇒ **恒为云端**。
    //   原先这里算 `isLocal = AppSettings.isLocalConfig(p)`，再据此决定
    //   要不要走服务端能力、以及上限兜底取 4096 还是 128K。
    //   现在只剩云端一条路（自建/局域网端点也走 `backend='cloud'`）。
    const isCloud = true;
    final modelName = p?.model ?? '';

    // ★ ① 服务端上报的**该模型**能力 —— 三层来源：
    //   (a) provider 配置里持久化的能力（用户点过"获取可用模型"）
    //   (b) 内存缓存（本次会话内刚拉过）
    //   (c) **自动拉取**（都没有时，后台拉一次并持久化）
    // ★ 单一口径（2026-10-29）：逐模型能力 → provider 单值，
    //   见 [ModelProviderConfig.effectiveContextWindow] —— 与
    //   后端 context_updated 帧、顶栏环图共用一个数，不再跳变。
    var fromServer = (p != null && p.effectiveContextWindow > 0)
        ? p.effectiveContextWindow
        : null;
    if ((fromServer == null || fromServer <= 0) && isCloud && p != null) {
      fromServer = _bridge.capabilitiesOf(modelName)?.contextWindow;
      if (fromServer == null && !_autoFetchingCaps) {
        // 自动拉取（不阻塞 UI：本次先用兜底，拉到后下次就准了）
        unawaited(_autoFetchCapabilities(p, modelName));
      }
    }
    // ③ 诚实兜底（今天恒为云端默认值 —— 本地 4096 那条已随 ADR-035 删除）
    final fallback = await _bridge.contextLimitTokens(isCloud: isCloud);

    final limit = ModelContextTable.resolve(
      fromServer: fromServer,
      modelName: modelName,
      fallback: fallback,
    );

    final frozen = await _bridge.lastFrozenTokens();
    // ★ C5（2026-10-24）：构成统计在 setState **外**取（await 不能进同步闭包）；
    //   没跑过 = 空 map ⇒ 侧栏退回两行旧图例，不得显示 0。
    Map<String, int> breakdown = const <String, int>{};
    try {
      breakdown = await _bridge.lastContextBreakdown();
    } catch (_) {
      breakdown = const <String, int>{};
    }
    if (!mounted) return;
    setState(() {
      _contextLimit = limit;
      // ★ 来源必须如实标注 —— 让用户知道这个数字是**实测值**还是**兜底猜测**
      //   （第二版就是因为我没标来源，用户无法判断我猜错了）
      //
      // ★ 2026-10-18（ADR-035 S4）：原先还有第三条 `isLocal ? '本地实测
      //   （llama.cpp -c 参数）'` —— 本地后端已删，那条来源不存在了。
      _contextLimitSource = fromServer != null
          ? tr('服务端上报')
          : tr('⚠️ 未从服务端获取，按保守值估算');
      _frozenTokens = frozen;
      _contextBreakdown = breakdown;
    });
  }

  /// 当前上下文占用 —— 供边栏与指示器使用。
  ContextUsage get _contextUsage => ContextUsage(
        // 还没跑过（-1）时算 0：界面上"冻结区"就是"还没建立"，
        // 与"上限未知"是两回事
        frozenTokens: _frozenTokens > 0 ? _frozenTokens : 0,
        conversationTokens: _estimateConversationTokens(),
        limit: _contextLimit,
        limitSource: _contextLimitSource,
        // ★ C5（2026-10-24）：三块构成（估算）；空 = 没跑过，侧栏走旧图例
        breakdown: _contextBreakdown.isEmpty ? null : _contextBreakdown,
      );

  /// 估算**对话消息**的 token（与 `TextMath` 同系数，见 `session_usage.dart`）。
  ///
  /// 刻意不把工具卡片的长结果全算进去：那是**历史**，
  /// 而真正进上下文的是 `Session` 里的 role 文本。
  /// 这里按屏幕上可见的消息文本估，量级正确即可（一期标 `~`）。
  int _estimateConversationTokens() {
    var total = 0;
    for (final m in _messages) {
      switch (m) {
        case HUserMessage(:final text):
          total += estimateTokens(text);
        case HAssistantMessage(:final text):
          total += estimateTokens(text);
        case HToolCall(:final tool, :final result):
          total += estimateTokens(tool);
          if (result != null) total += estimateTokens(result);
        case HBlocked(:final reason):
          total += estimateTokens(reason);
        case HRawOutput(:final raw):
          total += estimateTokens(raw);
        case HStepStream(:final reasoning, :final text):
          // 逐字步骤的**过程文本**也要算 —— 它同样是模型吐出来的字，
          // 只是思考与正文分了两条轨（两段都要计，不能只算正文）
          total += estimateTokens(reasoning) + estimateTokens(text);
        case HProgress():
          // 占位行不是真实上下文内容
          break;
        case HChanges():
          // 变更报告是 **UI 侧的汇总卡片**（由工具结果推导），
          // 不是模型吐进上下文的内容 —— 不计 token。
          break;
      }
    }
    return total;
  }

  ///
  /// [_selectSession] 会 `_messages.clear()` 然后从磁盘重新填。
  /// 如果这时还有一条订阅活着，**旧会话的事件会插进新会话的列表** ——
  /// 用户会看到"切过去之后冒出别人的工具卡片"。
  /// 那正是"会话记录错乱"这一类最吓人的 bug。
  void _stopLive() {
    _eventSub?.cancel();
    _eventSub = null;
    _progressId = null;
    _liveToolIds.clear();
    _viewingSubAgentId = null;
    _liveSubAgents.clear();
    _syncSubAgentsNotifier();
    _pendingRaw.clear();
    _drawnBlockedKeys.clear();
    // ★ 逐字状态一并清（含 16ms 定时器）—— 见 [_clearStreamState]
    _clearStreamState();
    // 停止收事件 = 这次运行的实时归属作废
    _liveOrigin = null;
  }

  /// 换会话上下文 —— **所有会改变"当前在看哪个会话"的路径都必须调它**。
  ///
  /// ## 它使什么失效（2026-10-11 更新语义）
  ///
  /// | | 切上下文时 | 理由 |
  /// |---|---|---|
  /// | 事件订阅（[_liveOrigin]） | **取消** | 旧会话的事件不该进新列表 |
  /// | `_ctxGen` | **自增** | 记录"用户动过视图"（自动建会话时要用） |
  /// | **在途运行**（[_inflightRun]） | **保留！** | 活还在干，切回来要能看到（t11 的 B1） |
  ///
  /// ⚠️ 早期版本的自增语义是"让**所有在途运行**立即失效" —— 那正是
  /// 「切会话后原会话不工作」的根因：用户切回来时结果被永久丢弃。
  /// 现在只有**订阅**失效；**运行本身**是否该渲染由 [_isViewingRun] 判。
  ///
  /// ## 为什么必须有这个单一入口
  ///
  /// 之前 `_stopLive()` 散在 `_selectSession` / `_newSession` 里，
  /// 而**换工作区**和**删当前会话**这两条路径漏了 —— 那正是
  /// "结果串会话"能发生的缝隙。集中成一个方法，新增路径时只需调它。
  final Set<int> _expandedToolGroups = <int>{};

  /// 切换会话上下文，递增代数并清理实时流与瞬态界面状态。
  void _switchContext() {
    _ctxGen++;
    _scrollSettleGen++;
    _expandedToolGroups.clear();
    _stopLive();
    // ★ 2026-10-23：换上下文后会话列表缓存一律作废。
    //   切会话/新建/换工作区/删会话/分支都汇聚到这里 —— 侧边栏下一次
    //   reload 必须看到当前真实列表（尤其"刚新建的会话"必须出现）。
    //   宁可多一次 IPC，也不让用户看到过期列表。
    _invalidateSessionCache();
    // ★★ 清空任务计划（2026-10-15 真机实测修复，BUG-2）★★
    //
    // ## 修的是什么
    //
    // 用户实测（2026-10-14 21:17 截图）：点「新会话」后，
    // 新会话页面**仍显示上一个会话的任务计划**
    //（「在工作区根目录创建 hello.txt」1/2）—— 用户会以为
    // "新会话里已经有个任务在跑了"。
    //
    // ## 根因
    //
    // `_planSteps` / `_planDone` / `_planActive` 是**屏幕级字段**，
    // 切会话/换工作区时没有清空。而计划是**某个会话的**进度，
    // 不是屏幕的属性。
    //
    // ## 为什么放在这里
    //
    // `_switchContext()` 是"换上下文"的统一入口（换工作区、换会话
    // 都走它），放这里能**一处覆盖所有路径**，不依赖每个调用点记得清。
    //
    // ## 遗留说明
    //
    // 现在的行为是"切走就丢"——**切回来不会恢复**。
    // 更完整的做法是把计划持久化进会话（切回来还能看到），
    // 但那需要动会话文件格式，本轮先修"串味"这个明确的错误。
    //
    // ⚠️ 自己调 setState（不依赖调用方包）——
    //    8 个调用点里有的是在 async 回调里，未必都包了 setState。
    //    包一层判断：已 dispose 时 setState 会抛。
    if (!mounted) return;
    setState(() {
      // ★ 2026-10-30 P0：切上下文 = 换会话 —— 计划连同自动隐藏计时器一起清
      //   （_resetPlanState 内部会作废计时器）。
      _resetPlanState();
      // ★ 2026-10-23：换上下文 = 换了一份消息列表 —— 「是否跟随底部」与
      //   「有新内容」都属于**旧列表**的状态。不复位的话，新会话一进来
      //   就可能顶着「回到底部」按钮，或者明明在底部却不跟随。
      _stickToBottom = true;
      _hasNewContent = false;
      // ★ T0-2：分页状态属于**旧列表** —— 换会话/新建/删会话后必须复位，
      //   否则新会话顶上会残留「更早消息未加载」（假入口比没有更糟）。
      _historyHasEarlier = false;
      _historyLinesLoaded = 0;
      _historyLoadingEarlier = false;
      // ★ V0.4（#1）：中断卡属于**旧会话/旧 run** —— 切上下文必须清掉
      _runStop = null;
      // 压缩提示是**实时流**的瞬态提示（不落盘）：换会话后不该残留 ——
      // 它是"那个会话当时发生过"的事，锚点也属于旧列表。
      _compressedNotes.clear();
    });
  }

  /// 这次运行的结果**该不该**渲染到当前界面？
  ///
  /// ## 判据（2026-10-11 修复 t11 的 B1-a）
  ///
  /// **用户现在看的是不是这次运行所属的那个会话。**
  ///
  /// ## 为什么不再是"上下文代号有没有变"
  ///
  /// t7 用的是 `origin.ctxGen == _ctxGen`。那能挡住"A 的结果串进 B"，
  /// 但**顺带把 A→B→A 也判成了"切走"** —— 而用户切回来时看的**就是 A**，
  /// 结果却被永久丢弃：
  ///
  /// ```
  /// A 发消息 → 切到 B → 切回 A → run() 返回
  ///   ctxGen 已 +2 → 守卫判否 → 结果丢弃
  ///   而磁盘上还没有那一轮（persistTurns 要等 run() 返回才写）
  ///   → 用户看着 A，A 的结果永远不出现 = 「原会话不工作了」
  /// ```
  ///
  /// 新判据看的是**当前视图**，与"中间路过哪里"无关：
  /// 只要用户最终停在 A，A 的结果就该出现。
  ///
  /// ## 两种会话身份要分开判（首条消息时 sessionId 还是 null）
  ///
  /// - **已知会话**（`origin.sessionId != null`）：只要 `_activeSessionId`
  ///   等于它就算在看 —— 这正是 A→B→A 能恢复的原因。
  /// - **自动建会话**（`origin.sessionId == null`）：那次运行**正在创建**新会话，
  ///   Dart 侧此刻还不知道它的 id。而它在 `run()` 返回前**不会出现在侧边栏**，
  ///   用户**无法选中它**，所以"切走再切回"对它不成立。
  ///   此时仍用代号判"用户有没有动过"——保守且正确。
  bool _isViewingRun(_RunOrigin origin) {
    if (origin.sessionId == null) {
      // 自动建会话：视图必须仍停在"未选会话"，且中途没换过上下文
      return _activeSessionId == null && origin.ctxGen == _ctxGen;
    }
    return _activeSessionId == origin.sessionId;
  }

  /// **有没有一次运行还在跑**（与"正在看哪个会话"无关）。
  bool get _runInFlight => _inflightRun != null;

  /// 在途运行**是不是当前正在看的这个会话的**。
  bool get _currentRunIsVisible {
    final r = _inflightRun;
    if (r == null) return false;
    if (r.sessionId == null) return _activeSessionId == null;
    return r.sessionId == _activeSessionId;
  }

  /// **当前会话自己**有没有在跑的运行（按钮该显示"停止"还是"等待"）。
  ///
  /// 与 [_runInFlight] 的区别：那个是"全局有没有运行"。
  /// 在会话 B 看到"停止"按钮会让人以为能停 B 的东西 —— 那是误导。
  bool get _currentSessionRunning => _currentRunIsVisible;

  /// 输入框是否应当**禁用**。
  ///
  /// ## 为什么不是简单的 `_busy`
  ///
  /// `_busy` 是**屏幕级**字段 —— 用它禁用输入框，会导致
  /// "在 A 发消息 → 切到 B → B 的输入框也被禁用"（用户报的"不工作"真身）。
  ///
  /// ## ★ 方案选择：为什么是 B（解释清楚）而不是 A（放开输入）
  ///
  /// t14 任务给了两个方案，**选 B**，理由如下：
  ///
  /// **方案 A（让"当前会话无运行"时输入框可用）不可行** —— 它会
  /// 让**两个运行并行**，而这是**结构性禁止**的：
  ///
  /// ```
  /// MainActivity.eventSink      是【单个】字段
  /// AgentBridge.toEventMap()    事件里【只有 index，没有 session id】
  /// ```
  ///
  /// ⇒ 两个运行的事件会**混进同一条流**，UI **在原理上无法分辨**
  /// 哪个事件属于哪个会话。（同见 [_reconnectLive] 的注释。）
  ///
  /// 所以 A 不是"实现难"，而是**当前传输层不支持**。硬做会引入
  /// "B 的界面显示 A 的过程"这类**比原 bug 更糟**的错误。
  ///
  /// **方案 B（保留禁用 + 说明原因 + 修正按钮语义）**是诚实的：
  /// - 禁用**仍然禁用**（不制造并行）
  /// - 但**必须显示说明横幅** —— 不能是"灰掉的输入框 + 没有解释"
  /// - 按钮语义分开：只有**当前会话**在跑才是"停止"，
  ///   别的会话在跑显示**沙漏**（在 B 看到"停止"会以为能停 B 的东西）
  ///
  /// ## 后果与代价（如实说明）
  ///
  /// 用户在 A 跑着时切到 B，**仍然不能在 B 发消息**（要等 A 完成）。
  /// 但至少**知道为什么**（横幅指名道姓说是哪个会话在跑），
  /// 而不是面对一个无法解释的灰输入框。
  ///
  /// **真正的解法**（本轮不做，属设计层改动）：
  /// 事件加 `sessionId` + `eventSink` 多路复用 → 之后才能真正放开并行。
  bool get _inputBlocked => _runInFlight;

  /// 当前收到的事件**该不该**采纳。
  ///
  /// ## 判据（2026-10-11 随 t11 更新）
  ///
  /// = "有订阅在收 **且** 用户正看着那次运行所属的会话"。
  ///
  /// ## 为什么 `null` 要当作**不匹配**
  ///
  /// `_liveOrigin == null` 表示"**当前没有在收事件的运行**"
  /// （已跑完、已切走、已离开页面）。
  /// 此时若还收到事件，必然是**平台侧的迟到事件**
  /// （`cancel()` 是异步的，取消前 post 的事件仍会到达）。
  /// 那种事件属于**上一次上下文**，必须丢弃。
  ///
  /// ## 为什么不再比 `ctxGen`（重要）
  ///
  /// [#3 重连] 之后，用户在 A→B→A 途中 `_ctxGen` 已经 +2，
  /// 但**看的就是 A** —— 若还比 `ctxGen`，重连后收到的每一个事件
  /// 都会被误丢，实时进度又没了（B1-b 原地复活）。
  ///
  /// 所以这里复用 [_isViewingRun]：判"**在不在看它**"，
  /// 而不是"中间路过哪里"。这与 [_runAgent] 里判结果是否渲染**同一套语义**
  /// —— 两处必须一致，否则会出现"结果渲染了但事件全丢"这种
  /// 更难查的半吊子状态。
  bool get _hasLiveOrigin {
    final o = _liveOrigin;
    return o != null && _isViewingRun(o);
  }

  /// ★ **发送入口**（2026-10-13）—— 按 `BusySendBehavior` 分派。
  ///
  /// | 情形 | 行为 |
  /// |---|---|
  /// | 没在跑 | 直接 `_runAgent` |
  /// | 在跑 + `queue`（默认） | 存进队列 + 提示「已排队」；跑完自动发 |
  /// | 在跑 + `interrupt` | 先 `_stopRun()`，再把这条发出去 |
  ///
  /// ## 为什么排队是"替换"而不是"追加多条"
  ///
  /// 队列超过一条就意味着用户其实想要"依次执行一堆"——
  /// 那是另一个功能（任务列表），不是这里该假装支持的。
  /// 只留一条 + 明确提示，语义干净且不会静默丢消息。
  /// **一键重试上一次请求**（2026-10-19）。
  ///
  /// ## 为什么要它
  ///
  /// 失败后用户此前**没有任何重试入口**：错误条不可关、不可展开，切走只剩 6 秒
  /// SnackBar。用户唯一能做的就是把话再打一遍 —— 在手机上这是真实成本。
  ///
  /// 取**最后一条用户消息**重新走 [send]（排队/中断语义与手动输入完全一致），
  /// 并清掉错误条；失败消息本身留在列表里（历史应当可追溯，不假装修复过）。
  void _retryLastRun() {
    String? last;
    for (final m in _messages) {
      if (m is HUserMessage && m.text.trim().isNotEmpty) last = m.text;
    }
    if (last == null) return;
    setState(() => _error = null);
    _onSend(last);
  }

  /// 处理发送请求，分派子智能体引导、直接运行或忙时排队/中断。
  void _onSend(String request) {
    final sub = _activeSubAgent;
    if (sub != null) {
      final trimmed = request.trim();
      if (trimmed.isEmpty) return;
      if (!widget.settings.value.multiAgentDirectChatEnabled) {
        showIosToast(context, tr('请在多智能体设置中开启直接对话'));
        return;
      }
      if (sub.running) {
        final ok = _bridge.steerSubAgent(sub.id, trimmed);
        showIosToast(
          context,
          ok ? '${tr('已发送给')}${sub.roleLabel}' : tr('子智能体已结束'),
        );
        return;
      }
      setState(() => _viewingSubAgentId = null);
      request = '@${sub.roleLabel} $trimmed';
    }
    // ★ 2026-10-29 修「排队发送失效」：以前只判 `_busy` —— 那是**屏幕级**标志，
    //   而"有运行在途"的真相是 `_runInFlight`。两者在一个窗口内会不一致
    //   （收尾时 `_busy` 已复位、run 还没返回）⇒ 用户的"排队"会掉进 `_runAgent`
    //   变成**并发第二个运行**（架构禁止：事件流只有一个 sink、事件无 session id），
    //   表现就是"排队没生效/消息像被吞了"。改用两者**并集**。
    final running = _busy || _runInFlight;
    if (!running) {
      unawaited(_runAgent(request));
      return;
    }
    final behavior = widget.settings.value.busySend;
    if (behavior == BusySendBehavior.interrupt) {
      // 中断并发送：先停，再发（stop 是异步的，等它完成）。
      // ★ 2026-10-30 P0：先给可见状态 —— 旧实现静默等停止完成，
      //   用户以为发送没生效。注意与 ↑ 的"插队"区分：那是轮间插话，
      //   这里是真的**停掉当前任务**再发新任务。
      showIosToast(context, tr('正在停止当前任务并发送…'));
      unawaited(() async {
        await _stopRun();
        if (!mounted) return;
        await _runAgent(request);
      }());
      return;
    }
    // 排队：**追加**到队尾（2026-10-13 按参考图改为多条）。
    //
    // ★ 不再往消息列表里塞「已排队」的助手消息 ——
    //   用户原话：「排队的消息要在输入框上面显示……
    //   不是在工作步骤里显示已排队」。
    //   现在以**输入框上方的排队条**呈现（见 `InputBar.queue`）。
    setState(() {
      _queue.add(_QueuedMsg(
        text: request,
        attachments: List<HAttachment>.of(_attachments),
      ));
      _attachments.clear();
    });
    // 排队条长高会压缩上方消息列表视口；保持贴底避免最新消息被挡住。
    _followBottomIfNeeded();
    // ★ 2026-10-29：用户报「不能排队」很可能就是**没反馈** ——
    //   排队条在输入框上方，视线还在输入框时容易以为没发出去。
    showIosToast(context, tr('已排队，当前任务结束后自动发送'));
  }

  /// 当前运行结束后，把队首发出去（在 `_runAgent` 的 finally 里调）。
  ///
  /// **每次只发一条** —— 队列的意义是"排队"，不是"批量并行"。
  /// 发出去的那条跑完后会再次出队，于是自然形成串行。
  void _drainQueue() {
    if (_queue.isEmpty) return;
    final head = _queue.removeAt(0);
    // 把附件放回输入区，让 `_runAgent` 走正常路径抓到它们
    setState(() => _attachments.addAll(head.attachments));
    unawaited(_runAgent(head.text));
  }

  /// 立即发送某条排队消息（参考图里的 ↑ 按钮）。
  ///
  /// ## ★ 语义修正（2026-10-13，用户逐字反馈）
  ///
  /// 「不是停旧开新……是要引导」——
  /// **不打断**当前运行：插话通过 `interruptRun` 通道进入 AgentLoop 的
  /// 插话队列，在**当前这轮的思考过程结束后**（下一轮开始前）被
  /// append 进会话。模型在下一轮自行比对原任务与插话
  /// （是修改、追加还是删除），重新调整接下来的任务。
  ///
  /// ## 分支（2026-10-30 P0：后端 `8e6d496` 起真生效）
  ///
  /// | 状态 | 行为 |
  /// |---|---|
  /// | 正在跑 | accepted=true ⇒ 队列移除 + 轻提示；后端立刻发 `interrupted`，UI 渲染成用户消息 |
  /// | 正在跑但被拒 | accepted=false（插话队列满 / 任务刚好收尾 / 空文本）⇒ 退回队首 + **明确 Toast**，绝不静默 |
  /// | 没在跑 | 从队列取出，走**正常发送**（"插话"与"发送"本就是一件事） |
  void _sendQueuedNow(int index) {
    if (index < 0 || index >= _queue.length) return;
    final item = _queue.removeAt(index);
    // ★ 2026-10-23：立刻刷新一次 —— 队列条要**马上**少一条。
    //   原来只改列表不 setState，插话分支还要等 `interrupted` 事件回来
    //   才重建，期间输入框上方仍显示已发出的那条（看着像没发出去）。
    if (mounted) setState(() {});
    unawaited(() async {
      if (_busy) {
        final accepted = await _bridge.interruptRun(item.text);
        if (!mounted) return;
        if (accepted) {
          // ★ 2026-10-30 P0：后端已收下（轮间注入，`8e6d496` 起真生效）——
          //   必须明确告诉用户：这句**不是现在就跑**，而是本轮结束时模型才会看到。
          showIosToast(context, tr('已插队，模型将在本轮结束时看到'));
          return;
        }
        // ★ 2026-10-30 P0：不接受（插话队列满 / 任务刚好收尾 / 空文本）——
        //   **绝不许静默重排队**。旧实现只 `insert(0)` 不吭声，
        //   用户看到的就是"点了没用"。
        setState(() => _queue.insert(0, item));
        showIosToast(context, tr('插话未成功（队列已满或任务刚结束），已保留在排队'));
        return;
      }
      // 没在跑：正常发送（把附件放回，走 _runAgent 全路径）
      setState(() => _attachments.addAll(item.attachments));
      await _runAgent(item.text);
    }());
  }

  /// 删除一条排队消息（参考图的 🗑）。
  void _removeQueued(int index) {
    if (index < 0 || index >= _queue.length) return;
    setState(() => _queue.removeAt(index));
  }

  /// 把一条排队消息**置顶**（参考图的 ⧉ = 插话优先）。
  ///
  /// 语义：它会在**当前运行结束后第一个**发出（不是立刻中断当前运行 ——
  /// 那是 ↑ 按钮的语义，两者必须分清）。
  void _pinQueued(int index) {
    if (index <= 0 || index >= _queue.length) return;
    setState(() {
      final item = _queue.removeAt(index);
      _queue.insert(0, item);
    });
  }

  /// **编辑一条排队消息**（2026-10-23，用户原话：「排队的对话……不能编辑」）。
  ///
  /// ## 交互
  ///
  /// 点排队项 → 底部抽屉 + `CupertinoTextField`（预填原文，
  /// 占位符也是原文，清空后仍能看到原话）→ 保存后**替换这条的文本**。
  /// 附件与它在队列里的位置都保持不变（只改用户要改的那句话）。
  ///
  /// ## 为什么不用 `CupertinoAlertDialog`
  ///
  /// 排队内容常常是整段任务描述。iOS alert 只有约 270dp 宽，长文案会被
  /// 挤成又高又窄的一条 —— 与用户对「权限二次确认框」的抱怨（同一类
  /// iOS alert 通病）是同一个问题。此前用自绘居中宽弹窗（屏宽 88%），
  /// 2026-10-27 全 App 弹层统一底部抽屉后迁到 BwSheetShell，宽度问题
  /// 随之消失（抽屉全宽），内容与行高规格不变。
  Future<void> _editQueued(int index) async {
    if (index < 0 || index >= _queue.length) return;
    final original = _queue[index].text;
    final ctrl = TextEditingController(text: original);
    ctrl.selection = TextSelection.collapsed(offset: original.length);
    // 同步当前可见会话的工作区路径到 AgentBridge，保证输入框附件/文件预览始终对齐当前工作区
    AgentBridge.setActiveWorkspacePath(_activeWorkspace?.path);
    final h = Hue.of(context);

    String? edited;
    try {
      edited = await showModalBottomSheet<String>(
      enableDrag: false,
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(),
        builder: (dlgCtx) {
          // 键盘占掉的底部高度：弹窗整体上移，输入区才不会被盖住。
          final insets = MediaQuery.viewInsetsOf(dlgCtx).bottom;
          // 键盘弹起后**剩余**的高度 —— 输入框上限按它算。直接用"屏高 35%"
          // 的话，键盘一弹出来总高度就会超过可用空间（BOTTOM OVERFLOWED）。
          final available = MediaQuery.sizeOf(dlgCtx).height - insets;
          return BwSheetShell(
            onDismissRequest: () => Navigator.of(dlgCtx).pop(),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                    HSpace.lg, HSpace.md, HSpace.lg, HSpace.md + insets),
                child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('编辑排队消息'),
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: h.text,
                    ),
                  ),
                  const SizedBox(height: HSpace.md),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: available * 0.35,
                    ),
                    child: CupertinoTextField(
                      controller: ctrl,
                      autofocus: true,
                      maxLines: null,
                      minLines: 2,
                      // 原文占位 —— 清空输入框后仍能看到原来那句话
                      placeholder: original,
                      padding: const EdgeInsets.all(HSpace.sm + 2),
                      style: TextStyle(
                        fontSize: kBodySize,
                        height: 1.45,
                        color: h.text,
                      ),
                      decoration: BoxDecoration(
                        color: h.surface,
                        borderRadius: BorderRadius.circular(HRadius.md),
                        border: Border.all(color: h.border),
                      ),
                    ),
                  ),
                  const SizedBox(height: HSpace.md),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                            horizontal: HSpace.md, vertical: 4),
                        onPressed: () => Navigator.of(dlgCtx).pop(),
                        child: Text(tr('取消'),
                            style: TextStyle(fontSize: 15, color: h.textDim)),
                      ),
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                            horizontal: HSpace.md, vertical: 4),
                        onPressed: () =>
                            Navigator.of(dlgCtx).pop(ctrl.text.trim()),
                        child: Text(tr('保存'),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: h.accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
        },
      );
    } finally {
      ctrl.dispose();
    }

    // 取消（null）/ 清空 = 不改。删除有专门的「删除」动作，
    // 不做"空文本 ⇒ 删除"这种会让人误删的歧义操作。
    final text = edited;
    if (!mounted || text == null || text.isEmpty) return;
    // await 期间队列可能已经出队（用户刚发了 / 跑完了）—— 下标先复核
    if (index >= _queue.length) return;
    setState(() {
      _queue[index] = _QueuedMsg(
        text: text,
        attachments: _queue[index].attachments,
      );
    });
  }

  /// ★ **用户点了停止**（2026-10-13）。
  ///
  /// ## 用户报的现象
  ///
  /// 「暂停不了？」—— 停止按钮画得出来（`_SendButton` 的 busy 分支），
  /// 但点下去只会**又发一条消息**。两层原因：
  ///   ① `InputBar` 的 `onTap` 恒为 `_send`
  ///   ② Kotlin 侧根本没有取消接口（整个仓库搜不到）
  /// 两处都已补：`InputBar.onStop` + `AgentBridge.cancelRun` +
  /// `MainActivity.handleCancelRun`（`job.cancel()` 会打断阻塞中的
  /// `HttpJson.postSse` 的 `read()`）。
  ///
  /// ## 为什么这里还要做界面收尾
  ///
  /// Kotlin 侧取消后，`run()` 会回一个 `cancelled: true` 的结果
  /// （见 `MainActivity` 的 `CancellationException` 分支）。
  /// 那次 `_runAgent` 的 `await` 会照常返回，**它自己的 finally
  /// 会把 `_busy` 复位** —— 所以这里不需要手动复位。
  ///
  /// [silent] = 不要写「已停止」的助手消息。
  ///
  /// **为什么需要**：「立即发送排队消息」的路径（`_sendQueuedNow`）
  /// 内部也走 `_stopRun` —— 但那里停止只是**发新消息的前奏**，
  /// 紧接着就是新一轮运行。若还写「已停止。你可以继续发消息。」，
  /// 用户看到的是：回答被停 → 冒出一句"已停止" → 又开始生成 ——
  /// 三段混乱（用户原话：「结果上面的消息直接停止，
  /// 然后又是显示正在生成」）。打断式的停止不需要告别语。
  Future<void> _stopRun({bool silent = false}) async {
    final ok = await _bridge.cancelRun();
    if (!mounted) return;
    if (!ok) {
      // 没停到（刚好跑完 / 连点两下）—— 幂等，不报错也不写消息
      return;
    }

    // ★ 2026-10-30 P0：用户停止 = 这次提问作废 —— 气泡与草稿一起清
    //   （后端 cancel 会走 ask_closed(aborted)，这里先清，避免残留气泡）。
    if (_pendingAsk != null && mounted) {
      setState(() => _pendingAsk = null);
    }

    // ★★ 「已停止」**不在这里写**（2026-10-27 图二 bug）★★
    //
    // ## 用户报的现象
    //
    // 暂停之后，「已停止。你可以继续发消息。」出现在**思考/步骤的上方**。
    //
    // ## 根因
    //
    // 旧实现在这里同步 `_messages.add(已停止)` —— 但取消只是给后端
    // 打了个标记，运行还要等当前轮次/工具到边界才真正收尾；它在
    // 收尾前发出的最后一批事件（步骤完成、工具卡片、收尾 Failed）
    // 还在事件流里排队，会**在这条提示之后**才被处理 ⇒ 步骤全落在
    // 提示下面，看起来像「先停止、后思考」。
    //
    // ## 现在的做法
    //
    // · 这里只做两件立刻该做的事：复位 `_busy`（输入框/停止键马上
    //   恢复 —— 2026-10-13 的修复，不许回退）、登记「这一轮欠一条
    //   已停止提示」；
    // · 事件订阅**不取消**、残留步骤**不在这里收尾** —— 让收尾事件
    //   正常到达（`kFailed` 的处理里有 `_settleOrphanSteps`）；
    // · `_runAgent` 拿到 `cancelled` 结果时，若用户还看着这个会话、
    //   且没有更新的运行接棒，才把提示补在**最末尾**（见结果处理处）。
    //
    // 代价是诚实的：工具卡在长命令上时，提示会等它到边界才出现 ——
    // 但那段时间步骤区也确实还在转，界面没有撒谎说「已经停了」。
    // ★ 2026-10-29 修「停止文案不出现」：
    //   以前只从 `_inflightRun` / `_liveOrigin` 取 seq。两者都可能为 null
    //   （运行刚收尾、或 origin 已被清）⇒ `seq == null` ⇒ **提示不登记** ⇒
    //   用户点了停止却永远看不到「用户选择停止」（用户实报的正是这个）。
    //   `_runSeq` 是每次运行的递增计数，最近一次运行就是它 —— 用它兜底。
    final seq = _inflightRun?.runSeq ??
        _liveOrigin?.runSeq ??
        (_runSeq > 0 ? _runSeq : null);
    setState(() {
      // ★ 2026-10-13 修：**必须立刻复位 `_busy`** —— 取消是用户显式
      //   动作，界面必须立刻反映，不等后端收尾。
      _busy = false;
      _inflightRun = null;
      if (!silent && seq != null) _stopNoteRunSeq = seq;
    });
  }

  /// 取某会话的当前标题（找不到返回 null）。
  ///
  /// 用于"只在标题还是默认值时才自动改名" —— 用户手动改过的名字不许被覆盖。
  String? _sessionTitleOf(HWorkspace ws, String sessionId) {
    for (final s in ws.sessions) {
      if (s.id == sessionId) return s.title;
    }
    return null;
  }

  /// 从**第一条用户消息**推导会话标题（2026-10-21）。
  ///
  /// 与 Kotlin 侧 `MainActivity.deriveTitle` **同一口径**（前 24 字、换行压成空格、
  /// 纯附件时用文件名）。之所以在 Dart 侧再写一份：标题改名要在"发消息的瞬间"
  /// 由 UI 触发，而那条路不经过 Kotlin 的自动建会话分支。
  /// ⚠️ 两处口径必须一致 —— 改一处就要改另一处（都带同样的注释指路）。
  String _deriveTitle(String request, List<HAttachment> attachments) {
    final t = request.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isNotEmpty) {
      return t.length <= 24 ? t : '${t.substring(0, 24)}…';
    }
    final f = attachments.isNotEmpty ? attachments.first.name : '';
    return f.isNotEmpty ? '关于 $f' : '新会话';
  }

  /// 取一条回答的时间（没有就返回 null —— 操作行会省略时间）。
  DateTime? _tsOf(String id) => _answerTs[id];

  /// ★ **从这条回答开一个新会话分支**（2026-10-13 用户要求）。
  ///
  /// ## 语义（如实说明，不假装能做到做不到的事）
  ///
  /// 底层会话是**严格 append-only** 的（铁律 1：append-only 命中
  /// 90–99% 可依赖，而**分支只有 25–105%、不可预测** —— ADR-001）。
  /// 所以这里**不是**在原会话上开分支（那会破坏缓存纪律），
  /// 而是：**新建一个会话，并把原会话到这条回答为止的内容复制过去** ——
  /// 新会话从一开始就是一条干净、可缓存的 append-only 流。
  ///
  /// 用户得到的效果一样（"从这里另起一条线"），
  /// 但代价是**上下文要重新预填充一次**（新会话第一轮无缓存命中）。
  /// 这个取舍写在注释里，避免以后有人以为"分支是免费的"。
  Future<void> _branchFrom(HMessage m) async {
    final ws = _activeWorkspace;
    if (ws == null) return;
    final cut = _messages.indexOf(m);
    if (cut < 0) return;

    // 取"从开头到这条回答"的消息（含），作为新会话的初始内容
    final prefix = _messages.sublist(0, cut + 1);
    final title = prefix
        .whereType<HUserMessage>()
        .map((e) => e.text)
        .firstOrNull ?? tr('分支');

    try {
      final newId = await _bridge.seedBranch(
        workspacePath: ws.path,
        // 标题取这条线的第一句用户消息（与自动建会话的规则一致）
        title: title.length > 24 ? '${title.substring(0, 24)}…' : title,
        treeUri: ws.treeUri,
        entries: [
          for (final old in prefix)
            ...[
              // ★★ 工作步骤也要分支（2026-10-15 用户反馈修复）★★
              //
              // ## 修的是什么
              //
              // 用户原话：「分支会话没有把思考过程也分支过去，
              //            仅仅分支了正文结论」
              //
              // 步骤卡片（`HStepStream`）承载了**思考过程 + 工具调用过程**，
              // 它们以 `role:"step"` 存在会话 jsonl 里（含 `think` 字段）。
              // 旧代码只搬 user/assistant 的**正文** —— 分支出去的新会话
              // 里看不到"当时怎么想的、调了什么工具"，信息丢失。
              //
              // ## 为什么放在对应消息**前面**
              //
              // 步骤是"产生这条回答的过程"，时序上必然在回答之前 ——
              // 保持时序，读回来的对话流才与原会话一致。
              if (old is HStepStream && old.reasoning.isNotEmpty || old is HStepStream && old.text.isNotEmpty)
                {
                  'role': 'step',
                  'text': old.text,
                  'think': old.reasoning,
                  'stepId': old.stepId,
                  'title': old.title,
                  if (old.index != null) 'i': old.index.toString(),
                  'stage': old.status ?? StepStage.ok.wire,
                  if (old.durationMs != null) 'ms': old.durationMs.toString(),
                },
              // 步骤本身**不进对话正文**（它们是过程，不是结论）——
              // 但 assistant 的正文要保留
              if (old is! HStepStream)
                {
                  'role': old is HUserMessage ? 'user' : 'assistant',
                  'text': old is HUserMessage
                      ? old.text
                      : (old is HAssistantMessage ? old.text : ''),
                },
            ],
        ],
      );
      if (!mounted || newId == null) return;
      // 刚 seed 出一个新会话 ⇒ 缓存失效，否则侧边栏看不到这个分支
      _invalidateSessionCache();
      await _reload();          // 让新会话出现在列表里
      _switchContext();         // 换上下文（t7 的守卫：结果不会串）
      setState(() {
        _activeSessionId = newId;
        _messages
          ..clear()
          ..addAll(prefix);
        // 时间戳跟着搬过来（新会话里这些回答仍是"当时说的"）
        for (final old in prefix) {
          final t = _answerTs[old.id];
          if (t != null) _answerTs[old.id] = t;
        }
      });
      // 新分支 = 显式换上下文：直接贴底
      _scrollToBottom(force: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '建立分支失败：$e');
    }
  }

  /// **/compact 手动压缩**（2026-10-24）—— 输入框敲 `/compact` 触发。
  ///
  /// ## 为什么拦截在 `_runAgent` 而不是输入框组件
  ///
  /// 输入框只管收集文本；"什么文本是命令"属于会话层语义 —— 与排队/
  /// 忙碌行为（BusySendBehavior）同一层。放这里，`/compact` 也自然继承
  /// 排队语义（忙时按设置排队或中断，与普通消息一致）。
  ///
  /// ## 展示
  ///
  /// 摘要结果以**助手消息**形式插入当前屏幕（不落盘 —— 它不是模型回答，
  /// 落盘会污染重放；真正的持久化是会话尾部的 compact 标记行）。
  Future<void> _doCompact({String? focus}) async {
    final ws = _activeWorkspace;
    final sid = _activeSessionId;
    if (ws == null) {
      setState(() => _error = '请先选择一个工作区');
      return;
    }
    if (sid == null || sid.isEmpty) {
      setState(() {
        _messages.add(HAssistantMessage(
          id: _nextId(),
          text: '当前还没有会话（先发一条消息创建），无需压缩。',
        ));
      });
      _followBottomIfNeeded();
      return;
    }
    setState(() => _busy = true);
    try {
      final note = await _bridge.compactSession(
        workspacePath: ws.path,
        sessionId: sid,
        settings: widget.settings.value,
        focus: focus,
      );
      if (!mounted) return;
      setState(() {
        _messages.add(HAssistantMessage(id: _nextId(), text: note));
      });
      _followBottomIfNeeded();
    } catch (e) {
      if (mounted) setState(() => _error = '压缩失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// ★ **真实运行** —— 调用 Kotlin 侧的 `AgentLoop`。
  ///
  /// **没有会话时 Kotlin 会自动新建** —— 这就是
  /// "在工作区里直接发消息"的行为，与桌面版一致。
  /// `/skill` 的列表来源：内置（backend 契约导出）+ 用户技能（全局目录）。
  ///
  /// 失败一律软处理 —— 列不出技能不该让聊天页报错（这里只是给用户看一眼）。
  // ---- 技能清单 → 斜杠命令（2026-12-01）----
  //
  // 用户要求：「/调用 skill 不是 /skill，而是 /skill名称」。
  // 所以菜单里直接列出每个**启用中**的技能，选中即插入 `/技能名 `；
  // 发送时由 [_dispatchSlashCommand] 识别并调用 [_invokeSkill]。
  List<InputSlashCommand> _skillSlashCommands = const [];

  /// 加载技能清单（页面初始化 / 技能页改动后调用一次即可）。
  Future<void> _loadSkillSlashCommands() async {
    try {
      final snap = await SkillsService().listSkills();
      final out = <InputSlashCommand>[];
      for (final s in [...snap.builtin, ...snap.user]) {
        if (!s.enabled) continue;
        out.add(InputSlashCommand(
          id: s.name,
          label: s.name,
          insert: '/${s.name} ',
          detail: s.description,
        ));
      }
      if (!mounted) return;
      setState(() => _skillSlashCommands = out);
    } catch (_) {
      // 列不出技能不该影响聊天；菜单里少几个命令即可
    }
  }

  /// 按名字找技能（含路径，用于读全文）。
  Future<SkillView?> _findSkill(String name) async {
    try {
      final snap = await SkillsService().listSkills();
      for (final s in [...snap.builtin, ...snap.user]) {
        if (s.name.toLowerCase() == name.toLowerCase()) return s;
      }
    } catch (_) {}
    return null;
  }

  /// **调用一个技能**（`/技能名 <要求>`）：
  /// 读出该技能全文并注入本轮请求 —— 等价于"这一轮强制激活它"。
  Future<bool> _invokeSkill(String name, String rest) async {
    final skill = await _findSkill(name);
    if (skill == null) return false;
    var body = '';
    try {
      if (skill.path.isNotEmpty) {
        final f = File(skill.path);
        if (await f.exists()) body = await f.readAsString();
      }
    } catch (_) {
      // 读不到全文 ⇒ 至少把名字+描述给模型
    }
    if (!mounted) return false;
    final ask = rest.trim().isEmpty
        ? '按这个技能执行（先把它的流程用 write_todos 落成步骤，再逐步做）。'
        : rest.trim();
    final prompt = StringBuffer()
      ..writeln('## 本轮使用技能：${skill.name}')
      ..writeln(skill.description.isNotEmpty ? '（${skill.description}）' : '')
      ..writeln();
    if (body.isNotEmpty) {
      prompt
        ..writeln(body)
        ..writeln();
    }
    prompt
      ..writeln('---')
      ..writeln()
      ..writeln(ask);
    // 气泡只显示用户打的命令；技能全文只进 wire（displayText）。
    await _runAgentInner(prompt.toString(), displayText: '/${skill.name} $ask');
    return true;
  }


  /// 追加一条**命令气泡**（`/compact` 等）。
  ///
  /// 2026-12-01 用户：「压缩会话的用户气泡呢？」—— 旧实现里 `/compact` 被刻意
  /// 排除在会话流外，但 `/goal` `/plan` 都有气泡，只有压缩没有 ⇒ 像没执行。
  /// 现在统一：**命令一律留一条气泡**（渲染层按 `/xxx` 形态显示成命令样式）。
  void _echoCommand(String command) {
    final text = command.trim();
    if (text.isEmpty) return;
    setState(() {
      // 同一条命令不重复插（连点两次 /compact 只留一条）
      final dup = _messages.reversed
          .take(2)
          .whereType<HUserMessage>()
          .any((m) => m.text.trim() == text);
      if (!dup) _messages.add(HUserMessage(id: _nextId(), text: text));
    });
    _followBottomIfNeeded();
  }

  /// **一条消息里可以有多条命令**（2026-11-30 用户反馈：「只有一个 / 会生效，
  /// 第二个至后面的就不生效了」）。
  ///
  /// 按行解析（[parseCommandLines]，纯函数有单测），顺序执行：
  /// · `/plan …` 先收集（参数与剩余正文合并成同一轮请求）；
  /// · 其余命令依次立即执行（内部分派见 [_dispatchSlashCommand]）；
  /// · 不以命令开头的行 = 用户请求，命令处理完后作为一次 run 发出；
  /// · **气泡只显示用户原话/原命令**（`displayText`），内部包装提示词只进 wire。
  Future<void> _runAgent(String request) async {
    final parsed = parseCommandLines(request);
    for (final command in parsed.commands) {
      final handled = await _dispatchSlashCommand(command);
      if (!handled) {
        // 不认识的命令当普通文本处理（用户可能真想发这段）
        await _runAgentInner(
          [command, if (parsed.freeText.isNotEmpty) parsed.freeText].join('\n'),
        );
        return;
      }
    }
    if (parsed.sawPlan) {
      final req = [
        if (parsed.planArg.isNotEmpty) parsed.planArg,
        if (parsed.freeText.isNotEmpty) parsed.freeText,
      ].join('\n');
      // 气泡显示用户原命令，不显示内部包装提示词
      await _runAgentInner(
        _planAsk(req),
        displayText: req.isEmpty ? '/plan' : '/plan $req',
      );
      return;
    }
    // ★ 2026-12-04（用户报「没有文字就发不出去」）：只发附件（图片/文件）
    //   也必须能开跑。旧实现看 `freeText` 为空就 return —— 输入条那边
    //   允许「只有附件」，到了这里却被吞掉，用户看到的就是"点了发送没反应"。
    //   模型的用户内容由 `composeModelRequest` 用附件块拼出来，空文本合法。
    if (parsed.freeText.isEmpty && _attachments.isEmpty) return;
    if (_customModeActive && parsed.freeText.isNotEmpty) {
      final directive = CustomModeStore.instance.buildCustomModePromptContext(
        editingFeatureId: _customModeEditingFeatureId,
      );
      await _runAgentInner(
        '$directive\n\n用户定制需求：${parsed.freeText}',
        displayText: parsed.freeText,
      );
      return;
    }
    await _runAgentInner(parsed.freeText);
  }


  /// 执行**一条**命令；返回 false = 不认识（调用方当普通文本处理）。
  /// `/plan` 的请求包装（计划先行）。
  String _planAsk(String body) {
    final rest = body.trim();
    return rest.isEmpty
        ? '请先给出完成这件事的计划（用 write_todos 记录），再开始执行。'
        : '请先给出完成这件事的计划（用 write_todos 记录），再开始执行。要求：$rest';
  }

  // ---- 目标模式命令（2026-12-01，用户七问对应的操作面）----
  //
  // `/goal <目标>`      新建目标（active，重置步骤与轮次）并**立即开跑**
  // `/goal`             显示当前状态（状态/轮次/判据/步骤/卡点）
  // `/goal status`      同上
  // `/goal pause`       暂停（不再注入、不再自动续轮）
  // `/goal resume`      恢复（active，沿用既有轮次）并立即跑一轮
  // `/goal edit <新>`   修改目标（保留轮次上限，重置步骤/轮次/证据）
  // `/goal clear`       删除目标（含持久化）
  /// 解析并执行 `/goal` 目标管理命令，支持新建、暂停、恢复、修改和清除。
  Future<void> _handleGoalCommand(String arg) async {
    final a = arg.trim();
    final lower = a.toLowerCase();
    final cur = _goal;

    void echo(String command, String status) {
      setState(() {
        _messages.add(HUserMessage(id: _nextId(), text: command));
        _messages.add(HAssistantMessage(
          id: _nextId(),
          bare: true,
          text: status,
        ));
      });
      _followBottomIfNeeded();
    }

    if (a.isEmpty || lower == 'status') {
      setState(() {
        _messages.add(HAssistantMessage(
          id: _nextId(),
          text: cur == null ? '目标：无。用法 /goal <一句话目标>' : _goalSummary(cur),
        ));
      });
      _followBottomIfNeeded();
      return;
    }
    if (lower == 'clear' || lower == 'delete' || lower == 'remove') {
      _setGoal(null);
      echo('/goal $a', '目标已删除');
      return;
    }
    if (lower == 'pause') {
      if (cur == null) {
        echo('/goal pause', '还没有目标（先 /goal <目标>）');
        return;
      }
      _setGoal(cur.copyWith(status: GoalStatus.paused));
      echo('/goal pause', '目标已暂停（不再自动续跑；/goal resume 恢复）');
      return;
    }
    if (lower == 'resume') {
      if (cur == null) {
        echo('/goal resume', '还没有目标（先 /goal <目标>）');
        return;
      }
      _setGoal(cur.copyWith(status: GoalStatus.active, blockedReason: ''));
      echo('/goal resume', '目标已恢复（第 ${cur.roundsUsed + 1} 轮）');
      unawaited(_runAgentInner('继续执行目标。', showUserBubble: false));
      return;
    }
    if (lower.startsWith('edit ')) {
      final next = a.substring('edit '.length).trim();
      if (next.isEmpty) {
        echo('/goal edit', '用法：/goal edit <新目标>');
        return;
      }
      if (cur == null) {
        _setGoal(SessionGoal(objective: next));
      } else {
        _setGoal(cur.withObjective(next));
      }
      echo('/goal edit $next', '目标已改为：$next（步骤与轮次已重置）');
      return;
    }
    // 其余情况一律按「新目标」处理（用户最常用的写法）
    _setGoal(SessionGoal(objective: a));
    echo('/goal $a',
        '目标进行中：$a（第 1 轮，最多 ${SessionGoal.defaultMaxRounds} 轮自动续跑）');
    // ★ 2026-12-01（用户实测「就只有一个目标，也不会自己干活」）：
    //   设目标**立即开跑一轮** —— 目标模式的核心是自主激活。
    unawaited(_runAgentInner('开始执行目标。', showUserBubble: false));
  }

  /// 目标状态摘要（`/goal` 无参时的输出）。
  String _goalSummary(SessionGoal g) {
    final b = StringBuffer()
      ..writeln('目标：${g.objective}')
      ..writeln('状态：${_goalStatusLabel(g.status)}'
          '（轮次 ${g.roundsUsed}/${g.maxRounds}）');
    if (g.criteria.isNotEmpty) {
      b.writeln('完成判据：');
      for (final c in g.criteria) {
        b.writeln('- $c');
      }
    }
    if (g.hasSteps) {
      // ★ 2026-12-04（用户要求「几项进行中 / 几项待处理 / 几项已完成」）：
      //   计数与目标条、操作面板**同一个口径**（[goalStepProgressLabel]）。
      final progress = goalStepProgressLabel(g);
      if (progress.isNotEmpty) b.writeln(progress);
      final active = g.activeStepIndex;
      b.writeln('步骤：');
      for (var i = 0; i < g.steps.length; i++) {
        final s = g.steps[i];
        final mark = s.done ? '[x]' : (i == active ? '[→]' : '[ ]');
        b.writeln('- $mark ${s.text}');
      }
    }
    if (g.blockedReason.isNotEmpty) b.writeln('卡点：${g.blockedReason}');
    if (g.lastEvidence.isNotEmpty) b.writeln('最近证据：${g.lastEvidence}');
    return b.toString().trimRight();
  }

  /// 将目标状态枚举映射为中文显示文案。
  String _goalStatusLabel(GoalStatus s) => switch (s) {
        GoalStatus.active => '进行中',
        GoalStatus.paused => '已暂停',
        GoalStatus.done => '已完成',
        GoalStatus.cancelled => '已取消',
      };

  /// **目标状态推进 + 自动续轮**（2026-12-01）。
  ///
  /// 一轮跑完后调用：解析 `GOAL_STATUS` → 状态机 → 落盘并告知用户 →
  /// 仍需继续且模型明确 CONTINUE 且有预算 ⇒ 自动开下一轮。
  Future<void> _evaluateGoal(String text) async {
    final g = _goal;
    if (g == null || !g.isActive) return; // 暂停/完成态不再推进
    final directive = parseGoalDirective(text);
    final next = applyGoalDirective(g, directive);
    if (!mounted) return;
    _setGoal(next);

    if (next.isDone) {
      setState(() {
        _messages.add(HAssistantMessage(
          id: _nextId(),
          bare: true,
          text: next.lastEvidence.isEmpty
              ? '目标已完成'
              : '目标已完成：${next.lastEvidence}',
        ));
      });
      _followBottomIfNeeded();
      // ★ 2026-12-01：完成态**保留 4 秒**再让状态条退场 ——
      //   用户先抱怨"完成了不消失"，随后又抱怨"完成了气泡没了"，
      //   折中是"看得到已完成，但不常驻"。
      _goalDoneHidden = false;
      Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _goalDoneHidden = true);
      });
      return;
    }
    if (!next.isActive) {
      setState(() {
        _messages.add(HAssistantMessage(
          id: _nextId(),
          bare: true,
          text: next.blockedReason.isEmpty
              ? '目标已暂停'
              : '目标已暂停：${next.blockedReason}',
        ));
      });
      _followBottomIfNeeded();
      return;
    }

    // 仍 active：有预算就自动续轮（目标模式「自主激活」的落点）。
    // ⚠️ 只有模型**明确**给 CONTINUE 才续 —— 没给 GOAL_STATUS 时不续，
    //   否则一轮没遵守契约就会白白连跑 8 轮（烧 token 还没产出）。
    if (directive == null || directive.status != GoalStatus.active) return;
    if (!next.canAutoContinue) return;
    final round = next.roundsUsed + 1;
    setState(() {
      _messages.add(HAssistantMessage(
        id: _nextId(),
        bare: true,
        text: '目标继续（第 $round/${next.maxRounds} 轮）',
      ));
    });
    _followBottomIfNeeded();
    Future<void>.delayed(const Duration(milliseconds: 800), () {
      if (!mounted) return;
      final cur = _goal;
      if (cur == null || !cur.isActive || !cur.canAutoContinue) return;
      unawaited(_runAgentInner('继续执行目标（自动续轮）。', showUserBubble: false));
    });
  }

  /// 目标操作面板（点目标条打开）：暂停/恢复、修改、删除。
  Future<void> _openGoalActions() async {
    final g = _goal;
    if (g == null) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      enableDrag: false,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => BwSheetShell(
        onDismissRequest: () => Navigator.of(ctx).pop(),
        child: Padding(
          padding:
              const EdgeInsets.fromLTRB(HSpace.lg, HSpace.sm, HSpace.lg, HSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                g.objective,
                key: const Key('goal-actions-title'),
                style: TextStyle(
                    fontSize: kTitleSize,
                    fontWeight: FontWeight.w600,
                    color: Hue.of(ctx).text),
              ),
              const SizedBox(height: HSpace.sm),
              // ★ 2026-12-04（用户要求）：目标分步后，这里直接给出
              //   「进行中 X · 待处理 Y · 已完成 Z」和每一步的状态；
              //   与目标条同一口径（goalStepProgressLabel / activeStepIndex）。
              if (g.hasSteps) ...[
                Text(
                  goalStepProgressLabel(g),
                  key: const Key('goal-actions-counts'),
                  style: TextStyle(fontSize: kBodySize, color: Hue.of(ctx).textDim),
                ),
                const SizedBox(height: HSpace.sm),
                for (var i = 0; i < g.steps.length; i++)
                  _goalStepRow(ctx, g, i),
                const SizedBox(height: HSpace.xs),
              ],
              if (g.isActive)
                _goalAction(ctx, 'goal-action-pause', tr('暂停目标'),
                    () => Navigator.of(ctx).pop('pause'))
              else
                _goalAction(ctx, 'goal-action-resume', tr('恢复目标'),
                    () => Navigator.of(ctx).pop('resume')),
              _goalAction(ctx, 'goal-action-edit', tr('修改目标'),
                  () => Navigator.of(ctx).pop('edit')),
              _goalAction(ctx, 'goal-action-delete', tr('删除目标'),
                  () => Navigator.of(ctx).pop('delete'), danger: true),
            ],
          ),
        ),
      ),
    );
    if (!mounted || picked == null) return;
    final cur = _goal;
    if (cur == null) return;
    switch (picked) {
      case 'pause':
        _setGoal(cur.copyWith(status: GoalStatus.paused));
      case 'resume':
        _setGoal(cur.copyWith(status: GoalStatus.active, blockedReason: ''));
        unawaited(_runAgentInner('继续执行目标。', showUserBubble: false));
      case 'edit':
        await _editGoalInline(cur);
      case 'delete':
        _setGoal(null);
    }
  }

  /// **目标里的一步**（2026-12-04）：✓ 已完成 / ◐ 进行中 / ○ 待处理。
  ///
  /// 状态是**派生**的：`GoalStep` 只存 done，wire 上模型只回报完成与否；
  /// 「进行中」= active 状态下第一个未完成的步骤（见 `SessionGoal.activeStepIndex`）。
  Widget _goalStepRow(BuildContext ctx, SessionGoal g, int i) {
    final h = Hue.of(ctx);
    final step = g.steps[i];
    final active = i == g.activeStepIndex;
    final (icon, color, label) = step.done
        ? (AppIcons.check, HColors.successOn(h.dark), '已完成')
        : (active
            ? CupertinoIcons.smallcircle_circle
            : CupertinoIcons.circle, active ? h.accent : h.textFaint,
            active ? '进行中' : '待处理');
    return Padding(
      key: Key('goal-step-$i'),
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: HSpace.sm),
          Expanded(
            child: Text(step.text,
                style: TextStyle(fontSize: kBodySize, color: h.text)),
          ),
          const SizedBox(width: HSpace.sm),
          Text(label, style: TextStyle(fontSize: kBodySize, color: color)),
        ],
      ),
    );
  }

  /// 一个操作行（边框动作卡，与全 App 的抽屉行一致）。
  Widget _goalAction(
    BuildContext ctx,
    String key,
    String label,
    VoidCallback onTap, {
    bool danger = false,
  }) {
    final h = Hue.of(ctx);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: IosTap(
        onTap: onTap,
        child: Container(
          key: Key(key),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
              horizontal: HSpace.md, vertical: HSpace.md),
          decoration: BoxDecoration(
            border: Border.all(color: h.border),
            borderRadius: BorderRadius.circular(HRadius.md),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: kBodySize,
              color: danger ? HColors.errorOn(h.dark) : h.text,
            ),
          ),
        ),
      ),
    );
  }

  /// 修改目标：弹输入框（复用 HTextField 的统一样式）。
  Future<void> _editGoalInline(SessionGoal cur) async {
    final ctrl = TextEditingController(text: cur.objective);
    final next = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      enableDrag: false,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: BwSheetShell(
          onDismissRequest: () => Navigator.of(ctx).pop(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                HSpace.lg, HSpace.sm, HSpace.lg, HSpace.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HTextField(
                  key: const Key('goal-edit-field'),
                  controller: ctrl,
                  label: tr('目标'),
                  hint: tr('一句话说清要达成什么'),
                  autofocus: true,
                  maxLines: 3,
                ),
                const SizedBox(height: HSpace.md),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    CupertinoButton(
                      key: const Key('goal-edit-cancel'),
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(tr('取消'), style: TextStyle(fontSize: kBodySize)),
                    ),
                    CupertinoButton(
                      key: const Key('goal-edit-save'),
                      onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
                      child: Text(
                        tr('保存'),
                        style: TextStyle(
                            fontSize: kBodySize, color: Hue.of(ctx).accent),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    ctrl.dispose();
    if (!mounted || next == null || next.isEmpty) return;
    _setGoal(cur.withObjective(next));
  }


  /// 分派执行单条斜杠命令，未识别时返回 false 交由普通消息流程处理。
  Future<bool> _dispatchSlashCommand(String request) async {
    // ★ /compact 手动压缩（2026-10-24，C2 的 P2 欠账）：拦截在**落用户气泡
    //   之前** —— /compact 是命令不是对话内容，不该出现在会话流里。
    // ★ 2026-11-06 命令层扩展（用户要求）：
    //   /compact            —— 按阈值语义做一次摘要压缩
    //   /compact focus on X —— 指定重点（focus 存在时强制走模型摘要）
    //   /autocompact 0.9    —— 设置自动压缩阈值（0.05~0.95，存 prefs）
    final cmd = request.trim();
    final lowerCmd = cmd.toLowerCase();
    if (lowerCmd == '/compact') {
      // ★ 2026-12-01（用户：「压缩会话的用户气泡呢？」）：
      //   旧实现在注释里规定「/compact 是命令，不该出现在会话流」——
      //   但 `/goal` `/plan` 都已经有命令气泡了，只有压缩没有 ⇒ 看起来像没执行。
      //   现在统一：命令一律留一条**命令气泡**（`/compact` 蓝色等宽样式）。
      _echoCommand('/compact');
      await _doCompact();
      return true;
    }
    if (lowerCmd.startsWith('/compact focus on ')) {
      final focus = cmd.substring('/compact focus on '.length).trim();
      _echoCommand('/compact focus on $focus');
      await _doCompact(focus: focus.isEmpty ? null : focus);
      return true;
    }
    // ★ 2026-11-27（用户要求：输入框输入 `/` 可以调用工具：计划 / 目标 / 压缩 / skill）
    //
    // `/goal`：设定本次任务目标；没有目标时给用法。目标存页面字段，
    //   之后每轮请求前置一句「本次任务目标：…」（只影响本会话）。
    // `/skill`：列出可用技能（内置 + 用户），不调用模型。
    // `/plan`：由 [_runAgent] 统一处理（要与剩余正文合并成同一轮请求）。
    if (lowerCmd == '/goal' || lowerCmd.startsWith('/goal ')) {
      await _handleGoalCommand(cmd.substring('/goal'.length).trim());
      return true;
    }
    if (lowerCmd.startsWith('/autocompact')) {
      final arg = cmd.substring('/autocompact'.length).trim();
      // 同 /compact：命令一律留气泡（不再静默执行）
      _echoCommand(cmd);
      final v = double.tryParse(arg);
      final cur = AgentBridge.autoCompactOverride;
      if (v == null || v <= 0.05 || v >= 0.95) {
        setState(() {
          _messages.add(HAssistantMessage(
            id: _nextId(),
            text: '用法：/autocompact 0.9（0.05~0.95 之间的小数）。'
                '${cur == null ? '' : '当前生效值：$cur'}',
          ));
        });
        _followBottomIfNeeded();
        return true;
      }
      final ok = await AgentBridge.writeAutoCompactThreshold(v);
      await AgentBridge.refreshAutoCompactOverride();
      if (!mounted) return true;
      setState(() {
        _messages.add(HAssistantMessage(
          id: _nextId(),
          text: ok
              ? '✅ 自动压缩阈值已设为 $v（占用超过窗口 '
                  '${(v * 100).round()}% 时触发一次压缩）。'
              : tr('❌ 阈值没写进去（存储失败），仍是原值。'),
        ));
      });
      _followBottomIfNeeded();
      return true;
    }
    // ★ 2026-12-01（用户要求）：`/技能名` 直接调用技能（不是 /skill 列表）。
    //   放在最后：内置命令优先，其次才是技能名。
    if (cmd.startsWith('/')) {
      final name = cmd.substring(1).split(RegExp(r'\s+')).first;
      final rest = cmd.substring(1 + name.length).trim();
      if (name.isNotEmpty && await _invokeSkill(name, rest)) return true;
    }
    // 不是 `/` 命令 ⇒ 走真正的运行（下面全部逻辑）
    // 不认识 ⇒ 调用方当普通文本处理
    return false;
  }

  /// 真正的 agent 运行主体（`/` 命令在这之前已经拦掉）。
  // ---- 目标模式：持久化（2026-12-01 状态机版）----
  static const GoalStore _goalStore = GoalStore();

  /// 载入当前会话的目标（切会话 / 重开 App 都恢复）。
  Future<void> _loadSessionGoal() async {
    final sid = _activeSessionId;
    if (sid == null || sid.isEmpty) {
      if (mounted) setState(() => _goal = null);
      return;
    }
    final g = await _goalStore.load(sid);
    if (!mounted || _activeSessionId != sid) return;
    // ★ 2026-12-01：启动/切会话时，**已完成**的目标不再显示状态条
    //   （只有"刚完成的那 4 秒"显示；重开 App 不该再挂一条已完成）。
    _goalDoneHidden = g?.isDone ?? false;
    setState(() => _goal = g);
  }

  /// 保存当前会话的目标（null = 删除）。
  Future<void> _persistGoal(SessionGoal? goal) async {
    final sid = _activeSessionId;
    if (sid == null || sid.isEmpty) return;
    await _goalStore.save(sid, goal);
  }

  /// 目标变化统一入口：更新内存 + 落盘（避免两处不一致）。
  void _setGoal(SessionGoal? goal) {
    // 新目标 / 编辑 / 恢复时重新显示状态条
    _goalDoneHidden = false;
    setState(() => _goal = goal);
    unawaited(_persistGoal(goal));
  }
  /// 真正的 agent 运行主体（`/` 命令在这之前已经拦掉）。
  ///
  /// **目标模式**（2026-12-01）：`_goal.isActive` 时把目标上下文（判据/步骤/
  /// 轮次 + 输出契约）注入到发给模型的那份请求里；用户气泡仍只显示原话。
  Future<void> _runAgentInner(String rawRequest, {
    String? displayText,
    bool showUserBubble = true,
  }) async {
    // ★ 2026-11-27 / 2026-12-01：目标是**状态机**，不是一句话前缀。
    //   注入内容由 [buildGoalPrompt] 生成（判据 + 步骤 + 轮次 + 输出契约）；
    //   完成判定在 run 结束后由 [parseGoalDirective] + [applyGoalDirective] 做。
    final activeGoal = _goal;
    final modelRequest = (activeGoal != null && activeGoal.isActive)
        ? '${buildGoalPrompt(activeGoal)}\n\n---\n\n$rawRequest'
        : rawRequest;
    // ★ 2026-12-02（用户报「退出前台就中断」）：后台保护与电池白名单
    //   都到位才可能真正跑完后台任务。这里**每个 App 会话只提醒一次**：
    //   未忽略电池优化时明确说一句，并指向设置入口（真机日志已证明
    //   前台服务本身启动成功，剩下的就是系统省电策略）。
    unawaited(_warnBatteryOnceIfNeeded());
    // ★ V0.4（#1）：新一轮开始 ⇒ 上一轮的中断卡作废（别让旧"被中断"常驻）
    if (_runStop != null) setState(() => _runStop = null);
    _lastFailureMessage = null;
    // ★ 2026-10-30 P0：新一轮开始前撤掉上一轮**已完成**的计划 ——
    //   否则旧计划的完成态会盖住新任务（灵动岛常驻的另一种表现）。
    _clearCompletedPlanOnNewRun();
    setState(() {
      // ★ 附件结构化挂在消息上（2026-10-29）：不再把文件名
      //   拍扁成「📎 名字」拼进文本 —— 气泡按附件渲染
      //   （图片成图、点开看大图），落盘也存结构化字段。
      // ★ 2026-12-01：**内部驱动**（goal 自动开工 / 自动续轮）不生成用户气泡 ——
      //   否则会话流里会出现用户根本没打的「开始执行目标。」，像是自己发的。
      if (showUserBubble) {
        _messages.add(HUserMessage(
          id: _nextId(),
          // 气泡只记用户原话 / 命令（目标、技能全文只进 wire）
          text: displayText ?? rawRequest,
          attachments: List<HAttachment>.of(_attachments),
        ));
      }

      _error = null;
      // ★ 用户刚按下发送 = 明确想看最新内容：恢复跟随（2026-10-23）。
      //   用户可能是先上滑翻记录、再直接在输入框里发的 —— 发送本身就是
      //   「回到最新」的意图，不能因为旧列表处于"不跟随"就不滚。
      _stickToBottom = true;
      _hasNewContent = false;
    });
    // 用户刚按下发送 = 显式动作：强制贴底（即使列表还带着惯性）
    _scrollToBottom(force: true);

    final ws = _activeWorkspace;
    if (ws == null) {
      setState(() {
        _error = '请先选择一个工作区';
        _messages.add(HAssistantMessage(
          id: _nextId(),
          text: '还没有工作区。\n\n'
              '工作区就是你让智能体操作的那个项目文件夹。'
              '点左上角菜单 → ⊕ 选择工作区。',
        ));
      });
      _followBottomIfNeeded();
      return;
    }

    setState(() {
      _busy = true;
      // 新一轮开始 ⇒ 它用的是刚选定的档位，旧的"下次生效"提示必须清掉
      _runTierNotice = false;
    });

    // ★ 记录这次运行的**归属**：哪个会话、哪个工作区、第几次运行。
    //   await 返回后据此判断"用户是不是正看着它"。
    final origin = _RunOrigin(
      runSeq: ++_runSeq,
      ctxGen: _ctxGen,
      sessionId: _activeSessionId,
      workspaceId: ws.id,
    );

    // ★ 开始订阅实时事件 —— 之后每轮的 TurnStarted / ToolStarted /
    //   ToolFinished / Blocked 都会**当场**反映到界面上，
    //   不用等下面这个 await 返回。
    //
    //   归属必须在**订阅之前**设好：否则订阅刚建立、
    //   第一个事件就到达时 `_liveOrigin` 还是 null，
    //   会被 [_hasLiveOrigin] 当成迟到事件**误丢**。
    _startLive(origin);

    final snapshot = List<HAttachment>.of(_attachments);

    // ★ 2026-12-10：在 AI 执行前为工作区拍摄轻量内容寻址快照（用于长按气泡「撤销到此消息」回滚代码）
    if (showUserBubble && _activeSessionId != null && _activeSessionId!.isNotEmpty) {
      final turnIdx =
          (_messages.whereType<HUserMessage>().length - 1).clamp(0, 1000000);
      await _checkpoints.captureBeforeTurn(
        workspacePath: ws.path,
        sessionId: _activeSessionId!,
        turnIndex: turnIdx,
        userText: displayText ?? rawRequest,
      );
    }

    // ★★ 用第一句话当会话标题（2026-10-21 用户报的 bug）★★
    //
    // ## 现象
    //
    // 侧边栏里**每一条都是「新会话」**。用户原话：
    // 「怎么全是新会话，不是该会话的第一句话作为默认标题？」
    //
    // ## 根因
    //
    // Kotlin 侧**有** `deriveTitle(request, attachments)`（取前 24 字），
    // 但它只在 `handleRunAgent` 的"**没有 sessionId ⇒ 自动建会话**"那条路上生效。
    // 而 UI 走的是另一条路：`_newSession()` 先 `createSession(path, '新会话')` 建好会话，
    // 再带着 sessionId 发消息 ⇒ **`deriveTitle` 永远不会被调用**，
    // 标题就一直是硬编码的「新会话」。
    //
    // ## 修法
    //
    // 在"发第一条消息"这个时机改标题：
    // · 只在标题**仍是默认值**时改 —— 用户手动改过的名字不许被覆盖
    // · 不 await：改标题失败不该阻塞发送（最差就是标题不变）
    final sid0 = _activeSessionId;
    if (sid0 != null) {
      final cur = _sessionTitleOf(ws, sid0);
      if (cur == null || cur.isEmpty || cur == '新会话') {
        final newTitle = _deriveTitle(rawRequest, snapshot);
        if (newTitle.isNotEmpty && newTitle != '新会话') {
          unawaited(_bridge
              .renameSession(ws.id, sid0, newTitle, treeUri: ws.treeUri)
              .then((_) {
            if (mounted) {
              // 标题在后台改了 ⇒ 侧边栏缓存必须作废（否则名字仍是「新会话」）
              _invalidateSessionCache();
              unawaited(_reload(silent: true));
            }
          }).catchError((_) {}));
        }
      }
    }
    // ★★ 附件在**发出的那一刻**就清空（2026-10-13 修用户报的 bug）★★
    //
    // 用户原话：「文件发送出去了，输入框上还有文件在输入框上，图片也是，
    // 任务完成了，这个文件不见了」——
    //
    // 旧行为：`_attachments.clear()` 在 `await` 返回后、且**只在
    // `stillHere`（用户仍看着这个会话）时**才执行。于是：
    //   · 运行期间附件 chip 一直挂在输入框上（用户以为没发出去）
    //   · 中途切走会话 → 永远不清 → 回来看到残留
    //   · 运行失败 → 也走不到 clear（异常分支）
    //
    // 正确语义：附件**已经随这次请求提交了**，就该立刻从输入区消失 ——
    // 与"运行成功与否"无关。快照 `snapshot` 已抓住内容，界面可以放手。
    setState(_attachments.clear);

    // ★ 2026-10-23：运行可能**当场新建会话 / 改标题**（后端在 run 开始时
    //   就建会话）。先作废列表缓存：用户运行中拉开抽屉也应看到新会话，
    //   而不是上一份缓存。
    _invalidateSessionCache();

    try {
    // ignore: avoid_print
      final runStartAt = DateTime.now();
      final wireRequest = widget.settings.value.privacyRedactEnabled
          ? _privacyRedactor.redact(modelRequest)
          : modelRequest;
      final result = await _bridge.run(
        workspacePath: ws.path,
        // ★ wire 文本 = 用户原话 + `/goal` 目标前缀（气泡里不含这段）；#13 开启时自动脱敏
        request: wireRequest,
        settings: widget.settings.value,
        sessionId: _activeSessionId,
        treeUri: ws.treeUri,
        attachments: snapshot,
      );
      final runWallMs = DateTime.now().difference(runStartAt).inMilliseconds;
      final activeP = widget.settings.value.effectiveProvider;
      if (activeP != null) {
        final modelWall = result.turns.fold<int>(0, (a, t) => a + t.wallMs);
        LastRequestTraceStore.record(
          SanitizedRequestTrace(
            model: activeP.model.isEmpty ? activeP.name : activeP.model,
            protocol: activeP.protocol.label,
            endpoint: sanitizeEndpointUrl(activeP.baseUrl),
            ttftMs: result.turns.isNotEmpty ? result.turns.first.wallMs : null,
            wallMs: modelWall > 0 ? modelWall : runWallMs,
            promptTokens: result.totalPromptTokens,
            outputTokens: result.totalOutputTokens,
            timestamp: DateTime.now(),
          ),
        );
      }
      if (!mounted) return;

      // ignore: avoid_print
      // ★★ 结果该不该渲染（2026-10-11 修复 t11 的 B1-a）★★
      //
      // 判"**用户是不是正看着这次运行所属的会话**"，而不是
      // "上下文代号有没有变过"。后者会把 A→B→A 判成"切走"，
      // 于是用户切回 A 时结果被永久丢弃 —— 那就是「原会话不工作」。
      //
      // ⚠️ 刻意**不**在这里 `return`：下面 finally 还要复位 `_busy`
      //    与清理订阅。提前 return 会让以后的人很容易改错。
      final stillHere = _isViewingRun(origin);
      // ★ 被用户取消的那一轮：结果字段全是空的，**不能当正常回答渲染**
      //   （否则会往列表里塞一个空 turns + 空 finalText 的"回答"）。
      final wasCancelled = result.cancelled;
      // ignore: avoid_print


      if (wasCancelled) {
        // ★★ 「已停止」在这里补到最末尾（2026-10-27 图二修复，见 _stopRun）★★
        //
        // 到这一步，收尾事件已经先行到达并处理完（事件流在 run 返回前
        // 关闭）⇒ 此刻追加必在全部步骤之后，顺序天然正确。
        //
        // 三个条件缺一不可：
        // · 登记过（`_stopNoteRunSeq` 对得上）—— silent 停止不写；
        // · 用户还看着这个会话（stillHere）—— 切走了就不往别人列表里写，
        //   回来时从磁盘重放（磁盘上本来就没有这条提示，与旧行为一致）；
        // · 没有更新的运行接棒（`_runSeq` 没变）—— 中断发送已起新一轮时，
        //   再补一句「已停止」只会插进新对话中间。
        final wantNote = _stopNoteRunSeq == origin.runSeq;
        if (wantNote) _stopNoteRunSeq = null;
        if (stillHere && wantNote && _runSeq == origin.runSeq) {
          // 兜底收尾：正常情况下 kFailed 事件已做过；事件没到时这里补，
          // 幂等 —— 不许留永远转圈的步骤或「正在生成…」占位。
          _settleOrphanSteps(true);
          setState(() {
            final pid = _progressId;
            if (pid != null) {
              _messages.removeWhere((m) => m.id == pid);
              _progressId = null;
            }
            _messages.removeWhere((m) => m is HProgress);
            // ★ 半截回复要有操作行（2026-10-29 用户报：主动停止后
            //   「这个后面没有复制、点赞、点踩等这一行工具按钮」）。
            //   被停掉的正文还躺在最后一个步骤的正文轨里 —— 把它
            //   **搬**成一条正式助手消息（带操作行），步骤只留
            //   思考/工具痕迹；正文与思考都空的步骤直接撤掉，
            //   不留空壳。搬完再补「已停止」提示（bare：系统
            //   提示不带操作行）。
            var partial = '';
            for (var i = _messages.length - 1; i >= 0; i--) {
              final m = _messages[i];
              if (m is HStepStream && m.text.trim().isNotEmpty) {
                partial = m.text.trim();
                if (m.reasoning.trim().isEmpty) {
                  _messages.removeAt(i);
                } else {
                  _messages[i] = m.copyWith(text: '');
                }
                break;
              }
            }
            if (partial.isNotEmpty) {
              final id = _nextId();
              _messages.add(HAssistantMessage(id: id, text: partial));
              _answerTs[id] = DateTime.now();
            }
            _messages.add(HAssistantMessage(
              id: _nextId(),
              // ★ 2026-10-29 用户要求：明确写出**是用户选择停止**的 ——
              //   只写「已停止」会让人以为是运行自己挂了（故障感）。
              text: '用户选择停止。你可以继续发消息。',
              bare: true,
            ));
          });
          // 「已停止」是**新消息**：跟随时才滚过去（不跟随时别打断阅读）
          _followBottomIfNeeded();
        }
      }
      if (stillHere && !wasCancelled) {
        // ★ 2026-12-03：后台 Engine 跑完时 `result.total*` 恒 0（它只回结论，
        //   不回 token 明细）⇒ 这一轮先按"未上报"画。真正的合计已经落在
        //   会话 JSONL 的 assistant 行里（同一次收尾），所以下面读回来补上。
        String? answerIdNeedingHydration;
        setState(() {
          // ---- 兜底补齐 ----
          //
          // 这里**只补事件流没画出来的东西**：
          //   · 已经由 ToolStarted/ToolFinished 实时画过的卡片 → 跳过
          //     （否则同一张卡片出现两次）
          //   · 事件流断了/没起来 → 这里照旧全部补齐，结果不丢
          for (final t in result.turns) {
            if (t.tool == null) continue;

            // ★★ 被拦截的轮次**画成 HBlocked，不画工具卡片**（修复 H-1）★★
            //
            // 被拦截 = 请求了工具但**从未执行**。它必然不在 `_liveToolIds`
            // 里（因为没有 `ToolStarted` 事件），所以**每次拦截都走这条路**。
            //
            // 修复前：这里无条件插一张 `HToolCall`，且 `t.isFailure` 对
            // "重复调用已拦截"这类 verdict 返回 false → **绿色成功卡**。
            // 结果是用户同时看到「已拦截，未执行」**和**一张绿卡 ——
            // 后者是**假信息**：他会以为文件真的被改了。
            //
            // 另外：如果 `Blocked` 事件已经把它画成 `HBlocked` 了，
            // 这里再画一张就是重复。所以先按 `[轮次:工具:参数]` 查一下
            // 是否已有同轮的拦截卡片 —— **只在本次运行内查**
            // （见 [_drawnBlockedKeys] 关于 N-1 的说明）。
            if (t.toolBlocked) {
              final key = _toolKey(t.index, t.tool!, t.args);
              if (!_drawnBlockedKeys.contains(key)) {
                _drawnBlockedKeys.add(key);
                _messages.add(HBlocked(
                  id: _nextId(),
                  reason: t.verdict,
                  tool: t.tool,
                  args: t.args,
                  index: t.index,
                ));
              }
              continue;
            }

            final key = _toolKey(t.index, t.tool!, t.args);
            final liveId = _liveToolIds[key];
            if (liveId != null) {
              // 实时画过 —— 但如果事件流中途断了，状态可能停在 running，
              // 这里用最终结果**纠正**它（幂等）
              final i = _messages.indexWhere((m) => m.id == liveId);
              if (i >= 0 && _messages[i] is HToolCall) {
                final cur = _messages[i] as HToolCall;
                if (cur.status == ToolStatus.running) {
                  _messages[i] = cur.copyWith(
                    result: t.result,
                    // ★ 只认结构化三态 —— 不再用 `isFailure` 猜
                    status: t.toolSucceeded
                        ? ToolStatus.success
                        : ToolStatus.failure,
                  );
                }
              }
              continue;
            }
            _messages.add(HToolCall(
              id: _nextId(),
              tool: t.tool!,
              args: t.args ?? const {},
              result: t.result,
              // ★ 同上：结构化的 toolSucceeded 是唯一权威
              status: t.toolSucceeded ? ToolStatus.success : ToolStatus.failure,
            ));
          }
          if (result.finalText.isNotEmpty) {
            final id = _nextId();
            // ★ 变更报告**挂在助手消息上**（2026-10-22 用户指正：
            //   要在总结下面、复制按钮上面 —— 不是独立一条消息）
            final changes = (result.changeFiles ?? const <Map<String, dynamic>>[])
                .map(HChangeFile.fromMap)
                .whereType<HChangeFile>()
                .toList();
            final restoredFinal = widget.settings.value.privacyRedactEnabled
                ? _privacyRedactor.restore(result.finalText)
                : result.finalText;
            _messages.add(HAssistantMessage(
              id: id,
              // 目标模式的 GOAL_* 行是给状态机读的，不进气泡
              text: stripGoalDirective(restoredFinal),
              changes: changes.isEmpty ? null : changes,
            ));
            // ★ 2026-12-01：run 结束 ⇒ 用 GOAL_STATUS 推进目标状态机
            unawaited(_evaluateGoal(result.finalText));
            // ★ 2026-12-01：run 结束 ⇒ 用 GOAL_STATUS 推进目标状态机
            //   （finalText 为空也要推进：否则目标会停在原地不续轮）
            unawaited(_evaluateGoal(result.finalText));
            // 记这条回答的时间（操作行右侧显示，2026-10-13）
            _answerTs[id] = DateTime.now();
            // ★ 2026-12-02（用户报「每次任务结束下面的用量统计是错的」）：
            //   旧实现取 `result.turns.last` —— 但一条回答往往跑了很多轮
            //   （工具密集任务 10~30 轮），显示的就只是**最后一轮**的用量，
            //   数字系统性偏小。
            // ★ 2026-12-03（用户再报「Token 用量和命中缓存率不对」）：
            //   改成用**运行级合计**（`result.total*`），与落盘行同源 ——
            //   只累加 `turns` 仍会漏掉没落成 AgentTurn 的调用（实测 258K→140K）。
            _metrics[id] = runMetricsFromTotals(
              totalPromptTokens: result.totalPromptTokens,
              totalOutputTokens: result.totalOutputTokens,
              totalCachedTokens: result.totalCachedTokens,
              turns: result.turns,
            );
            // 后台 Engine 的结果没有 token 合计 ⇒ 标记一下，出 setState 后
            // 从落盘行读回真实合计（见 [_hydrateRunUsageFromDisk]）。
            if (result.totalPromptTokens == 0 &&
                result.totalOutputTokens == 0 &&
                result.turns.isEmpty) {
              answerIdNeedingHydration = id;
            }
          }
          // 撤掉可能残留的「正在生成…」占位
          final pid = _progressId;
          if (pid != null) {
            _messages.removeWhere((m) => m.id == pid);
            _progressId = null;
          }
        });

        // 首次发消息时 Kotlin 自动建了会话 —— 记下来并刷新侧边栏
        if (_activeSessionId == null && result.sessionId != null) {
          _activeSessionId = result.sessionId;
        }
        // 一轮跑完：可能新建了会话 / 改了标题 / 追加了消息 ⇒ 列表缓存作废
        _invalidateSessionCache();
        await _reload();
        // ★ 2026-12-03：后台 Engine 的执行结果不含 token 明细 ⇒ 从落盘行补回
        //   「本次用量 / 本次命中 / 模型耗时」，否则跑完立刻点开操作行会显示
        //   「本次未上报」（重开/切会话才会好 —— 用户报的就是这个"不对"）。
        if (answerIdNeedingHydration != null) {
          await _hydrateRunUsageFromDisk(
            answerIdNeedingHydration,
            result.sessionId ?? _activeSessionId,
          );
        }      } else {
        // 用户看着**别的会话** —— 结果**不渲染**（t7 的成果，必须保持）。
        //
        // 数据在 Kotlin 侧**已经落盘**（`persistTurns` 在 `result.success`
        // 之前执行），所以用户切回原会话时 `_selectSession` 会从磁盘读回来。
        //
        // 这里什么也不做是**正确的**：若去 setState，就会把 A 的东西写进 B；
        // 若去 `_reload()`，会覆盖 B 正在看的列表。
        _logDroppedRun(origin);
      }

      // ★ 用量记账 —— **在守卫之外**（2026-10-11，t13）
      //
      // 与"渲染"是**两件不同的事**：
      //   · 渲染：只给"用户正在看的那个会话"（t7 的语义）
      //   · 记账：token **是真花掉的**，记在**发起它的那个会话**头上
      //
      // 所以即使用户切走了（`stillHere == false`），这笔账也要记到 A，
      // 而不是丢掉 —— 否则 A 的用量会随"切走时机"随机少算。
      _accrueRunUsage(origin, result);

      // 正式入账后清掉「进行中」缓存 —— 否则顶栏会把它和历史累计双算

      _liveTurnCache.clear();

      final failureText = result.failureReason ?? _lastFailureMessage;
      if (!wasCancelled &&
          _runStop == null &&
          failureText != null &&
          failureText.trim().isNotEmpty) {
        _reportRunFailure(failureText, origin);
      }

      // ★ V0.4 T0（2026-11-02）：**非用户主动中断必须把失败原因写进会话流**。
      //
      // 旧实现只在 `catch` 里报错；但 `AgentBridge.run()` 在 backend 发
      // `HeraclesFailed` 后是**正常返回**的（stopReason='运行失败'）——
      // 于是 UI 只收尾、不显示原因，用户只看到任务“停了”。这里用
      // `failureReason`（或事件流 kFailed.message）兜底；有 run_stop 卡时
      // 由卡片展示原因，不重复画失败消息。
    } on AgentBridgeException catch (e) {
      if (!mounted) return;
      _reportRunFailure(e.message, origin);
    } catch (e) {
      if (!mounted) return;
      _reportRunFailure('$e', origin);
    } finally {
      // ★★ 收尾必须**无条件**执行 ★★
      //
      // 1. `_inflightRun` 清空 —— 否则「正在运行」横幅永远挂着，
      //    用户会以为一个早就结束的任务还在跑。
      // 2. `_busy` 复位 —— 只在"结果被渲染"的分支里复位会让用户切走后
      //    **输入框永久禁用**，比原来的串会话 bug 更糟。
      if (mounted) {
        setState(() {
          _busy = false;
          if (_inflightRun?.runSeq == origin.runSeq) {
            _inflightRun = null;
          }
        });
      } else {
        _busy = false;
        if (_inflightRun?.runSeq == origin.runSeq) {
          _inflightRun = null;
        }
      }

      // ★ 只清理**属于本次运行**的实时状态。
      //
      // ## 为什么用 `runSeq` 而不是对象 `identical`（2026-10-11，t11 的 #3）
      //
      // 原来写的是 `identical(_liveOrigin, origin)`。那依赖
      // "每个 origin 对象只对应一条订阅"这个前提 —— 而 #3 的重连
      // **复用同一个 origin 对象**建新订阅，前提就变了：一旦将来有人
      // 改成"重连时新建 origin"，`identical` 会失效 →
      // **漏取消 → 悬挂订阅**（平台侧一直持有 sink）。
      //
      // `runSeq` 表达的是意图（"这条订阅属于第几次运行"），
      // 不依赖对象身份，重连多少次都成立。
      // ★★ 出队必须在 `await` **之前**（2026-10-13）
      //
      // 原来放在整个 finally 的末尾 —— 而它前面有
      // `await _eventSub?.cancel()`。那个 await 要等一个真实异步回合，
      // 出队就被推迟了；更实际的问题是：**用户会感到明显的延迟**
      // （取消订阅 + 重新订阅的往返都排在前面）。
      //
      // 出队本身不依赖"订阅是否已清" —— 新一轮的 `_startLive` 会
      // 建立自己的订阅。所以提到 await 之前，语义更直接、也更快。
      //
      // ⚠️ 只在 `_busy` 已复位后出队 —— 否则新一轮会被当成"还在忙"，
      //    排队消息永远发不出去（那正是"排队是骗人的"）。
      if (mounted && !_busy) _drainQueue();

      if (_liveOrigin?.runSeq == origin.runSeq) {
        await _eventSub?.cancel();
        _eventSub = null;
        _liveOrigin = null;
        _progressId = null;
        _liveToolIds.clear();
        // ★ 2026-12-10：运行结束后保留 _liveSubAgents 进度卡，方便用户随时点开
        //   查看各子智能体完整工作步骤并直接对话；新一轮开始、切会话或点关闭时再清理。
        _pendingRaw.clear();
        _drawnBlockedKeys.clear();
      }
    }
    // ★ 运行收尾的兜底滚动也**按跟随状态**（2026-10-23）：
    //   用户中途上滑回看时，任务结束时不许把视口拽回底部。
    _followBottomIfNeeded();
  }

  /// 丢弃某次运行的结果时的诊断日志。
  ///
  /// **不弹 UI 提示**：用户主动切走了，结果又没丢（在磁盘上），
  /// 弹个提示只会打断他在新会话里做的事。
  /// 但必须留下可排查的痕迹 —— 否则将来有人报"结果没出现"时无从判断。
  void _logDroppedRun(_RunOrigin origin) {
    if (kDebugMode) {
      debugPrint(
        'HERC-GUARD 已切换会话，丢弃运行结果'
        '（发起时 session=${origin.sessionId ?? tr('(自动新建)')} / '
        'ws=${origin.workspaceId} / gen=${origin.ctxGen}；'
        '当前 session=$_activeSessionId / gen=$_ctxGen）'
        '—— 数据已由 Kotlin 落盘，切回原会话可见',
      );
    }
  }

  /// 运行失败的处理 —— **同样要过会话守卫**。
  ///
  /// ## 为什么错误必须区别于成功
  ///
  /// 成功的结果**已经落盘**，丢弃它用户切回去还能看到，
  /// 所以静默是正确的。
  ///
  /// 但**失败没有落盘** —— 用户切回去只会看到自己那条消息，
  /// 永远不知道为什么没下文。静默丢弃会让一次真实的失败
  /// 变成"莫名其妙没反应"，那正是本次要根治的体验。
  ///
  /// 所以失败用 **SnackBar**（瞬时、悬浮）提示：
  /// 它**不往 `_messages` 里插任何东西**，因此不会污染当前会话，
  /// 同时又让用户知道"刚才那次是失败的"。
  void _reportRunFailure(String rawMessage, _RunOrigin origin) {
    // ignore: avoid_print
    // ★ 2026-11-27（用户要求「报错要输出完整」）：
    //   `humanize` 只是**一句话摘要**；会话流里必须同时给出**完整原文**
    //   （402/额度、requestId、服务商报文都是排障必需，不能截断）。
    final human = humanizeRunFailure(rawMessage);
    // ★ 2026-12-01（用户）：「报错要全部输出，只有超过 10 行才截断」
    //   ⇒ 原文按 10 行封顶（超过才截断并标注总行数）。
    final detail = capFailureLines(failureRawDetail(rawMessage));
    // 摘要与原文不同才拼接（相同就只显示一次，避免重复整段）
    final full = (detail.isEmpty || detail == human)
        ? human
        : '$human\n\n原始报错：\n$detail';
    // ★ 与结果渲染用**同一套**判据（2026-10-11）
    //
    // 必须是 `_isViewingRun` 而不是"上下文代号变没变" ——
    // 否则 A→B→A 之后用户回到 A，失败却被判成"已切走"，
    // 只在 SnackBar 里闪一下（甚至因为 SnackBar 已过期而完全看不到），
    // 而 A 的列表里永远只有自己那条消息、没有任何解释。
    final stillHere = _isViewingRun(origin);
    if (stillHere) {
      // 没切走 —— 会话流里给出**完整**原因（摘要 + 原文，不截断）
      setState(() {
        _error = human;
        _messages.add(HAssistantMessage(id: _nextId(), text: '运行失败：$full'));
      });
      return;
    }

    // 已切走 —— 只弹气泡（不碰 _messages / _error）
    showHBubbleNotice(
      context,
      '上一个会话的运行失败：$human',
      kind: HBubbleNoticeKind.error,
      // 与麦克风 toast 同一位置（输入条上方）
      placement: HBubblePlacement.bottom,
      duration: const Duration(milliseconds: 4200),
    );
    _logDroppedRun(origin);
  }

  /// 滚到底部（**显式动作**与跟随共用）。
  ///
  /// ## 为什么从 220ms 动画改成 `jumpTo`（2026-10-23）
  ///
  /// 流式输出时每 16ms 就可能来一次新内容，`animateTo` 会被下一帧的跟随
  /// **反复打断**（每次都从当前位置重新起一段动画 ⇒ 永远追不上新内容）；
  /// 更糟的是动画**途中**的位置会被 [_onScroll] 当成"用户上滑了"
  ///（离底 > 阈值）⇒ 跟随把自己关掉，用户刚发完消息就不再自动滚。
  ///
  /// `jumpTo` 是幂等的：到位即贴底，监听器看到 `away == 0` 只会维持跟随；
  /// 下一帧重建后跟随还会再校准一次。
  ///
  /// [force] = **显式动作**（发送 / 切会话 / 点「回到底部」）时为 true：
  /// 用户明确要求回到底部，即使列表还在惯性滚动也要执行；
  /// 跟随路径（[_followBottomIfNeeded]）保持 false —— 用户手指在途时
  /// 不许抢滚动权（见下面的说明）。
  int _scrollSettleGen = 0;

  /// 将消息列表滚动到底部，支持强制贴底与多帧稳定校准。
  void _scrollToBottom({
    bool force = false,
    bool settle = false,
    bool anchorSession = false,
  }) {
    final gen = ++_scrollSettleGen;
    if (force) {
      _stickToBottom = true;
      _hasNewContent = false;
    }

    void finishAnchor() {
      if (anchorSession && _anchoringSessionBottom && mounted) {
        setState(() => _anchoringSessionBottom = false);
      }
    }

    void step(int remaining, double? prevMax, int stableFrames) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || gen != _scrollSettleGen) return;
        if (!_scroll.hasClients) {
          if (settle && remaining > 0) {
            WidgetsBinding.instance.scheduleFrame();
            step(remaining - 1, prevMax, 0);
          } else {
            finishAnchor();
          }
          return;
        }
        final pos = _scroll.position;
        final isFirstPass = prevMax == null;
        // ★ 用户手指正按着 / 主动拖动 ⇒ 不抢滚动权。
        //   注意：settle 模式下 `jumpTo` 自身会短暂触碰 isScrollingNotifier，
        //   因此仅在非 settle 模式才参考 isScrollingNotifier，settle 只看 userScrollDirection。
        final userDragging = pos.userScrollDirection != ScrollDirection.idle;
        final userBusy = settle
            ? userDragging
            : (pos.isScrollingNotifier.value || userDragging);
        if ((!force || !isFirstPass) && userBusy) {
          finishAnchor();
          return;
        }
        final maxExt = pos.maxScrollExtent;
        if ((maxExt - pos.pixels).abs() > 0.5) {
          pos.jumpTo(maxExt);
        }
        if (!settle || remaining <= 0) {
          finishAnchor();
          return;
        }

        // 短会话无需等待多帧，首帧已在底立即显现。
        if (maxExt <= 0.5 && isFirstPass) {
          finishAnchor();
          return;
        }

        final unchanged = prevMax != null && (maxExt - prevMax).abs() < 1.0;
        final nextStable = unchanged ? stableFrames + 1 : 0;
        // 连续两帧 maxScrollExtent 不再增长且已贴底 ⇒ 懒加载估算已完全收敛
        if (nextStable >= 2 && (pos.maxScrollExtent - pos.pixels).abs() <= 1.0) {
          finishAnchor();
          return;
        }
        // 显式触发下一帧，避免列表静止时 postFrameCallback 挂起不执行。
        WidgetsBinding.instance.scheduleFrame();
        step(remaining - 1, maxExt, nextStable);
      });
    }

    step(settle ? 24 : 0, null, 0);
  }

  /// 释放滚动控制器、通知器并取消所有定时器与事件订阅。
  @override
  void dispose() {
    // ★ 计划自动隐藏/收起计时器（2026-10-30 P0）：不取消会在卸载后回调，
    //   轻则 setState-after-dispose，重则测试/页面泄漏（见下方 16ms 定时器同理）。
    _cancelPlanTimers();
    // ★ 离开页面必须停订阅 —— 否则平台侧一直持着 sink（泄漏），
    //   且事件会打到一个已卸载的 State 上。
    _eventSub?.cancel();
    _eventSub = null;
    _openSessionSub?.cancel();
    _openSessionSub = null;
    _workspaceAddedSub?.cancel();
    _workspaceAddedSub = null;
    _sharedPayloadSub?.cancel();
    _sharedPayloadSub = null;
    // ★★ 16ms 帧定时器**必须**在这里取消 ★★
    //
    // `Timer.periodic` 不受 widget 生命周期管理：不取消的话，离开页面后
    // 它每 16ms 还在跑，回调里对着一个已卸载的 State 调 setState
    // —— 轻则报 "setState() called after dispose()"，重则内存泄漏
    // （Timer 持有闭包 → 闭包持有 State → State 永不回收）。
    // 顺带把缓冲一起丢掉：里面的字属于已经离开的这个页面。
    _clearStreamState();
    _liveSubAgentsNotifier.dispose();
    _inputBarHeight.dispose();
    _petCelebrateTick.dispose();
    _scroll.dispose();
    _jevInputCtrl.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ build

  /// **错误统一走红色气泡通知**（2026-11-27 用户要求：
  /// 「上方的红色的报错信息就不要这个样式了。改成红色的气泡通知」）。
  ///
  /// 为什么用"build 里检测变化"而不是在每个 `_error = …` 处调用：
  /// 全页有十几处 setState 写 `_error`（读工作区失败 / 拍照 / 建分支 / 压缩…），
  /// 逐处加调用迟早漏一个 —— 漏的那个就退回"红条消失但也没有任何提示"。
  /// 这里统一在 build 里比对「上一次已经弹过的错误」，保证**任何**新错误都会弹一次。
  /// 已触发过预算提醒的 `(sessionId|threshold)` 集合（跨会话去重，不因 A→B→A 重复提示）。
  final Set<String> _budgetAlertedKeys = <String>{};

  void _checkSessionBudgetAlert({String? sessionIdOverride}) {
    final threshold = widget.settings.value.sessionBudgetAlertCny;
    if (threshold <= 0) return;
    final sid = (sessionIdOverride ?? _activeSessionId ?? 'default').trim();
    final key = '$sid|${threshold.toStringAsFixed(2)}';
    if (_budgetAlertedKeys.contains(key)) return;
    final usage = _usageBySession[sid] ?? _usage;
    final cost = estimateSessionCostCny(
      modelName: widget.settings.value.effectiveProvider?.model,
      usage: usage,
    );
    if (cost == null || cost < threshold) return;
    _budgetAlertedKeys.add(key);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showHBubbleNotice(
        context,
        '当前会话估算费用已达 ${formatEstimatedCostCny(cost)}（阈值 ¥${threshold.toStringAsFixed(2)}）',
        kind: HBubbleNoticeKind.info,
        placement: HBubblePlacement.bottom,
        duration: const Duration(milliseconds: 4200),
      );
    });
  }

  void _bubbleErrorIfNeeded() {
    final err = _error;
    if (err == null) {
      _lastBubbledError = null;
      return;
    }
    if (err == _lastBubbledError) return;
    _lastBubbledError = err;
    // build 期间不能插 Overlay ⇒ 排到本帧之后。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final friendly = FriendlyError.format(err);
      final openModel =
          friendly.action == ErrorRecoveryAction.openModelSettings;
      showHBubbleNotice(
        context,
        tr(friendly.message),
        kind: HBubbleNoticeKind.error,
        // ★ 2026-12-01（用户）：错误 toast 的位置与麦克风 toast 一致 —— 都在
        //   输入条上方（底部），不再跑到屏幕顶部去。
        placement: HBubblePlacement.bottom,
        actionLabel: openModel ? tr('去配置') : tr('重试'),
        onAction: () {
          setState(() => _error = null);
          if (openModel) {
            Navigator.of(context).push(
              CupertinoPageRoute<void>(
                builder: (_) =>
                    ModelSettingsPage(controller: widget.settings),
              ),
            );
          } else {
            _retryLastRun();
          }
        },
        duration: const Duration(milliseconds: 5000),
      );
    });
  }
  /// 构建聊天主屏的顶栏、侧边栏、消息列表与输入区界面。
  @override
  Widget build(BuildContext context) {
    PerfBaselineTelemetry.instance.recordUiRebuild();
    // ★ 2026-12-07：内容在最底部时呼出键盘，让消息列表随键盘同步上推，不被键盘挡住。
    final kbInset = MediaQuery.viewInsetsOf(context).bottom;
    if (kbInset != _lastKeyboardInset) {
      final growing = kbInset > _lastKeyboardInset;
      if (growing && (_stickToBottom || _keyboardStickLock)) {
        _keyboardStickLock = true;
        _scrollToBottom(force: true);
      } else if (kbInset == 0) {
        _keyboardStickLock = false;
      }
      _lastKeyboardInset = kbInset;
    }
    // ★ 2026-11-27：任何新错误都用**红色气泡通知**提示（顶部红条已移除）。
    _bubbleErrorIfNeeded();
    // V3.1 B03：预算提醒已从 build() 移至用量更新事务后触发，避免局部刷新漏报或重复触发。
    // 同步当前可见会话的工作区路径到 AgentBridge，保证输入框附件/文件预览始终对齐当前工作区
    AgentBridge.setActiveWorkspacePath(_activeWorkspace?.path);
    final h = Hue.of(context);
    // `provider` 仍用于切会话时的后端变更判定（ADR-015）。
    // ⚠️ 原先这里还算过一个 `isCloud`（`!isLocalConfig(provider)`）喂给
    //    `InputBar.isLocalBackend` —— 两者都随本地后端删除（ADR-035 S4）。
    final provider = widget.settings.value.effectiveProvider;

    Widget buildWorkspaceDrawerWidget({required bool embedded}) {
      return WorkspaceDrawer(
        embedded: embedded,
        workspaces: _workspaces,
        loading: _loading,
        onSelectSession: _selectSession,
        onNewSession: _newSession,
        activeWorkspaceId: _currentWorkspaceId,
        onOpenSettings: _openSettings,
        onOpenGroupChat: () {
          if (!embedded) _scaffoldKey.currentState?.closeDrawer();
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => GroupChatScreen(
                settingsController: widget.settings,
              ),
            ),
          );
        },
        onOpenCustomMode: () {
          if (!embedded) _scaffoldKey.currentState?.closeDrawer();
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => CustomModeScreen(
                onStartInSessionCustomMode: ({String? editingFeatureId}) {
                  setState(() {
                    _customModeActive = true;
                    _customModeEditingFeatureId = editingFeatureId;
                  });
                  if (editingFeatureId != null) {
                    final feat =
                        CustomModeStore.instance.featureById(editingFeatureId);
                    if (feat != null && _inputCtrl.text.trim().isEmpty) {
                      _inputCtrl.text = '修改「${feat.spec.title}」：';
                      _inputCtrl.selection = TextSelection.collapsed(
                        offset: _inputCtrl.text.length,
                      );
                    }
                  }
                },
              ),
            ),
          );
        },
        onOpenCustomFeature: (featureId) {
          if (!embedded) _scaffoldKey.currentState?.closeDrawer();
          Navigator.of(context).push(
            CupertinoPageRoute<void>(
              builder: (_) => DeclarativeFeatureScreen(featureId: featureId),
            ),
          );
        },
        onOpenAutomation: _openAutomation,
        onOpenSkills: _openSkills,
        onOpenMcp: widget.settings.value.developerMode ? _openMcp : null,
        onAddWorkspace: _pickWorkspace,
        onAddAppWorkspace: _addAppWorkspace,
        onCloneRepo: _cloneRepoToPrivateWorkspace,
        onSyncSafWorkspace: _syncSafWorkspace,
        onRemoveWorkspace: _removeWorkspace,
        onOpenWorkspaceFolder: _browseWorkspaceFiles,
        onOpenWorkspaceInFiles: _openWorkspaceInFiles,
        onOpenWithFileManager: _openWorkspaceWithFileManager,
        onRenameSession: _renameSession,
        onDeleteSession: _deleteSession,
        onToggleStar: _toggleStar,
        onToggleArchive: _toggleArchive,
        onBatchArchiveSessions: _batchArchiveSessions,
        onBatchDeleteSessions: _batchDeleteSessions,
        onToggleWorkspace: _toggleWorkspace,
        viewOptions: _view,
        onViewOptionsChanged: _saveView,
        searchQuery: _search,
        onSearchChanged: (q) => setState(() => _search = q),
      );
    }

    // ★ 主题背景（2026-10-24）：光晕画在 Scaffold 底下，整屏透出
    //   （黑白/柔雾无光晕时 ThemedBackground 就是一层纯色底，视觉不变）。
    //
    // ★ 2026-12-02（用户报「决策页按返回直接退出 App」）：决策模式是同一主界面
    //   的另一种形态，不是新路由 —— 系统返回键/手势在这里**应该回到工作模式**。
    final isMinimal = widget.settings.value.minimalMode;
    final decisionAllowed = widget.settings.value.decisionEntryEnabled;
    final effectiveDecisionMode = _decisionMode && decisionAllowed;

    return PopScope(
      canPop: !effectiveDecisionMode &&
          !_drawerOpen &&
          !_endDrawerOpen &&
          _viewingSubAgentId == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final scaffold = _scaffoldKey.currentState;
        if (scaffold?.isDrawerOpen == true) {
          scaffold!.closeDrawer();
          return;
        }
        if (scaffold?.isEndDrawerOpen == true) {
          scaffold!.closeEndDrawer();
          return;
        }
        if (_viewingSubAgentId != null) {
          setState(() => _viewingSubAgentId = null);
          return;
        }
        if (_decisionMode) setState(() => _decisionMode = false);
      },
      child: ThemedBackground(
        child: LayoutBuilder(
          builder: (context, rootConstraints) {
            final layoutTier =
                AdaptiveLayout.tierOfWidth(rootConstraints.maxWidth);
            final isTablet = layoutTier != LayoutTier.compact;
            final tabletLeftVisible = _isTabletLeftVisible(layoutTier);
            return CallbackShortcuts(
              bindings: <ShortcutActivator, VoidCallback>{
                const SingleActivator(LogicalKeyboardKey.enter, control: true):
                    () {
                  final text = _inputCtrl.text.trim();
                  if (!_decisionMode &&
                      (text.isNotEmpty || _attachments.isNotEmpty)) {
                    _inputCtrl.clear();
                    _onSend(text);
                  }
                },
                const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                    () {
                  final text = _inputCtrl.text.trim();
                  if (!_decisionMode &&
                      (text.isNotEmpty || _attachments.isNotEmpty)) {
                    _inputCtrl.clear();
                    _onSend(text);
                  }
                },
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  if (_busy) unawaited(_stopRun());
                },
                const SingleActivator(LogicalKeyboardKey.keyB, control: true):
                    () {
                  if (isTablet) _toggleTabletLeft(layoutTier);
                },
                const SingleActivator(LogicalKeyboardKey.keyB, meta: true): () {
                  if (isTablet) _toggleTabletLeft(layoutTier);
                },
                const SingleActivator(LogicalKeyboardKey.keyJ, control: true):
                    () {
                  if (isTablet) _toggleTabletWorkbench(layoutTier);
                },
                const SingleActivator(LogicalKeyboardKey.keyJ, meta: true): () {
                  if (isTablet) _toggleTabletWorkbench(layoutTier);
                },
                const SingleActivator(
                  LogicalKeyboardKey.keyS,
                  control: true,
                  shift: true,
                ): () {
                  if (isTablet && _tabletWorkbenchOpen) _toggleTabletSwap();
                },
                const SingleActivator(
                  LogicalKeyboardKey.keyS,
                  meta: true,
                  shift: true,
                ): () {
                  if (isTablet && _tabletWorkbenchOpen) _toggleTabletSwap();
                },
              },
              child: Row(
          children: [
            if (isTablet)
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragEnd: (details) {
                  final vx = details.primaryVelocity ?? 0;
                  if (tabletLeftVisible && vx < -240) {
                    _toggleTabletLeft(layoutTier);
                  }
                },
                child: AnimatedContainer(
                  key: const Key('tablet-left-sidebar-shell'),
                  duration: layoutTier == LayoutTier.medium && _tabletWorkbenchOpen
                      ? Duration.zero
                      : const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  width: tabletLeftVisible ? AdaptiveLayout.leftSidebarWidth : 0,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.centerLeft,
                      minWidth: AdaptiveLayout.leftSidebarWidth,
                      maxWidth: AdaptiveLayout.leftSidebarWidth,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            right: BorderSide(color: h.border, width: 1),
                          ),
                        ),
                        child: buildWorkspaceDrawerWidget(embedded: true),
                      ),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: Scaffold(
      key: _scaffoldKey,
      // 有光晕的主题：Scaffold 底透明，让光斑透出来
      backgroundColor: h.glowColors.isEmpty ? null : Colors.transparent,
      drawerEnableOpenDragGesture: !isTablet,
      drawerEdgeDragWidth: 200,
      onDrawerChanged: (open) {
        if (_drawerOpen != open) {
          setState(() => _drawerOpen = open);
        }
        // 抽屉打开时静默刷新 —— 会话可能在别处变化
        if (open && !_loading) _reload(silent: true);
      },
      onEndDrawerChanged: (open) {
        if (_endDrawerOpen != open) {
          setState(() => _endDrawerOpen = open);
        }
      },
      drawer: isTablet ? null : buildWorkspaceDrawerWidget(embedded: false),
      endDrawer: isTablet
          ? null
          : WorkbenchDrawer(
        liveSubAgents: _liveSubAgentsNotifier,
        workspaceName: _activeWorkspace?.name,
        gitBranch: _gitBranch,
        onOpenSubAgentTeam: () => unawaited(
          _openFromWorkbench(
            () => showSubAgentTeamSheet(
              context,
              liveItems: _liveSubAgentsNotifier,
              leadTitle: _activeSession?.title ?? _workspaceName,
              leadModel: widget.settings.value.effectiveProvider?.model ?? '',
              leadRunning: _busy,
              viewingSubAgentId: _viewingSubAgentId,
              onSelectLead: () {
                if (_viewingSubAgentId != null) {
                  setState(() => _viewingSubAgentId = null);
                  _scrollToBottom(force: true, settle: true);
                }
              },
              onOpenSubAgent: _openSubAgentScreen,
              sharedTasks: _planSteps ?? const <String>[],
              sharedDone: _planDone,
              sharedActive: _planActive,
              sharedCancelled: _planCancelled,
              showBack: true,
            ),
          ),
        ),
        onOpenFiles: () => unawaited(
          _openFromWorkbench(() async {
            final ws = _activeWorkspace;
            if (ws == null) {
              showIosToast(context, tr('请先选择工作区'));
              return null;
            }
            return showWorkspaceFilesSheet(
              context,
              workspaceName: ws.name,
              rootPath: ws.path,
              showBack: true,
            );
          }),
        ),
        onOpenBrowser: () => unawaited(
          _openFromWorkbench(
            () => showInAppBrowserSheet(context, showBack: true),
          ),
        ),
        onOpenTerminal: () => unawaited(
          _openFromWorkbench(
            () => showTerminalSheet(
              context,
              showBack: true,
              workdir: _activeWorkspace?.path,
            ),
          ),
        ),
        onOpenGit: () => unawaited(
          _openFromWorkbench(() async {
            final ws = _activeWorkspace;
            if (ws == null) {
              showIosToast(context, tr('请先选择工作区'));
              return null;
            }
            final res = await showGitPanel(
              context,
              workspacePath: ws.path,
              showBack: true,
            );
            if (mounted) unawaited(_refreshGitBranch());
            return res;
          }),
        ),
        onOpenBackgroundTasks: () => unawaited(
          _openFromWorkbench(() async {
            await showBackgroundTasksSheet(context);
            return null;
          }),
        ),
      ),
      appBar: isMinimal
          ? null
          : AppBar(
        // 有光晕的主题：顶栏也透明，光斑从屏幕顶部透出来（同图一）
        backgroundColor: h.glowColors.isEmpty ? null : Colors.transparent,
        titleSpacing: 0,
        // ★ 两层 topbar（2026-10-25 晚用户定，2026-10-26 修订）：
        //   左侧 App 图标；会话标题**靠左**紧挨图标（用户令：不要
        //   居中）；灵动岛仍居中于屏幕（标题列里用 (108−63)/2 的
        //   横向补偿实现，见 title 处）；右列上层上下文占用率、
        //   下层缓存命中率（状态色档位见 bw_topbar）。
        toolbarHeight: 76,
        leadingWidth: isTablet ? 108 : 63,
        leading: Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isTablet) ...[
                  Tooltip(
                    message: tabletLeftVisible ? tr('收起侧边栏') : tr('展开侧边栏'),
                    child: Pressable(
                      borderRadius: BorderRadius.circular(10),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: const Key('tablet-toggle-left'),
                          onTap: () => _toggleTabletLeft(layoutTier),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            width: 36,
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: h.surfaceAlt,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              tabletLeftVisible
                                  ? Icons.menu_open_rounded
                                  : Icons.menu_rounded,
                              size: 20,
                              color: h.text,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Builder(
                  builder: (_) {
                    final openSidebar = isTablet
                        ? () => _toggleTabletLeft(layoutTier)
                        : () => _scaffoldKey.currentState?.openDrawer();

                    // ★ 简洁模式：左上角只保留极简圆形侧边栏按钮（类似参考图）
                    if (isMinimal) {
                      return Tooltip(
                        message: tr('侧边栏'),
                        child: GestureDetector(
                          key: const Key('minimal-drawer-btn'),
                          onTap: openSidebar,
                          behavior: HitTestBehavior.opaque,
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: h.surface,
                              shape: BoxShape.circle,
                              border: Border.all(color: h.border),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: h.dark ? 0.30 : 0.06,
                                  ),
                                  blurRadius: 10,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 16,
                                  height: 2,
                                  decoration: BoxDecoration(
                                    color: h.text,
                                    borderRadius: BorderRadius.circular(1),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Container(
                                  width: 11,
                                  height: 2,
                                  decoration: BoxDecoration(
                                    color: h.text,
                                    borderRadius: BorderRadius.circular(1),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }

                    // ★ 修复 #1：严格按通用设置「决策模式入口」开关控制；
                    //   关闭时不再显示决策入口，改为侧边栏图标按钮（点击打开左侧边栏）。
                    if (!decisionAllowed) {
                      return Tooltip(
                        message: tr('打开侧边栏'),
                        child: GestureDetector(
                          key: const Key('topbar-drawer-btn'),
                          onTap: openSidebar,
                          behavior: HitTestBehavior.opaque,
                          child: Container(
                            width: 37,
                            height: 37,
                            decoration: BoxDecoration(
                              color: h.surfaceAlt,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: h.border),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.menu_rounded,
                              size: 20,
                              color: h.text,
                            ),
                          ),
                        ),
                      );
                    }

                    final brandIcon = Stack(
                      clipBehavior: Clip.none,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.asset(
                            'assets/branding/app_icon_source.png',
                            width: 37,
                            height: 37,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          right: -5,
                          bottom: -5,
                          child: Container(
                            width: 17,
                            height: 17,
                            decoration: BoxDecoration(
                              color: h.text,
                              shape: BoxShape.circle,
                              border: Border.all(color: h.bg, width: 1.5),
                            ),
                            child: Icon(
                              effectiveDecisionMode
                                  ? Icons.forum
                                  : Icons.balance,
                              size: 10,
                              color: h.bg,
                            ),
                          ),
                        ),
                      ],
                    );
                    return Tooltip(
                      message: effectiveDecisionMode
                          ? tr('切换回工作模式')
                          : tr('切换到决策模式'),
                      child: GestureDetector(
                        onTap: _toggleDecisionMode,
                        behavior: HitTestBehavior.opaque,
                        child: brandIcon,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        // ★ 标题永远只有会话名这一行（无会话时回退工作区名；
        //   模型信息在输入框的模型胶囊里已有，不重复）。
        //
        // 灵动岛**不住在标题列里**（2026-10-29 用户报「标题名
        // 会上下移动」）：此前收起胶囊排在标题下方同一 Column
        // 里，AppBar 把整列垂直居中 —— 胶囊出现/展开收起都会
        // 改变列高，标题被顶着上下挪。现在胶囊与展开面板都在
        // body 的 Stack 悬浮层（顶栏下方正中），标题位置钉死。
        title: _activeSubAgent != null
            ? Row(
                children: [
                  Flexible(
                    flex: 2,
                    child: GestureDetector(
                      key: const Key('subagent-breadcrumb-main'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        setState(() => _viewingSubAgentId = null);
                        _scrollToBottom(force: true, settle: true);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          _activeSession?.title ?? _workspaceName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: h.textDim,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Text(
                      '/',
                      style: TextStyle(
                        fontSize: 15,
                        color: h.textFaint,
                      ),
                    ),
                  ),
                  Flexible(
                    flex: 3,
                    child: Text(
                      '${_activeSubAgent!.roleLabel} · ${_activeSubAgent!.title}',
                      key: const Key('subagent-breadcrumb-sub'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: h.text,
                      ),
                    ),
                  ),
                ],
              )
            : isMinimal
                ? const SizedBox.shrink()
                : Text(
                    effectiveDecisionMode
                        ? tr('决策')
                        : (_activeSession?.title ?? _workspaceName),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.start,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: h.text,
                    ),
                  ),
        actions: [
          effectiveDecisionMode ? _jevTopStatus(h) : _topMetrics(h),
          if (isTablet)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: Tooltip(
                  message: _tabletWorkbenchOpen
                      ? tr('收起工作台')
                      : tr('展开工作台'),
                  child: Pressable(
                    borderRadius: BorderRadius.circular(10),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: const Key('tablet-toggle-workbench'),
                        onTap: () => _toggleTabletWorkbench(layoutTier),
                        borderRadius: BorderRadius.circular(10),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          width: 36,
                          height: 36,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _tabletWorkbenchOpen ? h.text : h.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.view_sidebar_rounded,
                            size: 19,
                            color: _tabletWorkbenchOpen ? h.bg : h.text,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: Builder(
        builder: (bodyCtx) {
          final topInset = MediaQuery.paddingOf(bodyCtx).top;
          final bottomInset = MediaQuery.paddingOf(bodyCtx).bottom;
          const minimalTopPillHeight = 52.0;
          final openSidebar = isTablet
              ? () => _toggleTabletLeft(layoutTier)
              : () => _scaffoldKey.currentState?.openDrawer();

          final Widget bottomInputArea = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.settings.value.multiAgentEnabled && _activeSessionId != null)
                SubAgentBar(
                  key: ValueKey((_activeWorkspace?.path,_activeSessionId)),
                  workspace: _activeWorkspace?.path,
                  session: _activeSessionId!,
                  showBar: false,
                  onAgentsChanged: (hsrAgents) {
                    if (!mounted) return;
                    var changed = false;
                    for (final a in hsrAgents) {
                      final id = (a['id'] ?? '').toString().trim();
                      if (id.isEmpty) continue;
                      final status = (a['status'] ?? '').toString();
                      final running = status == 'RUNNING' ||
                          status == 'QUEUED' ||
                          status == 'WAITING_APPROVAL' ||
                          status == 'WAITING_INPUT';
                      final ok = status != 'FAILED' && status != 'CANCELLED';
                      final role = (a['profile_id'] ?? 'researcher').toString();
                      final title = (a['objective'] ?? role).toString();
                      final model = (a['model_id'] ?? '').toString();
                      final summary = (a['result_summary'] ?? '').toString();
                      final idx = _liveSubAgents.indexWhere((x) => x.id == id);
                      if (idx < 0) {
                        _liveSubAgents.add(
                          SubAgentRunItem(
                            id: id,
                            role: role,
                            title: title,
                            model: model,
                            running: running,
                            ok: ok,
                            currentAction: running ? '运行中…' : (ok ? '已完成' : '执行失败'),
                            summary: summary,
                          ),
                        );
                        changed = true;
                      } else {
                        final prev = _liveSubAgents[idx];
                        if (prev.running != running ||
                            prev.ok != ok ||
                            (summary.isNotEmpty && prev.summary != summary)) {
                          _liveSubAgents[idx] = prev.copyWith(
                            running: running,
                            ok: ok,
                            currentAction:
                                running ? '运行中…' : (ok ? '已完成' : '执行失败'),
                            summary: summary.isNotEmpty ? summary : prev.summary,
                          );
                          changed = true;
                        }
                      }
                    }
                    if (changed) {
                      setState(_syncSubAgentsNotifier);
                    }
                  },
                  onResult: (text) {
                    if (!mounted) return;
                    setState(() => _messages.add(HAssistantMessage(id: _nextId(), text: text)));
                    _followBottomIfNeeded();
                  },
                ),
              if (_pendingAsk != null && !_askSheetOpen)
                _AskPendingBubble(
                  h: h,
                  summary: _pendingAsk!.summary,
                  onTap: _reopenPendingAsk,
                ),
              if (_runStop != null)
                RunStopBanner(
                  info: _runStop!,
                  onContinue: () => unawaited(_continueRun()),
                  onDismiss: () => setState(() => _runStop = null),
                  onRetry: () {
                    setState(() => _runStop = null);
                    _retryLastRun();
                  },
                ),
              if (_customModeActive)
                Container(
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: h.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: h.border),
                  ),
                  child: Row(
                    children: [
                      Icon(CupertinoIcons.sparkles, size: 18, color: h.text),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _customModeEditingFeatureId == null
                              ? '自定义模式'
                              : '自定义模式 · ${CustomModeStore.instance.featureById(_customModeEditingFeatureId!)?.spec.title ?? _customModeEditingFeatureId}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontWeight: FontWeight.w600,
                            color: h.text,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => CustomModeScreen(
                                onStartInSessionCustomMode: ({
                                  String? editingFeatureId,
                                }) {
                                  setState(() {
                                    _customModeActive = true;
                                    _customModeEditingFeatureId =
                                        editingFeatureId;
                                  });
                                },
                              ),
                            ),
                          );
                        },
                        child: Text(
                          '管理',
                          style: TextStyle(fontSize: kBodySize, color: h.text),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _customModeActive = false;
                            _customModeEditingFeatureId = null;
                          });
                        },
                        child: Text(
                          '退出',
                          style: TextStyle(
                            fontSize: kBodySize,
                            color: h.textDim,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              PetGroundMeasurer(
                heightNotifier: _inputBarHeight,
                child: InputBar(
                  enabled: !_inputBlocked || _queuedSendEnabled,
                  busy: _busy,
                  minimalMode: isMinimal,
                  stopLabel: _currentSessionRunning,
                  newlineOnEnter: AgentBridge.separateSendButton,
                  onSend: _onSend,
                  onStop: () => unawaited(_stopRun()),
                  inputController: _inputCtrl,
                  queuedTexts: [for (final q in _queue) q.text],
                  onQueuedSendNow: _sendQueuedNow,
                  onQueuedRemove: _removeQueued,
                  onQueuedPin: _pinQueued,
                  onQueuedEdit: _editQueued,
                  attachments: _attachments,
                  onPickAttachment: _pickAttachment,
                  onRemoveAttachment: _removeAttachment,
                  workspaceLabel: _activeWorkspace?.name,
                  workspacePath: _activeWorkspace?.path,
                  extraSlashCommands: _skillSlashCommands,
                  onSlashMenuOpened: () {
                    unawaited(_loadSkillSlashCommands());
                  },
                  githubRepoName: _githubRepoName,
                  gitBranch: _gitBranch,
                  onWorkspaceTap: () {
                    if (isTablet) {
                      _toggleTabletLeft(layoutTier, forceOpen: true);
                    } else {
                      _scaffoldKey.currentState?.openDrawer();
                    }
                  },
                  onGithubTap: () => unawaited(_onGithubTap()),
                  githubAccount: _githubAccount,
                  onGitTap: () => unawaited(_onGitTap()),
                  permission: widget.settings.value.permission,
                  onPermissionChanged: (v) =>
                      unawaited(_onPermissionChanged(v)),
                  runTierNotice: (_runTierNotice && _currentSessionRunning)
                      ? kRunTierNoticeText
                      : null,
                  onDismissRunTierNotice: () =>
                      setState(() => _runTierNotice = false),
                  reasoningLevel: widget.settings.value.reasoningLevel,
                  onReasoningLevelChanged: (v) =>
                      unawaited(widget.settings.setReasoningLevel(v)),
                  providerLabel: provider?.model,
                  providers: widget.settings.value.providers,
                  activeProviderId: widget.settings.value.activeProviderId,
                  currentProviderId:
                      widget.settings.value.effectiveProvider?.id,
                  onProviderSelected: (id) =>
                      unawaited(widget.settings.setActiveProvider(id)),
                  onOpenModelCatalog: (id) =>
                      unawaited(_pickFromCatalog(context, id)),
                  onModelTap: () => Navigator.of(context).pushNamed('/settings'),
                ),
              ),
            ],
          );

          final chatBody = KeyedSubtree(
            key: _chatBodyKey,
            child: Stack(
        children: [
          Column(
        children: [
          if (isMinimal && effectiveDecisionMode)
            SizedBox(height: topInset + minimalTopPillHeight + 12),
          if (!effectiveDecisionMode && _goal != null && !(_goal!.isDone && _goalDoneHidden))
            Padding(
              padding: EdgeInsets.only(
                top: isMinimal ? topInset + minimalTopPillHeight + 12 : 0,
              ),
              child: _GoalStrip(
                h: h,
                goal: _goal!,
                onTap: _openGoalActions,
                onClear: () => _setGoal(null),
              ),
            ),
          if (!effectiveDecisionMode && !_modelReady)
            Padding(
              padding: EdgeInsets.only(
                top: isMinimal && (_goal == null || (_goal!.isDone && _goalDoneHidden))
                    ? topInset + minimalTopPillHeight + 12
                    : 0,
              ),
              child: _SetupBanner(h: h, onOpenSettings: _openSettings),
            ),
          // ★ 2026-11-27（用户要求）：顶部红条已删除 —— 错误改走**红色气泡通知**
          //   （见 [_bubbleErrorIfNeeded]）。会话流里另有一条完整的失败消息。

          // ★ 在途运行说明（2026-10-11，t11 的 B1-b / B2）
          //
          // 有运行在途、但**当前列表里看不到它的实时进度**时，必须说明
          // 情况 —— 否则用户看到的是"半截会话 + 禁用的输入框"，
          // 只能得出"这个 App 坏了"的结论。
          //
          // ⚠️ 「正在生成…」横幅已移除（2026-10-13 用户要求）。
          //
          // 用户原话：「正在生成的提示不应该固定在标题栏下方，去除，
          // 有流式响应布局」—— 顶部常驻横幅占掉一行高度，而流式响应
          // 本身（思考过程 + 正文逐字）已经在列表里实时显示，
          // 横幅是冗余的。
          //
          // **但输入被禁用时必须仍有解释**（t14 的教训：静默禁用 =
          // 用户以为界面坏了）—— 改由输入框自己的 `stopLabel` +
          // 附件区/输入框状态表达，不再用顶部横幅。
          // ★ 消息列表 + 悬浮的「有新内容」按钮（2026-10-13 再改版）
          //
          // ## 为什么必须用 Stack（上一版做错了）
          //
          // 上一版把 `Align` 作为 Column 的**直接子项** —— 那仍然占掉
          // 一整行高度（Align 有尺寸）。用户当场指出：
          // 「虽然变成一个圆圈了，但是还不是占了一整行嘛？
          //   不是这个按钮的左边一行都是空白反而挡住了后面的文字」。
          //
          // 正解：把列表与按钮放进 **Stack** —— 按钮是**覆盖层**，
          // 不再参与 Column 的高度分配，列表可以铺满整个可视区。
          // ★ 决策模式（2026-10-27）：正文整块换成决策面板；
          //   工作模式的消息列表与输入框原样保留，切回即恢复。
          if (effectiveDecisionMode)
            Expanded(
              child: DecisionPanel(
                jev: _jev,
                settings: widget.settings,
                inputController: _jevInputCtrl,
                onOpenConfig: () => unawaited(_openJevSettings()),
              ),
            )
          else ...[
          Expanded(
            child: Column(
              children: [
                // ★ 任务计划清单已移入顶栏灵动岛（2026-10-24 黑白改版），
                //   不再常驻列表顶部。数据仍由 _planSteps 等字段持有。
                Expanded(
                  child: Stack(
              children: [
                Positioned.fill(
                  // ★ T0-2（2026-10-31）：长会话只加载了尾部 ⇒ 列表顶部要有
                  //   「更早消息未加载」入口。横幅是**列表上方的固定条**
                  //   （不随滚动离开视口）：用户上滑看历史时仍能看到"上面还有"。
                  child: Column(
                    children: [
                      if (_historyHasEarlier) _earlierMessagesBanner(h),
                      Expanded(
                        child: _activeMessages.isEmpty
                            ? _emptyState(h)
                            // ★ `ListView.builder` = **惰性构建**：视口外的条目根本
                            //   不会被创建。逐字场景下这很重要 —— 一轮可能生成几百个
                            //   步骤片段，全部构建会让滚动直接掉帧（`docs/25` §7 第 1 条）。
                            : MarkdownImageScope(
                                baseDir: _activeWorkspace?.path,
                                child: NotificationListener<
                                    ScrollMetricsNotification>(
                                  onNotification: (n) {
                                    // 只响应最外层会话列表自身的滚动尺寸变化；
                                    // 忽略嵌套滚动容器（如「已编辑文件」卡片、代码块）冒泡上来的通知，
                                    // 否则会把外层列表错误跳到嵌套容器的 maxScrollExtent（滚回前面会话）。
                                    if (n.depth != 0) return false;
                                    // 图片/代码块异步撑高列表时，若用户处于贴底跟随态且未在拖动，
                                    // 自动补齐贴底，防止打开会话后视口偏离最底部。
                                    if (_stickToBottom &&
                                        _scroll.hasClients &&
                                        _scroll.position.userScrollDirection ==
                                            ScrollDirection.idle) {
                                      final maxExt = n.metrics.maxScrollExtent;
                                      if (maxExt - n.metrics.pixels > 1.0) {
                                        _scroll.jumpTo(maxExt);
                                      }
                                    }
                                    return false;
                                  },
                                  child: Opacity(
                                    opacity:
                                        _anchoringSessionBottom ? 0.0 : 1.0,
                                    child: Builder(
                                      builder: (_) {
                                        final rows = _displayRows;
                                        return ListView.builder(
                                          controller: _scroll,
                                          padding: EdgeInsets.fromLTRB(
                                            HSpace.lg,
                                            isMinimal
                                                ? topInset + minimalTopPillHeight + 20
                                                : HSpace.lg,
                                            HSpace.lg,
                                            isMinimal
                                                ? 96 + bottomInset
                                                : HSpace.sm,
                                          ),
                                          itemCount: rows.length,
                                          itemBuilder: (_, i) => RepaintBoundary(
                                            child: _buildDisplayRow(rows[i], h),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
                // ---- 悬浮的「有新内容」小圆圈 ----
                //   用户原话：「应该变成一个小圆圈按钮在右侧」。
                //   叠在列表**右下角**（避开输入框），不占任何布局高度。
                //   ★ 2026-10-23：显示条件从「暂停 + 有新内容」改成
                //     「非跟随」—— 用户单纯想回到底部也走这个按钮；
                //     `_hasNewContent` 只决定 Tooltip 文案。
                if (!_stickToBottom)
                  Positioned(
                    right: HSpace.lg,
                    bottom: isMinimal ? 88 + bottomInset : HSpace.md,
                    child: _NewContentButton(
                      onTap: _resumeAutoScroll,
                      h: h,
                      hasNewContent: _hasNewContent,
                    ),
                  ),
                if (_planSteps != null && _planSteps!.isNotEmpty)
                  Positioned(
                    top: isMinimal ? topInset + minimalTopPillHeight + 14 : 6,
                    left: 0,
                    right: 0,
                    child: Center(
                      // ★ 2026-10-30 P0：完成态 4 秒后淡出（opacity → 0），
                      //   动画走完才清字段 —— 直接清会闪跳。
                      child: AnimatedOpacity(
                        opacity: _planFadingOut ? 0 : 1,
                        duration: _kPlanFadeOut,
                        curve: Curves.easeOut,
                        child: DynamicIsland(
                          steps: _planSteps!,
                          doneCount: _planDone,
                          activeIndex: _planActive,
                          collapsed: _planCollapsed,
                          onToggle: () => setState(() {
                            _planCollapsed = !_planCollapsed;
                            // 点岛 = 用户在看 ⇒ 作废"10 秒后自动收起"，别再动它。
                            _planAutoCollapseTimer?.cancel();
                            _planAutoCollapseTimer = null;
                            // ★ 2026-10-30 P0（T1-3）：只有「已完成后 4 秒窗口内」
                            //   这一次点击才允许取消自动隐藏（保持到下一轮/切会话）。
                            //   运行中点岛只是展开/收起 —— 不许再把"看过一眼"
                            //   变成永久常驻（旧实现就是这么挡住完成态消失的）。
                            if (_planHideWindowOpen) {
                              _planUserInspecting = true;
                              _planFadingOut = false;
                              _cancelPlanTimers();
                            }
                          }),
                          reachedGoal: _planReachedGoal,
                          closedReason: _planClosedReason,
                          cancelledIndices: _planCancelled,
                          onAdjust: _prefillPlanAdjust,
                        ),
                      ),
                    ),
                  ),
              ],
                  ),
                ),
              ],
            ),
          ),
          if (!isMinimal) bottomInputArea,
          ],
        ],
      ),
          // ★ 2026-12-10：像素风桌面宠物（绘在 InputBar 上边框之前，脚部微内嵌进上边框线）
          if (!effectiveDecisionMode)
            ValueListenableBuilder<AppSettings>(
              valueListenable: widget.settings,
              builder: (context, s, _) {
                if (!s.petEnabled) return const SizedBox.shrink();
                return Positioned.fill(
                  child: PixelPetOverlay(
                    sprite: s.activePetSprite,
                    spriteSize: 64,
                    groundHeightListenable: _inputBarHeight,
                    groundInset: 16.0,
                    celebrateTrigger: _petCelebrateTick,
                  ),
                );
              },
            ),
          // ★ 简洁模式底部悬浮输入框：浮在最上层，内容层与输入框之间无任何遮挡蒙块
          if (isMinimal && !effectiveDecisionMode)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: bottomInputArea,
            ),
          // ★ 简洁模式左上悬浮按钮（与右侧上下文胶囊等高 52dp；开启决策入口后切换为决策按钮）
          if (isMinimal)
            Positioned(
              top: topInset + 8,
              left: 14,
              child: decisionAllowed
                  ? Tooltip(
                      message: effectiveDecisionMode
                          ? tr('切换回工作模式')
                          : tr('切换到决策模式'),
                      child: GestureDetector(
                        key: const Key('minimal-decision-btn'),
                        onTap: _toggleDecisionMode,
                        behavior: HitTestBehavior.opaque,
                        child: Container(
                          width: minimalTopPillHeight,
                          height: minimalTopPillHeight,
                          decoration: BoxDecoration(
                            color: h.surface,
                            shape: BoxShape.circle,
                            border: Border.all(color: h.border),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: h.dark ? 0.35 : 0.08,
                                ),
                                blurRadius: 14,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          alignment: Alignment.center,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(11),
                                child: Image.asset(
                                  'assets/branding/app_icon_source.png',
                                  width: 34,
                                  height: 34,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              Positioned(
                                right: -4,
                                bottom: -4,
                                child: Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: h.text,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: h.bg, width: 1.5),
                                  ),
                                  child: Icon(
                                    effectiveDecisionMode
                                        ? Icons.forum
                                        : Icons.balance,
                                    size: 10,
                                    color: h.bg,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : Tooltip(
                      message: tr('侧边栏'),
                      child: GestureDetector(
                        key: const Key('minimal-drawer-btn'),
                        onTap: openSidebar,
                        behavior: HitTestBehavior.opaque,
                        child: Container(
                          width: minimalTopPillHeight,
                          height: minimalTopPillHeight,
                          decoration: BoxDecoration(
                            color: h.surface,
                            shape: BoxShape.circle,
                            border: Border.all(color: h.border),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: h.dark ? 0.35 : 0.08,
                                ),
                                blurRadius: 14,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          alignment: Alignment.center,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 20,
                                height: 2.2,
                                decoration: BoxDecoration(
                                  color: h.text,
                                  borderRadius: BorderRadius.circular(1.2),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                width: 13,
                                height: 2.2,
                                decoration: BoxDecoration(
                                  color: h.text,
                                  borderRadius: BorderRadius.circular(1.2),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          // ★ 简洁模式右上悬浮上下文与命中率胶囊（与左侧按钮等高 52dp，两者中间留空透出内容）
          if (isMinimal)
            Positioned(
              top: topInset + 8,
              right: 14,
              child: Container(
                key: const Key('minimal-metrics-pill'),
                height: minimalTopPillHeight,
                padding: const EdgeInsets.only(left: 14, right: 2),
                decoration: BoxDecoration(
                  color: h.surface,
                  borderRadius: BorderRadius.circular(minimalTopPillHeight / 2),
                  border: Border.all(color: h.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: h.dark ? 0.35 : 0.08,
                      ),
                      blurRadius: 14,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: effectiveDecisionMode
                    ? _jevTopStatus(h)
                    : _topMetrics(h),
              ),
            ),
        ],
      ),
          );

          Widget mainBody;
          if (!isTablet || !_tabletWorkbenchOpen) {
            mainBody = chatBody;
          } else {
            final workbenchPane = WorkbenchPane(
              activeTool: _tabletWorkbenchTool,
              onSelectTool: (tool) =>
                  setState(() => _tabletWorkbenchTool = tool),
              swapped: _tabletWorkbenchSwapped,
              onToggleSwap: _toggleTabletSwap,
              onClose: () =>
                  _toggleTabletWorkbench(layoutTier, forceOpen: false),
              liveSubAgents: _liveSubAgentsNotifier,
              leadTitle: _activeSession?.title ?? _workspaceName,
              leadModel: widget.settings.value.effectiveProvider?.model ?? '',
              leadRunning: _busy,
              viewingSubAgentId: _viewingSubAgentId,
              sharedTasks: _planSteps ?? const <String>[],
              sharedDone: _planDone,
              sharedActive: _planActive,
              sharedCancelled: _planCancelled,
              onSelectLead: () {
                if (_viewingSubAgentId != null) {
                  setState(() => _viewingSubAgentId = null);
                  _scrollToBottom(force: true, settle: true);
                }
              },
              onOpenSubAgent: _openSubAgentScreen,
              workspaceName: _activeWorkspace?.name,
              workspacePath: _activeWorkspace?.path,
            );

            mainBody = _buildTabletSplitBody(
              chatBody: chatBody,
              workbenchPane: workbenchPane,
            );
          }

          if (!isTablet) return mainBody;

          // 平板保留左右边缘滑动呼出侧边栏与右侧工作台的手势
          return Stack(
            children: [
              mainBody,
              if (!tabletLeftVisible)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 36,
                  child: GestureDetector(
                    key: const Key('tablet-left-edge-swipe'),
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragUpdate: (details) {
                      if (details.delta.dx > 12) {
                        _toggleTabletLeft(layoutTier, forceOpen: true);
                      }
                    },
                    onHorizontalDragEnd: (details) {
                      if ((details.primaryVelocity ?? 0) > 220) {
                        _toggleTabletLeft(layoutTier, forceOpen: true);
                      }
                    },
                  ),
                ),
              if (!_tabletWorkbenchOpen)
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: 36,
                  child: GestureDetector(
                    key: const Key('tablet-right-edge-swipe'),
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragUpdate: (details) {
                      if (details.delta.dx < -12) {
                        _toggleTabletWorkbench(layoutTier, forceOpen: true);
                      }
                    },
                    onHorizontalDragEnd: (details) {
                      if ((details.primaryVelocity ?? 0) < -220) {
                        _toggleTabletWorkbench(layoutTier, forceOpen: true);
                      }
                    },
                  ),
                ),
            ],
          );
        },
      ),
    ),
            ),
          ],
        ),
            );
          },
        ),
    ),
    );
  }

  /// 构建平板态「主槽 + 可拖拽分割条 + 副槽」双区挤压布局，支持中右互换。
  Widget _buildTabletSplitBody({
    required Widget chatBody,
    required Widget workbenchPane,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const dividerW = 16.0;
        final totalW = constraints.maxWidth;
        final usable = math.max(0.0, totalW - dividerW);
        if (usable < 480) {
          final half = usable / 2;
          return Row(
            key: const Key('tablet-split-row'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: half,
                child: _tabletWorkbenchSwapped ? workbenchPane : chatBody,
              ),
              AdaptiveSplitDivider(
                onDragDelta: (_) {},
                onDoubleTap: () => setState(
                  () => _tabletWorkbenchFraction =
                      AdaptiveLayout.defaultWorkbenchFraction,
                ),
              ),
              SizedBox(
                width: half,
                child: _tabletWorkbenchSwapped ? chatBody : workbenchPane,
              ),
            ],
          );
        }

        final minSecondary = math.min(
          AdaptiveLayout.minSecondaryPaneWidth,
          usable * 0.35,
        );
        final minPrimary = math.min(
          AdaptiveLayout.minPrimaryPaneWidth,
          usable * 0.35,
        );
        final maxSecondary = math.max(minSecondary, usable - minPrimary);
        final secondaryW = (usable * _tabletWorkbenchFraction)
            .clamp(minSecondary, maxSecondary);
        final primaryW = usable - secondaryW;

        return Row(
          key: const Key('tablet-split-row'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              key: const Key('tablet-primary-slot'),
              width: primaryW,
              child: _tabletWorkbenchSwapped ? workbenchPane : chatBody,
            ),
            AdaptiveSplitDivider(
              onDragDelta: (dx) {
                if (usable <= 0) return;
                final nextSecondary =
                    (secondaryW - dx).clamp(minSecondary, maxSecondary);
                setState(() {
                  _tabletWorkbenchFraction =
                      (nextSecondary / usable).clamp(0.22, 0.68);
                });
              },
              onDoubleTap: () => setState(
                () => _tabletWorkbenchFraction =
                    AdaptiveLayout.defaultWorkbenchFraction,
              ),
            ),
            SizedBox(
              key: const Key('tablet-secondary-slot'),
              width: secondaryW,
              child: _tabletWorkbenchSwapped ? chatBody : workbenchPane,
            ),
          ],
        );
      },
    );
  }

  /// 右侧工作台 → 二级抽屉的标准动效编排：
  /// 1) 等待右侧边栏收起完成（~220ms），再弹出二级抽屉；
  /// 2) 若用户点二级抽屉的返回箭头（返回 `'back'`），待抽屉下滑关闭（~180ms）后重开右侧边栏；
  /// 3) 若用户下滑或点关闭/蒙层，正常关闭不再重开侧边栏。
  Future<void> _openFromWorkbench(Future<String?> Function() openSheet) async {
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted) return;
    final res = await openSheet();
    if (!mounted) return;
    if (res == 'back') {
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (!mounted) return;
      _scaffoldKey.currentState?.openEndDrawer();
    }
  }

  /// 切换到指定子智能体的全屏视图并滚动到底部。
  void _openSubAgentScreen(SubAgentRunItem item) {
    setState(() {
      if (!_liveSubAgents.any((x) => x.id == item.id)) {
        _liveSubAgents.add(item);
        _syncSubAgentsNotifier();
      }
      _viewingSubAgentId = item.id;
    });
    _scrollToBottom(force: true, settle: true);
    if (item.summary.isEmpty &&
        item.steps.isEmpty &&
        item.streamText.isEmpty) {
      unawaited(_hydrateHsrSubAgent(item.id));
    }
  }

  /// 从 HSR 本地持久化库回填子智能体的真实步骤、消息与提交结果。
  Future<void> _hydrateHsrSubAgent(String agentId) async {
    final sid = _activeSessionId;
    if (sid == null || sid.isEmpty) return;
    try {
      final ctrl = await SubAgentController.open(
        sid,
        workspace: _activeWorkspace?.path,
      );
      final details = await ctrl.details(agentId);
      final toolsRaw = (details['工具'] as List? ?? const <Object?>[]);
      final steps = <SubAgentStepLog>[
        for (final row in toolsRaw.whereType<Map>())
          SubAgentStepLog(
            status: (row['status'] ?? 'done').toString(),
            tool: (row['tool_name'] ?? '').toString(),
            detail: (row['arguments_json'] ?? '').toString(),
            result: (row['output_text'] ?? row['error_message'])?.toString(),
          ),
      ];
      final historyRows = (details['历史执行'] as List? ?? const <Object?>[])
          .whereType<Map>()
          .toList();
      final submitted = historyRows
          .map((r) => (r['submitted_result'] ?? '').toString().trim())
          .where((s) => s.isNotEmpty)
          .lastOrNull;
      final messagesRaw = (details['消息'] as List? ?? const <Object?>[])
          .whereType<Map>()
          .toList();
      final msgText = messagesRaw
          .map((r) => (r['content'] ?? '').toString().trim())
          .where((s) => s.isNotEmpty)
          .join('\n\n');
      final finalSummary = (submitted != null && submitted.isNotEmpty)
          ? submitted
          : msgText;
      if (!mounted) return;
      final idx = _liveSubAgents.indexWhere((x) => x.id == agentId);
      if (idx < 0) return;
      final prev = _liveSubAgents[idx];
      setState(() {
        _liveSubAgents[idx] = prev.copyWith(
          steps: steps.isNotEmpty ? steps : prev.steps,
          toolCalls: steps.length,
          summary: finalSummary.isNotEmpty ? finalSummary : prev.summary,
          currentAction: finalSummary.isNotEmpty
              ? '已完成 · ${steps.length} 次工具'
              : prev.currentAction,
        );
        _syncSubAgentsNotifier();
      });
    } catch (_) {
      // 非 HSR 子代理或本地库未就绪时保持现状
    }
  }

  /// 当前视口应展示的消息源：主会话用 `_messages`，切进子智能体后把该子智能体的
  /// 思考/正文汇报/工具调用(含 diff)/直接对话/最终总结实时投影为同款 [HMessage] 列表，
  /// 直接复用主页的 `MessageRow`、`ListView.builder`、左右侧边栏与顶栏指标。
  List<HMessage> get _activeMessages {
    final sub = _activeSubAgent;
    if (sub == null) return _messages;
    return _buildSubAgentMessages(sub);
  }

  /// 将子智能体的思考、流式文本、工具步骤与总结投影为消息列表。
  List<HMessage> _buildSubAgentMessages(SubAgentRunItem sub) {
    final out = <HMessage>[];
    // 1) 思考与流式正文汇报（复用主会话 HStepStream）
    final hasThought = sub.thoughtText.trim().isNotEmpty;
    final hasStream = sub.streamText.trim().isNotEmpty;
    if (hasThought || (sub.running && hasStream)) {
      out.add(
        HStepStream(
          id: 'sub-stream-${sub.id}',
          stepId: 'sub-stream-${sub.id}',
          reasoning: sub.thoughtText,
          text: sub.running ? sub.streamText : '',
          finished: !sub.running,
          status: sub.running ? 'ok' : (sub.ok ? 'ok' : 'error'),
        ),
      );
    }

    // 2) 工具调用 / 团队交付 / 用户直接消息（配对 tool_start 与 tool_done/error 渲染真实 HToolCall + Diff）
    final openTools = <String, List<int>>{};
    var seq = 0;
    for (final step in sub.steps) {
      seq++;
      if (step.status == 'user_message') {
        out.add(
          HUserMessage(
            id: 'sub-user-${sub.id}-$seq',
            text: step.detail,
          ),
        );
        continue;
      }
      if (step.status == 'handoff') {
        out.add(
          HToolCall(
            id: 'sub-handoff-${sub.id}-$seq',
            tool: 'team_handoff',
            args: <String, String>{'summary': step.detail},
            result: step.detail,
            status: ToolStatus.success,
          ),
        );
        continue;
      }
      if (step.status == 'tool_start') {
        final callIdx = out.length;
        out.add(
          HToolCall(
            id: 'sub-tool-${sub.id}-$seq',
            tool: step.tool,
            args: step.args.isNotEmpty
                ? step.args
                : (step.detail.isNotEmpty
                    ? <String, String>{'path': step.detail}
                    : const <String, String>{}),
            status: ToolStatus.running,
          ),
        );
        openTools.putIfAbsent(step.tool, () => <int>[]).add(callIdx);
        continue;
      }
      if (step.status == 'tool_done' || step.status == 'tool_error') {
        final ok = step.status == 'tool_done';
        final bucket = openTools[step.tool];
        if (bucket != null && bucket.isNotEmpty) {
          final idx = bucket.removeAt(0);
          final prev = out[idx] as HToolCall;
          out[idx] = prev.copyWith(
            result: step.result ?? step.detail,
            status: ok ? ToolStatus.success : ToolStatus.failure,
          );
        } else {
          out.add(
            HToolCall(
              id: 'sub-tool-${sub.id}-$seq',
              tool: step.tool,
              args: const <String, String>{},
              result: step.result ?? step.detail,
              status: ok ? ToolStatus.success : ToolStatus.failure,
            ),
          );
        }
      }
    }

    // 3) 最终汇报总结（复用主会话 HAssistantMessage，自动支持 Markdown 与 3×2 图片宫格）
    if (!sub.running && sub.summary.trim().isNotEmpty) {
      out.add(
        HAssistantMessage(
          id: 'sub-summary-${sub.id}',
          text: sub.summary,
        ),
      );
    } else if (sub.running && out.isEmpty) {
      out.add(
        HStepStream(
          id: 'sub-init-${sub.id}',
          stepId: 'sub-init-${sub.id}',
          reasoning: '',
          text: sub.currentAction.isNotEmpty ? sub.currentAction : tr('正在执行…'),
          finished: false,
        ),
      );
    }
    return out;
  }

  /// **单条消息的渲染** —— 从 `ListView.builder` 里抽出来（2026-10-23）。
  ///
  /// 抽出来的唯一原因：[_buildDisplayRow] 有**两个**分支（单条 / 折叠组展开），
  /// 两边都要渲染同一种 `MessageRow`。复制一份参数表就等于制造第二份真相 ——
  /// 以后加一个回调（比如"重试"）必然漏掉一边。
  Widget _messageRow(HMessage m) {
    if (m is HToolCall &&
        (m.tool == 'spawn_agents' || m.tool == 'delegate_task')) {
      final isRunning = m.status == ToolStatus.running;
      final parsedFromResult = parseSubAgentsFromToolResult(
        m.result,
        args: m.args,
      );
      // 优先展示实时流式快照（含思考/正文/全部步骤），历史会话回退用工具结果 JSON 解析。
      final items = isRunning
          ? _liveSubAgents
          : (parsedFromResult.isNotEmpty
              ? [
                  for (final p in parsedFromResult)
                    _liveSubAgents.firstWhere(
                      (live) => live.id == p.id,
                      orElse: () => p,
                    ),
                ]
              : _liveSubAgents);
      return SubAgentDelegationCard(
        running: isRunning,
        items: items,
        onOpenSubAgent: _openSubAgentScreen,
      );
    }
    final row = MessageRow(
        message: m,
        metrics: m is HAssistantMessage ? _metrics[m.id] : null,
        // ★ 工作步骤展示档位 —— 直接驱动工具卡片的渲染密度
        stepDetail: widget.settings.value.stepDetail,
        // ★ 回答末尾的操作行（2026-10-13）
        timestamp: m is HAssistantMessage ? _tsOf(m.id) : null,
        feedback: _feedback[m.id],
        // ★ 2026-10-22 用户要求：**再点一次要能取消**。
        //   以前点了就锁死（`= f`），点错改不回来。
        //   现在：点同一个 ⇒ 置空取消；点另一个 ⇒ 切换。
        onFeedback: (f) => setState(() {
          _feedback[m.id] = _feedback[m.id] == f ? null : f;
        }),
        onBranch: () => unawaited(_branchFrom(m)),
        // ★ 编辑重发（2026-10-13；2026-12-10 修复：连同图片/文件附件一并恢复到输入框）：
        onEdit: (text) {
          _restoreMessageToInput(
            text,
            m is HUserMessage ? m.attachments : const <HAttachment>[],
          );
        },
        // ★ 2026-12-10：长按用户消息「撤销到此消息」—— 回滚 AI 文件改动并回退对话
        onRevert: m is HUserMessage && _activeSubAgent == null
            ? () => unawaited(_revertToMessage(m))
            : null,
      );
    if (m is HAssistantMessage && m.text.contains('heracles-feature-spec')) {
      final spec =
          DeclarativeFeatureEngine.tryExtractSpecFromMarkdown(m.text);
      if (spec != null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            row,
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: CustomFeatureTrialCard(
                spec: spec,
                onContinueEdit: () {
                  setState(() {
                    _customModeActive = true;
                    _customModeEditingFeatureId = spec.id;
                  });
                  _inputCtrl.text = '修改「${spec.title}」：';
                  _inputCtrl.selection = TextSelection.collapsed(
                    offset: _inputCtrl.text.length,
                  );
                },
              ),
            ),
          ],
        );
      }
    }
    return row;
  }

  /// 处理 `create_pet_sprite` 工具返回结果：
  /// · `pet_sprite_from_image`：读取用户最近发送的参考图字节，原生高精度去底像素化为 32x32 精灵；
  /// · `pet_sprite_created`：直接解析模型生成的像素矩阵 JSON；
  /// · 无论哪种方式，同步导出 512x512 清晰无抗锯齿预览 PNG 并挂回工具卡片，支持对话内直看与点开查看大图。
  Future<void> _applyCreatedPetSprite(
    String? rawResult, {
    String? toolMessageId,
  }) async {
    if (rawResult == null || rawResult.trim().isEmpty) return;
    try {
      final decoded = jsonDecode(rawResult);
      if (decoded is! Map || decoded['ok'] != true) return;
      final action = decoded['action']?.toString() ?? '';

      PetSprite? sprite;
      if (action == 'pet_sprite_from_image') {
        final id = (decoded['id'] ?? '').toString().trim();
        final name = (decoded['name'] ?? '自定义宠物').toString().trim();
        final rawGrid = decoded['grid_size'];
        final gridSize = (rawGrid is num ? rawGrid.toInt() : 32).clamp(24, 40);
        String? imagePath;
        for (var i = _messages.length - 1; i >= 0; i--) {
          final msg = _messages[i];
          if (msg is HUserMessage) {
            for (final a in msg.attachments.reversed) {
              if (a.isImage && a.path.isNotEmpty && File(a.path).existsSync()) {
                imagePath = a.path;
                break;
              }
            }
          }
          if (imagePath != null) break;
        }
        if (imagePath == null) {
          if (mounted) showIosToast(context, tr('未找到参考图片文件'));
          return;
        }
        final rawBytes = await File(imagePath).readAsBytes();
        sprite = await pixelizeImageToPetSprite(
          rawBytes,
          id: id.isNotEmpty
              ? id
              : 'custom-${DateTime.now().millisecondsSinceEpoch}',
          name: name.isEmpty ? '自定义宠物' : name,
          gridSize: gridSize,
        );
        if (sprite == null) {
          if (mounted) showIosToast(context, tr('图片像素化失败'));
          return;
        }
      } else {
        sprite = PetSprite.tryParseFromToolResult(rawResult);
      }

      if (sprite == null) return;
      await widget.settings.saveCustomPetSprite(sprite);

      // 导出 512×512 无抗锯齿清晰预览大图 PNG
      String? previewPath;
      final wsPath = _activeWorkspace?.path;
      if (wsPath != null && wsPath.trim().isNotEmpty) {
        final pngBytes = await renderPetSpriteToPng(sprite, size: 512);
        if (pngBytes != null && pngBytes.isNotEmpty) {
          final dir = Directory(
            '$wsPath${Platform.pathSeparator}.heracles${Platform.pathSeparator}pet_previews',
          );
          if (!dir.existsSync()) dir.createSync(recursive: true);
          final safeId = sprite.id.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
          final file = File('${dir.path}${Platform.pathSeparator}$safeId.png');
          await file.writeAsBytes(pngBytes, flush: true);
          previewPath = file.path;
        }
      }

      if (previewPath != null && toolMessageId != null && mounted) {
        final enriched = Map<String, dynamic>.from(decoded)
          ..['preview_path'] = previewPath
          ..['sprite_name'] = sprite.name;
        final enrichedJson = jsonEncode(enriched);
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == toolMessageId);
          if (idx >= 0 && _messages[idx] is HToolCall) {
            _messages[idx] = (_messages[idx] as HToolCall).copyWith(
              result: enrichedJson,
            );
          }
        });
      }

      if (mounted) {
        showIosToast(context, '${tr('已切换宠物')}：${sprite.name}');
      }
    } catch (_) {}
  }

  /// 把某条用户消息的文字与所含附件（图片、文件）完整恢复到输入框。
  void _restoreMessageToInput(String text, List<HAttachment> attachments) {
    _inputCtrl.text = text;
    _inputCtrl.selection =
        TextSelection.fromPosition(TextPosition(offset: text.length));
    if (attachments.isEmpty) return;
    final restored = <HAttachment>[];
    var missing = 0;
    for (final a in attachments) {
      if (a.path.isNotEmpty && File(a.path).existsSync()) {
        restored.add(a);
      } else {
        missing++;
      }
    }
    setState(() {
      _attachments
        ..clear()
        ..addAll(restored);
    });
    if (missing > 0 && mounted) {
      showIosToast(
        context,
        '已恢复 ${restored.length} 个附件（$missing 个原文件已不存在）',
      );
    }
  }

  /// 长按用户消息「撤销到此消息」：
  /// 1) 如有运行中任务先停止；
  /// 2) 预览将恢复/清理的工作区文件数并弹确认抽屉；
  /// 3) 确认后恢复工作区文件到该消息发送前的快照，并回退对话到该消息之前、
  ///    同时把该消息的文字与附件放回输入框，方便修改重发。
  Future<void> _revertToMessage(HUserMessage target) async {
    final ws = _activeWorkspace;
    if (ws == null) return;
    final cut = _messages.indexOf(target);
    if (cut < 0) return;

    if (_busy) {
      await _stopRun();
    }
    if (!mounted) return;

    final sid = _activeSessionId;
    final turnIdx = _messages.sublist(0, cut).whereType<HUserMessage>().length;
    final preview = (sid != null && sid.isNotEmpty)
        ? await _checkpoints.previewRestore(
            workspacePath: ws.path,
            sessionId: sid,
            turnIndex: turnIdx,
          )
        : null;
    if (!mounted) return;

    final h = Hue.of(context);
    final summaryText = preview == null
        ? tr('此历史消息暂无工作区文件快照，将回退对话到此消息前并把内容与附件放回输入框。')
        : (preview.hasChanges
            ? '将恢复 ${preview.willRestore} 个文件'
                '${preview.willDelete > 0 ? '、删除 ${preview.willDelete} 个新建文件' : ''}'
                '，并回退对话到此消息前。'
            : tr('工作区文件未发生变化，将回退对话到此消息前并把内容与附件放回输入框。'));

    final confirmed = await showHSheet<bool>(
      context,
      title: tr('撤销到此消息'),
      builder: (sheetCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            summaryText,
            style: TextStyle(fontSize: kBodySize, color: h.text, height: 1.5),
          ),
          const SizedBox(height: HSpace.lg),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(sheetCtx).pop(false),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: h.surfaceAlt,
                      borderRadius: BorderRadius.circular(HRadius.md),
                      border: Border.all(color: h.border),
                    ),
                    child: Text(
                      tr('取消'),
                      style: TextStyle(fontSize: kBodySize, color: h.text),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: HSpace.sm),
              Expanded(
                child: GestureDetector(
                  key: const Key('confirm-revert-message-btn'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(sheetCtx).pop(true),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: h.text,
                      borderRadius: BorderRadius.circular(HRadius.md),
                    ),
                    child: Text(
                      tr('确认撤销'),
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
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    // 1. 回滚工作区文件
    CheckpointDiffPreview? restored;
    if (sid != null && sid.isNotEmpty && preview != null) {
      restored = await _checkpoints.restoreToTurn(
        workspacePath: ws.path,
        sessionId: sid,
        turnIndex: turnIdx,
      );
    }

    // 2. 回退会话到 target 之前（遵循 append-only：以 target 之前的消息新建分支会话）
    final prefix = _messages.sublist(0, cut);
    if (prefix.isEmpty) {
      await _newSession(ws.id);
    } else {
      final title = prefix
              .whereType<HUserMessage>()
              .map((e) => e.text)
              .firstOrNull ??
          tr('新会话');
      final newId = await _bridge.seedBranch(
        workspacePath: ws.path,
        title: title.length > 24 ? '${title.substring(0, 24)}…' : title,
        treeUri: ws.treeUri,
        entries: [
          for (final old in prefix)
            ...[
              if (old is HStepStream &&
                  (old.reasoning.isNotEmpty || old.text.isNotEmpty))
                {
                  'role': 'step',
                  'text': old.text,
                  'think': old.reasoning,
                  'stepId': old.stepId,
                  'title': old.title,
                  if (old.index != null) 'i': old.index.toString(),
                  'stage': old.status ?? StepStage.ok.wire,
                  if (old.durationMs != null) 'ms': old.durationMs.toString(),
                },
              if (old is HUserMessage)
                {
                  'role': 'user',
                  'text': old.text,
                }
              else if (old is HAssistantMessage)
                {
                  'role': 'assistant',
                  'text': old.text,
                },
            ],
        ],
      );
      if (!mounted) return;
      if (newId != null) {
        if (sid != null && sid.isNotEmpty) {
          await _checkpoints.copyPrefixCheckpoints(
            workspacePath: ws.path,
            fromSessionId: sid,
            toSessionId: newId,
            beforeTurnIndex: turnIdx,
          );
        }
        _invalidateSessionCache();
        await _reload();
        _switchContext();
        setState(() {
          _activeSessionId = newId;
          _messages
            ..clear()
            ..addAll(prefix);
        });
      }
    }

    if (!mounted) return;
    // 3. 把目标消息的文字和附件恢复到输入框，方便用户直接修改重发
    _restoreMessageToInput(target.text, target.attachments);
    _scrollToBottom(force: true, settle: true);

    final toastMsg = (restored != null && restored.hasChanges)
        ? '已撤销：恢复 ${restored.willRestore} 个文件'
            '${restored.willDelete > 0 ? '，清理 ${restored.willDelete} 个新建文件' : ''}'
        : tr('已撤销到此消息');
    showIosToast(context, toastMsg);
  }

  /// **折叠后的显示行**（2026-10-23，用户要求）。
  ///
  /// ## 用户原话
  ///
  /// > 「调用工具太多了，我往下翻全是调用工具，导致观感不好，所以要你做一个折叠。
  /// >   就是默认是图片这样合并」
  ///
  /// ## 规则
  ///
  /// · **只合并工具行**（`HToolCall`），且必须**连续**；
  /// · 连续 **≥2** 条才折叠 —— 单独一条工具行信息量正好，折起来反而多点一次；
  /// · 「分析 / 思考」行（`HStepStream`）**不参与**合并：它是正文汇报的载体，
  ///   折进去会让"每轮都有汇报"这件事看不见；
  /// · 其它任何消息（用户 / 回答 / 变更卡 / 被拦截）都是**边界**，会打断一组。
  List<_DisplayRow> get _displayRows {
    final out = <_DisplayRow>[];
    final inSubAgent = _activeSubAgent != null;
    final msgs = _activeMessages;

    // ★ 2026-11-26（用户反馈「间距很大」+ 截图里同一段话出现两次）：
    //   真机重复的是「**步骤正文汇报**」与「**最终回答**」这一对 ——
    //   前者由 `HStepStream`（stream_step）渲染，后者是 `HAssistantMessage`。
    //   列表层按"助手消息相邻同文"去重盖不到它（类型不同）。
    //   这里先把所有助手消息的正文收成集合，随后跳过"正文与某条回答逐字相同"的步骤行。
    //   判定保守：只比去空白后的全文相等，且要求长度 ≥ 12，避免把短句/常用语误吞。
    final answerTexts = <String>{
      for (final m in msgs)
        if (m is HAssistantMessage && m.text.trim().length >= 12) m.text.trim(),
    };

    // ★ 2026-10-23：压缩提示插在"事件到达时"的对话位置（不能堆到最后）。
    //   `anchor` = 事件到达时 `_messages.length` ⇒ 提示出现在消息 `anchor-1` 之后。
    //   事件可能在 run 中间到达（框架每轮循环开头检查），所以必须按到达位置插。
    var note = 0;
    void flushNotes(int at) {
      if (inSubAgent) return;
      while (note < _compressedNotes.length &&
          _compressedNotes[note].anchor <= at) {
        out.add(_ContextCompressedRow(_compressedNotes[note]));
        note++;
      }
    }

    final isMinimalDetail =
        widget.settings.value.stepDetail == StepDetail.minimal;

    bool isCollapsibleThinking(HMessage msg) {
      if (msg is! HStepStream || !msg.finished) return false;
      final body = msg.text.trim();
      return body.isEmpty || (body.length >= 12 && answerTexts.contains(body));
    }

    var i = 0;
    while (i < msgs.length) {
      flushNotes(i);
      final m = msgs[i];
      if ((m is HToolCall &&
              m.tool != 'spawn_agents' &&
              m.tool != 'delegate_task') ||
          isCollapsibleThinking(m)) {
        var j = i;
        while (j < msgs.length &&
            ((msgs[j] is HToolCall &&
                    (msgs[j] as HToolCall).tool != 'spawn_agents' &&
                    (msgs[j] as HToolCall).tool != 'delegate_task') ||
                isCollapsibleThinking(msgs[j]))) {
          j++;
        }
        final visibleItems = <HMessage>[];
        final toolCalls = <HToolCall>[];
        for (var k = i; k < j; k++) {
          final item = msgs[k];
          if (item is HToolCall) {
            if (item.tool == 'render_html_to_image') continue;
            visibleItems.add(item);
            toolCalls.add(item);
          } else if (item is HStepStream) {
            if (item.reasoning.trim().isNotEmpty) {
              visibleItems.add(item);
            }
          }
        }
        // ★ 精简模式（StepDetail.minimal）：以每一次「正文汇报」为轮次边界，
        //   本轮正文汇报上方产生的所有工具调用（哪怕只有 1 个）统一收进收缩态工具组。
        final shouldGroup = toolCalls.isNotEmpty &&
            (isMinimalDetail ? true : visibleItems.length >= 2);
        if (shouldGroup) {
          out.add(_ToolGroupRow(
            anchor: i,
            items: visibleItems,
            calls: toolCalls,
          ));
        } else {
          for (final item in visibleItems) {
            out.add(_SingleRow(item));
          }
        }
        i = j;
      } else {
        // ★ 2026-11-26：**步骤正文汇报**与最终回答同文 ⇒ 只保留回答（步骤行不画）。
        //   这是用户截图里"同一段总结出现两遍 + 中间一大片空白"的根因。
        if (m is HStepStream) {
          final body = (m.text).trim();
          // ★ 2026-11-26：**空步骤行不占位**。真机上连续工具调用之间那一大片空白，
          //   就是这些"既没有思考也没有正文"的步骤行：它们各占一行高度（32dp）
          //   却画不出任何内容，视觉上全是空隙。
          //   注意：`finished == false` 的**进行中**步骤要保留（那是"正在分析"的进度条）。
          if (body.isEmpty &&
              m.reasoning.trim().isEmpty &&
              m.finished) {
            i++;
            continue;
          }
          if (body.length >= 12 && answerTexts.contains(body)) {
            i++;
            continue;
          }
        }
        if (_isDuplicateAssistant(out, m)) {
          i++;
          continue;
        }
        out.add(_SingleRow(m));
        i++;
      }
    }
    // 兜底：消息可能被删过（进度占位行等）⇒ 锚点可能 ≥ 当前长度，
    // 剩下的提示补在末尾，**绝不静默丢**（用户看不到 = 等于没做）。
    while (!inSubAgent && note < _compressedNotes.length) {
      out.add(_ContextCompressedRow(_compressedNotes[note]));
      note++;
    }
    return out;
  }

  /// 相邻的**同文助手消息**是否该被丢弃（2026-11-26）。
  ///
  /// 判定极其保守：只有"上一条已输出的行恰好也是助手消息、且去掉首尾空白后
  /// 文本逐字相同"才算重复。中间隔了工具行/用户消息/压缩提示都不算 ——
  /// 那种情况多半是模型真的说了两次，不能替用户吞掉内容。
  bool _isDuplicateAssistant(List<_DisplayRow> out, HMessage m) {
    if (m is! HAssistantMessage) return false;
    if (out.isEmpty) return false;
    final last = out.last;
    if (last is! _SingleRow) return false;
    final prev = last.message;
    if (prev is! HAssistantMessage) return false;
    final a = prev.text.trim();
    final b = m.text.trim();
    return a.isNotEmpty && a == b;
  }

  /// 根据显示行类型构建单条消息、折叠工具组或上下文压缩提示卡片。
  Widget _buildDisplayRow(_DisplayRow row, Hue h) {
    switch (row) {
      case _SingleRow(:final message):
        return _messageRow(message);
      case _ToolGroupRow(:final anchor, :final items, :final calls):
        assert(anchor >= 0);
        final isExpanded = _expandedToolGroups.contains(anchor);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ToolGroupRow(
              tools: [for (final c in calls) c.tool],
              expanded: isExpanded,
              failed: calls.any((c) => c.status == ToolStatus.failure),
              running: calls.any((c) => c.status == ToolStatus.running),
              onToggle: () => setState(() {
                if (isExpanded) {
                  _expandedToolGroups.remove(anchor);
                } else {
                  _expandedToolGroups.add(anchor);
                }
              }),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: isExpanded
                  ? Padding(
                      padding: const EdgeInsets.only(left: 12, top: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [for (final item in items) _messageRow(item)],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        );
      case _ContextCompressedRow(:final note):
        return _contextCompressedRow(h, note);
    }
  }

  /// **「上下文已压缩」轻量提示行**（2026-10-23，用户要求压缩机制可见）。
  ///
  /// ## 为什么必须让用户看见
  ///
  /// 压缩是**有损**的（老消息被摘要，细节丢了）。静默压缩的后果只有两种：
  /// 模型"突然忘了前面说的事"，或者用户压根不知道发生过 —— 前者会被当成
  /// "模型变笨"。所以这里明确写一句"压缩了 + 任务继续"。
  ///
  /// ## 视觉：轻量，不抢"最终回答"的权重
  ///
  /// 不是卡片、不可点、单行小字弱色 —— 只告知，不打断阅读。
  /// 用 `FittedBox(scaleDown)` 保证**永远单行**：窄屏/大数字时整体缩一点，
  /// 而不是折行或省略掉"任务继续"。
  ///
  /// ## 左侧几何：与「分析/思考」行逐像素对齐（用户专门报过对齐问题）
  ///
  /// 分析行 = `kStepRowHPad` + 箭头槽（`kStepRowArrowSize` + `kStepRowArrowGap`）
  /// + 状态槽（`kStepRowStatusSize` + `kStepRowStatusGap`）+ 文字。
  /// 本行不需要展开（没有箭头），所以先用**空白**占掉箭头槽，小图标放进状态槽
  /// ⇒ 文字起点与分析行完全一致。
  /// **「上下文已压缩」—— 按*工具卡*的样式展示**（2026-11-05 用户要求）。
  ///
  /// 用户原话：「压缩需要像工具一样展示，它可以像一个工具」。
  /// 之前是一行淡色小字，用户在自己跑任务时**根本看不出压缩有没有发生**。
  ///
  /// 现在的信息层级（与工具卡一致）：
  /// · 头行：图标 + 「压缩上下文」 + 右侧 `条数 前→后`
  /// · 正文行：`tokens 前 → 后`（估算值，带 `~`），并说明"任务继续"
  ///
  /// ⚠️ 不做"一定变少"的假设：摘要本身也占 token，`after` 可能更大。
  Widget _contextCompressedRow(Hue h, _ContextCompressedNote note) {
    final bm = note.beforeMessages;
    final am = note.afterMessages;
    final bt = note.beforeTokens;
    final at = note.afterTokens;
    final countText = (bm != null && am != null) ? '$bm → $am 条' : '';
    final tokenText = (bt != null && at != null && bt > 0 && at > 0)
        ? '~${formatTokensCompact(bt)} → ~${formatTokensCompact(at)}'
        : '';

    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: kStepRowHPad, vertical: 4),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          border: Border.all(color: h.border),
          borderRadius: BorderRadius.circular(HRadius.sm),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(CupertinoIcons.archivebox,
                size: 17, color: h.textDim),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(tr('压缩上下文'),
                          style: TextStyle(
                              fontSize: kBodySize,
                              fontWeight: FontWeight.w600,
                              color: h.text)),
                      const Spacer(),
                      if (countText.isNotEmpty)
                        Text(countText,
                            style: TextStyle(
                                fontSize: kBodySize, color: h.textFaint)),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [
                      if (tokenText.isNotEmpty) tokenText,
                      '老内容已收进摘要，任务继续',
                    ].join(' · '),
                    style: TextStyle(fontSize: kBodySize, color: h.textDim),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// **ask_user 弹窗**（2026-10-16 引入；**2026-10-21 改为选项式多题**）。
  ///
  /// ## 用户要求（原话）
  ///
  /// > 「ask 要是选项点击的，不是要我直接在下面输入，一般是 1、2、3、4 等等几个选项，
  /// >   可以多选，单选，是 LLM 根据任务决定，可以一次发多个 ask，回答完自动下一个问题，
  /// >   下面可以点击上一题和下一题。」
  ///
  /// ## 实现要点（逐条对上）
  ///
  /// | 要求 | 落点 |
  /// |---|---|
  /// | 点选项（或自填） | 每题渲染**可点的选项卡片**；末尾固定一个「其他…」可自填 |
  /// | 1/2/3/4 编号 | 每个选项前显示序号 |
  /// | 单选 / 多选 | `multi` 由**模型**给，UI 只是照着渲染（不猜） |
  /// | 一次多个 ask | `questions` 是**列表**，逐题作答 |
  /// | 答完自动下一个 | 单选选中后**自动跳下一题**（多选要手动点"下一题"，因为可能要选多个） |
  /// | 上一题 / 下一题 | 底部导航按钮，带进度指示（`2/5`） |
  ///
  /// ## ★「其他…」+ 自填（2026-10-23，用户原话）
  ///
  /// > 「单选或多选，**或者选其他，然后自己填**」
  ///
  /// · 每题选项**末尾**追加「其他…」；选中后展开 `CupertinoTextField`
  /// · 提交时把**用户填的原文**作为该题答案（不是"其他"两个字）；留空 = 未作答
  /// · 多选时「其他」可与普通选项**共存**；单选时它与普通选项互斥
  ///   （选「其他」不自动跳题 —— 用户还没填）
  ///
  /// ## 边界（安全默认）
  ///
  /// · **跳过** ⇒ 该题不进答案 map（模型看到「未回答」），而不是编一个答案
  /// · **放弃弹层** ⇒ 同跳过，但**已答的题仍然回传**（别浪费用户已做的选择）；
  ///   且必须先二次确认（弹层不许被返回键/遮罩静默关掉）
  /// · 题目结构非法（`questions` 为空）⇒ 走**降级**：把 `text` 当纯文本问题展示，
  ///   只给一个"知道了"按钮 —— 至少让用户知道模型在等什么，不能弹个空窗
  ///
  /// ★ 2026-10-29（第 4 条 P1）：选项式弹层本体已抽到
  ///   `widgets/bw_approval.dart` 的 `showAskGateSheet` —— 遮罩 / 返回键 /
  ///   键盘重排都要能被 widget 测试钉住。本方法只保留「降级分支 + 回传答案」。
  ///
  /// ★★ 2026-10-30 P0（重写）：**收起不等于未回答**。
  ///
  /// · 收到 `kAskUser` ⇒ 存 [PendingAsk] 并弹出（带已有草稿）；
  /// · 提交 / 跳过 ⇒ `replyAsk(answers)`，清空待答；
  /// · 收起（返回键 / 下拉）⇒ **不 replyAsk**，保留草稿，输入卡上方出现
  ///   常驻气泡（[PendingAsk] 驱动），点「回答」可原地恢复；
  /// · 同一 ask 不重复弹（已开着直接忽略）。
  Future<void> _showAskDialog(
    BuildContext context,
    List<Map<String, dynamic>>? questions,
    String fallbackText,
  ) async {
    if (_askSheetOpen) return; // 同一时刻只允许一个提问面板
    final qs = questions ?? const <Map<String, dynamic>>[];
    final pending =
        _pendingAsk ?? _PendingAsk(questions: qs, fallbackText: fallbackText);
    _pendingAsk = pending;
    _askSheetOpen = true;
    if (mounted) setState(() {});
    try {
      if (qs.isEmpty) {
        // 降级：老版本 Kotlin / 解析失败 —— 只显示题干，没有选项可点。
        // 「知道了」= 明确提交空答案；「暂时收起」= 只留气泡（可再看题干）。
        final acknowledged = await showBwConfirmSheet(
          context,
          title: tr('向你提问'),
          message: fallbackText.isEmpty
              ? tr('（模型提了一个问题，但内容为空）')
              : fallbackText,
          confirmLabel: tr('知道了'),
          cancelLabel: tr('暂时收起'),
        );
        if (!mounted) return;
        if (acknowledged) {
          await _submitAsk(const {});
        } else if (_pendingAsk != null) {
          _collapseAsk(pending, pending.draft);
        }
        return;
      }

      final result = await showAskGateSheet(
        context,
        questions: qs,
        initial: pending.draft,
      );
      if (!mounted) return;
      // 面板开着期间被 ask_closed / run 收尾清掉 ⇒ 迟到的结果一律作废，
      // 绝不补交答案（那是假信息）。
      if (_pendingAsk == null) return;
      if (result?.answers != null) {
        await _submitAsk(result!.answers!);
      } else {
        _collapseAsk(pending, result?.draft ?? pending.draft);
      }
    } finally {
      _askSheetOpen = false;
      if (mounted) setState(() {});
    }
  }

  /// 收起（不提交）：把草稿写回待答 + 轻提示；气泡由 build 按 `_pendingAsk` 渲染。
  void _collapseAsk(_PendingAsk pending, AskDraft draft) {
    if (!mounted) return;
    pending.applyDraft(draft);
    setState(() {});
    showIosToast(context, kAskCollapsedToast);
  }

  /// 提交答案：**先清气泡再回传**（气泡立刻消失，不等异步往返）。
  Future<void> _submitAsk(Map<String, List<String>> answers) async {
    final had = _pendingAsk;
    _pendingAsk = null;
    if (mounted) setState(() {});
    if (had == null) return; // 已被 ask_closed 清掉：不要补交迟到的答案
    await _bridge.replyAsk(answers);
  }

  /// 后端判提问结束（`ask_closed{outcome: timeout|aborted}`）或 run 收尾。
  ///
  /// 只清界面，**不 replyAsk** —— 超时/中止的"未回答"语义由后端负责。
  /// [outcome] 只用来给用户一句人话（等待超时 ≠ 用户主动中止）。
  void _onAskClosed(String? outcome) {
    if (_pendingAsk == null || !mounted) return;
    setState(() => _pendingAsk = null);
    // 面板还开着 ⇒ 直接关（`pop` 不受 PopScope 限制；maybePop 会走二次确认）
    if (_askSheetOpen) Navigator.of(context).pop();
    if (outcome == 'timeout') {
      showIosToast(context, tr('等待超时，已按「未回答」继续'));
    } else if (outcome == 'aborted') {
      showIosToast(context, tr('本次提问已中止'));
    }
  }

  /// 点常驻气泡 ⇒ 重新呼出同一个提问抽屉（草稿原样还原）。
  void _reopenPendingAsk() {
    final p = _pendingAsk;
    if (p == null) return;
    unawaited(_showAskDialog(context, p.questions, p.fallbackText));
  }

  // ---- ★ V0.4 续跑（#1，2026-11-02）----

  /// 收到 `run_stopped`：显示中断卡；自动续跑模式下满 3 轮弹确认。
  Future<void> _onRunStopped(AgentEvent e) async {
    final info = RunStopInfo.fromEvent(e);
    if (info == null || !mounted) return;
    setState(() => _runStop = info);
    // 自动续跑由 backend 固定跑满 3 轮；到上限后只显示中断卡，
    // 由用户点「继续」明确同意再消耗 token —— 不再弹自动确认。
  }

  /// 「继续」：当前会话 + 工作区仍在 ⇒ 以一条**可见的用户消息**“继续未完成的任务”
  /// 发起下一轮（手动续跑；自动续跑由 executor 内部 continuation 负责，不伪造用户消息）。
  Future<void> _continueRun() async {
    if (!mounted) return;
    if (_activeSessionId == null) {
      showIosToast(context, tr('当前还没有可续跑的会话记录'));
      return;
    }
    if (_activeWorkspace == null) {
      showIosToast(context, tr('请先选择一个工作区再继续'));
      return;
    }
    await _runAgent('继续未完成的任务');
  }

  /// 续跑模式：**固定自动 3 轮**（2026-11-02 用户裁定，不开放设置）。

  /// **权限档位变更**（2026-10-29 第 5 条 P1）。
  ///
  /// ## 为什么要专门一个方法
  ///
  /// 档位在 **run 开始那一刻**就被快照进执行器
  /// （`services/local_agent.dart` 的档位快照），运行中改档位**不影响**
  /// 正在跑的这一轮。旧实现只是 `setPermission(v)` 就完事 —— 用户切成
  /// 「完全访问」后看到弹窗还在问，会以为 App 没听他的（假信息）。
  ///
  /// ## 两步顺序（都不能反）
  ///
  /// 1. **先 `await setPermission(v)`**：只有档位**确认生效后**才谈提示。
  ///    「完全访问」要过二次确认（取消 ⇒ `onPicked` 根本不触发）；
  /// 2. **再判当前会话是否真有 run 在跑**：没在跑就是"立即生效"，
  ///    这时提示"下次运行生效"反而是假信息。
  Future<void> _onPermissionChanged(PermissionMode v) async {
    final from = widget.settings.value.permission;
    await widget.settings.setPermission(v);
    if (!mounted) return;
    // 用**写入后的真实值**判定（不拿 v 猜：设置层没变时不该提示）
    final applied = widget.settings.value.permission;
    if (!shouldShowRunTierNotice(
      from: from,
      to: applied,
      runInFlight: _currentSessionRunning,
    )) {
      return;
    }
    setState(() => _runTierNotice = true);
  }

  /// **危险操作审批弹窗**（2026-10-19）。
  ///
  /// 工具返回 `NeedsApproval`（今天 = `run_shell_command` 的命令守卫）时，
  /// Kotlin 侧已挂起等待。这里给用户**明确的决定入口**：
  ///
  /// · 允许 ⇒ `replyApproval(true)` ⇒ 重新执行该工具
  /// · 拒绝 / 点外面 / 系统返回 ⇒ `replyApproval(false)` ⇒ 作为失败回填给模型
  ///
  /// 无论走哪条路都必须回一个决定 —— 否则队列干等 10 分钟，
  /// 用户看到的是"任务卡死"，且模型得不到任何反馈。
  /// 「调整计划」（后端推荐路径，2026-10-25）：v1 不新增编辑 API ——
  /// 预填一条用户消息，用户补完发出去，模型用 write_todos 更新计划，
  /// 前端随即收到新的 plan_updated 完整帧。零新接口、天然一致。
  void _prefillPlanAdjust() {
    _inputCtrl.text = '请调整当前计划：';
    _inputCtrl.selection = TextSelection.collapsed(
      offset: _inputCtrl.text.length,
    );
  }

  /// 当前**正在等待用户决定**的审批 `callId`（2026-11-26）。
  ///
  /// 只用于一件事：用户在浮动小岛上答复后，把 App 侧那个模态抽屉关掉
  /// （事件 `approval_closed` 带同一个 callId 才动作）。为 null = 没有在等的审批。
  String? _openApprovalCallId;

  /// 哪一条审批是**被岛上答复关掉**的（2026-11-26）。
  ///
  /// 用来避免"关层后 await 返回 null ⇒ 又按拒绝回一次"，把用户在岛上点的允许覆盖掉。
  String? _approvalClosedByIsland;

  /// 弹出危险操作审批抽屉并向后端回传用户决定。
  Future<void> _showApprovalDialog(
    BuildContext context, {
    required String callId,
    required String? tool,
    required Map<String, String>? args,
    required String reason,
    String? message,
    bool workspaceInside = true,
  }) async {
    // ★★ 2026-10-21（BUG-1）：**完全访问档绝不弹窗** ★★
    //
    // ## 用户报的症状
    //
    // > 「开了完全权限，还要手动点允许」
    //
    // ## 根因
    //
    // 这个函数**无条件弹窗** —— 它只看"收到了一条 `approval_request` 事件"，
    // 从不看当前的 `PermissionMode`。于是只要 Kotlin 侧任何一条路径发出了事件
    // （漏判档位、装配处没把档位传下去、老版本 Kotlin……），用户就被拽回弹窗。
    //
    // ## 为什么修在 Dart 侧（明知 Kotlin 侧也修了）
    //
    // 这是**报症状的那一层**：用户看到的是弹窗，不是事件。Kotlin 侧的
    // `approve()` 已经加了 `FULL_ACCESS` 早退（`ApprovalModeRegressionTest` 钉住），
    // 但两端各钉一道才叫"防御到位" —— 跨进程的字符串握手（`fullaccess` ↔
    // `FULL_ACCESS`）历史上就是这类 bug 的高发区。
    //
    // ## 为什么是「直接回允许」而不是「什么都不做」
    //
    // 不回复 = Kotlin 侧挂在队列上等满 10 分钟（用户看到"任务卡死"）。
    // 用户既然选了「完全访问」，语义就是"这类事不用问我" ⇒ **回允许**才是忠实执行。
    // ⚠️ 只在这一档短路；`manual` / `workspaceAuto` 照旧弹窗。
    final mode = widget.settings.value.permission;
    if (mode == PermissionMode.fullAccess) {
      // 与文件里其它诊断日志同一写法（真机排障要看 logcat）
      if (kDebugMode) {
        debugPrint('[heracles][approval] 完全访问档收到审批请求（tool=$tool）'
            '⇒ 直接放行、不弹窗（Kotlin 侧漏判档位时由这里兜住）');
      }
      await _bridge.replyApproval(callId: callId, decision: 'once');
      return;
    }

    // ★★ 2026-10-21：**不再截断**审批内容 ★★
    //
    // ## 修的是什么
    //
    // 这里原本是：
    //
    // ```dart
    // final shownDetail =
    //     detail.length > 500 ? '${detail.substring(0, 500)}…' : detail;
    // ```
    //
    // 而**同一个函数**下面（3699-3714）记录了 2026-10-20 的修复注释：
    // 「用户看不到完整的 patch，却在被要求对这次修改签字。那不是『观感问题』：
    //  审批的全部意义就是『看清楚再点允许』」。
    //
    // 那次只修了 **overflow**（可滚动 + 限高），**500 字符的硬剪留在原地** ——
    // 用户现在能滚动了，但滚到底仍然只有 500 字符。修的是物理截断，不是逻辑截断。
    //
    // ## 现在怎么做
    //
    // · **正文给全文** —— 已经可滚动，不会溢出
    // · 只在**摘要行**（弹窗顶部那一行）保留短预览
    //
    // 审批弹窗不是日志，但也不是摘要：它要求用户**对一个不可逆操作负责**，
    // 那么它必须看到全部内容。
    final detail = (args ?? const <String, String>{})
        .entries
        .map((e) => '${e.key}: ${e.value}')
        .join('\n')
        .trim();
    final shownDetail = detail;

    // ★ 2026-10-25：弹窗换新版底部抽屉（黑白改版的审批样式，三按钮 +
    //   「停止任务」）。保留的旧语义一条不少：
    //   · 参数给**全文**（shownDetail 不截断，抽屉内可滚动）；
    //   · 「停止任务」= 先 deny 让挂起的审批立刻返回、再停整个 run；
    //   · 关抽屉/无决定（null）⇒ 按**拒绝**处理（安全默认，绝不放行）。
    // ★ 2026-11-26：记住"当前在等哪一条审批"。用户可能在**浮动小岛**上作答，
    //   那之后 App 这个抽屉收不到任何结果 ⇒ 由 `approval_closed` 事件来关它。
    _openApprovalCallId = callId;
    final decision = await showApprovalRequestSheet(
      context,
      tool: friendlyToolName(tool ?? ''),
      argsPreview: shownDetail.isEmpty ? tr('（无参数）') : shownDetail,
      risk: reason.isEmpty ? null : reason,
      note: (message != null && message.isNotEmpty && message != reason)
          ? message
          : null,
      workspaceInside: workspaceInside,
      allowStop: true,
    );
    // 抽屉已收起（正常点选或被事件关掉）⇒ 清标记，别让迟到的事件误关后续弹窗。
    if (_openApprovalCallId == callId) _openApprovalCallId = null;
    // ★ 2026-11-26：如果是**岛上已答复**导致这里关层，直接返回 ——
    //   此时 decision 必为 null，继续往下会按"拒绝"再回一次，
    //   等于把用户在岛上点的"允许"覆盖成"拒绝"。
    if (_approvalClosedByIsland == callId) {
      _approvalClosedByIsland = null;
      return;
    }
    if (decision == ApprovalDecision.stop) {
      await _bridge.replyApproval(callId: callId, decision: 'deny');
      unawaited(_stopRun());
      return;
    }
    final wire = switch (decision) {
      ApprovalDecision.once => 'once',
      ApprovalDecision.always => 'always',
      // ★ 2026-11-25：整轮豁免（对齐 dsh-go ALLOW_APP_FOR_TASK）。
      ApprovalDecision.task => 'task',
      _ => 'deny',
    };
    await _bridge.replyApproval(callId: callId, decision: wire);
  }

  /// **目录选模型**（2026-10-14，二级弹层）。
  ///
  /// 用户原话：「选择基元律动来当模型用是可以点进去选择模型的」——
  /// 中转站一个 Key 下有几十个模型，主弹层里点该 provider 应直接
  /// 进它的目录选。点选即：`model` 换成选中的 + 该 provider 激活。
  ///
  /// ## 为什么放在 chat_screen
  ///
  /// 它需要 [widget.settings]（读目录 + 写回）—— 与模型弹层同级的数据面。
  Future<void> _pickFromCatalog(BuildContext context, String providerId) async {
    final p = widget.settings.value.providers
        .where((e) => e.id == providerId)
        .firstOrNull;
    if (p == null) return;
    if (p.modelCatalog.isEmpty) return;

    // 同步当前可见会话的工作区路径到 AgentBridge，保证输入框附件/文件预览始终对齐当前工作区
    AgentBridge.setActiveWorkspacePath(_activeWorkspace?.path);
    final picked = await showModelCatalogSheet(
      context,
      provider: p,
      currentProviderId: widget.settings.value.effectiveProvider?.id,
    );
    if (picked == null) return;
    await widget.settings.setProviderModel(providerId, picked);
  }

  /// **「更早消息未加载」横幅**（T0-2，2026-10-31）。
  ///
  /// 长会话（> 通道 1MB 文本上限）只加载了最近一段 —— 用户必须**看得见**
  /// "上面还有"，否则会以为记录丢了（旧实现那句 1MB 提示还被画成了模型气泡）。
  ///
  /// ⚠️ 翻页走 `SessionStore` 直连（`AgentBridge` 尚未转发 limit/offset，
  /// 已移交后端线）：见 [ _loadEarlierMessages ] 的注释。
  Widget _earlierMessagesBanner(Hue h) {
    final loading = _historyLoadingEarlier;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.lg, HSpace.sm, HSpace.lg, 0),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: loading ? null : () => unawaited(_loadEarlierMessages()),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: h.surfaceAlt,
            borderRadius: BorderRadius.circular(HRadius.pill),
          ),
          child: loading
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CupertinoActivityIndicator(
                          radius: 6, color: h.textFaint),
                    ),
                    const SizedBox(width: 8),
                    Text(tr('正在加载更早消息…'),
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    ),
                  ],
                )
              : Text(tr('加载更早消息'),
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
        ),
      ),
    );
  }

  /// 空态 —— 区分「没工作区」与「有工作区没会话」
  Widget _emptyState(Hue h) {
    if (_loading || _loadingHistory) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CupertinoActivityIndicator(
              radius: 11, color: h.textFaint),
        ),
      );
    }
    if (_workspaces.isEmpty) {
      return _Hint(
        h: h,
        icon: CupertinoIcons.folder,
        title: tr('先选一个工作区'),
        body: tr('选择一个项目文件夹开始'),
        actionLabel: tr('选择文件夹'),
        onAction: _pickWorkspace,
      );
    }
    // 默认空态（2026-10-26，用户按 TRAE 首页定版）：左上顶格大字
    // 问候 + 一列建议胶囊，点胶囊把文案填进输入框（不自动发送）。
    return _WelcomeState(
      h: h,
      developerMode: widget.settings.value.developerMode,
      onSuggest: (text) {
        _inputCtrl.text = text;
        _inputCtrl.selection = TextSelection.collapsed(
          offset: _inputCtrl.text.length,
        );
      },
    );
  }
}

/// 「有新内容」按钮 —— 自动滚动被用户打断后的回归入口。
///
/// ## 为什么必须有它（而不是"暂停就暂停"）
///
/// 用户上滑是想回看上面的东西。此时新内容仍在源源不断到达
/// （本地模型一轮能吐几百个字），但那**只在列表里，不在视口里**。
/// 没有这个按钮，用户只能自己猜"生成完了没有"，而且很容易以为
/// **内容丢了** —— 比"被动跟着滚"更糟。
///
/// ## 热区 ≥44px
///
/// 移动端触控目标下限（[kMinTapTarget]）—— 这个按钮是唯一路径，
/// 点不到就等于没有。
/// **小圆形「有新内容」按钮**（2026-10-13 改版）。
///
/// 用户原话：「有新内容占的空间太大了，应该变成一个小圆圈按钮在右侧」。
///
/// 旧版是占满一行高度的胶囊（带"有新内容"文字），在流式生成时
/// 会把输入框往上顶、列表可视区变矮。现在改成：
///   · 直径 40 的**圆形**（内部图标 18）
///   · 由调用方用 `Align(centerRight)` 叠在列表右下角 —— **不占布局高度**
///   · 语义靠图标 + Tooltip（无障碍仍可读）
class _NewContentButton extends StatelessWidget {
  const _NewContentButton({
    required this.onTap,
    required this.h,
    required this.hasNewContent,
  });

  final VoidCallback onTap;
  final Hue h;

  /// 不跟随期间是否真的来了新内容 —— **只决定 Tooltip 文案**（2026-10-23）。
  ///
  /// 按钮本身的显示条件已改为「非跟随」（用户可能只是上滑回看、
  /// 没有新内容也想一键回到底部）。文案分开才不会撒谎。
  final bool hasNewContent;

  /// 构建右下角悬浮的回到底部圆形按钮。
  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: hasNewContent ? tr('有新内容，点击回到底部') : '回到底部',
      child: Material(
        color: h.accent,
        shape: const CircleBorder(),
        elevation: 3,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            // 40 略小于 kMinTapTarget(44) 的视觉圆，但 InkWell 的
            // 命中区由外边距补足到 44（见下方 padding 说明）
            width: 40,
            height: 40,
            child: Icon(
              CupertinoIcons.arrow_down,
              size: 20,
              color: h.dark ? const Color(0xFF1A0E08) : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// 一条**排队待发**的消息（2026-10-13）。
///
/// 只活在内存里 —— 它还没"发生"，不属于对话记录（所以不落盘、
/// 也不进 `_messages`）。用户关掉 App 就等于放弃这些排队。
/// **待回答提问的常驻气泡**（2026-10-30 P0）。
///
/// 位置：输入卡正上方、排队条同一区域。为什么不是插一条消息：
/// 它是**模态等待**的可见状态（模型此刻挂着等回答），必须一直看得见、
/// 又不能在收进消息流后看起来像"已经过去了"。
class _AskPendingBubble extends StatelessWidget {
  const _AskPendingBubble({
    required this.h,
    required this.summary,
    required this.onTap,
  });

  final Hue h;
  final String summary;
  final VoidCallback onTap;

  /// 构建输入区上方的待回答提问常驻提示气泡。
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.md, 0, HSpace.md, HSpace.xs),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(HRadius.md),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(HSpace.md, 9, 10, 9),
            decoration: BoxDecoration(
              color: h.surfaceAlt,
              borderRadius: BorderRadius.circular(HRadius.md),
              border: Border.all(color: h.border),
            ),
            child: Row(
              children: [
                Icon(AppIcons.info, size: 15, color: h.textDim),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(tr('等待您的回答'),
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w600,
                          color: h.text,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(tr('回答'),
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w600,
                    color: h.accent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// **待回答的提问**（2026-10-30 P0）：弹层收起后仍然存活，驱动上面的气泡。
class _PendingAsk {
  _PendingAsk({required this.questions, required this.fallbackText})
      : createdAt = DateTime.now();

  final List<Map<String, dynamic>> questions;
  final String fallbackText;
  final DateTime createdAt;

  // ---- 草稿（收起时写回；重新呼出时原样带上）----
  Map<String, Set<String>> picked = const <String, Set<String>>{};
  Set<String> customOn = const <String>{};
  Map<String, String> customTexts = const <String, String>{};
  int page = 0;

  /// 题干摘要（气泡第二行；超长由 UI 省略）
  String get summary {
    for (final q in questions) {
      final t = (q['question'] as String?)?.trim();
      if (t != null && t.isNotEmpty) return t;
    }
    final fb = fallbackText.trim();
    return fb.isEmpty ? tr('模型提了一个问题') : fb;
  }

  /// 导出当前提问面板的作答草稿快照。
  AskDraft get draft => AskDraft(
        picked: {
          for (final e in picked.entries) e.key: <String>{...e.value},
        },
        customOn: {...customOn},
        customTexts: {...customTexts},
        page: page,
      );

  /// 将提问面板保存的草稿状态写回当前待答对象。
  void applyDraft(AskDraft d) {
    picked = {
      for (final e in d.picked.entries) e.key: <String>{...e.value},
    };
    customOn = {...d.customOn};
    customTexts = {...d.customTexts};
    page = d.page;
  }
}

class _QueuedMsg {
  const _QueuedMsg({required this.text, this.attachments = const []});
  final String text;
  final List<HAttachment> attachments;
}

/// **步骤正文的协议剥壳**（2026-10-13，用户截图暴露的渲染缺陷）。
///
/// ## 背景：模型输出的两层数据
///
/// 模型每轮的原始输出是**协议 JSON**（本地 GBNF 强约束 / 云端
/// `response_format`，见 `02-契约规范.md`）：
///
/// ```json
/// {"final":"我是 Heracles…"}          ← 最终回答（正文在里面）
/// {"tool":"write_file","args":{…}}    ← 工具调用
/// ```
///
/// 流式期间**裸渲染**原始流（要逐字快，剥壳等不到），这是设计；
/// 但 `StepEnded` 之后**必须**剥壳 —— 用户原话：
/// 「我想知道工作步骤里面，{}里面的输出是表示什么」。
/// 答案：`{}` 是**给 AgentLoop 解析用的输出协议**，不是给用户的。
/// 用户该看到的是剥壳后的内容 + 正常 Markdown 渲染。
///
/// ## 规则（诚实优先）
///
/// | 输入 | 输出 |
/// |---|---|
/// | `{"final":"X"}` | `X`（剥掉外壳，内容原样） |
/// | `{"tool":…}` | 空串（工具调用有它自己的卡片，正文区不重复渲染） |
/// | 合法 JSON 但两者都不是 | 原文（未知协议形态，不猜） |
/// | **非 JSON**（纯文本回答） | 原文（本来就是人话） |
///
/// 另：`**粗体**` 的星号在此处**不**处理 —— 步骤正文是"过程叙述"，
/// 与最终回答的 Markdown 渲染是两个层级（HStepStream 的渲染器管它）。
/// 会话记录里的结构化附件 → [HAttachment] 列表（2026-10-29）。
///
/// 记录形状：`attachments: [{path, name, kind}]`（kind 是
/// [AttachmentKind] 的 name）。宽容解析：坏行跳过、缺 kind
/// 按扩展名推断、没 path 的不要 —— `.jsonl` 是长期数据，
/// 一条坏附件不能拖垮整条会话的读回。
/// 历史计划行解析后的可恢复状态（2026-10-30 P0）。
class RestoredPlan {
  const RestoredPlan({
    required this.steps,
    required this.done,
    required this.active,
    required this.reachedGoal,
    required this.closedReason,
  });

  final List<String> steps;
  final int done;
  final int active;
  final bool? reachedGoal;
  final String? closedReason;
}

/// 从**完整行序列**恢复历史计划：只认最后一条 `role:"plan"` 行。
///
/// T1-3（2026-10-31）：同一场 run 的 JSONL 常留多帧（如 4/5 未完成 →
/// 5/5 reachedGoal:true）。旧实现逐行恢复，完成行返回 null 时只 continue，
/// 结果把更早的 4/5 留了下来 ⇒ 切会话/重启后旧进度岛复活。这里显式取
/// **最后一条**；没有 plan 行也返回 null（调用方清空旧状态）。
RestoredPlan? restoredPlanFromRows(List<Map<String, dynamic>> rows) {
  Map<String, dynamic>? lastPlanRow;
  for (final row in rows) {
    if ((row['role'] as String?) == 'plan') lastPlanRow = row;
  }
  if (lastPlanRow == null) return null;
  return restoredPlanFromRow(lastPlanRow);
}

/// 把会话 JSONL 里的 `role:"plan"` 行解析成"能不能恢复灵动岛"。
///
/// 生产路径就是它（`_toMessages` 恢复历史时调用）—— 测试直接喂真实行形状：
/// ```json
/// {"role":"plan","steps":[{"text":"…","status":"done"}],"reachedGoal":true,"ts":…}
/// ```
/// 返回 `null` = 不恢复（空计划 / 已完成 / 全终态）。
RestoredPlan? restoredPlanFromRow(Map<String, dynamic> row) {
  if ((row['role'] as String?) != 'plan') return null;
  final steps = row['steps'];
  if (steps is! List || steps.isEmpty) return null;
  final texts = <String>[];
  var done = 0;
  var active = -1;
  var terminal = 0;
  for (final s in steps) {
    if (s is! Map) continue;
    final t = ((s['text'] as String?) ?? '').trim();
    if (t.isEmpty) continue;
    texts.add(t);
    final st = (s['status'] as String?) ?? 'pending';
    if (st == 'done') {
      done++;
      terminal++;
    } else if (st == 'cancelled' || st == 'skipped') {
      terminal++;
    }
    if (st == 'active') active = texts.length - 1;
  }
  final reached = row['reachedGoal'];
  final reachedGoal = reached is bool ? reached : null;
  if (!shouldRestorePlanIsland(
    total: texts.length,
    terminal: terminal,
    reachedGoal: reachedGoal,
  )) {
    return null;
  }
  final reason = (row['closedReason'] as String?)?.trim();
  return RestoredPlan(
    steps: texts,
    done: done,
    active: active,
    reachedGoal: reachedGoal,
    closedReason: (reason == null || reason.isEmpty) ? null : reason,
  );
}

/// **历史会话恢复时，计划要不要显示灵动岛**（2026-10-30 P0）。
///
/// 用户实测：重开历史会话，已完成的任务计划还挂在灵动岛上 —— 常驻且无意义。
/// 只有"未完成 / 中断"的计划才恢复显示（用户需要知道它停在哪）。
///
/// · `reachedGoal == true` ⇒ 已完成（成功收尾）⇒ 不显示；
/// · 全部步骤都是终态（done / cancelled / skipped）⇒ 视为已完成 ⇒ 不显示；
/// · 空计划 / 仍有未完成步骤 ⇒ 空的不显示、未完成的显示。
///
/// 纯函数（可在 widget 测试里直接钉回归）。
bool shouldRestorePlanIsland({
  required int total,
  required int terminal,
  bool? reachedGoal,
}) {
  if (total <= 0) return false;
  if (reachedGoal == true) return false;
  return terminal < total;
}

/// **从会话 JSONL 行恢复"本会话累计用量"**（T1-4，2026-10-31）。
///
/// 用户报的现象：切会话 / 杀进程重开之后，顶栏命中率与用量抽屉变回「—」——
/// 因为 `_usageBySession` 只在 run 收尾时写内存，而重放历史时 `role:"usage"`
/// 行被直接跳过。现在 `local_agent` 每次 run 收尾都会追加一条
/// `role:"session_usage"` 累计汇总行（T1-5），这里把它读回来。
///
/// ## 两条来源，**互斥**（绝不叠加 —— 否则同一批 token 记两遍）
///
/// 1. **汇总行**（`role:"session_usage"`）：取**最后一条**（写方保证"最后一行 =
///    最新累计"）。文件里出现汇总行 ⇒ 直接返回它，**不再**扫 assistant/usage 行。
/// 2. **旧会话（没有汇总行）**：用已落盘的 `assistant` 行（每次 run 的**最后
///    一轮** usage）与失败 run 的 `role:"usage"` 记账行做降级累计。旧行不是整场
///    run 的累计 —— 这是**降级口径**：宁可少算，也不重复、不编。
///
/// 返回 `null` = 没有任何可用数据（UI 显示「—」，**不画 0%**）。
///
/// ## 字段口径（对齐 `models/session_usage.dart`）
///
/// · 汇总行的 `cached` **缺省/非数值 = 从没上报过缓存**（不是 0）⇒ 记 0 个
///   "已上报轮次"，输入放进未上报桶 ⇒ `hitRate == null`（UI「—」）；
/// · **`reportedPrompt`（2026-12-03 只增字段）**：命中率分母 = **只统计已上报轮次**
///   的整段输入；`unreportedPrompt` 只进「输入（含缓存）」展示总量。
///   旧行没有拆分字段 ⇒ 沿用旧口径（有 cached 键就视为全部轮次已上报）。
///   这是用户报「命中缓存率不对」的根因：旧实现把未上报轮次的 prompt
///   也当分母，命中率被稀释（实测 115 轮里 23 轮没上报）。
/// · `steadyHitRate` 原样透传（缺省 = null，不编）；
/// · 汇总行没有 `steps` / 模型用时 / 任务总耗时 ⇒ 保持 0（UI 显示「—」）——
///   这些数在汇总行里不存在，**不拿别的字段顶替**。
SessionUsage? sessionUsageFromRows(List<Map<String, dynamic>> rows) {
  int asInt(Object? v) => v is num ? v.toInt() : 0;

  // ---- 1. 汇总行优先（取最后一条）----
  for (var i = rows.length - 1; i >= 0; i--) {
    final row = rows[i];
    if (row['role'] != 'session_usage') continue;
    // `cached` 缺键 / 非数值 = 从没上报过缓存 ⇒ 不参与命中率（不当 0）。
    final cachedReported = row['cached'] is num;
    final turns = asInt(row['turns']);
    final prompt = asInt(row['prompt']);
    final steady = row['steadyHitRate'];
    // ★ 2026-12-03（用户报「命中缓存率不对」）：
    //   新行把分母拆开了 —— `reportedPrompt` 只含**真的上报了缓存**的轮次；
    //   `unreportedPrompt` 只进展示总量。旧行没有拆分字段 ⇒ 按旧口径
    //   （有 cached 键就视为全部轮次已上报；没有 ⇒ 全算未上报）。
    final hasSplit = row.containsKey('reportedPrompt') ||
        row.containsKey('unreportedPrompt');
    final reportedPrompt = hasSplit ? asInt(row['reportedPrompt']) : prompt;
    final unreportedPrompt = hasSplit ? asInt(row['unreportedPrompt']) : 0;
    return SessionUsage(
      runs: asInt(row['runs']),
      turns: turns,
      reportedTurns: cachedReported ? asInt(row['reportedTurns']) : 0,
      unreportedTurns: cachedReported ? asInt(row['unreportedTurns']) : turns,
      cachedTokens: cachedReported ? asInt(row['cached']) : 0,
      reportedPromptTokens: cachedReported ? reportedPrompt : 0,
      unreportedPromptTokens:
          cachedReported ? unreportedPrompt : prompt,
      outputTokens: asInt(row['out']),
      steadyHitRate:
          steady is num && steady.isFinite ? steady.toDouble() : null,
    );
  }

  // ---- 2. 旧会话降级累计：assistant / usage 记账行 ----
  var acc = SessionUsage.empty;
  var found = false;
  for (final row in rows) {
    final role = row['role'];
    if (role != 'assistant' && role != 'usage') continue;
    // 只认带真实用量字段的行：老 assistant 行没写 cached/prompt/out 时
    // **不能**当成"0 缓存 0 输入"（那是编数据）。
    final hasUsage = row.containsKey('cached') ||
        row.containsKey('prompt') ||
        row.containsKey('out');
    if (!hasUsage) continue;
    final cached = row['cached'];
    final turn = SessionUsage.ofTurn(
      // null/缺键 ⇒ 未上报（ofTurn 放进 unreported 桶，不参与命中率）。
      cachedTokens: cached is num ? cached.toInt() : null,
      promptTokens: asInt(row['prompt']),
      outputTokens: asInt(row['out']),
      // 旧行的 `ms` 是整场 run 的墙钟，不是逐轮"模型用时" —— 不混口径。
      wallMs: 0,
    );
    // 旧数据只能按"一行 ≈ 一次 run"近似 runs（assistant/usage 行每次 run 一条）。
    acc = acc.add(turn.copyRuns(1));
    found = true;
  }
  return found ? acc : null;
}

/// 从会话持久化行中容错解析结构化附件列表。
List<HAttachment> attachmentsFromRow(Object? raw, String messageId) {
  if (raw is! List) return const [];
  final out = <HAttachment>[];
  for (var i = 0; i < raw.length; i++) {
    final r = raw[i];
    if (r is! Map) continue;
    final path = (r['path'] as String?)?.trim() ?? '';
    if (path.isEmpty) continue;
    final name = (r['name'] as String?)?.trim().isNotEmpty == true
        ? (r['name'] as String).trim()
        : path.split('/').last;
    final kindName = r['kind'] as String?;
    final kind = AttachmentKind.values.asNameMap()[kindName] ??
        HAttachment.kindOf(name);
    out.add(HAttachment(
      id: 'att-$messageId-$i',
      name: name,
      path: path,
      kind: kind,
    ));
  }
  return out;
}

/// 剥离模型输出中的协议 JSON 外壳并返回可读正文。
String stripProtocolShell(String raw) {
  final s = raw.trim();
  if (!s.startsWith('{') || !s.endsWith('}')) return raw;
  try {
    final j = jsonDecode(s);
    if (j is Map) {
      final f = j['final'];
      if (f is String) return f;
      // 工具调用：正文区不渲染 —— 卡片由 ToolStarted/ToolFinished 负责
      if (j.containsKey('tool')) return '';
      // 未知协议形态：不猜，原文返回
      return raw;
    }
    return raw;
  } catch (_) {
    // 非法 JSON（可能是被截断的半截输出）—— 保持原文。
    // 剥壳失败绝不能丢内容：用户看到原始协议好过看到空白。
    return raw;
  }
}

/// 空态提示
class _Hint extends StatelessWidget {  const _Hint({
    required this.h,
    required this.icon,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
  });

  final Hue h;

  /// null = 不画图标（空态问候语，2026-10-25）
  final IconData? icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// 构建空态提示图标、标题、说明文案与主操作按钮。
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: HSpace.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon!, size: 36, color: h.textFaint),
              const SizedBox(height: HSpace.lg),
            ],
            Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: h.text,
              ),
            ),
            if (body.isNotEmpty) ...[
              const SizedBox(height: HSpace.md),
              Text(
                body,
                textAlign: TextAlign.center,
                style:
                    TextStyle(fontSize: kBodySize, height: 1.6, color: h.textFaint),
              ),
            ],
            if (actionLabel != null) ...[
              const SizedBox(height: HSpace.xl),
              IosButton(
                label: actionLabel!,
                onPressed: onAction,
                color: h.accent,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// **默认空态**（2026-10-26，用户发 TRAE 首页截图定版）：
///
/// **V0.4 定位文案**（2026-11-02，对应 #6）：主叙事是"任意代码项目"，
/// Android/APK 只是能力之一。抽成公开常量便于测试钉住（不再写死在私有类里）。
const String kWelcomeGreeting =
    '今天想做些什么？\n任意代码项目都能交给我';

/// 首屏建议：覆盖 看项目 / 写脚本 / 搭工具 / 修 bug / 写文档，并保留一条 Android 示例。
const List<(IconData, String)> kWelcomeSuggestions = <(IconData, String)>[
  (CupertinoIcons.folder, '快速看懂这个项目'),
  (CupertinoIcons.chevron_left_slash_chevron_right, '帮我写个脚本'),
  (CupertinoIcons.hammer, '帮我搭个小工具'),
  (CupertinoIcons.wrench, '帮我修一个 bug'),
  (CupertinoIcons.doc_text, '帮我写一份文档'),
  (CupertinoIcons.device_phone_portrait, '做个 Android 小工具'),
];
/// P8：普通模式下的职场高频场景模板（默认展示）。
const List<(IconData, String)> kOfficeWelcomeSuggestions = <(IconData, String)>[
  (CupertinoIcons.doc_text, '帮我整理会议纪要'),
  (CupertinoIcons.doc_plaintext, '帮我总结这份 PDF / 文档'),
  (CupertinoIcons.rectangle_on_rectangle, '帮我生成一份 PPT 大纲'),
  (CupertinoIcons.pencil, '帮我写一份周报 / 方案'),
  (CupertinoIcons.table, '帮我分析 Excel 表格数据'),
  (CupertinoIcons.clock, '帮我设一个定时提醒任务'),
];

/// 左上顶格两行大字问候，下面一列描边建议胶囊（填充式图标），
/// 大量留白。点胶囊 = 把文案填进输入框由用户补全/发送，不自动发。
class _WelcomeState extends StatelessWidget {
  const _WelcomeState({
    required this.h,
    required this.onSuggest,
    this.developerMode = false,
  });

  final Hue h;
  final ValueChanged<String> onSuggest;
  final bool developerMode;

  List<(IconData, String)> get _suggestions =>
      developerMode ? kWelcomeSuggestions : kOfficeWelcomeSuggestions;

  /// 构建首屏欢迎问候语及可点击的建议胶囊列表。
  @override
  Widget build(BuildContext context) {
    // ★ 可滚动（2026-10-26 真机溢出修复）：键盘弹起时消息区高度
    // 被压缩，固定 Column 直接 BOTTOM OVERFLOWED 115px —— 改成
    // 「至少撑满视口、超高可滚」：LayoutBuilder 拿真实高度做
    // minHeight，空间够时顶格排布，不够时滚动，不再溢出。
    return LayoutBuilder(
      builder: (context, c) => Align(
        alignment: Alignment.topLeft,
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: c.maxHeight,
              minWidth: c.maxWidth,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 52, 22, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                Text(
                  kWelcomeGreeting,
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w700,
              height: 1.45,
              color: h.text,
            ),
          ),
          const SizedBox(height: 34),
                for (final (icon, label) in _suggestions) ...[
                  _SuggestChip(
                    h: h,
                    icon: icon,
                    label: label,
                    onTap: () => onSuggest(label),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// 空态建议胶囊：描边圆角、填充图标 + 文案，宽度随内容（TRAE 式）。
class _SuggestChip extends StatelessWidget {
  const _SuggestChip({
    required this.h,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final Hue h;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// 构建单条空态建议胶囊按钮。
  @override
  Widget build(BuildContext context) {
    return Pressable(
      borderRadius: BorderRadius.circular(HRadius.pill),
      child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(HRadius.pill),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            border: Border.all(color: h.border),
            borderRadius: BorderRadius.circular(HRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: h.textDim),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, color: h.text),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}

/// 错误横幅 —— 桥接或后端出错时显示。
///
/// **不能静默** —— 否则用户以为"模型很笨"，实际是连接问题。
/// **首启引导条**（2026-10-19）—— 没配模型时直接告诉用户去哪配。
///
/// 之前的体验：用户发第一句话 → 运行失败 → 错误条写"还没有可用的模型提供商"。
/// 用户只知道"不能用"，不知道"下一步点哪"。现在在发之前就说清楚，
/// 并且给一个**可点的入口**（而不是让用户自己在设置里翻）。
/// **当前任务目标条**（2026-11-30，用户要求「目标要看得见」）。
///
/// 常驻在会话列表**上方一行**：目标不是一次性提示，而是一个持续生效的约束 ——
/// 用户随时要能看到"现在 agent 是按什么目标在干活"，也要能一键撤掉。
///
/// 设计：单行、无说明文字（AGENTS 铁律：状态用布局/图标表达）。
/// 左侧一个小旗帜图标，中间目标正文（超长省略），右侧 ✕ 清除。
class _GoalStrip extends StatelessWidget {
  const _GoalStrip({
    required this.h,
    required this.goal,
    required this.onTap,
    required this.onClear,
  });

  final Hue h;
  final SessionGoal goal;
  final VoidCallback onTap;
  final VoidCallback onClear;

  /// 构建会话列表顶部常驻的当前任务目标胶囊条。
  @override
  Widget build(BuildContext context) {
    // ★ 2026-11-30（用户纠正）：「目标不是其他颜色的怎么注意的到？不知道的还以为
    //   是用户敲错的符号」。⇒ 实心深色胶囊（h.text 底 + h.bg 字）。
    // ★ 2026-12-01（用户要求）：**去掉轮次数字** —— `0/8` 看着像假读数。
    //   胶囊只留状态词（已完成 / 已暂停）；进行中不写状态（图标 + 深色胶囊
    //   已经表示"在生效"）。轮次仍在 `/goal status` 与操作面板里可查。
    final paused = goal.status == GoalStatus.paused;
    final done = goal.status == GoalStatus.done;
    final bg = paused ? h.textDim : h.text;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.lg, HSpace.xs, HSpace.lg, HSpace.xs),
      child: IosTap(
        onTap: onTap,
        child: Container(
          key: const Key('goal-strip'),
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(HRadius.pill),
          ),
          // ★ 2026-12-04（用户要求「目标任务分解成多步，几项进行中，
          //   几项待处理，几项已完成」）：有步骤时胶囊**第二行**给计数。
          //   不用小字（设计铁律只允许 kBodySize），所以用与正文同字号、
          //   同底色但略降不透明度的数据行。
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(done ? AppIcons.check : AppIcons.goal,
                      size: 14, color: h.bg),
                  const SizedBox(width: HSpace.sm),
                  Expanded(
                    child: Text(
                      goal.objective,
                      key: const Key('goal-strip-text'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight: FontWeight.w500,
                        color: h.bg,
                      ),
                    ),
                  ),
                  const SizedBox(width: HSpace.sm),
                  const SizedBox(width: HSpace.sm),
                  // ★ 2026-12-01（用户要求）：**去掉轮次数字**（`0/8` 看着像假读数，
                  //   也没人真去数它）。胶囊里只保留**状态词**：已完成 / 已暂停；
                  //   进行中不写状态（旗子图标 + 深色胶囊本身已经表示"在生效"）。
                  if (done || paused)
                    Text(
                      done ? '已完成' : '已暂停',
                      key: const Key('goal-strip-state'),
                      style: TextStyle(fontSize: kBodySize, color: h.bg),
                    ),

                  CupertinoButton(
                    key: const Key('goal-strip-clear'),
                    padding: const EdgeInsets.all(4),
                    minimumSize: const Size(30, 30),
                    onPressed: onClear,
                    child: Icon(AppIcons.close, size: 14, color: h.bg),
                  ),
                ],
              ),
              if (goal.hasSteps)
                Padding(
                  padding: const EdgeInsets.only(left: 22, right: 8, bottom: 2),
                  child: Text(
                    goalStepProgressLabel(goal),
                    key: const Key('goal-strip-counts'),
                    style: TextStyle(
                      fontSize: kBodySize,
                      height: 1.25,
                      color: h.bg.withValues(alpha: 0.74),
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

class _SetupBanner extends StatelessWidget {
  const _SetupBanner({required this.h, required this.onOpenSettings});

  final Hue h;
  final VoidCallback onOpenSettings;

  /// 构建未配置模型 API Key 时的顶部引导横幅。
  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: h.accent.withValues(alpha: 0.10),
      padding: const EdgeInsets.fromLTRB(HSpace.lg, HSpace.sm, HSpace.sm, HSpace.sm),
      child: Row(
        children: [
          Icon(CupertinoIcons.lock, size: 16, color: h.accent),
          const SizedBox(width: HSpace.sm),
          Expanded(
            child: Text(tr('未配置模型 API Key'),
              style: TextStyle(fontSize: kBodySize, height: 1.4, color: h.text),
            ),
          ),
          CupertinoButton(
            onPressed: onOpenSettings,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: HSpace.sm),
            child: Text(tr('去设置'),
                style: TextStyle(fontSize: kBodySize, color: h.accent)),
          ),
        ],
      ),
    );
  }
}

/// 「另一个会话正在运行」横幅 —— **已废弃**（2026-10-13）。
///
/// ## 为什么删除（用户要求）
///
/// 用户原话：「正在生成的提示不应该固定在标题栏下方，去除，
/// 有流式响应布局」。
///
/// 该横幅常驻占掉一行高度，而流式响应（思考过程 + 正文逐字）
/// 本身已经在列表里实时可见 —— 顶部再挂一条是**冗余**。
///
/// ## 为什么可以安全删除（t14 的教训没有被违背）
///
/// t14 的核心要求是「禁用输入必须说明原因」，不是"必须有横幅"。
/// 现在这层信息改由**输入框自身**表达：
///   · 同一个会话在跑 → `_SendButton` 显示**停止**图标（用户知道能停）
///   · 别的会话在跑   → `_SendButton` 显示**沙漏**（用户知道不是这里）
/// 见 `input_bar.dart` 的 `stopLabel` 说明。
///
/// 保留本注释块是为了让后来者知道这里**曾经有什么、为什么拿掉** ——
/// 避免有人"补回一个横幅"再把用户不想要的东西加回去。



/// 一次运行的**归属** —— 用来判断它返回时用户是不是已经切走了。
///
/// ## 为什么需要这个（2026-10-10 修复 HIGH 缺陷）
///
/// 真机实测本地模型**稳态单轮约 20 秒**（冷启动 132.8 秒 —— 见
/// `docs/23-时延实测更正.md`；别再拿冷启动当稳态引用），多轮任务近 3 分钟。
/// 用户等不到结果时最自然的动作就是**去切会话看看别的** ——
/// 于是 `await _bridge.run(...)` 返回时，当前显示的可能已经是另一个会话了。
///
/// 修复前：结果被**无条件**插进当前的 `_messages` → A 的工具卡片与回复
/// 出现在 B 的列表里。更糟的是 `_stopLive()` 清空了 `_liveToolIds`
/// （去重表），所以 A 的**整轮**记录会完整地串过去。
///
/// ## 为什么同时存 sessionId 和 ctxGen
///
/// - `ctxGen` 是**主判据**：每条"换上下文"的路径都会自增它，
///   覆盖切换会话、新建会话、换工作区、删除当前会话全部情形。
/// - `sessionId` / `workspaceId` 只用于**诊断日志**，
///   让人能从 logcat 看出"当时在哪个会话、现在在哪个"。
///
/// 光比 sessionId 是不够的：首次发消息时 `_activeSessionId` 是 `null`
/// （由 Kotlin 自动建会话），只比 id 会漏掉若干路径。
class _RunOrigin {
  const _RunOrigin({
    required this.runSeq,
    required this.ctxGen,
    required this.sessionId,
    required this.workspaceId,
  });

  /// **这次运行的唯一序号**（自增）。
  ///
  /// 用来回答"这条事件订阅/这个结果**属于哪一次运行**"。
  ///
  /// 2026-10-11（t11 的 #3）引入：切回一个**仍在运行**的会话时，
  /// 我们会**重连事件订阅**（`_reconnectLive`）。重连**复用同一个
  /// `_RunOrigin` 对象**，所以：
  ///
  /// - `finally` 里判断"这条订阅是不是我的"必须用 **`runSeq` 比较**，
  ///   而不能用对象 `identical` —— 重连后 `_liveOrigin` 仍是同一个对象
  ///   时 `identical` 恰好成立，但一旦将来有人改成"重连时新建 origin"，
  ///   `identical` 就会失效 → **漏取消 → 悬挂订阅**。
  ///   用 `runSeq` 表达的是意图（"哪一次运行"），不依赖对象身份。
  /// - 注意：`runSeq` 是**运行的**序号，与 `ctxGen`（**上下文**代号）不同。
  ///   一次运行期间用户可以来回切会话很多次，`ctxGen` 会变，
  ///   但 `runSeq` 不变 —— 这正是"切回原会话时结果仍该渲染"的依据。
  final int runSeq;

  /// 会话上下文代号（见 `_ChatScreenState._ctxGen`）。
  ///
  /// ⚠️ 只在 `sessionId == null`（自动建会话）时用于判"用户有没有动过" ——
  /// 见 `_isViewingRun` 的说明。
  final int ctxGen;

  /// 发起时的会话 id；`null` = 由 Kotlin 自动新建
  final String? sessionId;

  /// 发起时的工作区 id
  final String workspaceId;
}

/// **折叠后的显示行**（2026-10-23）—— `ListView` 现在按它渲染，不再直接按 `_messages`。
///
/// 目前三种：单条消息、一组**连续**的工具调用、一条「上下文已压缩」提示。
/// 用 sealed 是为了让 `switch` 穷尽 —— 以后再加一种行，编译器会强制处理，
/// 不会静默漏画。
sealed class _DisplayRow {
  const _DisplayRow();
}

/// 一条普通消息（原样走 `MessageRow`）。
class _SingleRow extends _DisplayRow {
  const _SingleRow(this.message);
  final HMessage message;
}

/// 一组连续工具调用（≥2 条）压缩成一行，点击展开。
class _ToolGroupRow extends _DisplayRow {
  const _ToolGroupRow({
    required this.anchor,
    required this.items,
    required this.calls,
  });

  /// 该组第一条消息在 `_messages` 里的下标（展开态的 key）。
  final int anchor;

  /// 按发生顺序排列的全部组内条目（含思考步骤与工具调用）。
  final List<HMessage> items;

  /// 组内工具调用列表（用于生成收起态摘要，不含思考）。
  final List<HToolCall> calls;
}

/// **一条「上下文已压缩」提示的数据**（2026-10-23）。
///
/// 只活在内存里（不落盘，理由见 `_ChatScreenState._compressedNotes` 的 KDoc）。
class _ContextCompressedNote {
  const _ContextCompressedNote({
    required this.anchor,
    required this.beforeTokens,
    required this.afterTokens,
    this.beforeMessages,
    this.afterMessages,
  });

  /// 插在 `_messages` 第 [anchor] 条**之前**（= 事件到达时消息列表的长度）。
  final int anchor;

  /// 压缩前后**估算** token；`null`/`0` = 事件没带（老后端）⇒ 文案降级。
  ///
  /// ⚠️ 可能 `after >= before`（摘要本身占 token），展示时不做"一定变少"的假设。
  final int? beforeTokens;
  final int? afterTokens;

  /// 压缩前后的**消息条数**（2026-11-05：用户要求压缩像工具一样展示，
  /// 卡片里要能一眼看到"多少条被收起来了"）。null = 老后端没带。
  final int? beforeMessages;
  final int? afterMessages;
}

/// 「上下文已压缩」提示行（显示行的第三种）。渲染见
/// `_ChatScreenState._contextCompressedRow`。
class _ContextCompressedRow extends _DisplayRow {
  const _ContextCompressedRow(this.note);
  final _ContextCompressedNote note;
}
