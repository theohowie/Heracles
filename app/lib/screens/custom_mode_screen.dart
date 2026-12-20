import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/l10n.dart';
import '../services/custom_mode_store.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../widgets/bw_approval.dart';
import '../widgets/declarative_feature_view.dart';

/// 自定义模式管理页（严格遵循 08-customization.md + 附录 A，零业务硬编码）。
///
/// 仅使用两级字号（kTitleSize 21 / kBodySize 15），无说明书式填充文案。
class CustomModeScreen extends StatefulWidget {
  const CustomModeScreen({
    super.key,
    this.onStartInSessionCustomMode,
  });

  /// 跳回会话并开启自定义模式（可选传入要修改的已有功能 ID）。
  final void Function({String? editingFeatureId})? onStartInSessionCustomMode;

  @override
  State<CustomModeScreen> createState() => _CustomModeScreenState();
}

class _CustomModeScreenState extends State<CustomModeScreen> {
  final CustomModeStore _store = CustomModeStore.instance;

  /// 0: 我的功能 · 1: 已隐藏 · 2: 变更记录 · 3: 能力开关
  int _tab = 0;

  /// 变更记录筛选：`all` | `learned` | `repaired` | `added`
  String _logFilter = 'all';

  @override
  void initState() {
    super.initState();
    _store.addListener(_refresh);
    _store.ensureLoaded();
  }

