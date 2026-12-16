import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'i18n/l10n.dart';
import 'meeting/workspace.dart';
import 'models/settings.dart';
import 'background/agent_background_entry.dart'
    show runAgentBackgroundMain;
import 'screens/chat_screen.dart';
import 'screens/onboarding_wizard.dart';
import 'screens/splash_screen.dart';
import 'services/agent_docs_service.dart';
import 'services/app_update_service.dart';
import 'services/automation_wiring.dart';
import 'services/bot_service.dart';
import 'services/sandbox_service.dart';
import 'services/self_signed_http_overrides.dart';
import 'services/agent_bridge.dart';
import 'services/settings_controller.dart';
import 'theme/app_theme.dart';
import 'theme/theme_reveal.dart';
import 'widgets/bw_approval.dart' show ApprovalDecision, showApprovalRequestSheet;

/// **后台 Engine 的 AOT 入口**（Kotlin `AgentBackgroundEngine` 用这个名字）。
///
/// 为什么薄壳必须放在**根库**（本文件）里：release AOT 解析自定义 entrypoint 时
/// 只认根库里的 `vm:entry-point` 符号。定义在 `background/` 子库再 import 进来，
/// 真机报 `Could not resolve main entrypoint function`（已复现并定位）。
@pragma('vm:entry-point')
void agentBackgroundMain() {
  runAgentBackgroundMain();
}
/// Heracles —— 手机上的开发智能体。
///
/// ## 架构分层（`16-Android兼容性验证.md` §4.1）
///
/// ```
/// Flutter UI（本层，Dart）        只做展示与输入
///        ↕ Platform Channel
/// :app（Kotlin，Android）         平台集成
///        ↕
/// :agent / :core / :provider-http / :workspace
///   ★ 已验证的核心（66 项测试 + 实测 06/07/08/09/10）
/// ```
///
/// **核心逻辑不得用 Dart 重写** —— 它们是已验证的资产，
/// 且缓存纪律（铁律 1）在 Kotlin 层由**类型**保障（`Session` 只暴露 `append`）。
Future<void> main() async {
  // ★ 仅当用 --dart-define=SANDBOX_SELFTEST=true 构建时执行：
  //   走完整的 Dart → MethodChannel → Kotlin SandboxBridge → PRoot 链路，
  //   结果打到 logcat（flutter 标签）。用来取「真的通了」的证据。
  //   release 默认构建不带这个 define，用户路径零影响。
  const bool runSelfTest = bool.fromEnvironment("SANDBOX_SELFTEST");
  // ★ T2 激活真机验证（2026-10-29）：会**真的下载约 415 MB**。
  //   只在显式 --dart-define=SANDBOX_T2_TEST=true 时触发，默认零影响。
  const bool runT2Test = bool.fromEnvironment("SANDBOX_T2_TEST");
  WidgetsFlutterBinding.ensureInitialized();

  // 设置必须在 runApp 之前加载 —— 否则首帧会用默认主题再闪一下
  final settings = await SettingsController.load();
  // #08：同步私网自签证书策略（默认关闭）
  applySelfSignedCertPolicy(settings.value.allowSelfSignedCerts);

  // ★ 2026-12-04（用户要求「AGENTS.md / SOUL.md 自动生成在根目录」）：
  //   首帧之后 best-effort 触发一次原生 `agent.root`（文件已存在则不动）。
  //   失败静默：老原生 / 通道没起来时不影响主流程，下一轮 run 还会再试。
  unawaited(const AgentDocsService().ensureQuietly());

  // ★ 2026-12-02（双 Engine）：读"聊天运行是否交给后台 Engine"的开关。
  //   默认关（不改行为）；打开后 `AgentBridge.run` 会把任务下发给第二 Engine。
  unawaited(AgentBridge.loadBackgroundRunPref());

  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: HColors.bg,
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  // ★ 仅 --dart-define=SANDBOX_SELFTEST=true 时跑（release 默认不带，零影响）
  if (runSelfTest) {
    unawaited(_sandboxSelfTest());
  }
  if (runT2Test) {
    unawaited(_sandboxT2ActivationTest());
  }

  // ★ v0.5.1（2026-11-10）：界面语言。
  //   持久化的语言在 `SettingsController.load()` 之后这里同步进 `appLocale`，
  //   切换时 `appLocale` 一变、根件整体重建（文案都走 `tr()` 取值）。
  setAppLocale(settings.value.language.name);
  runApp(
    ValueListenableBuilder<Locale>(
      valueListenable: appLocale,
      builder: (context, locale, _) =>
          HeraclesApp(settings: settings, locale: locale),
    ),
  );

  // ★ V0.4 F2（2026-11-02）：定时任务的「到点待执行」消费。
  //
  // 放在 runApp 之后：它要读工作区/设置，可能触发一次真实 run ——
  // 让它排在首帧之后，用户先看到界面而不是白屏等任务跑完。
  // 幂等：`AutomationWiring` 自己防重复注册。
  // ★ 2026-12-02（双 Engine 架构自检）：用 `--dart-define=BG_SELFTEST=true` 构建时，
  //   把一个小任务交给**后台 Engine** 真跑一次（验证"后台执行面能落到真实执行器"）。
  //   生产构建不带这个 define ⇒ 完全不存在这条路径。
  // ★ 2026-12-02（Phase 5 补偿检查自检）：仅 --dart-define=BG_WATCHDOG_TEST=true 时存在。
  //   用于真机验证"服务没起来 + 有未完成任务 ⇒ 提醒用户点按恢复"这条路径。
  if (const bool.fromEnvironment('BG_WATCHDOG_TEST')) {
    unawaited(runWatchdogSelfTest());
  }
  if (const bool.fromEnvironment('BG_SELFTEST')) {
    unawaited(runBackgroundEngineSelfTest());
  }
  AutomationWiring.start();
  BotService.instance.startLifecycle();
}

