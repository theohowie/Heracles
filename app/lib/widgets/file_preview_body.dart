// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **统一全格式文件预览组件**（2026-12-07 用户定版）：
// · 图片（jpg/jpeg/png/gif/webp/bmp）：原生缩放预览；
// · HTML（html/htm）：支持「预览 / 代码」胶囊分段切换（WebView 渲染 + 源码）；
// · Markdown（md/markdown）：支持「预览 / 代码」胶囊分段切换（MarkdownLite 渲染 + 源码）；
// · 文档（pdf/docx/xlsx/pptx）：复用 backend 零依赖 `readDocument` 提取文本/表格；
// · 代码与纯文本（dart/kt/py/js/ts/json/yaml/txt 等）：等宽源码预览；
// · 标题栏右侧：[预览|代码 胶囊分段（仅 html/md）] + [32×32 展开/还原全屏按钮] + [32×32 关闭按钮]。

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:heracles_backend/heracles_backend.dart' show readDocument;

import '../i18n/l10n.dart';
import '../services/device_capabilities.dart';
import '../theme/app_theme.dart';
import 'h_ui/h_sheet.dart';
import 'html_preview_view.dart';
import 'tool_call_card.dart' show MarkdownLite;

/// 预览文件类型分类。
enum PreviewFileKind {
  image,
  html,
  markdown,
  document,
  text,
}

/// 根据文件名/路径后缀分类预览模式。
PreviewFileKind classifyPreviewFile(String pathOrName) {
  final lower = pathOrName.trim().toLowerCase();
  if (lower.endsWith('.png') ||
      lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.gif') ||
      lower.endsWith('.webp') ||
      lower.endsWith('.bmp')) {
    return PreviewFileKind.image;
  }
  if (lower.endsWith('.html') || lower.endsWith('.htm')) {
    return PreviewFileKind.html;
  }
  if (lower.endsWith('.md') || lower.endsWith('.markdown')) {
    return PreviewFileKind.markdown;
  }
  if (lower.endsWith('.pdf') ||
      lower.endsWith('.docx') ||
      lower.endsWith('.xlsx') ||
      lower.endsWith('.pptx')) {
    return PreviewFileKind.document;
  }
  return PreviewFileKind.text;
}

/// 是否支持「预览 / 代码」双视图切换（仅 HTML 与 Markdown）。
bool supportsPreviewCodeToggle(PreviewFileKind kind) =>
    kind == PreviewFileKind.html || kind == PreviewFileKind.markdown;

/// 加载好的文件预览数据。
class FilePreviewData {
  const FilePreviewData({
    required this.path,
    required this.name,
    required this.kind,
    this.text,
    this.imageBytes,
    this.error,
  });

  final String path;
  final String name;
  final PreviewFileKind kind;
  final String? text;
  final Uint8List? imageBytes;
  final String? error;
}

/// 通过设备文件通道读取并解析任意支持格式的文件。
Future<FilePreviewData> loadFilePreviewData(
  DeviceChannelClient ch,
  String path,
) async {
  final name = path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? path;
  final kind = classifyPreviewFile(path);

  try {
    if (kind == PreviewFileKind.image || kind == PreviewFileKind.document) {
      final raw = await ch.call('fs.readBytes', <String, Object?>{'path': path});
      final err = errorOf(raw);
      if (err != null) {
        return FilePreviewData(path: path, name: name, kind: kind, error: err);
      }
      final dynamic rawBytes = raw['bytes'];
      final Uint8List bytes;
      if (rawBytes is Uint8List) {
        bytes = rawBytes;
      } else if (rawBytes is List) {
        bytes = Uint8List.fromList(rawBytes.cast<int>());
      } else {
        return FilePreviewData(
          path: path,
          name: name,
          kind: kind,
          error: tr('无法读取文件内容'),
        );
      }
      if (kind == PreviewFileKind.image) {
        return FilePreviewData(
          path: path,
          name: name,
          kind: kind,
          imageBytes: bytes,
        );
      }
      // PDF / docx / xlsx / pptx：走 backend 零依赖文档解析
      final doc = readDocument(bytes, path);
      if (!doc.ok) {
        return FilePreviewData(
          path: path,
          name: name,
          kind: kind,
          error: doc.error ?? tr('暂无法解析此文档'),
        );
      }
      final extracted = doc.text.trim();
      return FilePreviewData(
        path: path,
        name: name,
        kind: kind,
        text: extracted.isEmpty ? tr('（文档无可提取文本，可能是扫描件）') : extracted,
      );
    }

    // HTML / Markdown / 代码 / 纯文本
    final raw = await ch.call('fs.readText', <String, Object?>{
      'path': path,
      'offsetLine': 1,
      'maxLines': 1500,
    });
    final err = errorOf(raw);
    if (err != null) {
      return FilePreviewData(path: path, name: name, kind: kind, error: err);
    }
    return FilePreviewData(
      path: path,
      name: name,
      kind: kind,
      text: (raw['text'] as String?) ?? '',
    );
  } catch (e) {
    return FilePreviewData(
      path: path,
      name: name,
      kind: kind,
      error: '$e',
    );
  }
}

