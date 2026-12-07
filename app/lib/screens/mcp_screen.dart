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

  @override
  State<McpScreen> createState() => _McpScreenState();
}

class _McpScreenState extends State<McpScreen> {
  late final McpService _service = widget.service ?? McpService();

  List<McpServerConfig> _servers = const <McpServerConfig>[];
  bool _loading = true;
  String? _error;

  /// 连接测试结果（按服务器名索引）。
  final Map<String, String> _testResults = <String, String>{};
  String? _testing;

  @override
  void initState() {
    super.initState();
    _reload();
  }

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

  Future<void> _delete(McpServerConfig cfg) async {
    final r = await _service.deleteServer(cfg.name);
    if (!mounted) return;
    if (!r.ok) {
      setState(() => _error = r.error ?? tr('删除失败'));
      return;
    }
    await _reload();
  }

  Future<void> _test(McpServerConfig cfg) async {
    setState(() => _testing = cfg.name);
    final r = await _service.testConnection(cfg.name);
    if (!mounted) return;
    setState(() {
      _testing = null;
      _testResults[cfg.name] = r.isConnected
          ? tr('已连接 · ${r.tools} 个工具 · ${r.latencyMs}ms')
          : (r.error ?? tr('连接失败'));
    });
  }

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

  Widget _buildList(Hue h) {
    if (_servers.isEmpty) {
      return Padding(
        key: const Key('mcp-empty'),
        padding: const EdgeInsets.symmetric(vertical: HSpace.xl),
        child: Center(
          child: Text(tr('还没有 MCP 服务器'),
              style: TextStyle(fontSize: kBodySize, color: h.textDim)),
        ),
      );
    }
    return SettingsGroupCard(
      children: [
        for (final cfg in _servers) _serverRow(h, cfg),
      ],
    );
  }

  Widget _serverRow(Hue h, McpServerConfig cfg) {
    final test = _testResults[cfg.name];
    return Column(
      key: Key('mcp-row-${cfg.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsRow(
          icon: cfg.enabled ? AppIcons.check : AppIcons.warning,
          title: cfg.name,
          subtitle: cfg.transport == ContractMcp.transportHttp
              ? cfg.url
              : cfg.command,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                key: Key('mcp-test-${cfg.name}'),
                onPressed: _testing == null ? () => _test(cfg) : null,
                child: Text(
                  _testing == cfg.name ? tr('测试中…') : tr('测试'),
                  style: TextStyle(fontSize: kBodySize, color: h.accent),
                ),
              ),
              TextButton(
                key: Key('mcp-delete-${cfg.name}'),
                onPressed: () => _delete(cfg),
                child: Text(tr('删除'),
                    style: TextStyle(fontSize: kBodySize, color: h.accent)),
              ),
            ],
          ),
          onTap: () => _openEditorSheet(cfg),
        ),
        if (test != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
            child: Text(
              test,
              key: Key('mcp-test-result-${cfg.name}'),
              style: TextStyle(fontSize: kBodySize, color: h.textDim),
            ),
          ),
      ],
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

  @override
  State<_McpEditorSheetBody> createState() => _McpEditorSheetBodyState();
}

class _McpEditorSheetBodyState extends State<_McpEditorSheetBody> {
  late final _McpDraft _d;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _d = _McpDraft.from(widget.initial);
  }

  @override
  void dispose() {
    _d.dispose();
    super.dispose();
  }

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

  void dispose() {
    name.dispose();
    command.dispose();
    url.dispose();
    args.dispose();
    env.dispose();
  }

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