class HeraclesApp extends StatefulWidget {
  const HeraclesApp({super.key, required this.settings, required this.locale});

  final SettingsController settings;

  /// 当前界面语言（v0.5.1）。由 `main()` 里的 `appLocale` 驱动，
  /// 变化时整个 App 重建。
  final Locale locale;

  /// 创建应用根组件状态。
  @override
  State<HeraclesApp> createState() => _HeraclesAppState();
}

class _HeraclesAppState extends State<HeraclesApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  String? _showingBotApprovalId;
  bool _botApprovalPoppedExternally = false;
  static bool _autoUpdateCheckedThisSession = false;

  /// 注册机器人审批监听并安排首帧后的自动更新检查。
  @override
  void initState() {
    super.initState();
    BotService.instance.pendingApproval.addListener(_onBotApprovalChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = _navigatorKey.currentState;
      if (nav != null) unawaited(recoverMeetings(nav, widget.settings));
    });
    if (!_autoUpdateCheckedThisSession) {
      _autoUpdateCheckedThisSession = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_checkAutoUpdate());
      });
    }
  }

  /// 延迟检查应用更新并在有新版本时弹出更新提示框。
  Future<void> _checkAutoUpdate() async {
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    final result = await AppUpdateService.checkForUpdate();
    if (!mounted || !result.hasUpdate || result.info == null) return;
    final ctx = _navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await showAppUpdateDialog(ctx, result.info!);
  }

  /// 注销机器人审批监听并释放状态资源。
  @override
  void dispose() {
    BotService.instance.pendingApproval.removeListener(_onBotApprovalChanged);
    super.dispose();
  }

  /// 响应机器人审批状态变化，按需弹出或关闭审批抽屉。
  void _onBotApprovalChanged() {
    final req = BotService.instance.pendingApproval.value;
    if (req == null) {
      // 已通过通知栏按钮答复或超时 ⇒ 自动关掉正在显示的 App 内审批抽屉
      if (_showingBotApprovalId != null) {
        _botApprovalPoppedExternally = true;
        final nav = _navigatorKey.currentState;
        if (nav != null && nav.canPop()) {
          nav.pop();
        }
      }
      return;
    }
    if (_showingBotApprovalId == req.callId) return;
    _showingBotApprovalId = req.callId;
    _botApprovalPoppedExternally = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_presentBotApprovalSheet(req));
    });
  }

  /// 展示机器人审批弹窗并将用户决策回传给 [BotService]。
  Future<void> _presentBotApprovalSheet(BotApprovalRequest req) async {
    final ctx = _navigatorKey.currentContext;
    if (ctx == null || !mounted) {
      _showingBotApprovalId = null;
      return;
    }
    try {
      final decision = await showApprovalRequestSheet(
        ctx,
        tool: '${req.channelLabel} · ${req.tool}',
        argsPreview: req.argsPreview,
        risk: req.risk,
        note: req.note,
        workspaceInside: req.workspaceInside,
      );
      if (_botApprovalPoppedExternally) return;
      final wire = switch (decision) {
        ApprovalDecision.once => 'once',
        ApprovalDecision.always => 'always',
        ApprovalDecision.task => 'task',
        _ => 'deny',
      };
      await BotService.instance.replyPendingApproval(
        callId: req.callId,
        decision: wire,
      );
    } finally {
      if (_showingBotApprovalId == req.callId) {
        _showingBotApprovalId = null;
      }
      _botApprovalPoppedExternally = false;
    }
  }

  /// 构建随应用设置响应主题、语言与字号缩放的根 [MaterialApp]。
  @override
  Widget build(BuildContext context) {
    // ★ 设置是真实生效的：外观 / 强调色 / 字号 全部驱动主题重建
    return ValueListenableBuilder<AppSettings>(
      valueListenable: widget.settings,
      builder: (context, s, _) {
        final dark = switch (s.appearance) {
          AppAppearance.dark => true,
          AppAppearance.light => false,
          AppAppearance.system =>
            MediaQuery.platformBrightnessOf(context) == Brightness.dark,
        };

        return MaterialApp(
          navigatorKey: _navigatorKey,
          title: 'Heracles',
          debugShowCheckedModeBanner: false,
          // ★ v0.5.1：界面语言。`zh` 为默认；`en` 时所有走 `tr()` 的文案取英文，
          //   未翻译的条目自动回退中文（不会出现空白）。
          locale: widget.locale,
          supportedLocales: kSupportedLocales,
          localizationsDelegates: const <LocalizationsDelegate<Object>>[
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildHeraclesTheme(
            accentHex: s.accentHex,
            dark: dark,
            fontSize: s.fontSize,
            themeStyle: s.themeStyle,
          ),
          // ★ 2026-10-22 Cupertino 化：iOS 转场（CupertinoPageTransitionsBuilder）
          //   配在 `buildHeraclesTheme` 的 ThemeData.pageTransitionsTheme 里 ——
          //   `MaterialApp` 没有这个参数（第一次放错了地方，analyze 抓住）。
          //   根件保留 `MaterialApp`：全 App 的 `Theme.of`/`Scaffold`/`Hue`
          //   体系都挂在 Material 上，换 `CupertinoApp` 会整树崩 ——
          //   设计语言由**控件与转场**决定，不由根件名字决定。
          // ThemeRevealHost：深浅切换的圆形扩散过渡（快照圆揭），
          // 边界包住整个 App 内容、旧图盖在最上层
          builder: (context, child) => ThemeRevealHost(
            child: HueScope(
            hue: Hue.forTheme(s.themeStyle, dark),
            locale: widget.locale,
            // ★ 字号设置的真实落点：MediaQuery.textScaler
            //
            // 不用 textTheme.apply(fontSizeFactor:) —— 真机崩溃：
            //   'fontSize != null || (fontSizeFactor == 1.0 && ...)'
            // 因为主题里有 fontSize 为 null 的 TextStyle。
            //
            // textScaler 是 Flutter 官方的全局缩放机制，
            // 对所有文本生效且不受 null fontSize 影响。
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(s.fontSize / 15.0),
              ),
              child: child ?? const SizedBox.shrink(),
            ),
          ),
          ),
          home: BootstrapGate(settings: widget.settings),
        );
      },
    );
  }
}

