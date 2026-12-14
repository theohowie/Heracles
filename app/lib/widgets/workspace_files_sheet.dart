// **工作区文件浏览**（2026-12-03 新增；2026-12-07 接入统一全格式预览、全屏展开与胶囊搜索框）。
library;

import 'package:flutter/material.dart';

import '../services/agent_bridge.dart';
import '../services/device_capabilities.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import 'bw_approval.dart';
import 'file_preview_body.dart';

/// 一个目录条目（与 `fs.list` 的载荷对齐）。
class WorkspaceFileEntry {
  const WorkspaceFileEntry({
    required this.name,
    required this.path,
    required this.isDir,
    required this.size,
  });

  final String name;
  final String path;
  final bool isDir;
  final int size;

  /// 从原始 Map 解析目录条目，字段缺失或无效时返回 null。
  static WorkspaceFileEntry? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'] as String?;
    final path = raw['path'] as String?;
    if (name == null || name.isEmpty || path == null || path.isEmpty) {
      return null;
    }
    final isDir = raw['isDir'] == true || raw['type'] == 'dir';
    final size = (raw['size'] as num?)?.toInt() ?? 0;
    return WorkspaceFileEntry(
      name: name,
      path: path,
      isDir: isDir,
      size: size,
    );
  }
}

/// 文件大小的简短可读格式化（B / KB / MB）。
String formatFileSize(int bytes) {
  if (bytes < 0) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// 弹出工作区文件浏览器（模态底部抽屉）。
Future<String?> showWorkspaceFilesSheet(
  BuildContext context, {
  required String rootPath,
  required String workspaceName,
  bool showBack = false,
}) {
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    enableDrag: false,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (ctx) => WorkspaceFilesSheet(
      rootPath: rootPath,
      workspaceName: workspaceName,
      onClose: () => Navigator.of(ctx).pop(),
      onRootBack: showBack ? () => Navigator.of(ctx).pop('back') : null,
    ),
  );
}

class WorkspaceFilesSheet extends StatefulWidget {
  const WorkspaceFilesSheet({
    super.key,
    required this.rootPath,
    required this.workspaceName,
    required this.onClose,
    this.onRootBack,
    this.embedded = false,
  });

  final String rootPath;
  final String workspaceName;
  final VoidCallback onClose;
  final VoidCallback? onRootBack;
  final bool embedded;

  /// 创建工作区文件浏览抽屉的状态对象。
  @override
  State<WorkspaceFilesSheet> createState() => _WorkspaceFilesSheetState();
}

class _WorkspaceFilesSheetState extends State<WorkspaceFilesSheet> {
  final DeviceChannelClient _ch = const DeviceChannelClient();
  final TextEditingController _searchCtrl = TextEditingController();
  final List<String> _stack = <String>[];

  List<WorkspaceFileEntry> _entries = const <WorkspaceFileEntry>[];
  bool _loading = true;
  String? _error;
  String _query = '';

  FilePreviewData? _preview;
  bool _showCode = false;
  bool _fullscreen = false;

  /// 初始化路径栈并加载根目录文件列表。
  @override
  void initState() {
    super.initState();
    _stack.add(widget.rootPath);
    _list();
  }

  /// 释放搜索框控制器资源。
  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// 获取当前正在浏览的目录路径。
  String get _currentDir => _stack.last;

  /// 生成顶栏显示的当前目录相对路径或工作区名称。
  String get _currentLabel {
    if (_stack.length <= 1) return widget.workspaceName;
    final rel = _currentDir.startsWith(widget.rootPath)
        ? _currentDir.substring(widget.rootPath.length)
        : _currentDir;
    final trimmed = rel.replaceAll(RegExp(r'^/+'), '');
    return trimmed.isEmpty ? widget.workspaceName : trimmed;
  }

