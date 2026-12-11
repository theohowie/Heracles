// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **MCP 服务器页**（2026-11-27 重做；2026-12-07 新增/编辑改为统一上拉抽屉 [showHSheet]）。

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';

import '../services/mcp_service.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/elastic_switch.dart';
import '../theme/stretch_segmented.dart';
import '../widgets/bw_approval.dart'
    show BwActionCard, BwSheetShell, showBwConfirmSheet;
import '../widgets/h_text_field.dart';
import '../widgets/h_ui/h_button.dart';
import '../widgets/h_ui/h_sheet.dart';
import '../widgets/settings_kit.dart';

import 'package:heracles/i18n/l10n.dart';
import 'package:heracles_backend/heracles_backend.dart'
    show ContractMcp, McpServerConfig;

class McpScreen extends StatefulWidget {
  const McpScreen({super.key, this.service});

  /// 测试可注入替身；默认走真宿主通道。
  final McpService? service;

  /// 创建页面对应的状态对象。
  @override
  State<McpScreen> createState() => _McpScreenState();
}

class _McpScreenState extends State<McpScreen> {
  late final McpService _service = widget.service ?? McpService();

  List<McpServerConfig> _servers = const <McpServerConfig>[];
  bool _loading = true;
  String? _error;
  bool _busy = false;

  /// 初始化状态并加载 MCP 服务器列表。
  @override
  void initState() {
    super.initState();
    _reload();
  }

  /// 重新拉取所有已配置的 MCP 服务器列表并更新界面。
  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final list = await _service.listServers();
      if (!mounted) return;
      setState(() {
        _servers = list;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// 打开添加或编辑 MCP 服务器的上拉抽屉表单。
  Future<void> _openEditorSheet([McpServerConfig? cfg]) async {
    final saved = await showHSheet<bool>(
      context,
      title: cfg == null ? tr('添加 MCP 服务器') : tr('编辑 MCP 服务器'),
      maxHeightFactor: 0.85,
      builder: (sheetCtx) => _McpEditorSheetBody(
        service: _service,
        initial: cfg,
        onSaved: () => Navigator.of(sheetCtx).pop(true),
        onCancel: () => Navigator.of(sheetCtx).pop(false),
      ),
    );
    if (saved == true && mounted) {
      await _reload();
    }
  }

  /// 切换指定 MCP 服务器的启用状态并保存配置。
  Future<void> _toggleEnabled(McpServerConfig cfg, bool next) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final updated = McpServerConfig(
      name: cfg.name,
      transport: cfg.transport,
      command: cfg.command,
      url: cfg.url,
      args: cfg.args,
      env: cfg.env,
      enabled: next,
    );
    final r = await _service.saveServer(updated);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      setState(() => _error = r.error ?? tr('保存失败'));
      return;
    }
    await _reload();
  }

