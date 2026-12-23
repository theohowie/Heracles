// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **输入框「+」多功能上拉抽屉**（2026-12-07 用户定版）。
//
// 一级界面（标题「添加附件」）：
// · 第一行：三个圆角正方形排成一行 —— 相机 / 相册 / 文件（全线性轻量图标，无大面积黑块）；
// · 下方功能列表（线性图标 + 文字，无边框，右侧 `>` 对齐间距）：
//   1. 当前项目的文件 >（二级抽屉含搜索框）
//   2. 技能 >（二级抽屉含搜索框，点选直接调用）
//   3. MCP服务商 >（链接图标，二级抽屉含搜索框，点选直接调用）
//   4. 手机操控 >（二级界面显示确认方式）

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:heracles_backend/heracles_backend.dart' show McpServerConfig;

import 'h_ui/h_skeleton.dart';

import '../i18n/l10n.dart';
import '../models/settings.dart';
import '../services/device_capabilities.dart';
import '../services/mcp_service.dart';
import '../services/skills_service.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import 'bw_approval.dart' show showFullAccessConfirmSheet;
import 'file_preview_body.dart';
import 'h_ui/h_sheet.dart';

/// 输入框「+」抽屉返回的操作结果。
class ChatPlusAction {
  const ChatPlusAction._({
    this.mediaSource,
    this.skillName,
    this.mcpName,
    this.openBrowser = false,
    this.openVoiceCall = false,
  });

  const ChatPlusAction.media(String source) : this._(mediaSource: source);
  const ChatPlusAction.skill(String name) : this._(skillName: name);
  const ChatPlusAction.mcp(String name) : this._(mcpName: name);
  const ChatPlusAction.browser() : this._(openBrowser: true);
  const ChatPlusAction.voiceCall() : this._(openVoiceCall: true);

  /// `'camera'` | `'image'` | `'file'`
  final String? mediaSource;

  /// 用户直接点选调用的技能名。
  final String? skillName;

  /// 用户直接点选调用的 MCP 服务商名。
  final String? mcpName;

  /// 打开 App 内置浏览器。
  final bool openBrowser;

  /// 打开打电话模式（系统 TTS 流式播报）。
  final bool openVoiceCall;
}

