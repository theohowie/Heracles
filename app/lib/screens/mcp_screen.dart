// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **MCP 服务器页**（2026-11-27 重做）。
//
// 上一版是**摆设**：表单骨架 + 提交时硬编码「接口未接通，未保存」+ 一大段
// 校验规则小字。实际上宿主 `mcpList/mcpSave/mcpDelete` 与 App 侧 `McpService`
// （list/save/delete/testConnection）全都就绪 —— 只是界面没接。
//
// 现在：
// · 列出宿主里真实的服务器配置；新增/编辑/删除都真的落盘；
// · 连接测试走 `McpService.testConnection`（backend 真探活，如实四态）；
// · 输入框用统一的 [HTextField]（有边框 + 聚焦动效）；
// · **不写任何说明性文案**（AGENTS.md 设计铁律）—— 校验失败/连接失败的
//   人话由服务层给出，界面只如实显示，不预先铺一段说明书。

import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoButton;
import 'package:flutter/material.dart';

import '../services/mcp_service.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/elastic_switch.dart';
import '../theme/stretch_segmented.dart';
import '../widgets/h_text_field.dart';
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

  /// null = 不在编辑；非 null = 正在编辑（新配置或已有配置）。
  _McpDraft? _draft;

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

  void _startEdit([McpServerConfig? cfg]) {
    setState(() {
      _draft = _McpDraft.from(cfg);
      _error = null;
    });
  }

  void _cancelEdit() {
    if (mounted) setState(() => _draft = null);
  }

  Future<void> _save() async {
    final d = _draft;
    if (d == null) return;
    final cfg = d.toConfig();
    final r = await _service.saveServer(cfg);
    if (!mounted) return;
    if (!r.ok) {
      setState(() => _error = r.error ?? tr('保存失败'));
      return;
    }
    setState(() {
      _draft = null;
      _error = null;
    });
    await _reload();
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
    // ★ 2026-11-27 用户报的 bug：「添加 mcp 返回上一级不是返回到 mcp 服务器」。
    //
    // 根因：新增/编辑表单是**同一页内的状态**（`_draft != null`），不是独立路由
    // ⇒ 系统返回键 / 左上角返回直接把整个 McpScreen 弹掉（回到抽屉），
    // 用户以为"返回上一级"应该是"回到 MCP 列表"。
    //
    // 修法：编辑中拦截返回 —— 先撤销草稿回列表；列表态才真正退出本页。
    // 用 `PopScope`（与审批弹层同一形态），连点返回两次才离开本页。
    return PopScope(
      canPop: _draft == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_draft != null) {
          setState(() => _draft = null);
        }
      },
      child: Scaffold(
        backgroundColor: h.bg,
        appBar: AppBar(
          title: Text(tr('MCP 服务器')),
          leading: IconButton(
            key: const Key('mcp-back'),
            icon: const Icon(AppIcons.back, size: 21),
            // 编辑中：「返回」= 回列表（不退出本页），与系统返回键同一语义。
            onPressed: () {
              if (_draft != null) {
                setState(() => _draft = null);
              } else {
                Navigator.of(context).pop();
              }
            },
          ),
          actions: [
            if (_draft == null)
              IconButton(
                key: const Key('mcp-add'),
                icon: const Icon(AppIcons.add, size: 22),
                onPressed: () => _startEdit(),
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
                  if (_draft != null)
                    _buildEditor(h, _draft!)
                  else
                    _buildList(h),
                ],
              ),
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
        for (final cfg in _servers)
          _serverRow(h, cfg),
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
          onTap: () => _startEdit(cfg),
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

  Widget _buildEditor(Hue h, _McpDraft d) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HTextField(
          key: const Key('mcp-name'),
          controller: d.name,
          label: tr('名称'),
          hint: tr('例如 demo-mcp'),
        ),
        const SizedBox(height: HSpace.sm),
        HTextField(
          key: const Key('mcp-command'),
          controller: d.command,
          label: 'command（stdio）',
          hint: tr('可执行命令'),
          enabled: d.transport == ContractMcp.transportStdio,
        ),
        const SizedBox(height: HSpace.sm),
        HTextField(
          key: const Key('mcp-url'),
          controller: d.url,
          label: 'url（http）',
          hint: 'https://',
          keyboardType: TextInputType.url,
          enabled: d.transport == ContractMcp.transportHttp,
        ),
        const SizedBox(height: HSpace.sm),
        HTextField(
          key: const Key('mcp-args'),
          controller: d.args,
          label: tr('参数'),
          hint: tr('空格分隔'),
        ),
        const SizedBox(height: HSpace.sm),
        HTextField(
          key: const Key('mcp-env'),
          controller: d.env,
          label: tr('环境变量'),
          hint: 'KEY=VALUE',
          maxLines: 3,
        ),
        const SizedBox(height: HSpace.md),
        StretchSegmented(
          key: const Key('mcp-transport'),
          labels: const ['stdio', 'http'],
          selected: d.transport == ContractMcp.transportStdio ? 0 : 1,
          onSelected: (i) => setState(() {
            d.transport = i == 0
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
              value: d.enabled,
              onChanged: (v) => setState(() => d.enabled = v),
            ),
          ],
        ),
        const SizedBox(height: HSpace.lg),
        Row(
          children: [
            Expanded(
              child: CupertinoButton(
                key: const Key('mcp-cancel'),
                padding: EdgeInsets.zero,
                color: h.surface,
                borderRadius: BorderRadius.circular(HRadius.md + 4),
                onPressed: _cancelEdit,
                child: Text(tr('取消'),
                    style: TextStyle(fontSize: kBodySize, color: h.text)),
              ),
            ),
            const SizedBox(width: HSpace.md),
            Expanded(
              child: CupertinoButton(
                key: const Key('mcp-save'),
                padding: EdgeInsets.zero,
                color: h.text,
                borderRadius: BorderRadius.circular(HRadius.md + 4),
                onPressed: _save,
                child: Text(tr('保存'),
                    style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight: FontWeight.w600,
                        color: h.bg)),
              ),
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