/// **启动流程门**（2026-11-26 用户要求：启动页 + 首次教程页）。
///
/// 顺序：启动页（首次在此申请通知权限）→ 首次则教程页 → 主界面。
///
/// 为什么单独一个门而不是在 `main()` 里 await：
/// · 启动页本身就是 UI（要显示品牌画面），必须在树里；
/// · 权限弹窗需要 Activity 在前台，放 `runApp` 之后才稳。
class BootstrapGate extends StatefulWidget {
  const BootstrapGate({super.key, required this.settings});

  final SettingsController settings;

  /// 创建启动流程门控状态。
  @override
  State<BootstrapGate> createState() => _BootstrapGateState();
}

enum _BootPhase { splash, tutorial, chat }

class _BootstrapGateState extends State<BootstrapGate> {
  _BootPhase _phase = _BootPhase.splash;

  /// 根据当前启动阶段渲染启动页、首次引导页或聊天主界面。
  @override
  Widget build(BuildContext context) {
    return switch (_phase) {
      _BootPhase.splash => SplashScreen(
          onDone: ({required bool firstRun}) {
            if (!mounted) return;
            setState(() {
              _phase = firstRun ? _BootPhase.tutorial : _BootPhase.chat;
            });
          },
        ),
      _BootPhase.tutorial => OnboardingWizard(
          // ★ 2026-11-26（用户口述 4 步）：沙箱（不可跳）→ 外观 → 权限 → 语音。
          settings: widget.settings,
          onDone: () {
            if (!mounted) return;
            setState(() => _phase = _BootPhase.chat);
          },
        ),
      _BootPhase.chat => ChatScreen(settings: widget.settings),
    };
  }
}