/// 弹出输入框「+」多功能上拉抽屉。
Future<ChatPlusAction?> showChatPlusSheet(
  BuildContext context, {
  required String workspacePath,
  required String workspaceName,
  required PermissionMode permission,
  required Future<void> Function(PermissionMode mode) onPermissionChanged,
  SkillsService? skillsService,
  McpService? mcpService,
  DeviceChannelClient? deviceChannel,
}) {
  return showModalBottomSheet<ChatPlusAction>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    isDismissible: true,
    enableDrag: false,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => _ChatPlusSheet(
      workspacePath: workspacePath,
      workspaceName: workspaceName,
      initialPermission: permission,
      onPermissionChanged: onPermissionChanged,
      skillsService: skillsService,
      mcpService: mcpService,
      deviceChannel: deviceChannel,
      onAction: (action) => Navigator.of(sheetCtx).pop(action),
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
}

enum _PlusPage { root, files, skills, mcp, phoneControl }

class _ChatPlusSheet extends StatefulWidget {
  const _ChatPlusSheet({
    required this.workspacePath,
    required this.workspaceName,
    required this.initialPermission,
    required this.onPermissionChanged,
    required this.onAction,
    required this.onClose,
    this.skillsService,
    this.mcpService,
    this.deviceChannel,
  });

  final String workspacePath;
  final String workspaceName;
  final PermissionMode initialPermission;
  final Future<void> Function(PermissionMode mode) onPermissionChanged;
  final ValueChanged<ChatPlusAction> onAction;
  final VoidCallback onClose;
  final SkillsService? skillsService;
  final McpService? mcpService;
  final DeviceChannelClient? deviceChannel;

  /// 创建「+」多功能抽屉的状态对象。
  @override
  State<_ChatPlusSheet> createState() => _ChatPlusSheetState();
}

class _ChatPlusSheetState extends State<_ChatPlusSheet> {
  _PlusPage _page = _PlusPage.root;

  // ---- 二级抽屉搜索框 ----
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  // ---- 当前项目的文件 ----
  late final DeviceChannelClient _ch =
      widget.deviceChannel ?? const DeviceChannelClient();
  final List<String> _dirStack = <String>[];
  List<_FileEntry> _files = const [];
  bool _filesLoading = false;
  String? _filesError;
  FilePreviewData? _preview;
  bool _previewShowCode = false;
  bool _previewFullscreen = false;

  // ---- 技能 ----
  late final SkillsService _skillsSvc =
      widget.skillsService ?? SkillsService(workspace: widget.workspacePath);
  List<SkillView> _skills = const [];
  bool _skillsLoading = false;
  String? _skillsError;

  // ---- MCP 服务商 ----
  late final McpService _mcpSvc = widget.mcpService ?? McpService();
  List<McpServerConfig> _mcps = const [];
  bool _mcpsLoading = false;
  String? _mcpsError;

  // ---- 手机操控（确认方式） ----
  late PermissionMode _permission = widget.initialPermission;

  /// 释放搜索框文本控制器。
  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// 清空搜索输入框内容与过滤关键词。
  void _clearSearch() {
    _searchCtrl.clear();
    _query = '';
  }

  /// 根据当前所在页面与浏览层级返回抽屉标题。
  String get _currentTitle {
    switch (_page) {
      case _PlusPage.root:
        return tr('添加附件');
      case _PlusPage.files:
        if (_preview != null) return _preview!.name;
        if (_dirStack.length > 1) {
          final last = _dirStack.last.split('/').where((s) => s.isNotEmpty);
          if (last.isNotEmpty) return last.last;
        }
        return tr('当前项目的文件');
      case _PlusPage.skills:
        return tr('技能');
      case _PlusPage.mcp:
        return tr('MCP服务商');
      case _PlusPage.phoneControl:
        return tr('确认方式');
    }
  }

  /// 生成二级页面的返回回调，在一级页面时返回 null。
  VoidCallback? get _onBack {
    if (_page == _PlusPage.root) return null;
    return () {
      _clearSearch();
      if (_page == _PlusPage.files) {
        if (_preview != null) {
          setState(() {
            _preview = null;
            _previewShowCode = false;
            _previewFullscreen = false;
          });
          return;
        }
        if (_dirStack.length > 1) {
          _dirStack.removeLast();
          unawaited(_loadDir(_dirStack.last));
          return;
        }
      }
      setState(() {
        _previewFullscreen = false;
        _page = _PlusPage.root;
      });
    };
  }

  // ---- 进入各二级页面 ----

  /// 切换到项目文件浏览页并加载工作区根目录。
  void _openFiles() {
    _clearSearch();
    setState(() {
      _page = _PlusPage.files;
      _preview = null;
      _previewShowCode = false;
      _previewFullscreen = false;
      _dirStack
        ..clear()
        ..add(widget.workspacePath);
    });
    unawaited(_loadDir(widget.workspacePath));
  }

  /// 通过设备通道拉取并排序指定目录下的文件与子目录列表。
  Future<void> _loadDir(String dir) async {
    if (dir.trim().isEmpty) {
      setState(() {
        _files = const [];
        _filesError = tr('当前没有打开的工作区');
        _filesLoading = false;
      });
      return;
    }
    setState(() {
      _filesLoading = true;
      _filesError = null;
    });
    try {
      final raw = await _ch.call('fs.list', <String, Object?>{
        'path': dir,
        'maxEntries': 200,
      });
      if (!mounted) return;
      final err = errorOf(raw);
      if (err != null) {
        setState(() {
          _files = const [];
          _filesError = err;
          _filesLoading = false;
        });
        return;
      }
      final list = <_FileEntry>[];
      final rawEntries = raw['entries'];
      if (rawEntries is List) {
        for (final e in rawEntries) {
          if (e is! Map) continue;
          final name = (e['name'] as String?) ?? '';
          final path = (e['path'] as String?) ?? '$dir/$name';
          if (name.isEmpty || name.startsWith('.')) continue;
          final isDir = e['isDir'] == true || e['type'] == 'dir';
          list.add(_FileEntry(name: name, path: path, isDir: isDir));
        }
      }
      list.sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      setState(() {
        _files = list;
        _filesLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _files = const [];
        _filesError = '$e';
        _filesLoading = false;
      });
    }
  }

  /// 加载指定文件的数据并进入文件预览视图。
  Future<void> _openFilePreview(_FileEntry entry) async {
    _clearSearch();
    setState(() {
      _filesLoading = true;
      _filesError = null;
      _previewShowCode = false;
      _previewFullscreen = false;
    });
    final data = await loadFilePreviewData(_ch, entry.path);
    if (!mounted) return;
    setState(() {
      _preview = data;
      _filesLoading = false;
    });
  }

  /// 切换到技能列表页并加载可用技能。
  void _openSkills() {
    _clearSearch();
    setState(() => _page = _PlusPage.skills);
    unawaited(_loadSkills());
  }

  /// 拉取内置与用户自定义技能列表并更新界面状态。
  Future<void> _loadSkills() async {
    setState(() {
      _skillsLoading = true;
      _skillsError = null;
    });
    try {
      final snap = await _skillsSvc.listSkills();
      if (!mounted) return;
      setState(() {
        _skills = <SkillView>[...snap.builtin, ...snap.user];
        _skillsError = snap.error;
        _skillsLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _skillsError = '$e';
        _skillsLoading = false;
      });
    }
  }

  /// 切换到 MCP 服务商页面并加载服务列表。
  void _openMcps() {
    _clearSearch();
    setState(() => _page = _PlusPage.mcp);
    unawaited(_loadMcps());
  }

  /// 读取已配置的 MCP 服务商列表并更新界面状态。
  Future<void> _loadMcps() async {
    setState(() {
      _mcpsLoading = true;
      _mcpsError = null;
    });
    try {
      final list = await _mcpSvc.listServers();
      if (!mounted) return;
      setState(() {
        _mcps = list;
        _mcpsLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _mcpsError = '$e';
        _mcpsLoading = false;
      });
    }
  }

  /// 切换手机操控权限模式，开启始终免确认前先弹窗二次确认。
  Future<void> _selectPermission(PermissionMode mode) async {
    if (mode == _permission) return;
    if (mode == PermissionMode.fullAccess) {
      final confirmed = await showFullAccessConfirmSheet(context);
      if (!mounted || !confirmed) return;
    }
    setState(() => _permission = mode);
    await widget.onPermissionChanged(mode);
  }

  /// 构建二级抽屉顶部的搜索过滤输入框。
  Widget _buildSearchBox(Hue h, String hint, {required Key fieldKey}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: HSheetSearchField(
        key: fieldKey,
        controller: _searchCtrl,
        hint: hint,
        onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
      ),
    );
  }

  /// 根据当前页面状态构建「+」多功能上拉抽屉。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final isPreviewing = _page == _PlusPage.files && _preview != null;
    final headerTrailing = isPreviewing
        ? FilePreviewHeaderActions(
            showModeToggle: supportsPreviewCodeToggle(_preview!.kind),
            showCode: _previewShowCode,
            onToggleMode: (code) => setState(() => _previewShowCode = code),
            fullscreen: _previewFullscreen,
            onToggleFullscreen: () =>
                setState(() => _previewFullscreen = !_previewFullscreen),
          )
        : null;
    return HSheet(
      title: _currentTitle,
      onBack: _onBack,
      trailing: headerTrailing,
      fullscreen: isPreviewing && _previewFullscreen,
      pageKey: (_page, _dirStack.length, _preview?.path),
      onDismissRequest: widget.onClose,
      child: switch (_page) {
        _PlusPage.root => _buildRoot(h),
        _PlusPage.files => _buildFiles(h),
        _PlusPage.skills => _buildSkills(h),
        _PlusPage.mcp => _buildMcps(h),
        _PlusPage.phoneControl => _buildPhoneControl(h),
      },
    );
  }

  // ---- 一级页面 ----

  /// 构建包含媒体快捷入口与功能列表的一级界面。
  Widget _buildRoot(Hue h) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _SquareTile(
                key: const Key('plus-tile-camera'),
                h: h,
                icon: AppIcons.camera,
                label: tr('相机'),
                onTap: () => widget.onAction(const ChatPlusAction.media('camera')),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _SquareTile(
                key: const Key('plus-tile-album'),
                h: h,
                icon: AppIcons.image,
                label: tr('相册'),
                onTap: () => widget.onAction(const ChatPlusAction.media('image')),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _SquareTile(
                key: const Key('plus-tile-file'),
                h: h,
                icon: AppIcons.file,
                label: tr('文件'),
                onTap: () => widget.onAction(const ChatPlusAction.media('file')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _ActionRow(
          key: const Key('plus-row-files'),
          h: h,
          icon: AppIcons.folder,
          label: tr('当前项目的文件'),
          showChevron: true,
          onTap: _openFiles,
        ),
        _ActionRow(
          key: const Key('plus-row-skills'),
          h: h,
          icon: AppIcons.skill,
          label: tr('技能'),
          showChevron: true,
          onTap: _openSkills,
        ),
        _ActionRow(
          key: const Key('plus-row-mcp'),
          h: h,
          icon: AppIcons.mcp,
          label: tr('MCP服务商'),
          showChevron: true,
          onTap: _openMcps,
        ),
        _ActionRow(
          key: const Key('plus-row-phone'),
          h: h,
          icon: CupertinoIcons.device_phone_portrait,
          label: tr('手机操控'),
          showChevron: true,
          onTap: () {
            _clearSearch();
            setState(() => _page = _PlusPage.phoneControl);
          },
        ),
        _ActionRow(
          key: const Key('plus-row-browser'),
          h: h,
          icon: CupertinoIcons.globe,
          label: tr('内置浏览器'),
          showChevron: true,
          onTap: () => widget.onAction(const ChatPlusAction.browser()),
        ),
        _ActionRow(
          key: const Key('plus-row-voice-call'),
          h: h,
          icon: CupertinoIcons.phone_fill,
          label: tr('通话模式'),
          showChevron: true,
          onTap: () => widget.onAction(const ChatPlusAction.voiceCall()),
        ),
      ],
    );
  }

  // ---- 二级：当前项目的文件 ----

  /// 构建当前项目的文件目录列表或文件预览页。
  Widget _buildFiles(Hue h) {
    if (_preview != null) {
      return FilePreviewBody(
        data: _preview!,
        showCode: _previewShowCode,
        fullscreen: _previewFullscreen,
      );
    }

    final filtered = _query.isEmpty
        ? _files
        : _files
            .where((e) => e.name.toLowerCase().contains(_query))
            .toList(growable: false);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSearchBox(
          h,
          tr('搜索文件'),
          fieldKey: const Key('plus-search-files'),
        ),
        if (_filesLoading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: const HSkeletonDocument(padding: EdgeInsets.all(HSpace.md)),
          )
        else if (_filesError != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              _filesError!,
              style: TextStyle(fontSize: kBodySize, color: h.accent),
            ),
          )
        else if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                _query.isEmpty ? tr('当前目录为空') : tr('未找到匹配文件'),
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
            ),
          )
        else
          for (final entry in filtered)
            _ActionRow(
              h: h,
              icon: entry.isDir ? AppIcons.folder : AppIcons.file,
              label: entry.name,
              showChevron: entry.isDir,
              onTap: () {
                if (entry.isDir) {
                  _clearSearch();
                  _dirStack.add(entry.path);
                  unawaited(_loadDir(entry.path));
                } else {
                  unawaited(_openFilePreview(entry));
                }
              },
            ),
      ],
    );
  }

  // ---- 二级：技能（点选直接调用） ----

  /// 构建支持搜索过滤与点选调用的技能列表页。
  Widget _buildSkills(Hue h) {
    final filtered = _query.isEmpty
        ? _skills
        : _skills
            .where((s) =>
                s.name.toLowerCase().contains(_query) ||
                s.description.toLowerCase().contains(_query))
            .toList(growable: false);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSearchBox(
          h,
          tr('搜索技能'),
          fieldKey: const Key('plus-search-skills'),
        ),
        if (_skillsLoading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: const HSkeletonDocument(padding: EdgeInsets.all(HSpace.md)),
          )
        else if (_skillsError != null && _skills.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              _skillsError!,
              style: TextStyle(fontSize: kBodySize, color: h.accent),
            ),
          )
        else if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                _query.isEmpty ? tr('暂无技能') : tr('未找到匹配技能'),
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
            ),
          )
        else
          for (final skill in filtered)
            _ActionRow(
              key: Key('plus-skill-${skill.name}'),
              h: h,
              icon: AppIcons.skill,
              label: skill.name,
              onTap: () => widget.onAction(ChatPlusAction.skill(skill.name)),
            ),
      ],
    );
  }

  // ---- 二级：MCP 服务商（点选直接调用） ----

  /// 构建支持搜索过滤与点选调用的 MCP 服务商列表页。
  Widget _buildMcps(Hue h) {
    final filtered = _query.isEmpty
        ? _mcps
        : _mcps
            .where((c) =>
                c.name.toLowerCase().contains(_query) ||
                c.url.toLowerCase().contains(_query) ||
                c.command.toLowerCase().contains(_query))
            .toList(growable: false);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSearchBox(
          h,
          tr('搜索 MCP 服务商'),
          fieldKey: const Key('plus-search-mcp'),
        ),
        if (_mcpsLoading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: const HSkeletonDocument(padding: EdgeInsets.all(HSpace.md)),
          )
        else if (_mcpsError != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              _mcpsError!,
              style: TextStyle(fontSize: kBodySize, color: h.accent),
            ),
          )
        else if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                _query.isEmpty ? tr('还没有 MCP 服务器') : tr('未找到匹配服务商'),
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
            ),
          )
        else
          for (final cfg in filtered)
            _ActionRow(
              key: Key('plus-mcp-${cfg.name}'),
              h: h,
              icon: AppIcons.mcp,
              label: cfg.name,
              onTap: () => widget.onAction(ChatPlusAction.mcp(cfg.name)),
            ),
      ],
    );
  }

  // ---- 二级：手机操控（确认方式） ----

  /// 构建手机操控权限模式选择页。
  Widget _buildPhoneControl(Hue h) {
    final labels = <PermissionMode, ({IconData icon, String label})>{
      PermissionMode.manual: (
        icon: AppIcons.shield,
        label: tr('每次确认'),
      ),
      PermissionMode.workspaceAuto: (
        icon: AppIcons.folder,
        label: tr('工作区内自动'),
      ),
      PermissionMode.fullAccess: (
        icon: AppIcons.bolt,
        label: tr('始终免确认'),
      ),
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final mode in PermissionMode.values)
          _ActionRow(
            key: Key('plus-perm-${mode.name}'),
            h: h,
            icon: labels[mode]!.icon,
            label: labels[mode]!.label,
            trailing: _permission == mode
                ? Icon(AppIcons.check, size: 18, color: h.text)
                : null,
            onTap: () => unawaited(_selectPermission(mode)),
          ),
      ],
    );
  }
}

