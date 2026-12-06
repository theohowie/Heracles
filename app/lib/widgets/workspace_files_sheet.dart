// **工作区文件浏览**（2026-12-03，用户要求）。
//
// ## 为什么需要它
//
// 用户要「长按工作区 → 在文件管理器里打开文件夹，直接看内容」。
// 系统文件管理器对**共享存储**里的文件夹是好的；但内置「默认工作区」在
// `/storage/emulated/0/Android/data/<pkg>/files/app-workspace` ——
// Android 11+ 的 DocumentsUI **禁止**浏览任何 app 的 `Android/data`，
// 谁也打不开（平台限制，不是我们没做）。
//
// 所以这里补一个**App 内浏览**：任何工作区都能列目录、点文件看内容。
// 系统文件管理器仍然是第一选择（能开就开），这个面板是兜底。
//
// ## 设计纪律
//
// · 只用两级字号（[kTitleSize] / [kBodySize]）；
// · 不写解释性标语 —— 路径、条目、大小都是**事实**，不是说明书；
// · 读不出来就如实说（不显示空列表假装"这个目录是空的"）。
library;

import 'package:flutter/material.dart';

import '../services/device_capabilities.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import 'bw_approval.dart';
import 'html_preview_view.dart';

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

  static WorkspaceFileEntry? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final path = raw['path'];
    if (name is! String || path is! String) return null;
    return WorkspaceFileEntry(
      name: name,
      path: path,
      isDir: raw['isDir'] == true,
      size: (raw['size'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 人类可读的大小（纯函数，可单测）。
String formatFileSize(int bytes) {
  if (bytes < 1024) return '${bytes}B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
}

/// 打开工作区文件浏览器。
Future<void> showWorkspaceFilesSheet(
  BuildContext context, {
  required String workspaceName,
  required String rootPath,
}) {
  return showModalBottomSheet<void>(
    enableDrag: false,
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => WorkspaceFilesSheet(
      workspaceName: workspaceName,
      rootPath: rootPath,
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
}

class WorkspaceFilesSheet extends StatefulWidget {
  const WorkspaceFilesSheet({
    super.key,
    required this.workspaceName,
    required this.rootPath,
    required this.onClose,
  });

  final String workspaceName;
  final String rootPath;
  final VoidCallback onClose;

  @override
  State<WorkspaceFilesSheet> createState() => _WorkspaceFilesSheetState();
}

class _WorkspaceFilesSheetState extends State<WorkspaceFilesSheet> {
  final DeviceChannelClient _ch = const DeviceChannelClient();

  /// 当前目录栈（第一个是工作区根）。
  final List<String> _stack = <String>[];

  List<WorkspaceFileEntry> _entries = const <WorkspaceFileEntry>[];
  bool _loading = true;
  String? _error;

  /// 正在预览的文件（null = 列表视图）。
  String? _previewPath;
  String _previewText = '';
  bool _showHtmlCode = false;

  bool get _isHtmlPreview =>
      _previewPath != null && isHtmlFilePath(_previewPath!);

  @override
  void initState() {
    super.initState();
    _stack.add(widget.rootPath);
    _list();
  }

  String get _currentDir => _stack.last;

  /// 相对工作区根的显示名（根目录用工作区名）。
  String get _currentLabel {
    if (_stack.length <= 1) return widget.workspaceName;
    final rel = _currentDir.startsWith(widget.rootPath)
        ? _currentDir.substring(widget.rootPath.length)
        : _currentDir;
    final trimmed = rel.replaceAll(RegExp(r'^/+'), '');
    return trimmed.isEmpty ? widget.workspaceName : trimmed;
  }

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
      // 目录在前、名字升序（与常见文件管理器一致）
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

  Future<void> _openFile(WorkspaceFileEntry e) async {
    setState(() {
      _previewPath = e.path;
      _previewText = '';
      _showHtmlCode = false;
      _error = null;
    });
    final raw = await _ch.call('fs.readText', <String, Object?>{
      'path': e.path,
    });
    final err = errorOf(raw);
    if (!mounted) return;
    setState(() {
      if (err != null) {
        _error = err;
      } else {
        _previewText = (raw['text'] as String?) ?? '';
      }
    });
  }

  void _enter(WorkspaceFileEntry e) {
    setState(() => _stack.add(e.path));
    _list();
  }

  void _up() {
    if (_stack.length <= 1) return;
    setState(() => _stack.removeLast());
    _list();
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final preview = _previewPath != null;
    return BwSheetShell(
      onDismissRequest: widget.onClose,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                HSpace.xl, HSpace.md, HSpace.xl, HSpace.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (preview || _stack.length > 1) ...[
                      IosTap(
                        key: const Key('ws-files-back'),
                        onTap: () {
                          if (preview) {
                            setState(() => _previewPath = null);
                          } else {
                            _up();
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.only(right: HSpace.sm),
                          child: Icon(AppIcons.chevronRight,
                              size: 20, color: h.textDim),
                        ),
                      ),
                    ],
                    Expanded(
                      child: Text(
                        preview
                            ? _previewPath!.split('/').last
                            : _currentLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: kTitleSize,
                          fontWeight: FontWeight.w600,
                          color: h.text,
                        ),
                      ),
                    ),
                    if (preview && _isHtmlPreview)
                      IosTap(
                        key: const Key('ws-files-html-toggle'),
                        onTap: () =>
                            setState(() => _showHtmlCode = !_showHtmlCode),
                        child: Padding(
                          padding: const EdgeInsets.only(right: HSpace.md),
                          child: Text(
                            _showHtmlCode ? '预览' : '代码',
                            style: TextStyle(fontSize: kBodySize, color: h.text),
                          ),
                        ),
                      ),
                    IosTap(
                      onTap: widget.onClose,
                      child: Icon(AppIcons.close, size: 20, color: h.textDim),
                    ),
                  ],
                ),
                const SizedBox(height: HSpace.md),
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
                else if (preview && _isHtmlPreview && !_showHtmlCode)
                  SizedBox(
                    height: (MediaQuery.sizeOf(context).height * 0.48)
                        .clamp(220.0, 420.0),
                    child: HtmlPreviewView(
                      html: _previewText,
                      dark: h.dark,
                    ),
                  )
                else if (preview)
                  Flexible(
                    child: SingleChildScrollView(
                      child: SelectableText(
                        _previewText.isEmpty ? '（空文件）' : _previewText,
                        style:
                            TextStyle(fontSize: kBodySize, color: h.text),
                      ),
                    ),
                  )
                else if (_entries.isEmpty && _error == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: HSpace.lg),
                    child: Text('这个目录是空的',
                        style:
                            TextStyle(fontSize: kBodySize, color: h.textDim)),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _entries.length,
                      separatorBuilder: (_, _) =>
                          Divider(height: 1, color: h.border),
                      itemBuilder: (context, i) {
                        final e = _entries[i];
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
                                if (!e.isDir)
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
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
