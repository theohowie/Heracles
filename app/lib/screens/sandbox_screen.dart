import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/sandbox_service.dart';
import '../widgets/in_app_browser_sheet.dart';
import '../widgets/sandbox_env_section.dart';
import '../theme/adaptive_layout.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../widgets/bw_approval.dart';
import '../widgets/h_ui/h_button.dart';

import 'package:heracles/i18n/l10n.dart';

/// **沙箱页**（2026-10-28，docs/INTERFACE.md §8 + 用户定调）。
///
/// ## 定位（用户定调，别做偏）
///
/// 沙箱的消费者是 **agent**，不是用户：激活后 agent 的命令默认
/// 全部走沙箱，只有沙箱做不了的（动 Android 本身）才落手机 Shell。
/// 所以这一页**只是管理面** —— 激活、看状态、看挂载点、看通道、
/// 重置；**没有命令输入、没有独立执行界面**（执行都在对话的工具卡
/// 里看）。§8.5 旧版的「前端执行输出 UI」已按定调作废。
///
/// ## 口径红线（§8）
///
/// - 不把它描述成「安全沙箱」：PRoot 不是敌对代码隔离，它解决的
///   是文件污染与崩溃回滚；
/// - 界面只出现 `@name` 逻辑名，**绝不显示物理路径**；
///   ⚠️ 唯一例外（2026-10-29 T2-7）：**编译环境的安装目录**要显示 ——
///   它是 App 私有目录里的安装位置（排障第一问「装在哪、占多少」），
///   不是用户文件的物理路径；挂载点仍然只显示 `@name`。
/// - 2026-12-04（用户裁定）：删掉「执行通道」整块 —— 沙箱固定以普通
///   App 身份跑 PRoot；Shizuku / 无线 ADB 是**真机命令**的授权，不是
///   沙箱执行身份（shell 身份读不到 App 私有 rootfs），不在本页重复展示。
class SandboxScreen extends StatefulWidget {
  const SandboxScreen({super.key});

  /// 创建沙箱管理页对应的状态对象。
  @override
  State<SandboxScreen> createState() => _SandboxScreenState();
}

class _SandboxScreenState extends State<SandboxScreen> {
  final SandboxService _service = SandboxService();

  SandboxStatus? _status;
  List<SandboxMount> _mounts = const [];
  bool _activating = false;
  int _activatePercent = -1;
  String _activateStage = '';
  bool _resetting = false;

  // ---- T2 编译环境（2026-10-29）----
  SandboxBuildSuiteStatus? _suite;
  bool _activatingSuite = false;

  /// 卸载 T2 进行中（按钮置灰 + 转圈，防重复提交）
  bool _resettingSuite = false;
  int _suitePercent = -1;
  String _suiteStage = '';
  StreamSubscription<SandboxOutputChunk>? _suiteProgressSub;

  /// 加载沙箱与编译环境状态并订阅编译环境安装进度流。
  @override
  void initState() {
    super.initState();
    _refresh();
    _refreshSuite();
    // T2 下载 & 沙箱 2.0 内嵌 Termux 下载进度都从流式通道来（`isProgress` 帧）
    _service.attachOutputChannel();
    _suiteProgressSub = _service.outputStream.listen((c) {
      if (!c.isProgress || !mounted) return;
      if (_activating) {
        setState(() {
          _activatePercent = c.progressPercent;
          if (c.progressMessage.isNotEmpty) _activateStage = c.progressMessage;
        });
        return;
      }
      if (!_activatingSuite) return;
      setState(() {
        _suitePercent = c.progressPercent;
        if (c.progressMessage.isNotEmpty) _suiteStage = c.progressMessage;
      });
    });
  }

  /// 取消编译环境进度订阅并释放沙箱服务资源。
  @override
  void dispose() {
    _suiteProgressSub?.cancel();
    _service.dispose();
    super.dispose();
  }

  /// 刷新 T2 编译环境安装状态与磁盘占用信息。
  Future<void> _refreshSuite() async {
    final s = await _service.buildSuiteStatus();
    if (!mounted) return;
    setState(() => _suite = s);
  }

