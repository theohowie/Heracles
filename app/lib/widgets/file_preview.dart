// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **App 内文件预览**（2026-12-04，用户要求「发送出去的图片、文件可以点击
// 打开预览」「输出流里点生成的文件名直接打开预览」）。
//
// ## 为什么必须自己做
//
// · 用户选的工作区可能是 `/sdcard/Android/data/<pkg>/files/app-workspace`：
//   Android 11+ 的 DocumentsUI 不允许浏览 app 的 `Android/data`；
// · `file://` 链接在 Android 上会直接抛 `FileUriExposedException`（没有
//   FileProvider），所以「点文件名交给系统」根本走不通。
//
// 现在：图片走全屏看图（已有 `image_viewer.dart`），文本走本页的只读预览，
// 二进制成分（apk / zip / pdf …）如实显示大小与「不能预览」，绝不假装成功。
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/attachment.dart';
import '../services/agent_bridge.dart';
import '../services/device_capabilities.dart';
import '../services/link_target.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import 'bw_approval.dart';
import 'file_preview_body.dart';
import 'h_ui/h_skeleton.dart';
import 'html_preview_view.dart';
import 'in_app_browser_sheet.dart';
import 'tool_call_card.dart' show MarkdownImageScope;

/// 测试缝：把「打开外部链接」换掉（生产默认走 `url_launcher` 的系统浏览器）。
///
/// 返回 `false` = 没打开（没有处理该 URL 的 Activity 等）—— 调用方必须
/// 如实提示，不能默认成功（与「关于」页的外链口径一致）。
typedef ExternalLinkOpener = Future<bool> Function(Uri url);

ExternalLinkOpener? externalLinkOpenerOverride;

/// 生产默认：系统浏览器打开 http(s)。
Future<bool> _launchExternal(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);

/// 文件名（兼容 `/` 与 `\`，路径可能来自不同执行面）。
String fileBasename(String path) {
  final p = path.replaceAll('\\', '/').trim();
  if (p.isEmpty) return p;
  final parts = p.split('/');
  return parts.isEmpty ? p : parts.last;
}

const Set<String> _imageExtensions = <String>{
  'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'heic', 'ico',
};

/// 扩展名判断（不做内容嗅探，与 `HAttachment.kindOf` 同口径）。
bool looksLikeImagePath(String path) {
  final name = fileBasename(path).toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return false;
  return _imageExtensions.contains(name.substring(dot + 1));
}

/// 打开**外部链接**（http/https 默认在 App 内置浏览器打开；mailto/tel 交系统处理）。
Future<void> openExternalLink(BuildContext context, String target) async {
  final uri = Uri.tryParse(target.trim());
  if (uri == null || uri.scheme.isEmpty) {
    if (context.mounted) showIosToast(context, '链接格式不对');
    return;
  }
  final scheme = uri.scheme.toLowerCase();
  if ((scheme == 'http' || scheme == 'https') &&
      externalLinkOpenerOverride == null) {
    if (!context.mounted) return;
    await showInAppBrowserSheet(context, initialUrl: uri.toString());
    return;
  }
  var opened = false;
  try {
    final opener = externalLinkOpenerOverride ?? _launchExternal;
    opened = await opener(uri);
  } catch (_) {
    // 通道不可用 / ActivityNotFound：统一折成「没打开」，由下面如实提示。
    opened = false;
  }
  if (!context.mounted) return;
  if (!opened) showIosToast(context, '无法打开这个链接');
}

/// **打开一个文件目标的预览**。
///
/// [rawPath] 可以是绝对路径、工作区相对路径、带行号的 `a.dart:12`，也可以
/// 是 `file://` URI。相对路径用**当前/最近使用的工作区**解析。
///
/// 外部 URL 会被转交给 [openExternalLink]（便于调用方「一个入口全接住」）。
Future<void> showFilePreview(
  BuildContext context,
  String rawPath, {
  String? name,
  String? workspaceOverride,
}) async {
  var path = rawPath.trim();
  if (path.isEmpty) return;

  if (isExternalLink(path)) {
    await openExternalLink(context, path);
    return;
  }

  path = normalizeLinkTarget(path);
  path = stripLineSuffix(path);
  if (path.isEmpty) return;

  if (!path.startsWith('/')) {
    var ws = (workspaceOverride ?? '').trim();
    if (ws.isEmpty && context.mounted) {
      // 优先取当前可见会话所属的工作区，避免切换到 aaa 工作区后仍误用上次运行过的 aab 工作区
      ws = (MarkdownImageScope.maybeOf(context) ?? '').trim();
    }
    if (ws.isEmpty) {
      try {
        ws = await AgentBridge.resolveWorkspacePath();
      } catch (_) {
        ws = '';
      }
    }
    if (ws.isEmpty) {
      if (context.mounted) {
        showIosToast(context, '还没有选择工作区，无法定位文件');
      }
      return;
    }
    path = joinWorkspacePath(ws, path);
  }

  if (!context.mounted) return;
  final shownName = (name == null || name.trim().isEmpty)
      ? fileBasename(path)
      : name.trim();
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    enableDrag: false,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => _FilePreviewBottomSheet(
      path: path,
      name: shownName,
      onClose: () => Navigator.of(sheetCtx).pop(),
    ),
  );
}

