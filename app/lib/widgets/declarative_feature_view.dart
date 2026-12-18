import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:heracles_backend/heracles_backend.dart';

import '../services/custom_mode_store.dart';
import '../theme/app_theme.dart';

/// 附录 A 通用声明式视图渲染器（零业务硬编码，支持 form / table / setting）。
///
/// 严格遵循两级字号（kTitleSize 21 / kBodySize 15）。
class DeclarativeFeatureView extends StatefulWidget {
  const DeclarativeFeatureView({
    super.key,
    required this.spec,
    this.viewId = 'main',
    this.draftId,
    this.settings = const <String, Object?>{},
    this.onSettingChanged,
  });

  final DeclarativeFeatureSpec spec;
  final String viewId;

  /// 非空时进入隔离预览模式，不写真实存储。
  final String? draftId;
  final Map<String, Object?> settings;
  final void Function(String key, Object? value)? onSettingChanged;

  @override
  State<DeclarativeFeatureView> createState() => _DeclarativeFeatureViewState();
}

class _DeclarativeFeatureViewState extends State<DeclarativeFeatureView> {
  final Map<String, TextEditingController> _controllers =
      <String, TextEditingController>{};
  final Map<String, String> _selectValues = <String, String>{};
  String? _formError;

  @override
  void initState() {
    super.initState();
    CustomModeStore.instance.addListener(_onStoreChanged);
  }