  /// 调用设备通道拉取当前目录条目并按目录优先排序。
  Future<void> _list() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await _ch.call('fs.list', <String, Object?>{
        'path': _currentDir,
        'recursive': false,
        'maxEntries': 300,
      });
      final err = errorOf(raw);
      if (!mounted) return;
      if (err != null) {
        setState(() {
          _loading = false;
          _error = err;
        });
        return;
      }
      final list = <WorkspaceFileEntry>[];
      final rawEntries = raw['entries'];
      if (rawEntries is List) {
        for (final item in rawEntries) {
          final e = WorkspaceFileEntry.fromMap(item);
          if (e != null) list.add(e);
        }
      }
      list.sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      setState(() {
        _entries = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取目录失败：$e';
      });
    }
  }

  /// 异步加载文件内容并切换至预览视图。
  Future<void> _openFile(WorkspaceFileEntry e) async {
    _searchCtrl.clear();
    setState(() {
      _query = '';
      _loading = true;
      _error = null;
      _showCode = false;
      _fullscreen = false;
    });
    final data = await loadFilePreviewData(_ch, e.path);
    if (!mounted) return;
    setState(() {
      _preview = data;
      _loading = false;
    });
  }

  /// 进入指定子目录并刷新目录列表。
  void _enter(WorkspaceFileEntry e) {
    _searchCtrl.clear();
    setState(() {
      _query = '';
      _stack.add(e.path);
    });
    _list();
  }

  /// 返回上一级目录并重新加载列表。
  void _up() {
    if (_stack.length <= 1) return;
    _searchCtrl.clear();
    setState(() {
      _query = '';
      _stack.removeLast();
    });
    _list();
  }

  /// 构建目录列表或文件预览界面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final preview = _preview;
    final headerTitle = preview != null ? preview.name : _currentLabel;
    final VoidCallback? onBack = preview != null
        ? () => setState(() {
              _preview = null;
              _showCode = false;
              _fullscreen = false;
            })
        : (_stack.length > 1 ? _up : widget.onRootBack);

    final headerTrailing = preview != null
        ? FilePreviewHeaderActions(
            showModeToggle: supportsPreviewCodeToggle(preview.kind),
            showCode: _showCode,
            onToggleMode: (code) => setState(() => _showCode = code),
            fullscreen: _fullscreen,
            onToggleFullscreen: () =>
                setState(() => _fullscreen = !_fullscreen),
            onExportPdf:
                (preview.text != null && preview.text!.trim().isNotEmpty)
                    ? () async {
                        final res = await AgentBridge.exportTextToPdf(
                          title: preview.name,
                          text: preview.text!,
                        );
                        if (!res.ok && context.mounted) {
                          showIosToast(context, res.error ?? '导出 PDF 失败');
                        }
                      }
                    : null,
            onShare: () async {
              final res = await AgentBridge.shareFile(preview.path);
              if (!res.ok && context.mounted) {
                showIosToast(context, res.error ?? '分享失败');
              }
            },
          )
        : null;

    final filtered = _query.isEmpty
        ? _entries
        : _entries
            .where((e) => e.name.toLowerCase().contains(_query))
            .toList(growable: false);

    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Row(
              children: [
                if (onBack != null) ...[
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onBack,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        size: 16,
                        color: h.text,
                      ),
                    ),
                  ),
                ],
                Expanded(
                  child: Text(
                    headerTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: h.text,
                    ),
                  ),
                ),
                ?headerTrailing,
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, HSpace.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (preview == null) ...[
                    HSheetSearchField(
                      controller: _searchCtrl,
                      hint: '搜索文件',
                      onChanged: (v) =>
                          setState(() => _query = v.trim().toLowerCase()),
                    ),
                    const SizedBox(height: HSpace.md),
                  ],
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: HSpace.md),
                      child: Text(_error!,
                          style: TextStyle(
                              fontSize: kBodySize, color: h.accent)),
                    ),
                  if (_loading)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: HSpace.lg),
                      child: Text('读取中…',
                          style: TextStyle(
                              fontSize: kBodySize, color: h.textDim)),
                    )
                  else if (preview != null)
                    FilePreviewBody(
                      data: preview,
                      showCode: _showCode,
                      fullscreen: true,
                    )
                  else if (filtered.isEmpty && _error == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: HSpace.lg),
                      child: Text(_query.isEmpty ? '这个目录是空的' : '未找到匹配文件',
                          style: TextStyle(
                              fontSize: kBodySize, color: h.textDim)),
                    )
                  else
                    ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) =>
                          Divider(height: 1, color: h.border),
                      itemBuilder: (context, i) {
                        final e = filtered[i];
                        return InkWell(
                          key: Key('ws-file-row-${e.name}'),
                          onTap: () => e.isDir ? _enter(e) : _openFile(e),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Row(
                              children: [
                                Icon(
                                  e.isDir ? AppIcons.folder : AppIcons.file,
                                  size: 20,
                                  color: e.isDir ? h.text : h.textDim,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    e.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: kBodySize,
                                      color: h.text,
                                    ),
                                  ),
                                ),
                                if (e.isDir)
                                  Icon(
                                    AppIcons.chevronRight,
                                    size: 16,
                                    color: h.textFaint,
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return BwSheetShell(
      title: headerTitle,
      onBack: onBack,
      trailing: headerTrailing,
      fullscreen: preview != null && _fullscreen,
      pageKey: (_stack.length, preview?.path),
      onDismissRequest: widget.onClose,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, HSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (preview == null) ...[
                HSheetSearchField(
                  controller: _searchCtrl,
                  hint: '搜索文件',
                  onChanged: (v) =>
                      setState(() => _query = v.trim().toLowerCase()),
                ),
                const SizedBox(height: HSpace.md),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: HSpace.md),
                  child: Text(_error!,
                      style:
                          TextStyle(fontSize: kBodySize, color: h.accent)),
                ),
              if (_loading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.lg),
                  child: Text('读取中…',
                      style:
                          TextStyle(fontSize: kBodySize, color: h.textDim)),
                )
              else if (preview != null)
                FilePreviewBody(
                  data: preview,
                  showCode: _showCode,
                  fullscreen: _fullscreen,
                )
              else if (filtered.isEmpty && _error == null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.lg),
                  child: Text(_query.isEmpty ? '这个目录是空的' : '未找到匹配文件',
                      style:
                          TextStyle(fontSize: kBodySize, color: h.textDim)),
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: h.border),
                  itemBuilder: (context, i) {
                    final e = filtered[i];
                    return IosTap(
                      onTap: () => e.isDir ? _enter(e) : _openFile(e),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            vertical: HSpace.md),
                        child: Row(
                          children: [
                            Icon(
                              e.isDir ? AppIcons.folder : AppIcons.file,
                              size: 18,
                              color: h.textDim,
                            ),
                            const SizedBox(width: HSpace.md),
                            Expanded(
                              child: Text(
                                e.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: kBodySize, color: h.text),
                              ),
                            ),
                            if (e.isDir)
                              Icon(AppIcons.chevronRight,
                                  size: 18, color: h.textFaint)
                            else
                              Text(
                                formatFileSize(e.size),
                                style: TextStyle(
                                    fontSize: kBodySize, color: h.textDim),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
