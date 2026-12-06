// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **V0.4 技能页**（2026-11-02，对应 #4/T1）。
//
// 2026-11-03 重做（用户裁定）：删掉「技能接口未接通」降级页，接真数据 ——
// F1 的 `SkillsService` 已就绪（内置技能导出 + 用户技能扫描 + 启停表）：
// · 列表 = 内置 + 用户技能（name / description / enabled / source 全真实）；
// · 启停 = `ElasticSwitch` 调 `setSkillEnabled`，**结果以重读为准**（不乐观置位）；
// · `snap.errors`（非法 SKILL.md）**必须显示**（后端移交清单 §12 原话）；
// · 安装/卸载通道还没有 ⇒ **不画假按钮**，放「下一批」说明；
// · 通道异常 ⇒ 降级文案如实（skillGating 的 gating 口径），不许编列表。
//
// 能力边界照旧如实：技能只影响"模型看到什么说明"，不绕过工具审批门禁。

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../services/agent_bridge.dart';
import '../services/skill_installer.dart';
import '../services/skills_service.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/elastic_switch.dart';

import 'package:heracles/i18n/l10n.dart';

class SkillsScreen extends StatefulWidget {
  const SkillsScreen({
    super.key,
    this.service,
    this.installer,
    this.workspacePathOverride,
  });

  /// 技能通道（F1 已就绪）。测试可注入替身；默认走真通道。
  final SkillsService? service;

  /// 技能安装器（2026-11-27）。测试可注入替身；默认走真实文件系统。
  final SkillInstaller? installer;

  /// 工作区路径（测试注入用；null = 运行时解析）。
  final String? workspacePathOverride;

  @override
  State<SkillsScreen> createState() => _SkillsScreenState();
}

class _SkillsScreenState extends State<SkillsScreen> {
  late final SkillInstaller _installer =
      widget.installer ?? const SkillInstaller();

  SkillsSnapshot? _snap;
  String? _fatal; // 整次调用抛异常（环境坏）⇒ 降级说明
  bool _loading = true;

  /// 正在启停的技能名（ElasticSwitch 禁用防连点；结果以重读为准）。
  final Set<String> _toggling = <String>{};

  /// 安装中（按钮禁用防连点）。
  bool _installing = false;

  /// `_reload` 解析出的工作区（只为兼容旧目录；null = 没有/读不到）。
  String? _ws;

  /// 上次安装结果（人话；null = 还没装过）。
  String? _installMsg;
  bool _installOk = false;