  /// 长按服务器行时弹出编辑或删除操作菜单。
  Future<void> _openRowMenu(McpServerConfig cfg) async {
    final h = Hue.of(context);
    await showModalBottomSheet<void>(
      enableDrag: false,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      barrierColor: HSheet.defaultBarrierColor,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => BwSheetShell(
        title: cfg.name,
        onDismissRequest: () => Navigator.of(ctx).pop(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BwActionCard(
                h: h,
                icon: AppIcons.edit,
                label: tr('编辑'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openEditorSheet(cfg);
                },
              ),
              const SizedBox(height: 8),
              BwActionCard(
                h: h,
                icon: AppIcons.trash,
                label: tr('删除'),
                danger: true,
                onTap: () {
                  Navigator.of(ctx).pop();
                  _confirmDelete(cfg);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 弹出删除确认框并在确认后移除该 MCP 服务器配置。
  Future<void> _confirmDelete(McpServerConfig cfg) async {
    final ok = await showBwConfirmSheet(
      context,
      title: tr('删除 MCP 服务器？'),
      message: cfg.name,
      confirmLabel: tr('删除'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    final r = await _service.deleteServer(cfg.name);
    if (!mounted) return;
    if (!r.ok) {
      setState(() => _error = r.error ?? tr('删除失败'));
      return;
    }
    await _reload();
  }

  /// 构建 MCP 服务器管理页面主体。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text(tr('MCP 服务器')),
        leading: IconButton(
          key: const Key('mcp-back'),
          icon: const Icon(AppIcons.back, size: 21),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: HSpace.sm),
            child: HIconButton(
              key: const Key('mcp-add'),
              icon: AppIcons.add,
              tooltip: tr('添加 MCP 服务器'),
              onPressed: () => _openEditorSheet(),
            ),
          ),
        ],
      ),
      body: _loading
          ? Center(child: CupertinoActivityIndicator(color: h.accent))
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                  HSpace.lg, HSpace.md, HSpace.lg, HSpace.xl),
              children: [
                if (_error != null) ...[
                  Text(
                    _error!,
                    key: const Key('mcp-error'),
                    style: TextStyle(fontSize: kBodySize, color: h.accent),
                  ),
                  const SizedBox(height: HSpace.md),
                ],
                _buildList(h),
              ],
            ),
    );
  }

  /// 构建空状态引导卡或服务器列表卡片。
  Widget _buildList(Hue h) {
    if (_servers.isEmpty) {
      return Container(
        key: const Key('mcp-empty'),
        padding: const EdgeInsets.symmetric(
            horizontal: HSpace.lg, vertical: HSpace.xl),
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.xl),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.dns_outlined, size: 36, color: h.textFaint),
            const SizedBox(height: HSpace.sm),
            Text(tr('还没有 MCP 服务器'),
                style: TextStyle(fontSize: kBodySize, color: h.textDim)),
            const SizedBox(height: HSpace.md),
            HButton(
              label: tr('添加 MCP 服务器'),
              compact: true,
              onPressed: () => _openEditorSheet(),
            ),
          ],
        ),
      );
    }
    return SettingsGroupCard(
      children: [
        for (final cfg in _servers) _serverRow(h, cfg),
      ],
    );
  }

  /// 构建单个 MCP 服务器展示行及快捷开关。
  Widget _serverRow(Hue h, McpServerConfig cfg) {
    return GestureDetector(
      key: Key('mcp-row-${cfg.name}'),
      behavior: HitTestBehavior.opaque,
      onLongPress: _busy ? null : () => _openRowMenu(cfg),
      child: SettingsRow(
        icon: Icons.dns_outlined,
        title: cfg.name,
        subtitle: cfg.transport == ContractMcp.transportHttp
            ? cfg.url
            : cfg.command,
        trailing: ElasticSwitch(
          key: Key('mcp-switch-${cfg.name}'),
          value: cfg.enabled,
          onChanged: _busy ? null : (v) => _toggleEnabled(cfg, v),
        ),
        onTap: () => _openEditorSheet(cfg),
      ),
    );
  }
}

/// 添加 / 编辑 MCP 服务器上拉抽屉表单。
class _McpEditorSheetBody extends StatefulWidget {
  const _McpEditorSheetBody({
    required this.service,
    required this.onSaved,
    required this.onCancel,
    this.initial,
  });

  final McpService service;
  final McpServerConfig? initial;
  final VoidCallback onSaved;
  final VoidCallback onCancel;

  /// 创建编辑抽屉表单对应的状态对象。
  @override
  State<_McpEditorSheetBody> createState() => _McpEditorSheetBodyState();
}

class _McpEditorSheetBodyState extends State<_McpEditorSheetBody> {
  late final _McpDraft _d;
  bool _saving = false;
  String? _error;

  /// 根据初始配置创建表单草稿控制器。
  @override
  void initState() {
    super.initState();
    _d = _McpDraft.from(widget.initial);
  }

  /// 释放表单草稿持有的文本控制器。
  @override
  void dispose() {
    _d.dispose();
    super.dispose();
  }