/// 输出流点击文件名呼出的统一全格式预览抽屉（与浏览文件抽屉共用同一套预览引擎与全屏展开）。
class _FilePreviewBottomSheet extends StatefulWidget {
  const _FilePreviewBottomSheet({
    required this.path,
    required this.name,
    required this.onClose,
  });

  final String path;
  final String name;
  final VoidCallback onClose;

  /// 创建文件预览底部抽屉状态对象。
  @override
  State<_FilePreviewBottomSheet> createState() =>
      _FilePreviewBottomSheetState();
}

class _FilePreviewBottomSheetState extends State<_FilePreviewBottomSheet> {
  final DeviceChannelClient _ch = const DeviceChannelClient();
  FilePreviewData? _data;
  bool _loading = true;
  bool _showCode = false;
  bool _fullscreen = false;

  /// 初始化状态并触发文件内容加载。
  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 从设备通道读取文件预览数据并更新状态。
  Future<void> _load() async {
    final data = await loadFilePreviewData(_ch, widget.path);
    if (!mounted) return;
    setState(() {
      _data = data;
      _loading = false;
    });
  }

  /// 构建文件预览抽屉壳层及主体内容。
  @override
  Widget build(BuildContext context) {
    final kind = _data?.kind ?? classifyPreviewFile(widget.path);
    return BwSheetShell(
      title: widget.name,
      fullscreen: _fullscreen,
      trailing: FilePreviewHeaderActions(
        showModeToggle: supportsPreviewCodeToggle(kind),
        showCode: _showCode,
        onToggleMode: (code) => setState(() => _showCode = code),
        fullscreen: _fullscreen,
        onToggleFullscreen: () => setState(() => _fullscreen = !_fullscreen),
        onExportPdf: evaluatePdfExportEligibility(_data, widget.path).eligible
            ? () async {
                await runPreviewPdfExportAction(
                  data: _data,
                  path: widget.path,
                  name: widget.name,
                  onToast: (msg) {
                    if (context.mounted) showIosToast(context, msg);
                  },
                );
              }
            : null,
        onShare: () async {
          final target = _data?.path ?? widget.path;
          await runPreviewShareAction(
            sourceRef: target,
            displayName: widget.name,
            onToast: (msg) {
              if (context.mounted) showIosToast(context, msg);
            },
          );
        },
      ),
      onDismissRequest: widget.onClose,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, HSpace.lg),
          child: _loading || _data == null
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: HSkeletonDocument(),
                )
              : FilePreviewBody(
                  data: _data!,
                  showCode: _showCode,
                  fullscreen: _fullscreen,
                ),
        ),
      ),
    );
  }
}

/// **一个链接目标**：外部 URL ⇒ 浏览器；本地文件 ⇒ App 内预览。
Future<void> showLinkTarget(
  BuildContext context,
  String target, {
  String? label,
  String? workspaceOverride,
}) async {
  if (isExternalLink(target)) {
    await openExternalLink(context, target);
    return;
  }
  final shown = (label == null || label.trim().isEmpty || label.trim() == target)
      ? null
      : label.trim();
  await showFilePreview(
    context,
    target,
    name: shown,
    workspaceOverride: workspaceOverride,
  );
}

/// 文本 / 图片之外的成品（apk、zip、pdf…）—— 只能给大小，不能假装能读。
class FilePreviewPage extends StatefulWidget {
  const FilePreviewPage({super.key, required this.path, this.name});

  final String path;
  final String? name;

  /// 创建文件预览页面状态对象。
  @override
  State<FilePreviewPage> createState() => _FilePreviewPageState();
}