  /// **装技能**（2026-11-27）：选文件 → 解析 → 落盘 → 重读列表。
  ///
  /// 支持的输入（与电脑 agent 技能一致）：
  /// · `SKILL.md`（front-matter + 正文，可单独选）
  /// · `skill.yaml` + `skill.md`（**两个文件一起选**）
  /// · 整个技能包的 `.zip`
  Future<void> _installFromFiles() async {
    if (_installing) return;
    setState(() {
      _installing = true;
      _installMsg = null;
    });
    try {
      // ★ 2026-11-27（用户裁定）：技能是**全局**的 —— 装进全局目录，
      //   所有工作区共用，不需要先选工作区。
      final home = await SkillsService.globalHome();
      if (home == null || home.trim().isEmpty) {
        if (!mounted) return;
        setState(() {
          _installing = false;
          _installOk = false;
          _installMsg = tr('拿不到技能目录：宿主没有返回全局技能路径');
        });
        return;
      }
      // 选文件：不限类型（.md / .yaml / .zip 都要能选）
      final picked = await AgentBridge().pickFiles(multiple: true);
      if (!mounted) return;
      if (picked.isEmpty) {
        setState(() {
          _installing = false;
          _installMsg = tr('没有选择文件');
          _installOk = false;
        });
        return;
      }
      final files = picked
          .map((m) => SkillSourceFile(
                path: (m['path'] ?? '').toString(),
                name: (m['name'] ?? '').toString(),
              ))
          .where((f) => f.path.isNotEmpty)
          .toList(growable: false);
      final out = await _installer.install(skillsRoot: home, files: files);
      if (!mounted) return;
      setState(() {
        _installing = false;
        _installOk = out.ok;
        _installMsg = out.ok
            ? '${out.message}（${_formatLabel(out.format)}）'
            : out.message;
      });
      if (out.ok) await _reload();
      if (!mounted) return;
      if (out.errors.isNotEmpty) {
        showIosToast(context, out.errors.first);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _installOk = false;
        _installMsg = '安装失败：$e';
      });
    }
  }

  String _formatLabel(String format) => switch (format) {
        'skill-md' => 'SKILL.md',
        'yaml+md' => 'skill.yaml + skill.md',
        'yaml-only' => 'skill.yaml（内嵌正文）',
        'manifest' => 'manifest.json',
        'md-plain' => '纯 md 技能',
        _ => format.isEmpty ? '技能包' : format,
      };

  /// 当前会话的工作区绝对路径（只为**兼容**旧工作区技能目录；技能本身是全局的）。
  ///
  /// ★ 2026-11-27：必须带超时 —— 读 `SharedPreferences` 在测试/通道异常时会
  ///   永久不返回，页面就会卡在转圈（真机与单测都踩过）。
  Future<String?> _workspacePath() async {
    final override = widget.workspacePathOverride;
    if (override != null) return override;
    try {
      return await AgentBridge.resolveWorkspacePath()
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      // ★ 2026-11-27：技能是**全局**的，工作区只用于兼容旧目录。
      //   解析一次缓存起来（`_reload` 已经是唯一的读点）—— 启停时不再重新
      //   解析，免得每次拨开关都多等一次（测试里还会因此卡住）。
      final ws = await _workspacePath();
      _ws = (ws == null || ws.trim().isEmpty) ? null : ws;
      final svc = widget.service ?? SkillsService(workspace: _ws);
      final snap = await svc.listSkills();
      if (!mounted) return;
      setState(() {
        _snap = snap;
        _fatal = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _fatal = e.toString();
        _snap = null;
        _loading = false;
      });
    }
  }

  /// 启停：调通道，**完成后整表重读**（不乐观置位 —— 后端说了算）。
  Future<void> _toggle(SkillView skill, bool enabled) async {
    if (_toggling.contains(skill.name)) return;
    setState(() => _toggling.add(skill.name));
    try {
      // 启停用 `_reload` 缓存的工作区（不重新解析）。
      final svc = widget.service ?? SkillsService(workspace: _ws);
      final r = await svc.setSkillEnabled(skill.name, enabled);
      if (!mounted) return;
      if (!r.ok) {
        showIosToast(context, '没有生效：${r.error ?? tr('未知原因')}');
      }
    } catch (e) {
      if (!mounted) return;
      showIosToast(context, '没有生效：$e');
    } finally {
      if (mounted) setState(() => _toggling.remove(skill.name));
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final snap = _snap;
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text(tr('技能')),
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 21),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: _loading
          ? Center(child: CupertinoActivityIndicator(color: h.accent))
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                  HSpace.lg, HSpace.md, HSpace.lg, HSpace.xl),
              children: [
                // ---- 整次调用异常 ⇒ 降级如实（不许编列表） ----
                if (_fatal != null)
                  Container(
                    key: const Key('skills-unavailable'),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: h.surfaceAlt,
                      borderRadius: BorderRadius.circular(HRadius.xl),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('技能通道不可用'),
                            style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: h.text)),
                        const SizedBox(height: 6),
                        Text(
                          '$_fatal',
                          style: TextStyle(
                              fontSize: kBodySize,
                              height: 1.5,
                              color: h.textFaint),
                        ),
                      ],
                    ),
                  )
                else if (snap != null && !snap.ok)
                  Container(
                    key: const Key('skills-unavailable'),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: h.surfaceAlt,
                      borderRadius: BorderRadius.circular(HRadius.xl),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('技能列表读取失败'),
                            style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w600,
                                color: h.text)),
                        const SizedBox(height: 6),
                        Text(
                          snap.error ?? tr('未知原因'),
                          style: TextStyle(
                              fontSize: kBodySize,
                              height: 1.5,
                              color: h.textFaint),
                        ),
                      ],
                    ),
                  )
                else if (snap != null) ...[
                  // ---- 内置技能 ----
                  _groupLabel(h, '内置技能（${snap.builtin.length}）'),
                  for (final s in snap.builtin)
                    _skillRow(h, s, key: Key('skills-row-${s.name}')),
                  // ---- 用户技能 ----
                  _groupLabel(h, '用户技能（${snap.user.length}）'),
                  if (snap.user.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(tr('暂无用户技能'),
                        style: TextStyle(
                            fontSize: kBodySize, color: h.textFaint),
                      ),
                    )
                  else
                    for (final s in snap.user)
                      _skillRow(h, s, key: Key('skills-row-${s.name}')),
                  // ---- snap.errors：非法 SKILL.md 必须显示（§12） ----
                  if (snap.errors.isNotEmpty) ...[
                    _groupLabel(h, tr('扫描问题（未生效）')),
                    for (final e in snap.errors)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          e,
                          key: const Key('skills-errors'),
                          style: TextStyle(
                              fontSize: kBodySize,
                              height: 1.5,
                              color: h.accent),
                        ),
                      ),
                  ],
                ],
                const SizedBox(height: HSpace.md),
                // ---- 安装技能（2026-11-27 落地）----
                // 支持电脑 agent 技能的真实形态：SKILL.md / skill.yaml+skill.md /
                // 带脚本的 zip 包。点一下选文件，选完立刻解析+落盘+重读列表。
                SizedBox(
                  height: 50,
                  child: CupertinoButton(
                    key: const Key('skills-install'),
                    padding: EdgeInsets.zero,
                    color: h.text,
                    borderRadius: BorderRadius.circular(HRadius.md + 4),
                    onPressed: _installing ? null : _installFromFiles,
                    child: Text(
                      _installing ? tr('正在安装…') : tr('安装技能'),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: h.bg,
                      ),
                    ),
                  ),
                ),
                if (_installMsg != null) ...[
                  const SizedBox(height: HSpace.sm),
                  Text(
                    _installMsg!,
                    key: const Key('skills-install-msg'),
                    style: TextStyle(
                      fontSize: kBodySize,
                      height: 1.5,
                      color: _installOk ? h.textDim : h.accent,
                    ),
                  ),
                ],
                const SizedBox(height: HSpace.md),
                Text(tr('技能只影响模型提示，不绕过工具审批门禁。'),
                  style:
                      TextStyle(fontSize: kBodySize, height: 1.5, color: h.textFaint),
                ),
              ],
            ),
    );
  }

  Widget _groupLabel(Hue h, String text) => Padding(
        padding: const EdgeInsets.only(top: HSpace.sm, bottom: 6),
        child: Text(text,
            style: TextStyle(
                fontSize: kBodySize,
                fontWeight: FontWeight.w600,
                color: h.textDim)),
      );

  /// 技能行：name + description（description 空要写"无说明"，不留空行）
  /// + source 标签 + 启停 ElasticSwitch（禁用中 = 该行正在落盘）。
  Widget _skillRow(Hue h, SkillView s, {Key? key}) => Container(
        key: key,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.md),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(s.name,
                            style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w500,
                                color: h.text)),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        s.source == 'builtin' ? tr('内置') : '用户',
                        style: TextStyle(
                            fontSize: kBodySize, color: h.textFaint),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    s.description.isEmpty ? tr('（无说明）') : s.description,
                    style: TextStyle(
                        fontSize: kBodySize, height: 1.45, color: h.textFaint),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ElasticSwitch(
              key: Key('skills-switch-${s.name}'),
              value: s.enabled,
              onChanged: _toggling.contains(s.name)
                  ? null
                  : (v) => _toggle(s, v),
            ),
          ],
        ),
      );
}