/// **仅 debug 自检用**：走 Dart → Kotlin → PRoot 全链路，结果打 logcat。
///
/// 存在的理由：沙箱能力暂时还没有 UI 入口（UI 归前端线），
/// 但没有真机证据就不能说「打通了」。这是最小侵入的取证方式。
Future<void> _sandboxSelfTest() async {
  final sandbox = SandboxService();
  void log(String m) => debugPrint('SANDBOX_SELFTEST $m');

  try {
    log('=== 开始 ===');
    final st0 = await sandbox.status();
    log('status: installed=${st0.installed} prootReady=${st0.prootReady} '
        'rootfs="${st0.rootfsSummary}"');

    final st1 = st0.installed ? st0 : await sandbox.activate();
    log('activate: installed=${st1.installed} rootfs="${st1.rootfsSummary}"');

    // 流式输出：拿到什么打什么
    final done = Completer<SandboxExecResult>();
    final subOut = sandbox.outputStream.listen((c) {
      if (c.chunk.trim().isNotEmpty) log('out> ${c.chunk.trimRight()}');
    });
    final subDone = sandbox.doneStream.listen((d) {
      if (!done.isCompleted) done.complete(d.result);
    });
    final subErr = sandbox.errorStream.listen((e) {
      if (!done.isCompleted) {
        log('error: code=${e.code} msg=${e.message}');
        done.completeError(StateError(e.message));
      }
    });

    final submit = await sandbox.execute(
      'echo dart-to-kotlin-ok; pwd; id -u; cat /etc/alpine-release 2>/dev/null',
      workdir: '/',
      timeoutMs: 60000,
    );
    log('submit: ok=${submit.ok} id=${submit.id}');

    if (submit.ok) {
      final r = await done.future.timeout(const Duration(seconds: 90));
      log('done: exit=${r.exitCode} ${r.durationMs}ms success=${r.success}');
      log('stdout="${r.stdout.trim()}" stderr="${r.stderr.trim()}"');
    }

    // 命名挂载：Dart 侧只给 @name
    final w = await sandbox.writeFile('@workspace/dart_selftest.txt', 'dart-mount-ok');
    log('write @workspace/dart_selftest.txt: ok=${w.ok} err=${w.error}');

    // 四条通道的**真实原因**（写进验证手册用）
    final chans = await sandbox.queryChannels();
    for (final c in chans) {
      log('channel ${c.name}: available=${c.available} risk=${c.risk} '
          'reason="${c.reason}"');
    }

    final mounts = await sandbox.listMounts();
    log('mounts: ${mounts.map((m) => "${m.prefix}${m.readOnly ? "(只读)" : ""}").join(", ")}');

    // ---- T1 内置工具（aapt2/aidl/zipalign）是否真的解包并能执行 ----
    // 这是「内置≠生效」的唯一证据：资产在 APK 里躺着但没解包出来时，
    // 沙箱里 `command -v aapt2` 会找不到。
    final t1 = await _sandboxRunOnce(
      sandbox,
      'ls -l /opt/as 2>&1; echo "---"; /opt/as/aapt2 version 2>&1',
      log,
    );
    log('T1(aapt2): ${t1.trim().replaceAll("\n", " | ")}');

    // ---- T2 编译环境状态（不触发 415 MB 下载，只看装没装）----
    final t2 = await sandbox.buildSuiteStatus();
    log('T2: ready=${t2.ready} version="${t2.version}" '
        'missing=${t2.missing.join(",")} err=${t2.error ?? ""}');

    await subOut.cancel();
    await subDone.cancel();
    await subErr.cancel();
    log('=== 结束 ===');
  } catch (e) {
    log('!! 自检异常: $e');
  } finally {
    sandbox.dispose();
  }
}