class _FilePreviewPageState extends State<FilePreviewPage> {
  final DeviceChannelClient _ch = const DeviceChannelClient();

  bool _loading = true;
  String? _error;
  String _text = '';
  int _size = -1;
  bool _isText = true;
  bool _showHtmlCode = false;

  /// 判断当前预览目标是否为 HTML 文件。
  bool get _isHtml => isHtmlFilePath(_name) || isHtmlFilePath(widget.path);

  /// 获取用于界面展示的文件名称。
  String get _name =>
      (widget.name == null || widget.name!.trim().isEmpty)
          ? fileBasename(widget.path)
          : widget.name!.trim();

  /// 初始化文件类型判断并加载文件信息。
  @override
  void initState() {
    super.initState();
    _isText = HAttachment.kindOf(_name) == AttachmentKind.text ||
        HAttachment.kindOf(fileBasename(widget.path)) == AttachmentKind.text;
    // 无扩展名的文件（Makefile / LICENSE）也按文本试一次：读不出来会如实报错。
    if (!_isText && !fileBasename(_name).contains('.')) _isText = true;
    _load();
  }

  /// 查询文件元信息并在可预览时读取文本内容。
  Future<void> _load() async {
    final stat = await _ch.call('fs.stat', <String, Object?>{
      'path': widget.path,
    });
    if (!mounted) return;
    if (errorOf(stat) == null) {
      _size = (stat['size'] as num?)?.toInt() ?? -1;
      if (stat['exists'] == false) {
        setState(() {
          _loading = false;
          _error = '文件不存在：${widget.path}';
        });
        return;
      }
    }

    if (!_isText) {
      setState(() => _loading = false);
      return;
    }

    final raw = await _ch.call('fs.readText', <String, Object?>{
      'path': widget.path,
      'offsetLine': 1,
      'maxLines': 0,
    });
    if (!mounted) return;
    final err = errorOf(raw);
    setState(() {
      _loading = false;
      if (err != null) {
        _error = err;
      } else {
        _text = (raw['text'] as String?) ?? '';
      }
    });
  }

  /// 构建文件预览页面，支持 HTML 源码切换、纯文本及不可预览提示。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        title: Text(
          _name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: kTitleSize,
            fontWeight: FontWeight.w600,
            color: h.text,
          ),
        ),
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 21),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          if (!_loading && _error == null && _isHtml)
            CupertinoButton(
              key: const Key('html-toggle-source'),
              padding: const EdgeInsets.symmetric(horizontal: HSpace.md),
              onPressed: () => setState(() => _showHtmlCode = !_showHtmlCode),
              child: Text(
                _showHtmlCode ? '预览' : '代码',
                style: TextStyle(fontSize: kBodySize, color: h.text),
              ),
            ),
        ],
      ),
      body: _loading
          ? const HSkeletonDocument()
          : _error != null
              ? _CenteredNote(icon: AppIcons.warning, text: _error!)
              : _isHtml && !_showHtmlCode
                  ? HtmlPreviewView(html: _text, dark: h.dark)
                  : _isText
                      ? SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(
                              HSpace.lg, HSpace.md, HSpace.lg, HSpace.xl),
                          child: SelectableText(
                            _text.isEmpty ? '（空文件）' : _text,
                            style: TextStyle(
                              fontSize: kBodySize,
                              height: 1.55,
                              color: h.text,
                              fontFamily: kMonoFontFamily,
                              fontFamilyFallback: kMonoFallback,
                            ),
                          ),
                        )
                      : _CenteredNote(
                      icon: AppIcons.file,
                      text: _size >= 0
                          ? '这个格式不能在 App 内预览\n${formatPreviewSize(_size)}'
                          : '这个格式不能在 App 内预览',
                    ),
    );
  }
}

/// 人类可读大小（预览页与工作区文件列表同口径）。
String formatPreviewSize(int bytes) {
  if (bytes < 0) return '—';
  if (bytes < 1024) return '${bytes}B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
}

class _CenteredNote extends StatelessWidget {
  const _CenteredNote({required this.icon, required this.text});

  final IconData icon;
  final String text;

  /// 构建居中图标与提示文本视图。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: HSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 38, color: h.textDim),
            const SizedBox(height: HSpace.sm),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: kBodySize, height: 1.5, color: h.textDim),
            ),
          ],
        ),
      ),
    );
  }
}