  @override
  void dispose() {
    CustomModeStore.instance.removeListener(_onStoreChanged);
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  TextEditingController _ctrlFor(String fieldName) {
    return _controllers.putIfAbsent(fieldName, TextEditingController.new);
  }

  String _defaultForField(String fieldName, List<String> options) {
    final cap = fieldName.isEmpty
        ? ''
        : 'default${fieldName[0].toUpperCase()}${fieldName.substring(1)}';
    final fromSetting = widget.settings[cap] ?? widget.settings[fieldName];
    if (fromSetting != null && fromSetting.toString().isNotEmpty) {
      return fromSetting.toString();
    }
    final fromSpec = widget.spec.fieldDefaults[fieldName];
    if (fromSpec != null && fromSpec.toString().isNotEmpty) {
      return fromSpec.toString();
    }
    return options.isNotEmpty ? options.first : '';
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final view = widget.spec.viewById(widget.viewId) ??
        (widget.spec.views.isNotEmpty ? widget.spec.views.first : null);
    if (view == null) {
      return Text(
        '暂无可渲染视图',
        style: TextStyle(fontSize: kBodySize, color: h.textDim),
      );
    }

    final components = (view['components'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, Object?>.from(e))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < components.length; i++) ...[
          if (i > 0) const SizedBox(height: 14),
          _buildComponent(h, components[i]),
        ],
      ],
    );
  }

  Widget _buildComponent(Hue h, Map<String, Object?> comp) {
    final type = comp['type']?.toString() ?? '';
    return switch (type) {
      'form' => _buildForm(h, comp),
      'table' => _buildTable(h, comp),
      'setting' => _buildSetting(h, comp),
      _ => Text(
          '不支持的组件：$type',
          style: TextStyle(fontSize: kBodySize, color: h.textDim),
        ),
    };
  }

  Widget _buildForm(Hue h, Map<String, Object?> comp) {
    final fields = (comp['fields'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, Object?>.from(e))
        .toList();
    final submitAction = comp['submit']?.toString() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final f in fields) ...[
          _buildFieldInput(h, f),
          const SizedBox(height: 10),
        ],
        if (_formError != null) ...[
          Text(
            _formError!,
            style: const TextStyle(
              fontSize: kBodySize,
              color: Color(0xFFD93025),
            ),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: h.accent,
            foregroundColor: h.onAccent,
            minimumSize: const Size.fromHeight(44),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: () {
            final input = <String, Object?>{};
            for (final f in fields) {
              final name = f['name']?.toString() ?? '';
              final kind = f['input']?.toString() ?? 'text';
              if (name.isEmpty) continue;
              if (kind == 'select') {
                final opts = (f['options'] as List? ?? const [])
                    .map((e) => e.toString())
                    .toList();
                input[name] =
                    _selectValues[name] ?? _defaultForField(name, opts);
              } else {
                input[name] = _ctrlFor(name).text.trim();
              }
            }
            final res = CustomModeStore.instance.runAction(
              spec: widget.spec,
              actionName: submitAction,
              input: input,
              draftId: widget.draftId,
            );
            setState(() {
              if (!res.ok) {
                _formError = res.message ?? '提交失败';
              } else {
                _formError = null;
                for (final f in fields) {
                  final kind = f['input']?.toString() ?? 'text';
                  final name = f['name']?.toString() ?? '';
                  if (kind != 'select' && name.isNotEmpty) {
                    _ctrlFor(name).clear();
                  }
                }
              }
            });
          },
          child: const Text(
            '添加',
            style: TextStyle(fontSize: kBodySize, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  Widget _buildFieldInput(Hue h, Map<String, Object?> f) {
    final name = f['name']?.toString() ?? '';
    final label = f['label']?.toString() ?? name;
    final kind = f['input']?.toString() ?? 'text';

    if (kind == 'select') {
      final options = (f['options'] as List? ?? const [])
          .map((e) => e.toString())
          .toList();
      final selected =
          _selectValues[name] ?? _defaultForField(name, options);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: kBodySize, color: h.textDim),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final opt in options)
                GestureDetector(
                  onTap: () => setState(() => _selectValues[name] = opt),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: selected == opt ? h.accent : h.surfaceAlt,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: selected == opt ? h.accent : h.border,
                      ),
                    ),
                    child: Text(
                      opt,
                      style: TextStyle(
                        fontSize: kBodySize,
                        color: selected == opt ? h.onAccent : h.text,
                        fontWeight: selected == opt
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    }

    return TextField(
      controller: _ctrlFor(name),
      keyboardType: kind == 'decimal'
          ? const TextInputType.numberWithOptions(decimal: true, signed: true)
          : TextInputType.text,
      style: TextStyle(fontSize: kBodySize, color: h.text),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(fontSize: kBodySize, color: h.textDim),
        isDense: true,
        filled: true,
        fillColor: h.surfaceAlt,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: h.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: h.border),
        ),
      ),
    );
  }

  Widget _buildTable(Hue h, Map<String, Object?> comp) {
    final grouped = CustomModeStore.instance.queryTable(
      spec: widget.spec,
      tableComponent: comp,
      draftId: widget.draftId,
    );
    final columns = (comp['columns'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    final sumFields = (comp['sumFields'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();

    if (grouped.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: h.border),
        ),
        child: Text(
          '暂无记录',
          style: TextStyle(fontSize: kBodySize, color: h.textDim),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in grouped.entries) ...[
          if (entry.key.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 6),
              child: Text(
                entry.key,
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w600,
                  color: h.text,
                ),
              ),
            ),
          ],
          for (final row in entry.value)
            _buildTableRow(h, row, columns, sumFields),
        ],
      ],
    );
  }

  Widget _buildTableRow(
    Hue h,
    Map<String, Object?> row,
    List<String> columns,
    List<String> sumFields,
  ) {
    final isMin = row['_isMin'] == true;
    final parts = <String>[
      for (final col in columns)
        if ((row[col]?.toString().trim() ?? '').isNotEmpty)
          row[col].toString().trim(),
      if (sumFields.isNotEmpty &&
          (row['_computedOrderVal']?.toString().isNotEmpty ?? false))
        '合计 ${row['_computedOrderVal']}',
    ];

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isMin ? const Color(0x181E8E3E) : h.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isMin ? const Color(0xFF1E8E3E) : h.border,
          width: isMin ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              parts.join(' · '),
              style: TextStyle(
                fontSize: kBodySize,
                color: h.text,
                fontWeight: isMin ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
          if (isMin) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFF1E8E3E),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text(
                '最低',
                style: TextStyle(
                  fontSize: kBodySize,
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSetting(Hue h, Map<String, Object?> comp) {
    final key = comp['key']?.toString() ?? '';
    final label = comp['label']?.toString() ?? key;
    final options = (comp['options'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    final current =
        widget.settings[key]?.toString() ?? comp['default']?.toString() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: kBodySize,
            fontWeight: FontWeight.w600,
            color: h.text,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final opt in options)
              GestureDetector(
                onTap: () => widget.onSettingChanged?.call(key, opt),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: current == opt ? h.accent : h.surfaceAlt,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: current == opt ? h.accent : h.border,
                    ),
                  ),
                  child: Text(
                    opt,
                    style: TextStyle(
                      fontSize: kBodySize,
                      color: current == opt ? h.onAccent : h.text,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// 会话流内嵌的交互式「试用卡片」（C01 / C05）。
///
/// 在隔离预览态下运行；展示数据去向、权限与入口变更；提供「保存并启用 / 继续修改 / 放弃」。
class CustomFeatureTrialCard extends StatefulWidget {
  const CustomFeatureTrialCard({
    super.key,
    required this.spec,
    this.onContinueEdit,
  });

  final DeclarativeFeatureSpec spec;
  final VoidCallback? onContinueEdit;

  @override
  State<CustomFeatureTrialCard> createState() => _CustomFeatureTrialCardState();
}

class _CustomFeatureTrialCardState extends State<CustomFeatureTrialCard> {
  late FeatureDraft _draft;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    _draft = CustomModeStore.instance.ensureDraftForSpec(widget.spec);
  }

  @override
  void didUpdateWidget(covariant CustomFeatureTrialCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec.digest != widget.spec.digest) {
      _draft = CustomModeStore.instance.ensureDraftForSpec(widget.spec);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final store = CustomModeStore.instance;

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: h.border, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(CupertinoIcons.sparkles, size: 20, color: h.text),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${_draft.spec.title} · v${_draft.spec.version}',
                  style: TextStyle(
                    fontSize: kTitleSize,
                    fontWeight: FontWeight.w600,
                    color: h.text,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _infoLine(h, '变更', _draft.diffSummary),
          _infoLine(h, '数据', _draft.dataDestinationSummary),
          _infoLine(h, '权限', _draft.permissionSummary),
          _infoLine(h, '入口', _draft.entryChangesSummary),
          if (!_draft.isValid) ...[
            const SizedBox(height: 10),
            for (final issue in _draft.issues)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '校验失败（${issue.field}）：${issue.message}',
                  style: const TextStyle(
                    fontSize: kBodySize,
                    color: Color(0xFFD93025),
                  ),
                ),
              ),
          ] else if (!_draft.discarded) ...[
            const SizedBox(height: 12),
            Divider(height: 1, color: h.border),
            const SizedBox(height: 12),
            DeclarativeFeatureView(
              spec: _draft.spec,
              draftId: _draft.committed ? null : _draft.draftId,
            ),
          ],
          if (_statusMsg != null) ...[
            const SizedBox(height: 10),
            Text(
              _statusMsg!,
              style: TextStyle(fontSize: kBodySize, color: h.textDim),
            ),
          ],
          const SizedBox(height: 14),
          if (_draft.committed)
            Row(
              children: [
                const Icon(
                  CupertinoIcons.check_mark_circled_solid,
                  size: 20,
                  color: Color(0xFF1E8E3E),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '已保存并启用',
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
                      CupertinoPageRoute<void>(
                        builder: (_) => DeclarativeFeatureScreen(
                          featureId: _draft.spec.id,
                        ),
                      ),
                    );
                  },
                  child: Text(
                    '打开',
                    style: TextStyle(fontSize: kBodySize, color: h.text),
                  ),
                ),
              ],
            )
          else if (_draft.discarded)
            Text(
              '已放弃本次草稿',
              style: TextStyle(fontSize: kBodySize, color: h.textDim),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: h.accent,
                    foregroundColor: h.onAccent,
                  ),
                  onPressed: _draft.isValid
                      ? () {
                          final res = store.commitDraft(
                            _draft.draftId,
                            _draft.digest,
                          );
                          setState(() {
                            _statusMsg = res.ok ? null : res.message;
                          });
                        }
                      : null,
                  child: const Text(
                    '保存并启用',
                    style: TextStyle(fontSize: kBodySize),
                  ),
                ),
                if (widget.onContinueEdit != null)
                  OutlinedButton(
                    onPressed: widget.onContinueEdit,
                    child: Text(
                      '继续修改',
                      style: TextStyle(fontSize: kBodySize, color: h.text),
                    ),
                  ),
                TextButton(
                  onPressed: () {
                    store.discardDraft(_draft.draftId);
                    setState(() {});
                  },
                  child: Text(
                    '放弃',
                    style: TextStyle(fontSize: kBodySize, color: h.textDim),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _infoLine(Hue h, String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        '$k：$v',
        style: TextStyle(fontSize: kBodySize, color: h.textDim),
      ),
    );
  }
}

/// 离线运行已安装声明式功能的独立页面（零模型调用）。
class DeclarativeFeatureScreen extends StatefulWidget {
  const DeclarativeFeatureScreen({super.key, required this.featureId});

  final String featureId;

  @override
  State<DeclarativeFeatureScreen> createState() =>
      _DeclarativeFeatureScreenState();
}

class _DeclarativeFeatureScreenState extends State<DeclarativeFeatureScreen> {
  @override
  void initState() {
    super.initState();
    CustomModeStore.instance.addListener(_refresh);
  }

  @override
  void dispose() {
    CustomModeStore.instance.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _openPreferences(InstalledDeclarativeFeature feat) {
    final h = Hue.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: h.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
        child: ListenableBuilder(
          listenable: CustomModeStore.instance,
          builder: (_, _) {
            final latest =
                CustomModeStore.instance.featureById(widget.featureId) ?? feat;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${latest.spec.title} · 偏好设置',
                  style: TextStyle(
                    fontSize: kTitleSize,
                    fontWeight: FontWeight.w600,
                    color: h.text,
                  ),
                ),
                const SizedBox(height: 16),
                DeclarativeFeatureView(
                  spec: latest.spec,
                  viewId: 'preferences',
                  settings: latest.settings,
                  onSettingChanged: (k, v) {
                    CustomModeStore.instance
                        .updateFeatureSetting(latest.spec.id, k, v);
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final feat = CustomModeStore.instance.featureById(widget.featureId);

    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        backgroundColor: h.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          feat?.spec.title ?? '自定义功能',
          style: TextStyle(
            fontSize: kTitleSize,
            fontWeight: FontWeight.w600,
            color: h.text,
          ),
        ),
        actions: [
          if (feat?.preferencesView != null)
            IconButton(
              icon: Icon(CupertinoIcons.slider_horizontal_3, color: h.text),
              tooltip: '偏好设置',
              onPressed: () => _openPreferences(feat!),
            ),
        ],
      ),
      body: feat == null
          ? Center(
              child: Text(
                '该功能已卸载',
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
            )
          : !feat.enabled
              ? Center(
                  child: Text(
                    '该功能已停用',
                    style: TextStyle(fontSize: kBodySize, color: h.textDim),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                  children: [
                    DeclarativeFeatureView(
                      spec: feat.spec,
                      viewId: 'main',
                      settings: feat.settings,
                      onSettingChanged: (k, v) {
                        CustomModeStore.instance
                            .updateFeatureSetting(feat.spec.id, k, v);
                      },
                    ),
                  ],
                ),
    );
  }
}