/// 预览抽屉标题栏右侧按钮组（紧贴在父组件 32×32 关闭按钮左侧）：
/// `[胶囊分段：预览 | 代码（仅 HTML/MD）]` + `[32×32 展开/还原全屏按钮]`。
class FilePreviewHeaderActions extends StatelessWidget {
  const FilePreviewHeaderActions({
    super.key,
    required this.showModeToggle,
    required this.showCode,
    required this.onToggleMode,
    required this.fullscreen,
    required this.onToggleFullscreen,
  });

  final bool showModeToggle;
  final bool showCode;
  final ValueChanged<bool> onToggleMode;
  final bool fullscreen;
  final VoidCallback onToggleFullscreen;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showModeToggle) ...[
          _ModePillSegmented(
            key: const Key('file-preview-mode-toggle'),
            h: h,
            showCode: showCode,
            onChanged: onToggleMode,
          ),
          const SizedBox(width: 8),
        ],
        Semantics(
          label: fullscreen ? '退出全屏' : '展开全屏',
          button: true,
          child: GestureDetector(
            key: const Key('file-preview-expand'),
            behavior: HitTestBehavior.opaque,
            onTap: onToggleFullscreen,
            child: Container(
              width: HSheet.closeButtonSize,
              height: HSheet.closeButtonSize,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: h.surface,
                shape: BoxShape.circle,
                border: Border.all(
                  color: h.border,
                  width: 0.75,
                ),
              ),
              child: Icon(
                fullscreen
                    ? Icons.close_fullscreen_rounded
                    : Icons.open_in_full_rounded,
                size: 16,
                color: h.textDim,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 胶囊态分段式按钮（预览 / 代码），高度 32 与展开/关闭按钮齐平。
class _ModePillSegmented extends StatelessWidget {
  const _ModePillSegmented({
    super.key,
    required this.h,
    required this.showCode,
    required this.onChanged,
  });

  final Hue h;
  final bool showCode;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget seg(String label, bool active, VoidCallback onTap) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? h.text : Colors.transparent,
            borderRadius: BorderRadius.circular(HRadius.pill),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: active ? h.bg : h.textDim,
            ),
          ),
        ),
      );
    }

    return Container(
      height: HSheet.closeButtonSize,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(HRadius.pill),
        border: Border.all(color: h.border, width: 0.75),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          seg(tr('预览'), !showCode, () => onChanged(false)),
          seg(tr('代码'), showCode, () => onChanged(true)),
        ],
      ),
    );
  }
}

/// 全格式文件预览内容区。
class FilePreviewBody extends StatelessWidget {
  const FilePreviewBody({
    super.key,
    required this.data,
    required this.showCode,
    required this.fullscreen,
  });

  final FilePreviewData data;
  final bool showCode;
  final bool fullscreen;

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    if (data.error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(
          data.error!,
          style: TextStyle(fontSize: kBodySize, color: h.accent),
        ),
      );
    }

    final screenH = MediaQuery.sizeOf(context).height;

    if (data.kind == PreviewFileKind.image && data.imageBytes != null) {
      return SizedBox(
        height: fullscreen ? screenH - 130 : (screenH * 0.48).clamp(240.0, 420.0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(fullscreen ? 0 : 12),
          child: InteractiveViewer(
            minScale: 0.5,
            maxScale: 4.0,
            child: Center(
              child: Image.memory(
                data.imageBytes!,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Text(
                  tr('图片无法解码'),
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final text = data.text ?? '';
    if (data.kind == PreviewFileKind.html && !showCode) {
      return SizedBox(
        height: fullscreen ? screenH - 130 : (screenH * 0.48).clamp(260.0, 420.0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(fullscreen ? 0 : 12),
          child: HtmlPreviewView(html: text, dark: h.dark),
        ),
      );
    }

    if (data.kind == PreviewFileKind.markdown && !showCode) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: MarkdownLite(
          text: text.isEmpty ? '（空文件）' : text,
          fontSize: kBodySize,
          color: h.text,
        ),
      );
    }

    if (data.kind == PreviewFileKind.document) {
      return SelectableText(
        text.isEmpty ? '（空文档）' : text,
        style: TextStyle(
          fontSize: kBodySize,
          height: 1.6,
          color: h.text,
        ),
      );
    }

    // 代码 / 源码态 / 纯文本
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: SelectableText(
        text.isEmpty ? '（空文件）' : text,
        style: TextStyle(
          fontSize: kBodySize,
          height: 1.5,
          color: h.text,
          fontFamily: 'monospace',
        ),
      ),
    );
  }
}