/// 自检用：在沙箱里跑一条命令并收集输出（不依赖全局流监听）。
Future<String> _sandboxRunOnce(
  SandboxService sandbox,
  String command,
  void Function(String) log,
) async {
  final out = StringBuffer();
  final done = Completer<SandboxExecResult>();
  final subs = <StreamSubscription<Object?>>[
    sandbox.outputStream.listen((c) {
      if (c.isProgress || c.chunk.isEmpty) return;
      out.write(c.chunk);
    }),
    sandbox.doneStream.listen((d) {
      if (!done.isCompleted) done.complete(d.result);
    }),
    sandbox.errorStream.listen((e) {
      if (!done.isCompleted) {
        log('run error: code=${e.code} msg=${e.message}');
        done.complete(const SandboxExecResult(
          exitCode: -1,
          stdout: '',
          stderr: '',
          durationMs: 0,
          timedOut: false,
          cancelled: false,
          truncated: false,
        ));
      }
    }),
  ];
  final submit = await sandbox.execute(command, workdir: '/', timeoutMs: 120000);
  if (!submit.ok) {
    for (final s in subs) {
      await s.cancel();
    }
    return '提交失败：${submit.error}';
  }
  final r = await done.future.timeout(
    const Duration(seconds: 150),
    onTimeout: () => const SandboxExecResult(
      exitCode: -1,
      stdout: 'TIMEOUT',
      stderr: '',
      durationMs: 0,
      timedOut: true,
      cancelled: false,
      truncated: false,
    ),
  );
  for (final s in subs) {
    await s.cancel();
  }
  if (r.exitCode != 0) out.write(' [exit=${r.exitCode}]');
  return out.toString();
}