  /// 刷新沙箱安装状态及已挂载点列表。
  Future<void> _refresh() async {
    final st = await _service.status();
    final mounts = await _service.listMounts();
    if (!mounted) return;
    setState(() {
      _status = st;
      _mounts = mounts;
    });
  }

  /// 激活沙箱 2.0（Alpine rootfs + 内嵌 Termux）并更新界面状态与提示。
  Future<void> _activate() async {
    if (_activating) return;
    setState(() {
      _activating = true;
      _activatePercent = -1;
      _activateStage = tr('正在激活沙箱 2.0（Alpine + 内嵌 Termux）…');
    });
    final st = await _service.activate();
    if (!mounted) return;
    setState(() {
      _activating = false;
      _activatePercent = -1;
      _activateStage = '';
      _status = st;
    });
    if (st.installed) {
      if (st.termuxInstalled) {
        showIosToast(context, tr('沙箱 2.0（含内嵌 Termux）已激活'));
      } else if (st.termuxError.isNotEmpty) {
        showIosToast(context, 'Alpine 已就绪；${st.termuxError}');
      } else {
        showIosToast(context, tr('沙箱已激活'));
      }
      _refresh();
    } else {
      showIosToast(context, tr('激活失败：内置环境不可用时需要联网重试'));
    }
  }