  @override
  void dispose() {
    _store.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _toast(String text) {
    if (!mounted) return;
    showIosToast(context, text);
  }

  void _enterChatCustomMode({String? editingFeatureId}) {
    widget.onStartInSessionCustomMode?.call(editingFeatureId: editingFeatureId);
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openImportJsonSheet() async {
    final h = Hue.of(context);
    final ctrl = TextEditingController();
    FeatureDraft? previewDraft;
    String? parseErr;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => BwSheetShell(
        onDismissRequest: () => Navigator.of(ctx).pop(),
        title: tr('导入声明式功能清单'),
        child: StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                8,
                18,
                MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: ctrl,
                      maxLines: 6,
                      style: TextStyle(fontSize: kBodySize, color: h.text),
                      decoration: InputDecoration(
                        hintText: tr('粘贴 JSON 清单'),
                        hintStyle: TextStyle(
                          fontSize: kBodySize,
                          color: h.textFaint,
                        ),
                        filled: true,
                        fillColor: h.surfaceAlt,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: h.border),
                        ),
                      ),
                    ),
                  if (parseErr != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      parseErr!,
                      style: const TextStyle(
                        fontSize: kBodySize,
                        color: Color(0xFFD93025),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: h.accent,
                      foregroundColor: h.onAccent,
                    ),
                    onPressed: () {
                      final d = _store.importDraftFromJson(ctrl.text);
                      setSheetState(() {
                        if (d == null) {
                          parseErr = tr('JSON 格式无效');
                          previewDraft = null;
                        } else {
                          parseErr = null;
                          previewDraft = d;
                        }
                      });
                    },
                    child: Text(
                      tr('解析并试用'),
                      style: const TextStyle(fontSize: kBodySize),
                    ),
                  ),
                  if (previewDraft != null)
                    CustomFeatureTrialCard(spec: previewDraft!.spec),
                ],
              ),
            ),
          );
          },
        ),
      ),
    );
    ctrl.dispose();
  }

  Future<void> _confirmUninstall(InstalledDeclarativeFeature feat) async {
    final h = Hue.of(context);
    var clearData = false;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => BwSheetShell(
        onDismissRequest: () => Navigator.of(ctx).pop(false),
        title: tr('卸载「{name}」', args: {'name': feat.spec.title}),
        child: StatefulBuilder(
          builder: (ctx, setSheetState) => SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CheckboxListTile(
                    value: clearData,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      tr('同时清除该功能数据'),
                      style: TextStyle(fontSize: kBodySize, color: h.text),
                    ),
                    onChanged: (v) => setSheetState(() => clearData = v == true),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: () => Navigator.of(ctx).pop(false),
                          child: Text(
                            tr('取消'),
                            style: TextStyle(fontSize: kBodySize, color: h.textDim),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: HColors.error,
                          ),
                          onPressed: () => Navigator.of(ctx).pop(true),
                          child: Text(
                            tr('卸载'),
                            style: const TextStyle(
                              fontSize: kBodySize,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (ok == true) {
      _store.uninstallFeature(feat.spec.id, clearUserData: clearData);
    }
  }

  void _openPreferencesSheet(InstalledDeclarativeFeature feat) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => BwSheetShell(
        onDismissRequest: () => Navigator.of(ctx).pop(),
        title: tr('{name} · 偏好', args: {'name': feat.spec.title}),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: ListenableBuilder(
              listenable: _store,
              builder: (_, _) {
                final latest = _store.featureById(feat.spec.id) ?? feat;
                return DeclarativeFeatureView(
                  spec: latest.spec,
                  viewId: 'preferences',
                  settings: latest.settings,
                  onSettingChanged: (k, v) =>
                      _store.updateFeatureSetting(latest.spec.id, k, v),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        backgroundColor: h.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          '自定义模式',
          style: TextStyle(
            fontSize: kTitleSize,
            fontWeight: FontWeight.w600,
            color: h.text,
          ),
        ),
      ),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              children: [
                _tabPill(h, 0, '我的功能'),
                const SizedBox(width: 8),
                _tabPill(h, 1, '已隐藏'),
                const SizedBox(width: 8),
                _tabPill(h, 2, '变更记录'),
                const SizedBox(width: 8),
                _tabPill(h, 3, '能力开关'),
              ],
            ),
          ),
          Expanded(
            child: switch (_tab) {
              0 => _buildMyFeatures(h),
              1 => _buildHiddenTab(h),
              2 => _buildChangeLogTab(h),
              _ => _buildCapabilitiesTab(h),
            },
          ),
        ],
      ),
    );
  }

  Widget _tabPill(Hue h, int idx, String label) {
    final active = _tab == idx;
    return GestureDetector(
      onTap: () => setState(() => _tab = idx),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: active ? h.accent : h.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: active ? h.accent : h.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: kBodySize,
            fontWeight: active ? FontWeight.w600 : FontWeight.normal,
            color: active ? h.onAccent : h.text,
          ),
        ),
      ),
    );
  }

  Widget _buildMyFeatures(Hue h) {
    final features = _store.visibleInstalledFeatures;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: h.accent,
                foregroundColor: h.onAccent,
              ),
              onPressed: () => _enterChatCustomMode(),
              icon: const Icon(CupertinoIcons.sparkles, size: 18),
              label: const Text(
                '在会话中定制',
                style: TextStyle(fontSize: kBodySize),
              ),
            ),
            OutlinedButton(
              onPressed: _openImportJsonSheet,
              child: Text(
                '导入 JSON',
                style: TextStyle(fontSize: kBodySize, color: h.text),
              ),
            ),
            if (features.isNotEmpty)
              OutlinedButton(
                onPressed: () {
                  Clipboard.setData(
                    ClipboardData(text: _store.exportShareJson()),
                  );
                  _toast('已复制无凭据分享包');
                },
                child: Text(
                  '导出分享包',
                  style: TextStyle(fontSize: kBodySize, color: h.text),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (features.isEmpty)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: h.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: h.border),
            ),
            child: Text(
              '暂无已启用功能',
              style: TextStyle(fontSize: kBodySize, color: h.textDim),
            ),
          )
        else
          for (final feat in features) _featureCard(h, feat),
      ],
    );
  }

  Widget _featureCard(Hue h, InstalledDeclarativeFeature feat) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: h.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${feat.spec.title} · v${feat.spec.version}',
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w600,
                    color: h.text,
                  ),
                ),
              ),
              Switch.adaptive(
                value: feat.enabled,
                onChanged: (v) => _store.setFeatureEnabled(feat.spec.id, v),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: h.accent,
                  foregroundColor: h.onAccent,
                ),
                onPressed: feat.enabled
                    ? () {
                        Navigator.of(context).push(
                          CupertinoPageRoute<void>(
                            builder: (_) => DeclarativeFeatureScreen(
                              featureId: feat.spec.id,
                            ),
                          ),
                        );
                      }
                    : null,
                child: const Text('打开', style: TextStyle(fontSize: kBodySize)),
              ),
              OutlinedButton(
                onPressed: () =>
                    _enterChatCustomMode(editingFeatureId: feat.spec.id),
                child: Text(
                  '修改',
                  style: TextStyle(fontSize: kBodySize, color: h.text),
                ),
              ),
              if (feat.preferencesView != null)
                OutlinedButton(
                  onPressed: () => _openPreferencesSheet(feat),
                  child: Text(
                    '偏好',
                    style: TextStyle(fontSize: kBodySize, color: h.text),
                  ),
                ),
              TextButton(
                onPressed: () => _store.hideFeature(feat.spec.id),
                child: Text(
                  '隐藏',
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
              ),
              if (feat.history.isNotEmpty)
                TextButton(
                  onPressed: () {
                    final r = _store.rollbackFeature(feat.spec.id);
                    if (!r.ok && r.message != null) _toast(r.message!);
                  },
                  child: Text(
                    '回退',
                    style: TextStyle(fontSize: kBodySize, color: h.text),
                  ),
                ),
              TextButton(
                onPressed: () => _confirmUninstall(feat),
                child: const Text(
                  '卸载',
                  style: TextStyle(fontSize: kBodySize, color: Color(0xFFD93025)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHiddenTab(Hue h) {
    final hiddenFeats = _store.hiddenFeatures;
    final hiddenBuiltins = _store.hiddenBuiltinEntries;
    final visibleBuiltins = kBuiltinCustomEntryLabels.entries
        .where((e) => !hiddenBuiltins.contains(e.key))
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        if (hiddenFeats.isEmpty && hiddenBuiltins.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: h.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: h.border),
            ),
            child: Text(
              '暂无已隐藏入口',
              style: TextStyle(fontSize: kBodySize, color: h.textDim),
            ),
          )
        else ...[
          for (final feat in hiddenFeats)
            _simpleActionCard(
              h,
              title: feat.spec.title,
              actionLabel: '恢复',
              onTap: () => _store.restoreFeature(feat.spec.id),
            ),
          for (final id in hiddenBuiltins)
            _simpleActionCard(
              h,
              title: kBuiltinCustomEntryLabels[id] ?? id,
              actionLabel: '恢复',
              onTap: () => _store.restoreBuiltinEntry(id),
            ),
        ],
        if (visibleBuiltins.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            '内置入口',
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w600,
              color: h.textDim,
            ),
          ),
          const SizedBox(height: 8),
          for (final e in visibleBuiltins)
            _simpleActionCard(
              h,
              title: e.value,
              actionLabel: '隐藏',
              onTap: () {
                final res = _store.hideBuiltinEntry(e.key);
                if (!res.ok && res.message != null) _toast(res.message!);
              },
            ),
        ],
      ],
    );
  }

  Widget _simpleActionCard(
    Hue h, {
    required String title,
    required String actionLabel,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: h.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(fontSize: kBodySize, color: h.text),
            ),
          ),
          TextButton(
            onPressed: onTap,
            child: Text(
              actionLabel,
              style: TextStyle(fontSize: kBodySize, color: h.text),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChangeLogTab(Hue h) {
    final all = _store.changeLog;
    final filtered = _logFilter == 'all'
        ? all
        : all.where((c) => c.category == _logFilter).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _filterPill(h, 'all', '全部'),
            _filterPill(h, 'learned', '记住了'),
            _filterPill(h, 'repaired', '修复了'),
            _filterPill(h, 'added', '新增了'),
          ],
        ),
        const SizedBox(height: 14),
        if (filtered.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: h.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: h.border),
            ),
            child: Text(
              '暂无变更记录',
              style: TextStyle(fontSize: kBodySize, color: h.textDim),
            ),
          )
        else
          for (final rec in filtered)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: h.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: h.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rec.title,
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontWeight: FontWeight.w600,
                            color: rec.undone ? h.textDim : h.text,
                          ),
                        ),
                        if (rec.summary.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            rec.summary,
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: h.textDim,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (rec.undone)
                    Text(
                      '已撤销',
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    )
                  else if (rec.undoMeta.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        final res = _store.undoChange(rec.changeId);
                        if (!res.ok && res.message != null) _toast(res.message!);
                      },
                      child: Text(
                        '撤销',
                        style: TextStyle(fontSize: kBodySize, color: h.text),
                      ),
                    ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _filterPill(Hue h, String key, String label) {
    final active = _logFilter == key;
    return GestureDetector(
      onTap: () => setState(() => _logFilter = key),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? h.accent : h.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: active ? h.accent : h.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: kBodySize,
            color: active ? h.onAccent : h.text,
          ),
        ),
      ),
    );
  }

  Widget _buildCapabilitiesTab(Hue h) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        _switchTile(
          h,
          title: '额外记忆提炼',
          value: _store.learning.extraModelExtractEnabled,
          onChanged: _store.setExtraModelExtract,
        ),
        _switchTile(
          h,
          title: '主动学习建议',
          value: _store.learning.proactiveSuggestionsEnabled,
          onChanged: _store.setProactiveSuggestions,
        ),
        _switchTile(
          h,
          title: '网页大图检查（2 MB）',
          value: _store.imageChecker.enabled,
          onChanged: _store.setImageCheckEnabled,
        ),
        _switchTile(
          h,
          title: '安全模式（停用全部自定义功能）',
          value: _store.safeModeSkipExtensions,
          onChanged: _store.setSafeMode,
        ),
      ],
    );
  }

  Widget _switchTile(
    Hue h, {
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: h.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(fontSize: kBodySize, color: h.text),
            ),
          ),
          Switch.adaptive(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}