/// **仅真机验证用**：T2 编译环境激活（≈415 MB 下载）。
///
/// 会真的联网下载 JDK 17 / Gradle / android.jar —— 只在显式
/// `--dart-define=SANDBOX_T2_TEST=true` 时跑。进度打到 logcat。
Future<void> _sandboxT2ActivationTest() async {
  final sandbox = SandboxService();
  void log(String m) => debugPrint('SANDBOX_T2 $m');

  StreamSubscription<SandboxOutputChunk>? subOut;
  try {
    log('=== 开始 ===');
    final before = await sandbox.buildSuiteStatus();
    log('激活前: ready=${before.ready} missing=${before.missing.join(",")}');

    subOut = sandbox.outputStream.listen((c) {
      if (c.isProgress && c.progressMessage.isNotEmpty) {
        log('progress ${c.progressPercent}% ${c.progressMessage}');
      }
    });

    final sw = Stopwatch()..start();
    final r = await sandbox.activateBuildSuite();
    sw.stop();

    log('结果: ok=${r.ok} alreadyReady=${r.alreadyReady} '
        'ready=${r.ready} 耗时=${sw.elapsed.inSeconds}s');
    log('message: ${r.message}');

    final after = await sandbox.buildSuiteStatus();
    log('激活后: ready=${after.ready} version="${after.version}" '
        'parts=${after.parts}');

    // 「装好了」不能只看文件在不在 —— 真跑一次 javac / gradle，证明能执行
    if (after.ready) {
      final probe = await _sandboxRunOnce(
        sandbox,
        'export JAVA_HOME=/usr/lib/jvm/java-17-openjdk; '
        r'$JAVA_HOME/bin/javac -version 2>&1; '
        'echo ---; /opt/t2/gradle/bin/gradle --version 2>&1 | head -6; '
        'echo ---; ls -l /opt/t2/platform/android.jar 2>&1',
        log,
      );
      log('探针: ${probe.trim().replaceAll("\n", " | ")}');
    }
    log('=== 结束 ===');
  } catch (e) {
    log('!! 异常: $e');
  } finally {
    await subOut?.cancel();
    sandbox.dispose();
  }
}

/// **后台 Engine 自检**（仅 `--dart-define=BG_SELFTEST=true` 构建存在）。
///
/// 目的：验证"第二 Engine → 后台 Dart → LocalAgentExecutor → 工具"这条链路
/// 在**真机**上真的能落地，而不是只在单测里成立。
/// 任务：在默认工作区写一个 `bg-selftest.txt` 再回读（走真实 write_file/read_file）。
Future<void> runBackgroundEngineSelfTest() async {
  const channel = MethodChannel('heracles/command');
  try {
    final ws = await channel.invokeMapMethod<String, dynamic>('ensureAppWorkspace');
    final path = (ws?['path'] as String?)?.trim() ?? '';
    if (path.isEmpty) return;
    const taskId = 'selftest-1';
    final res = await MethodChannel('heracles/command').invokeMethod<dynamic>(
      'agentBg.startTask',
      {
        'task': <String, Object?>{
          'id': taskId,
          'instruction': '在工作区创建 bg-selftest.txt，内容为 hi（用 write_file），'
              '然后回读确认。完成后回答完成。',
          'workspacePath': path,
          'sessionId': 'agent-bg-selftest',
        },
      },
    ).timeout(const Duration(seconds: 240));
    debugPrint('HERC-BGSELFTEST 结果：$res');
    // Phase 4 验证：任务存档应当有这条任务且状态为 completed
    final st = await channel.invokeMapMethod<String, dynamic>('agentBg.status');
    debugPrint('HERC-BGSELFTEST 存档：${st?['tasks']}');
  } catch (e) {
    debugPrint('HERC-BGSELFTEST 失败：$e');
  }
}

/// **补偿检查自检**（仅 `--dart-define=BG_WATCHDOG_TEST=true` 构建存在）。
Future<void> runWatchdogSelfTest() async {
  try {
    final res = await const MethodChannel('heracles/command')
        .invokeMapMethod<String, dynamic>('agentBg.watchdogCheck')
        .timeout(const Duration(seconds: 20));
    debugPrint('HERC-WATCHDOG-TEST 结果：$res');
  } catch (e) {
    debugPrint('HERC-WATCHDOG-TEST 失败：$e');
  }
}