  /// 弹出二次确认后重置整个沙箱环境及缓存。
  Future<void> _reset() async {
    if (_resetting) return;
    final ok = await showBwConfirmSheet(
      context,
      title: tr('重置沙箱？'),
      message: tr(
        '沙箱里的环境、产物和缓存会被整块清掉，回到未激活状态。'
        '挂载点指向的外部文件不受影响。',
      ),
      confirmLabel: tr('重置'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _resetting = true);
    final st = await _service.reset();
    if (!mounted) return;
    setState(() {
      _resetting = false;
      _status = st;
    });
    if (!st.installed) {
      showIosToast(context, tr('沙箱已重置'));
      _refresh();
    } else {
      showIosToast(context, tr('重置失败：后端尚未支持重置'));
    }
  }

  /// 构建沙箱状态、挂载点、编译环境及管理操作列表。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final st = _status;
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text(tr('沙箱 2.0')),
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 21),
          onPressed: () => AdaptiveLayout.adaptivePop(context),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          HSpace.lg,
          HSpace.md,
          HSpace.lg,
          HSpace.xl,
        ),
        children: [
          _statusCard(h, st),
          const SizedBox(height: HSpace.lg),
          _sectionLabel(h, tr('挂载点')),
          _mountsCard(h, st),
          const SizedBox(height: HSpace.sm),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              tr('沙箱命令固定以普通 App 身份运行。'),
              style: TextStyle(
                fontSize: kBodySize,
                height: 1.5,
                color: h.textFaint,
              ),
            ),
          ),
          if (st != null && st.installed) ...[
            const SizedBox(height: HSpace.lg),
            _sectionLabel(h, tr('编译环境')),
            _buildSuiteCard(h),
            const SizedBox(height: HSpace.lg),
            _sectionLabel(h, tr('环境')),
            const SandboxEnvSection(),
            const SizedBox(height: HSpace.lg),
            _sectionLabel(h, tr('Git 与 SSH')),
            _gitSshCard(h),
            const SizedBox(height: HSpace.lg),
            _sectionLabel(h, tr('快照备份')),
            _snapshotCard(h),
            const SizedBox(height: HSpace.lg),
            _sectionLabel(h, tr('本地端口预览')),
            _localPortCard(h),
            const SizedBox(height: HSpace.lg),
            _sectionLabel(h, tr('管理')),
            _resetCard(h),
          ],
        ],
      ),
    );
  }

  bool _installingGitSsh = false;
  bool _snapshotBusy = false;
  List<String> _snapshots = const <String>[];
  List<int> _openPorts = const <int>[];
  bool _probingPorts = false;
  bool _snapshotsLoaded = false;

  static const String _kSnapshotsPrefKey = 'heracles.sandbox.snapshots.v1';

  Future<void> _ensureSnapshotsLoaded() async {
    if (_snapshotsLoaded) return;
    _snapshotsLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_kSnapshotsPrefKey) ?? const <String>[];
      if (mounted) setState(() => _snapshots = List<String>.from(list));
    } catch (_) {}
  }

  Future<void> _saveSnapshots(List<String> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_kSnapshotsPrefKey, list);
    } catch (_) {}
  }

  /// #21：沙箱快照备份与一键回滚卡片。
  Widget _snapshotCard(Hue h) {
    unawaited(_ensureSnapshotsLoaded());
    return _card(
      h,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HButton(
            label: _snapshotBusy ? tr('处理中…') : tr('创建当前快照'),
            variant: HButtonVariant.primary,
            onPressed: _snapshotBusy
                ? null
                : () async {
                    setState(() => _snapshotBusy = true);
                    final now = DateTime.now();
                    final name =
                        'snap-${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
                    final res = await _service.snapshot(name);
                    if (!mounted) return;
                    setState(() => _snapshotBusy = false);
                    if (res == null || !res.ok) {
                      showIosToast(context, res?.error ?? '创建快照失败');
                      return;
                    }
                    final next = [res.name, ..._snapshots.where((s) => s != res.name)];
                    setState(() => _snapshots = next);
                    await _saveSnapshots(next);
                    if (!mounted) return;
                    showIosToast(context, '已保存快照：${res.name}');
                  },
          ),
          if (_snapshots.isNotEmpty) ...[
            const SizedBox(height: HSpace.md),
            for (final snap in _snapshots.take(5))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        snap,
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontFamily: 'monospace',
                          color: h.text,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: _snapshotBusy
                          ? null
                          : () async {
                              setState(() => _snapshotBusy = true);
                              await _service.reset(snapshot: snap);
                              if (!mounted) return;
                              setState(() => _snapshotBusy = false);
                              showIosToast(context, '已回滚到 $snap');
                            },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: h.surface,
                          borderRadius: BorderRadius.circular(HRadius.pill),
                          border: Border.all(color: h.border),
                        ),
                        child: Text(
                          tr('回滚'),
                          style: TextStyle(
                            fontSize: kBodySize,
                            color: h.text,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  /// #21：本机开发服务器端口探测与内置浏览器一键预览卡片。
  Widget _localPortCard(Hue h) {
    final ports = <int>{..._openPorts, 3000, 5173, 8000, 8080}.toList()..sort();
    return _card(
      h,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HButton(
            label: _probingPorts ? tr('扫描中…') : tr('扫描监听端口'),
            variant: HButtonVariant.outlined,
            onPressed: _probingPorts
                ? null
                : () async {
                    setState(() => _probingPorts = true);
                    final found = await SandboxService.probeLocalPorts();
                    if (!mounted) return;
                    setState(() {
                      _openPorts = found;
                      _probingPorts = false;
                    });
                    showIosToast(
                      context,
                      found.isEmpty
                          ? '未发现监听端口'
                          : '发现端口：${found.join(', ')}',
                    );
                  },
          ),
          const SizedBox(height: HSpace.md),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in ports)
                GestureDetector(
                  onTap: () => unawaited(
                    showInAppBrowserSheet(
                      context,
                      initialUrl: 'http://127.0.0.1:$p',
                      title: 'localhost:$p',
                    ),
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: _openPorts.contains(p) ? h.text : h.surface,
                      borderRadius: BorderRadius.circular(HRadius.pill),
                      border: Border.all(color: h.border),
                    ),
                    child: Text(
                      ':$p',
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontFamily: 'monospace',
                        color: _openPorts.contains(p) ? h.bg : h.text,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// #15：沙箱原生 git + OpenSSH 一键安装与 SSH 公钥生成/复制卡片。
  Widget _gitSshCard(Hue h) {
    return _card(
      h,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HButton(
            label: _installingGitSsh ? tr('安装中…') : tr('安装 git + OpenSSH'),
            variant: HButtonVariant.primary,
            onPressed: _installingGitSsh
                ? null
                : () async {
                    setState(() => _installingGitSsh = true);
                    final res = await _service.installGitAndSsh();
                    if (!mounted) return;
                    setState(() => _installingGitSsh = false);
                    showIosToast(
                      context,
                      res.ok ? res.message : '安装失败：${res.message}',
                    );
                  },
          ),
          const SizedBox(height: HSpace.sm),
          HButton(
            label: tr('生成并复制 SSH 公钥'),
            variant: HButtonVariant.outlined,
            onPressed: _installingGitSsh
                ? null
                : () async {
                    final res = await _service.ensureSshKey();
                    if (!mounted) return;
                    if (!res.ok || res.publicKey == null) {
                      showIosToast(context, res.error ?? '生成公钥失败');
                      return;
                    }
                    await Clipboard.setData(
                      ClipboardData(text: res.publicKey!),
                    );
                    if (!mounted) return;
                    showIosToast(context, tr('已复制 SSH 公钥'));
                  },
          ),
        ],
      ),
    );
  }

  /// 构建沙箱各区块的小节标题文本。
  Widget _sectionLabel(Hue h, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, HSpace.sm),
      child: Text(
        text,
        style: TextStyle(
          fontSize: kBodySize,
          fontWeight: FontWeight.w600,
          color: h.textDim,
        ),
      ),
    );
  }

  /// 构建统一圆角背景的设置卡片容器。
  Widget _card(Hue h, Widget child) {
    return Container(
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.xl),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
      child: child,
    );
  }

  /// 构建显示沙箱就绪状态与激活按钮的顶部卡片。
  Widget _statusCard(Hue h, SandboxStatus? st) {
    final installed = st?.installed ?? false;
    return _card(
      h,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: st == null
                      ? h.textFaint
                      : installed
                      ? HColors.successOn(h.dark)
                      : h.textFaint,
                ),
              ),
              const SizedBox(width: HSpace.sm),
              Text(
                st == null ? tr('正在读取状态…') : (installed ? tr('已激活') : '未激活'),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: h.text,
                ),
              ),
              if (st != null && installed && st.prootReady) ...[
                const Spacer(),
                Text(
                  tr('PRoot 就绪'),
                  style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                ),
              ],
            ],
          ),
          const SizedBox(height: HSpace.sm),
          Text(
            installed
                ? (st!.rootfsSummary.isEmpty
                      ? tr('内置 Linux 环境已就绪')
                      : st.rootfsSummary)
                : tr('沙箱 2.0 · Alpine Linux + 内嵌 Termux（termux/termux-packages）'),
            style: TextStyle(fontSize: kBodySize, color: h.textDim, height: 1.5),
          ),
          if (st != null && installed) ...[
            const SizedBox(height: HSpace.xs),
            Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: st.termuxInstalled
                        ? HColors.successOn(h.dark)
                        : HColors.warnOn(h.dark),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    st.termuxInstalled
                        ? '内嵌 ${st.termuxSummary.isEmpty ? "Termux 已就绪" : st.termuxSummary}'
                        : tr('内嵌 Termux 未激活（需联网下载 bootstrap）'),
                    style: TextStyle(
                      fontSize: kBodySize,
                      color: h.textDim,
                      height: 1.4,
                    ),
                  ),
                ),
                if (!st.termuxInstalled && !_activating)
                  GestureDetector(
                    onTap: _activate,
                    child: Text(
                      tr('立即安装'),
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight: FontWeight.w600,
                        color: h.text,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (_activating) ...[
            const SizedBox(height: HSpace.sm),
            if (_activateStage.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  _activateStage,
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
              ),
            LinearProgressIndicator(
              value: _activatePercent >= 0
                  ? (_activatePercent / 100.0).clamp(0.0, 1.0)
                  : null,
              minHeight: 4,
              backgroundColor: h.border,
              valueColor: AlwaysStoppedAnimation<Color>(h.text),
            ),
          ],
          if (st != null && installed && !st.prootReady) ...[
            const SizedBox(height: HSpace.xs),
            Text(
              tr('PRoot 尚未就绪，命令暂时无法在沙箱执行'),
              style: TextStyle(
                fontSize: kBodySize,
                color: HColors.warnOn(h.dark),
                height: 1.5,
              ),
            ),
          ],
          if (st != null && !installed) ...[
            const SizedBox(height: HSpace.md),
            GestureDetector(
              onTap: _activating ? null : _activate,
              behavior: HitTestBehavior.opaque,
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  color: h.text,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Center(
                  child: _activating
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
                              tr('正在解包 rootfs…'),
                              style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: h.bg,
                              ),
                            ),
                          ],
                        )
                      : Text(
                          tr('激活沙箱'),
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
    );
  }

  /// 构建展示逻辑挂载点列表及其读写权限的卡片。
  Widget _mountsCard(Hue h, SandboxStatus? st) {
    final installed = st?.installed ?? false;
    if (!installed) {
      return _card(
        h,
        Text(
          tr('激活后显示'),
          style: TextStyle(fontSize: kBodySize, color: h.textFaint, height: 1.5),
        ),
      );
    }
    if (_mounts.isEmpty) {
      return _card(
        h,
        Text(
          tr('暂无挂载点'),
          style: TextStyle(fontSize: kBodySize, color: h.textFaint, height: 1.5),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.xl),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
      child: Column(
        children: [
          for (var i = 0; i < _mounts.length; i++) ...[
            if (i > 0) Divider(height: 1, color: h.border),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _mounts[i].prefix,
                          style: const TextStyle(
                            fontFamily: kMonoFontFamily,
                            fontFamilyFallback: kMonoFallback,
                            fontSize: kBodySize,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (_mounts[i].description.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            _mounts[i].description,
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: h.textFaint,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: HSpace.sm),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: _mounts[i].readOnly
                          ? HColors.warnOn(h.dark).withValues(alpha: 0.16)
                          : h.surface,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      _mounts[i].readOnly ? tr('只读') : '读写',
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight: FontWeight.w600,
                        color: _mounts[i].readOnly
                            ? HColors.warnOn(h.dark)
                            : h.textDim,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- T2 编译环境

  /// 「编译环境」卡片：显示 T2（JDK+Gradle+android.jar）状态，提供激活/卸载入口。
  ///
  /// 为什么单独一张卡而不是塞进「管理」：它不是"危险操作"，是**功能开关** ——
  /// 激活后沙箱才具备「从源码编 APK」的能力，用户需要看到体积与收益再决定。
  ///
  /// 2026-10-29 T2-7 补齐「已安装」的真相：装好之后用户必须能看到
  /// **实际占用多少、装在哪**（后端 `buildSuiteStatus` 现在给
  /// `occupiedBytes` / `installDir`），并且能**单独卸载** T2 ——
  /// 旧版只能「重置沙箱」整个回滚（连 T0 一起清），代价太大。
  Widget _buildSuiteCard(Hue h) {
    final s = _suite;
    final ready = s?.ready ?? false;
    final missing = s?.missing ?? const <String>[];
    final labels = <String, String>{
      'jdk': 'JDK 17',
      'gradle': 'Gradle',
      'androidJar': 'android.jar',
    };
    final missingText = missing.map((k) => labels[k] ?? k).join('、');
    final version = s?.version ?? '';
    final occupied = s?.occupiedBytes ?? 0;
    final installDir = s?.installDir ?? '';

    return GestureDetector(
      onTap: (ready || _activatingSuite) ? null : _activateSuite,
      behavior: HitTestBehavior.opaque,
      child: Container(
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
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ready ? tr('编译环境 · 已就绪') : '编译环境 · 未安装',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: h.text,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        ready
                            ? '已安装 · 实际占用 ${_formatBytes(occupied)}'
                                  '${version.isEmpty ? '' : ' · 版本 $version'}'
                            : (_activatingSuite
                                  ? (_suiteStage.isEmpty
                                        ? tr('正在准备…')
                                        : _suiteStage)
                                  : '约 415 MB · 需要联网下载${missingText.isEmpty ? '' : '（缺 $missingText）'}'),
                        style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (!ready)
                  _activatingSuite
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: h.textFaint,
                          ),
                        )
                      // ★ 用**真按钮**而不是整行手势（2026-10-29 真机：整行 tap 不响应）
                      //   415 MB 的动作本来也该是个明确按钮，用户要有「按下去」的确定感。
                      : HButton(
                          label: tr('下载'),
                          compact: true,
                          pill: true,
                          onPressed: _activateSuite,
                        ),
              ],
            ),
            // ---- 已安装：装在哪 + 单独卸载（2026-10-29 T2-7）----
            if (ready && installDir.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                tr('安装位置'),
                style: TextStyle(fontSize: kBodySize, color: h.textFaint),
              ),
              const SizedBox(height: 2),
              Text(
                // 路径没有空格，Flutter 不会在 `/` 处折行 ⇒ 必须给零宽断点，
                // 否则 393dp 真机上整串会右侧溢出（这里只影响**显示**）。
                _wrapPathForDisplay(installDir),
                style: TextStyle(
                  fontFamily: kMonoFontFamily,
                  fontFamilyFallback: kMonoFallback,
                  fontSize: kBodySize,
                  height: 1.45,
                  color: h.textFaint,
                ),
              ),
              const SizedBox(height: 10),
              HButton(
                label: tr('卸载编译环境'),
                variant: HButtonVariant.dangerOutlined,
                compact: true,
                pill: true,
                busy: _resettingSuite,
                onPressed: _resettingSuite ? null : _uninstallSuite,
              ),
            ],
            if (_activatingSuite) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  // percent < 0 = 不确定进度（不画假百分比）
                  value: _suitePercent >= 0 ? _suitePercent / 100 : null,
                  minHeight: 3,
                  backgroundColor: h.border,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 激活 T2。**先确认**（415 MB 不能默默花用户流量），再下载。
  Future<void> _activateSuite() async {
    final ok = await showBwConfirmSheet(
      context,
      title: tr('下载编译环境？'),
      message: tr(
        '需要下载约 415 MB（JDK 17 + Gradle + android.jar）。'
        '建议在 Wi-Fi 下进行；中断后可以续传。',
      ),
      confirmLabel: tr('下载'),
    );
    if (ok != true) return;

    setState(() {
      _activatingSuite = true;
      _suitePercent = -1;
      _suiteStage = '正在准备…';
    });
    final r = await _service.activateBuildSuite();
    await _refreshSuite();
    if (!mounted) return;
    setState(() {
      _activatingSuite = false;
      _suitePercent = -1;
      _suiteStage = '';
    });
    showIosToast(
      context,
      r.ok ? (r.alreadyReady ? tr('编译环境已就绪') : '编译环境已装好') : '失败：${r.message}',
    );
  }

  /// **卸载 T2 编译环境**（2026-10-29 T2-7）。
  ///
  /// 为什么不能只靠 `resetBuildSuite()` 的 bool：它分不清"删干净了"和
  /// "删了一半/还留着"。这里按三步走：
  /// 1. 二次确认，写清会删 JDK 17 / Gradle / android.jar 与体积（破坏性）；
  /// 2. `resetBuildSuiteVerbose()` 拿到删除清单 / 失败项 / 实测释放字节；
  /// 3. **重查** `buildSuiteStatus()` —— 以磁盘真相为准：
  ///    · 仍 `ready` ⇒ 「卸载未完成 + 原因」，卡片保持已就绪（不画假状态）；
  ///    · 不 ready 但仍有 `occupiedBytes` ⇒ 人话说「还剩多少、在哪」；
  ///    · 都干净 ⇒ 「编译环境已卸载（释放 N）」。
  ///
  /// 只动 T2 —— 不碰 T0 rootfs（「重置沙箱」仍是另一条路）。
  Future<void> _uninstallSuite() async {
    if (_resettingSuite) return;
    final bytes = _suite?.occupiedBytes ?? 0;
    final sizeText = bytes > 0 ? _formatBytes(bytes) : '';
    final ok = await showBwConfirmSheet(
      context,
      title: tr('卸载编译环境？'),
      // 含运行时插值（体积文案），不包 tr()：英文下这里仍显示中文，
      // 属于「分批覆盖」的已知缺口（字典 key 无法承载变量）。
      message:
          '会删除沙箱里的 JDK 17、Gradle 和 android.jar'
          '${sizeText.isEmpty ? '' : '（约 $sizeText）'}。'
          '卸载后沙箱就不能编译 APK 了，下次要用需要重新下载；'
          '源码工作区与手机的其它文件不受影响。',
      confirmLabel: tr('卸载'),
      destructive: true,
    );
    if (ok != true || !mounted) return;

    setState(() => _resettingSuite = true);
    final r = await _service.resetBuildSuiteVerbose();
    // ★ 重查：不信 reset 的返回值，以磁盘真相为准（任务书明确要求）。
    await _refreshSuite();
    if (!mounted) return;
    setState(() => _resettingSuite = false);

    final after = _suite;
    final stillReady = after?.ready ?? false;
    final residualBytes = after?.occupiedBytes ?? 0;
    final where = _tailPath(after?.installDir ?? r.installDir);
    if (stillReady) {
      showIosToast(context, '卸载未完成：${_resetFailureText(r)}');
    } else if (residualBytes > 0) {
      // 文件没删干净就不说"已卸载"——剩多少、在哪，让用户能自己再看一眼。
      showIosToast(
        context,
        '卸载后仍残留 ${_formatBytes(residualBytes)}（$where），可以再试一次',
      );
    } else if (!r.ok) {
      showIosToast(context, '卸载未完成：${_resetFailureText(r)}');
    } else {
      showIosToast(context, '编译环境已卸载（释放 ${_formatBytes(r.freedBytes)}）');
    }
  }

  /// 失败项转人话：优先点名"哪一项没删掉 + 为什么"。
  String _resetFailureText(SandboxBuildSuiteResetResult r) {
    if (r.failed.isNotEmpty) {
      return r.failed.take(2).map((f) => '${f.path}（${f.reason}）').join('；');
    }
    return r.message.isEmpty ? tr('后端未返回原因') : r.message;
  }

  /// 构建触发重置沙箱操作的危险操作卡片。
  Widget _resetCard(Hue h) {
    return GestureDetector(
      onTap: _resetting ? null : _reset,
      behavior: HitTestBehavior.opaque,
      child: Container(
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.xl),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('重置沙箱'),
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w500,
                      color: HColors.errorOn(h.dark),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    tr('清除环境与产物'),
                    style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                  ),
                ],
              ),
            ),
            if (_resetting)
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: h.textFaint,
                ),
              )
            else
              Icon(AppIcons.chevronRight, size: 16, color: h.textFaint),
          ],
        ),
      ),
    );
  }
}

// ============================================================ 展示小工具

/// 字节数 → 人话（502.0 MB / 120.7 MB / 1.4 GB）。
///
/// 与 Kotlin `formatBytes` 同口径（1024 进制、一位小数）；只用于 T2 卡片的
/// 「实际占用 / 卸载可释放」，数字**来自后端实测**，不在这里估算。
String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const gb = 1024 * 1024 * 1024;
  const mb = 1024 * 1024;
  const kb = 1024;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(1)} GB';
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(1)} KB';
  return '$bytes B';
}

/// 长路径加零宽断点（U+200B）：Flutter 的换行只在空格等处断，
/// 一条没有空格的宿主绝对路径在 393dp 真机上会**整串右侧溢出**。
/// 只影响显示，数据本身不改（测试比对前把 U+200B 剥掉即可）。
String _wrapPathForDisplay(String path) => path.replaceAll('/', '/\u200B');

/// 取路径末两段（`…/opt/t2`）——Toast 里带全路径太长，说清"在哪"就够。
String _tailPath(String path) {
  final parts = path.split('/').where((s) => s.isNotEmpty).toList();
  if (parts.length <= 2) return path;
  return '…/${parts.sublist(parts.length - 2).join('/')}';
}