/// 顶行圆角正方形快捷入口（图标在上、文字在下，整体居中）。
class _SquareTile extends StatelessWidget {
  const _SquareTile({
    super.key,
    required this.h,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final Hue h;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// 构建顶行圆角正方形快捷入口卡片。
  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 116),
      child: Center(
        child: AspectRatio(
          aspectRatio: 1,
          child: Material(
            color: h.surface,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 26, color: h.text),
                  const SizedBox(height: 8),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w500,
                      color: h.text,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 无边框功能行：图标 + 文字 + 右侧对齐 `>` 或自定义尾部控件。
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    super.key,
    required this.h,
    required this.icon,
    required this.label,
    required this.onTap,
    this.showChevron = false,
    this.trailing,
  });

  final Hue h;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool showChevron;
  final Widget? trailing;

  /// 构建带图标、标题与右侧指示器的功能操作行。
  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: Icon(icon, size: 20, color: h.text),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w500,
                  color: h.text,
                ),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 12),
              trailing!,
            ] else if (showChevron) ...[
              const SizedBox(width: 12),
              Icon(AppIcons.chevronRight, size: 18, color: h.textFaint),
            ],
          ],
        ),
      ),
    );
  }
}

class _FileEntry {
  const _FileEntry({
    required this.name,
    required this.path,
    required this.isDir,
  });

  final String name;
  final String path;
  final bool isDir;
}
