// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **图像查看工具**（`view_image`）：
// 让 Agent 在做前端/UI 开发或视觉验收时，可以自行读取工作区里的截图或图片文件，
// 并由 `_ViewImageInjectionHook` 将真实图像（`ImagePart`）注入本轮多模态上下文。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_agent_core/dart_agent_core.dart';

import '../../capability/capabilities.dart';
import '../../tools/tool_factory.dart';
import '../multimodal.dart';

/// 单张图像查看上限（8 MB，避免超大原图挤爆上下文或内存）。
const int kViewImageMaxBytes = 8 * 1024 * 1024;

/// `view_image` 成功读取后暂存的待注入视觉载荷。
class PendingViewedImage {
  const PendingViewedImage({
    required this.path,
    required this.image,
    required this.bytesLength,
  });

  final String path;
  final ImageInput image;
  final int bytesLength;
}

/// 按真实文件头魔数识别图像 MIME（绝不盲信扩展名）。
String? detectImageMime(Uint8List bytes) {
  if (bytes.length < 4) return null;
  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return 'image/png';
  }
  // JPEG: FF D8 FF
  if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  // GIF: GIF87a / GIF89a
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38) {
    return 'image/gif';
  }
  // WebP: RIFF....WEBP
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }
  return null;
}

/// 构建 `view_image` 工具。
List<Tool> buildImageTools(
  ToolFactory f,
  Capabilities caps, {
  void Function(PendingViewedImage item)? onImageLoaded,
}) {
  final ws = caps.workspace;
  return [
    f.build(
      name: 'view_image',
      description: '读取工作区图片（PNG/JPEG/WebP/GIF）送入视觉理解，用于前端 UI 或图片验收。',
      parameters: {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': '图片路径，如 "preview.png"。',
          },
        },
        'required': ['path'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境不支持读取工作区文件',
      run: (args) async {
        final path = requireString(args, 'path').trim();
        if (path.isEmpty) {
          return const CapabilityFailure('path 不能为空');
        }
        final raw = await ws!.readBytes(path, maxBytes: kViewImageMaxBytes);
        if (raw is CapabilityFailure) return raw;
        final meta = raw is CapabilitySuccess ? raw.metadata : null;
        final rawBytes = meta?['bytes'];
        final Uint8List bytes;
        if (rawBytes is Uint8List) {
          bytes = rawBytes;
        } else if (rawBytes is List) {
          bytes = Uint8List.fromList([
            for (final b in rawBytes)
              if (b is int) b,
          ]);
        } else {
          return CapabilityFailure('读取图片字节失败（宿主未返回 bytes）：$path');
        }
        if (bytes.isEmpty) {
          return CapabilityFailure('图片文件为空：$path');
        }
        final mime = detectImageMime(bytes);
        if (mime == null) {
          return CapabilityFailure(
            '无法识别为有效图片（仅支持 PNG/JPEG/WebP/GIF）：$path',
          );
        }
        final b64 = base64Encode(bytes);
        onImageLoaded?.call(
          PendingViewedImage(
            path: path,
            image: ImageInput(base64Data: b64, mimeType: mime),
            bytesLength: bytes.length,
          ),
        );
        final kb = (bytes.length / 1024).toStringAsFixed(1);
        return CapabilitySuccess(
          '已加载图像：$path（$mime，$kb KB），图像画面已注入本轮视觉上下文，请直接观察画面细节。',
          metadata: <String, dynamic>{
            'path': path,
            'mime': mime,
            'bytes': bytes.length,
          },
        );
      },
    ),
    f.build(
      name: 'render_html_to_image',
      description: '离屏渲染 HTML 为 PNG/JPG（![说明](path)）。',
      parameters: {
        'type': 'object',
        'properties': {
          'html_path': {
            'type': 'string',
            'description': 'HTML 路径。',
          },
          'output_path': {
            'type': 'string',
            'description': '输出路径。',
          },
          'width': {
            'type': 'integer',
            'description': '宽度像素（320–2160，默认 1080）。',
            'default': 1080,
            'minimum': 320,
            'maximum': 2160,
          },
          'full_page': {
            'type': 'boolean',
            'description': '是否整页高度（默认 true）。',
            'default': true,
          },
        },
        'required': ['html_path'],
      },
      isAvailable: () => ws != null,
      unavailableReason: '当前环境不支持将 HTML 渲染为图片',
      run: (args) async {
        final htmlPath = requireString(args, 'html_path').trim();
        if (htmlPath.isEmpty) {
          return const CapabilityFailure('html_path 不能为空');
        }
        final lowerHtml = htmlPath.toLowerCase();
        if (!lowerHtml.endsWith('.html') && !lowerHtml.endsWith('.htm')) {
          return CapabilityFailure('仅支持 .html / .htm 文件：$htmlPath');
        }
        var outPath = (optionalString(args, 'output_path') ?? '').trim();
        if (outPath.isEmpty) {
          final dot = htmlPath.lastIndexOf('.');
          outPath = '${dot > 0 ? htmlPath.substring(0, dot) : htmlPath}.png';
        }
        final lowerOut = outPath.toLowerCase();
        if (!lowerOut.endsWith('.png') &&
            !lowerOut.endsWith('.jpg') &&
            !lowerOut.endsWith('.jpeg')) {
          return CapabilityFailure('output_path 必须以 .png、.jpg 或 .jpeg 结尾：$outPath');
        }
        final width = (optionalInt(args, 'width') ?? 1080).clamp(320, 2160);
        final fullPage = optionalBool(args, 'full_page') ?? true;
        final rendered = await ws!.renderHtmlToImage(
          htmlPath: htmlPath,
          outputPath: outPath,
          width: width,
          fullPage: fullPage,
        );
        if (rendered is CapabilityFailure) return rendered;
        // 渲染成功后立刻自动读取成图字节并注入视觉上下文，确保模型立即查看验收
        final imgRaw = await ws.readBytes(outPath, maxBytes: kViewImageMaxBytes);
        final imgMeta = imgRaw is CapabilitySuccess ? imgRaw.metadata : null;
        final rawBytes = imgMeta?['bytes'];
        Uint8List? imgBytes;
        if (rawBytes is Uint8List) {
          imgBytes = rawBytes;
        } else if (rawBytes is List) {
          imgBytes = Uint8List.fromList([
            for (final b in rawBytes)
              if (b is int) b,
          ]);
        }
        if (imgBytes != null && imgBytes.isNotEmpty) {
          final mime = detectImageMime(imgBytes);
          if (mime != null) {
            onImageLoaded?.call(
              PendingViewedImage(
                path: outPath,
                image: ImageInput(
                  base64Data: base64Encode(imgBytes),
                  mimeType: mime,
                ),
                bytesLength: imgBytes.length,
              ),
            );
          }
        }
        return rendered;
      },
    ),
    f.build(
      name: 'generate_image',
      description: '写实/复杂插画或改图；常规图用 render_html_to_image。',
      parameters: {
        'type': 'object',
        'properties': {
          'prompt': {'type': 'string', 'description': '描述。'},
          'output_path': {'type': 'string', 'description': '路径。'},
          'size': {'type': 'string', 'description': '尺寸。'},
          'quality': {'type': 'string', 'description': '质量。'},
          'reference_image_path': {'type': 'string', 'description': '原图。'},
        },
        'required': ['prompt', 'output_path'],
      },
      isAvailable: () => ws != null && caps.imageGen != null,
      unavailableReason: '未配置生图模型；请用 render_html_to_image 或配置生图接口',
      run: (args) async {
        final prompt = requireString(args, 'prompt').trim();
        final outPath = requireString(args, 'output_path').trim();
        if (prompt.isEmpty) {
          return const CapabilityFailure('prompt 不能为空');
        }
        if (outPath.isEmpty) {
          return const CapabilityFailure('output_path 不能为空');
        }
        Uint8List? refBytes;
        String? refMime;
        final refPath = (optionalString(args, 'reference_image_path') ?? '').trim();
        if (refPath.isNotEmpty) {
          final rawRef = await ws!.readBytes(refPath, maxBytes: kViewImageMaxBytes);
          if (rawRef is CapabilityFailure) return rawRef;
          final refMeta = rawRef is CapabilitySuccess ? rawRef.metadata : null;
          final rawList = refMeta?['bytes'];
          if (rawList is Uint8List) {
            refBytes = rawList;
          } else if (rawList is List) {
            refBytes = Uint8List.fromList([
              for (final b in rawList)
                if (b is int) b,
            ]);
          }
          if (refBytes == null || refBytes.isEmpty) {
            return CapabilityFailure('参考图为空或读取失败：$refPath');
          }
          refMime = detectImageMime(refBytes);
          if (refMime == null) {
            return CapabilityFailure('参考图不是有效图片格式：$refPath');
          }
        }
        final res = await caps.imageGen!.generateImage(
          prompt: prompt,
          size: optionalString(args, 'size'),
          quality: optionalString(args, 'quality'),
          referenceImageBytes: refBytes,
          referenceMimeType: refMime,
        );
        if (res is CapabilityFailure) return res;
        final meta = res is CapabilitySuccess ? res.metadata : null;
        final rawBytes = meta?['bytes'];
        if (rawBytes is! Uint8List || rawBytes.isEmpty) {
          return const CapabilityFailure('生图结果为空（未返回有效字节）');
        }
        final mime = detectImageMime(rawBytes);
        if (mime == null) {
          return const CapabilityFailure('生图结果不是有效的 PNG/JPEG/WebP/GIF 图片');
        }
        final saved = await ws!.writeBytes(outPath, rawBytes);
        if (saved is CapabilityFailure) return saved;
        onImageLoaded?.call(
          PendingViewedImage(
            path: outPath,
            image: ImageInput(
              base64Data: base64Encode(rawBytes),
              mimeType: mime,
            ),
            bytesLength: rawBytes.length,
          ),
        );
        final kb = (rawBytes.length / 1024).toStringAsFixed(1);
        final revised = meta?['revised_prompt']?.toString();
        return CapabilitySuccess(
          '已生成并保存图像：$outPath（$mime，$kb KB）。'
          '${revised != null && revised.isNotEmpty ? ' 修订提示词：$revised' : ''}'
          ' 正文请用 ![$outPath]($outPath) 展示。',
          metadata: <String, dynamic>{
            'path': outPath,
            'mime': mime,
            'bytes': rawBytes.length,
          },
        );
      },
    ),
    f.build(
      name: 'generate_video',
      description: '生 MP4 视频。',
      parameters: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'prompt': {'type': 'string'},
          'output_path': {'type': 'string'},
          'duration': {'type': 'integer'},
          'aspect_ratio': {'type': 'string'},
        },
        'required': ['prompt', 'output_path'],
      },
      isAvailable: () => ws != null && caps.videoGen != null,
      unavailableReason: '未配置视频生成模型',
      run: (args) async {
        final prompt = requireString(args, 'prompt').trim();
        final outPath = requireString(args, 'output_path').trim();
        if (prompt.isEmpty || outPath.isEmpty) {
          return const CapabilityFailure('prompt 和 output_path 不能为空');
        }
        final res = await caps.videoGen!.generateVideo(
          prompt: prompt,
          durationSeconds: optionalInt(args, 'duration'),
          aspectRatio: optionalString(args, 'aspect_ratio'),
        );
        if (res is CapabilityFailure) return res;
        final meta = res is CapabilitySuccess ? res.metadata : null;
        final rawBytes = meta?['bytes'];
        if (rawBytes is! Uint8List || rawBytes.isEmpty) {
          return const CapabilityFailure('视频生成结果为空');
        }
        final saved = await ws!.writeBytes(outPath, rawBytes);
        if (saved is CapabilityFailure) return saved;
        return CapabilitySuccess('已生成并保存视频：$outPath（${rawBytes.length} bytes）');
      },
    ),
  ];
}
