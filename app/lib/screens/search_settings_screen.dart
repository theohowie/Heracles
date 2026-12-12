// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **搜索服务设置页**（2026-11-27 整理）。
//
// · endpoint 存安全存储，`SearchConfigService.save()` 会做合法校验（非法整笔拒绝
//   并回人话）；三态如实显示：读取中 / 读取失败 / 已配置 / 未配置。
// · 输入框用统一的 [HTextField]（有边框 + 聚焦动效）。
// · **不写任何说明性文案**（AGENTS.md 设计铁律）：删掉了旧的「web_search 未配置
//   时会明确失败…」「当前版本仅支持免鉴权…」「错误信息已脱敏…」以及那个
//   假的禁用 API Key 输入框 —— 状态用状态行表达，规则由保存时的返回给。
// · 当前版本仅支持免鉴权服务，所以本页只有一个 endpoint 输入框。

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';

import '../services/search_config_service.dart';
import '../theme/adaptive_layout.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../widgets/background_keepalive_card.dart';
import '../widgets/h_ui/h_ui.dart';

import 'package:heracles/i18n/l10n.dart';

class SearchSettingsScreen extends StatefulWidget {
  const SearchSettingsScreen({super.key, this.service});

  /// 搜索配置通道（已就绪）。测试可注入替身；默认走真通道。
  final SearchConfigService? service;

  /// 创建搜索服务设置页对应的状态对象。
  @override
  State<SearchSettingsScreen> createState() => _SearchSettingsScreenState();
}

class _SearchSettingsScreenState extends State<SearchSettingsScreen> {
  late final SearchConfigService _service =
      widget.service ?? SearchConfigService();

  final _endpoint = TextEditingController();

  /// 三态：null = 还在读；false = 读取失败；true = 读到了（值可能为空 = 未配置）。
  bool? _loaded;
  String? _readError;
  bool _saving = false;
  String? _saveMessage;

  /// 在初始化时异步加载已保存的搜索接口配置。
  @override
  void initState() {
    super.initState();
    _reload();
  }

  /// 从安全存储读取搜索 endpoint 并更新三态加载结果。
  Future<void> _reload() async {
    try {
      final r = await _service.read();
      if (!mounted) return;
      setState(() {
        _endpoint.text = r.endpoint;
        _loaded = true;
        _readError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loaded = false;
        _readError = e.toString();
      });
    }
  }

  /// 校验并保存输入的搜索 endpoint，成功后重新加载配置。
  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _saveMessage = null;
    });
    try {
      final r = await _service.save(_endpoint.text.trim());
      if (!mounted) return;
      setState(() {
        _saveMessage = r.ok ? tr('已保存') : r.message;
        _saving = false;
      });
      if (r.ok) await _reload();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saveMessage = '保存失败：$e';
        _saving = false;
      });
    }
  }

  /// 清除已保存的搜索配置并刷新页面状态。
  Future<void> _clear() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _saveMessage = null;
    });
    try {
      await _service.clear();
      if (!mounted) return;
      setState(() => _saving = false);
      await _reload();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saveMessage = '清除失败：$e';
        _saving = false;
      });
    }
  }

  /// 构建搜索配置状态展示、地址输入与操作按钮界面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final configured = _loaded == true && _endpoint.text.trim().isNotEmpty;
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text(tr('搜索服务')),
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 21),
          onPressed: () => AdaptiveLayout.adaptivePop(context),
        ),
      ),
      body: _loaded == null
          ? Center(child: CupertinoActivityIndicator(color: h.accent))
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                  HSpace.lg, HSpace.md, HSpace.lg, HSpace.xl),
              children: [
                KeepaliveRow(
                  icon: AppIcons.search,
                  title: tr('搜索 endpoint'),
                  subtitle: _loaded == false
                      ? tr('读取失败')
                      : (configured
                          ? _endpoint.text.trim()
                          : tr('未配置')),
                  subtitleKey: const Key('search-state'),
                ),
                if (_loaded == false) ...[
                  const SizedBox(height: HSpace.sm),
                  Text(
                    _readError ?? '',
                    key: const Key('search-read-error'),
                    style: TextStyle(fontSize: kBodySize, color: h.accent),
                  ),
                ] else ...[
                  const SizedBox(height: HSpace.md),
                  Container(
                    padding: const EdgeInsets.all(HSpace.lg),
                    decoration: BoxDecoration(
                      color: h.surfaceAlt,
                      borderRadius: BorderRadius.circular(HRadius.xl),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          tr('搜索接口地址'),
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontWeight: FontWeight.w600,
                            color: h.text,
                          ),
                        ),
                        const SizedBox(height: HSpace.sm),
                        Container(
                          decoration: BoxDecoration(
                            color: h.surface,
                            borderRadius: BorderRadius.circular(HRadius.md),
                            border: Border.all(color: h.border),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: TextField(
                            key: const Key('search-endpoint'),
                            controller: _endpoint,
                            keyboardType: TextInputType.url,
                            style: TextStyle(fontSize: kBodySize, color: h.text),
                            decoration: InputDecoration(
                              hintText: 'https://...',
                              hintStyle: TextStyle(
                                fontSize: kBodySize,
                                color: h.textFaint,
                              ),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding:
                                  const EdgeInsets.symmetric(vertical: 13),
                            ),
                          ),
                        ),
                        const SizedBox(height: HSpace.md),
                        HButtonRow(
                          children: [
                            HButton(
                              key: const Key('search-clear'),
                              label: tr('清除'),
                              variant: HButtonVariant.secondary,
                              onPressed: _saving ? null : _clear,
                            ),
                            HButton(
                              key: const Key('search-save'),
                              label: tr('保存'),
                              variant: HButtonVariant.primary,
                              busy: _saving,
                              onPressed: _saving ? null : _save,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (_saveMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(top: HSpace.sm),
                      child: Text(
                        _saveMessage!,
                        key: const Key('search-save-message'),
                        style:
                            TextStyle(fontSize: kBodySize, color: h.textDim),
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}