  /// 校验并提交保存表单中的 MCP 服务器配置。
  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final r = await widget.service.saveServer(_d.toConfig());
    if (!mounted) return;
    if (!r.ok) {
      setState(() {
        _saving = false;
        _error = r.error ?? tr('保存失败');
      });
      return;
    }
    widget.onSaved();
  }

  /// 构建 MCP 服务器表单输入项与操作按钮行。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error != null) ...[
          Text(
            _error!,
            key: const Key('mcp-error'),
            style: TextStyle(fontSize: kBodySize, color: h.accent),
          ),
          const SizedBox(height: HSpace.sm),
        ],
        HTextField(
          key: const Key('mcp-name'),
          controller: _d.name,
          label: tr('名称'),
          hint: tr('例如 demo-mcp'),
        ),
        const SizedBox(height: HSpace.sm),
        HTextField(
          key: const Key('mcp-command'),
          controller: _d.command,
          label: 'command（stdio）',
          hint: tr('可执行命令'),
          enabled: _d.transport == ContractMcp.transportStdio,
        ),
        const SizedBox(height: HSpace.sm),
        HTextField(
          key: const Key('mcp-url'),
          controller: _d.url,
          label: 'url（http）',
          hint: 'https://',
          keyboardType: TextInputType.url,
          enabled: _d.transport == ContractMcp.transportHttp,
        ),
        const SizedBox(height: HSpace.sm),
        HTextField(
          key: const Key('mcp-args'),
          controller: _d.args,
          label: tr('参数'),
          hint: tr('空格分隔'),
        ),
        const SizedBox(height: HSpace.sm),
        HTextField(
          key: const Key('mcp-env'),
          controller: _d.env,
          label: tr('环境变量'),
          hint: 'KEY=VALUE',
          maxLines: 3,
        ),
        const SizedBox(height: HSpace.md),
        StretchSegmented(
          key: const Key('mcp-transport'),
          labels: const ['stdio', 'http'],
          selected: _d.transport == ContractMcp.transportStdio ? 0 : 1,
          onSelected: (i) => setState(() {
            _d.transport = i == 0
                ? ContractMcp.transportStdio
                : ContractMcp.transportHttp;
          }),
          trackColor: h.surface,
          blockColor: h.text,
          selectedLabelColor: h.bg,
          labelColor: h.textDim,
        ),
        const SizedBox(height: HSpace.md),
        Row(
          children: [
            Expanded(
              child: Text(tr('启用'),
                  style: TextStyle(fontSize: kBodySize, color: h.text)),
            ),
            ElasticSwitch(
              key: const Key('mcp-enabled'),
              value: _d.enabled,
              onChanged: (v) => setState(() => _d.enabled = v),
            ),
          ],
        ),
        const SizedBox(height: HSpace.lg),
        HButtonRow(
          children: [
            HButton(
              key: const Key('mcp-cancel'),
              label: tr('取消'),
              variant: HButtonVariant.secondary,
              onPressed: _saving ? null : widget.onCancel,
            ),
            HButton(
              key: const Key('mcp-save'),
              label: tr('保存'),
              variant: HButtonVariant.primary,
              busy: _saving,
              onPressed: _save,
            ),
          ],
        ),
      ],
    );
  }
}

/// 编辑中的表单草稿（不落盘，取消即丢）。
class _McpDraft {
  _McpDraft({
    required this.name,
    required this.command,
    required this.url,
    required this.args,
    required this.env,
    required this.transport,
    required this.enabled,
  });

  factory _McpDraft.from(McpServerConfig? cfg) => _McpDraft(
        name: TextEditingController(text: cfg?.name ?? ''),
        command: TextEditingController(text: cfg?.command ?? ''),
        url: TextEditingController(text: cfg?.url ?? ''),
        args: TextEditingController(text: (cfg?.args ?? const []).join(' ')),
        env: TextEditingController(
          text: (cfg?.env ?? const <String, String>{})
              .entries
              .map((e) => '${e.key}=${e.value}')
              .join('\n'),
        ),
        transport: cfg?.transport ?? ContractMcp.transportHttp,
        enabled: cfg?.enabled ?? true,
      );

  final TextEditingController name;
  final TextEditingController command;
  final TextEditingController url;
  final TextEditingController args;
  final TextEditingController env;
  String transport;
  bool enabled;

  /// 释放草稿中的所有文本输入控制器。
  void dispose() {
    name.dispose();
    command.dispose();
    url.dispose();
    args.dispose();
    env.dispose();
  }

  /// 将当前表单输入解析并转换为 [McpServerConfig] 实例。
  McpServerConfig toConfig() {
    final envMap = <String, String>{};
    for (final line in env.text.split('\n')) {
      final t = line.trim();
      if (t.isEmpty) continue;
      final i = t.indexOf('=');
      if (i <= 0) continue;
      envMap[t.substring(0, i).trim()] = t.substring(i + 1).trim();
    }
    return McpServerConfig(
      name: name.text.trim(),
      transport: transport,
      command: command.text.trim(),
      url: url.text.trim(),
      args: args.text
          .trim()
          .split(RegExp(r'\s+'))
          .where((s) => s.isNotEmpty)
          .toList(growable: false),
      env: envMap,
      enabled: enabled,
    );
  }
}
