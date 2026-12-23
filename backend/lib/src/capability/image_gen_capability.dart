// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **生图能力抽象与 OpenAI 兼容默认实现**（纯 Dart，零 Flutter 依赖）。
//
// 设计原则：
// 1. **默认直出优先**：网页插图/海报/图标/图表等设计类图默认走 `render_html_to_image`；
//    只有需要写实照片/复杂艺术画面时，才由 `generate_image` 调用本能力。
// 2. **安全硬闸**：API Key 只进 `Authorization` 请求头，绝不进入异常或日志；
//    `url` 方式下载成图前执行基础 SSRF 私网拦截。
// 3. **宽容解析**：兼容 `b64_json` 与 `url` 两种响应格式；不硬传容易导致中转站 400 的可选参数。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'capabilities.dart';

/// 单张生成图像的安全字节上限（16 MB）。
const int kImageGenMaxBytes = 16 * 1024 * 1024;

/// 生图请求默认超时（60 秒，明显长于普通对话请求）。
const Duration kImageGenTimeout = Duration(seconds: 60);

/// 宿主注入的生图能力接口。
abstract class ImageGenCapability {
  /// 根据提示词生成一张图片（传入 [referenceImageBytes] 时自动走图生图/局部修改）。
  ///
  /// 返回 [CapabilitySuccess]（`metadata['bytes']` 为 `Uint8List`）或带人话原因的 [CapabilityFailure]。
  Future<CapabilityResult> generateImage({
    required String prompt,
    String? size,
    String? quality,
    Uint8List? referenceImageBytes,
    String? referenceMimeType,
  });
}

/// 宿主注入的异步视频生成能力接口。
abstract class VideoGenCapability {
  /// 提交视频生成任务并在完成时返回 MP4 字节（`metadata['bytes']` 为 `Uint8List`）。
  Future<CapabilityResult> generateVideo({
    required String prompt,
    int? durationSeconds,
    String? aspectRatio,
  });
}

/// 规范化 OpenAI 兼容图生图接口地址（`/v1/images/edits`）。
String normalizeImageEditEndpoint(String baseUrl) {
  final gen = normalizeImageGenEndpoint(baseUrl);
  if (gen.isEmpty) return '';
  return gen.replaceFirst(
    RegExp(r'/images/generations$', caseSensitive: false),
    '/images/edits',
  );
}

/// 规范化 OpenAI 兼容视频生成接口地址（`/v1/videos/generations`）。
String normalizeVideoGenEndpoint(String baseUrl) {
  var u = baseUrl.trim();
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  if (u.isEmpty) return '';
  final lower = u.toLowerCase();
  if (lower.endsWith('/videos/generations') || lower.endsWith('/videos')) {
    return u;
  }
  if (lower.endsWith('/v1')) return '$u/videos/generations';
  return '$u/v1/videos/generations';
}

/// 规范化 OpenAI 兼容生图接口地址。
///
/// 支持三种常见填写方式：
/// - `https://api.example.com` → `https://api.example.com/v1/images/generations`
/// - `https://api.example.com/v1` → `https://api.example.com/v1/images/generations`
/// - `https://api.example.com/v1/images/generations` → 原样返回
String normalizeImageGenEndpoint(String baseUrl) {
  var u = baseUrl.trim();
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  if (u.isEmpty) return '';
  final lower = u.toLowerCase();
  if (lower.endsWith('/images/generations')) return u;
  if (lower.endsWith('/v1')) return '$u/images/generations';
  return '$u/v1/images/generations';
}

/// 基础 SSRF 检查：禁止从回环、内网或链路本地地址下载远端生成图 URL。
bool isBlockedImageDownloadHost(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') return true;
  final host = uri.host.trim().toLowerCase();
  if (host.isEmpty) return true;
  if (host == 'localhost' || host == '::1' || host.endsWith('.local')) {
    return true;
  }
  final parts = host.split('.');
  if (parts.length == 4) {
    final nums = parts.map(int.tryParse).toList();
    if (nums.every((n) => n != null && n >= 0 && n <= 255)) {
      final a = nums[0]!;
      final b = nums[1]!;
      if (a == 127 || a == 0 || a == 10) return true;
      if (a == 169 && b == 254) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
      if (a == 192 && b == 168) return true;
    }
  }
  return false;
}

/// 脱敏异常字符串，确保绝不泄漏 API Key / Bearer Token。
String redactImageGenError(String raw, String apiKey) {
  var s = raw;
  if (apiKey.isNotEmpty) {
    s = s.replaceAll(apiKey, '***');
  }
  s = s.replaceAll(
    RegExp(r'(sk-[A-Za-z0-9_-]{8,}|Bearer\s+[A-Za-z0-9._-]{8,})'),
    '***',
  );
  return s;
}

/// OpenAI 兼容 `/images/generations` 实现（通吃 OpenAI、硅基流动、火山方舟及绝大多数中转站）。
class OpenAiImageGenCapability implements ImageGenCapability {
  OpenAiImageGenCapability({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    Dio? dio,
    this.timeout = kImageGenTimeout,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 20),
                receiveTimeout: timeout,
                sendTimeout: const Duration(seconds: 20),
              ),
            );

  final String baseUrl;
  final String apiKey;
  final String model;
  final Duration timeout;
  final Dio _dio;

  @override
  Future<CapabilityResult> generateImage({
    required String prompt,
    String? size,
    String? quality,
    Uint8List? referenceImageBytes,
    String? referenceMimeType,
  }) async {
    final isEdit = referenceImageBytes != null && referenceImageBytes.isNotEmpty;
    final endpoint = isEdit
        ? normalizeImageEditEndpoint(baseUrl)
        : normalizeImageGenEndpoint(baseUrl);
    if (endpoint.isEmpty) {
      return const CapabilityFailure('生图接口 Base URL 未配置');
    }
    if (apiKey.trim().isEmpty) {
      return const CapabilityFailure('生图模型 API Key 未配置');
    }
    if (model.trim().isEmpty) {
      return const CapabilityFailure('生图模型名未配置');
    }

    try {
      final dynamic requestData;
      final Map<String, String> headers = <String, String>{
        'Authorization': 'Bearer ${apiKey.trim()}',
      };
      if (isEdit) {
        final mime = (referenceMimeType ?? 'image/png').trim();
        final ext = mime.contains('jpeg')
            ? 'jpg'
            : mime.contains('webp')
                ? 'webp'
                : 'png';
        requestData = FormData.fromMap(<String, dynamic>{
          'model': model.trim(),
          'prompt': prompt.trim(),
          'n': '1',
          if (size != null && size.trim().isNotEmpty) 'size': size.trim(),
          if (quality != null && quality.trim().isNotEmpty)
            'quality': quality.trim(),
          'image': MultipartFile.fromBytes(
            referenceImageBytes,
            filename: 'reference.$ext',
          ),
        });
      } else {
        headers['Content-Type'] = 'application/json';
        requestData = <String, dynamic>{
          'model': model.trim(),
          'prompt': prompt.trim(),
          'n': 1,
          if (size != null && size.trim().isNotEmpty) 'size': size.trim(),
          if (quality != null && quality.trim().isNotEmpty)
            'quality': quality.trim(),
        };
      }

      final resp = await _dio.post<dynamic>(
        endpoint,
        data: requestData,
        options: Options(
          headers: headers,
          receiveTimeout: timeout,
        ),
      );
      final data = resp.data;
      if (data is! Map) {
        return const CapabilityFailure('生图接口返回格式异常（非 JSON 对象）');
      }
      final items = data['data'];
      if (items is! List || items.isEmpty || items.first is! Map) {
        return const CapabilityFailure('生图接口未返回图片数据');
      }
      final first = items.first as Map;
      final revisedPrompt = first['revised_prompt']?.toString();

      // 优先使用 b64_json，避免二次下载和外链过期。
      final b64 = first['b64_json'];
      if (b64 is String && b64.trim().isNotEmpty) {
        final cleaned = b64.contains(',') ? b64.split(',').last : b64;
        final bytes = Uint8List.fromList(base64Decode(cleaned.trim()));
        if (bytes.isEmpty) {
          return const CapabilityFailure('生图接口返回的 base64 图像为空');
        }
        if (bytes.length > kImageGenMaxBytes) {
          return CapabilityFailure(
            '生成图像超过安全大小上限（${bytes.length} bytes）',
          );
        }
        return CapabilitySuccess(
          '已生成图像',
          metadata: <String, dynamic>{
            'bytes': bytes,
            if (revisedPrompt != null && revisedPrompt.isNotEmpty)
              'revised_prompt': revisedPrompt,
          },
        );
      }

      // 兼容仅返回 url 的服务端（过 SSRF 闸后下载字节）。
      final urlStr = first['url'];
      if (urlStr is String && urlStr.trim().isNotEmpty) {
        final uri = Uri.tryParse(urlStr.trim());
        if (uri == null || isBlockedImageDownloadHost(uri)) {
          return const CapabilityFailure('生图接口返回的下载链接不合法或被安全策略拦截');
        }
        final imgResp = await _dio.get<List<int>>(
          uri.toString(),
          options: Options(
            responseType: ResponseType.bytes,
            receiveTimeout: timeout,
          ),
        );
        final raw = imgResp.data;
        if (raw == null || raw.isEmpty) {
          return const CapabilityFailure('下载生成的图片失败（响应为空）');
        }
        if (raw.length > kImageGenMaxBytes) {
          return CapabilityFailure(
            '下载图像超过安全大小上限（${raw.length} bytes）',
          );
        }
        return CapabilitySuccess(
          '已生成图像',
          metadata: <String, dynamic>{
            'bytes': Uint8List.fromList(raw),
            if (revisedPrompt != null && revisedPrompt.isNotEmpty)
              'revised_prompt': revisedPrompt,
          },
        );
      }

      return const CapabilityFailure('生图接口既未返回 b64_json 也未返回 url');
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      final msg = redactImageGenError(e.message ?? e.type.name, apiKey.trim());
      if (code != null) {
        return CapabilityFailure('生图请求失败（HTTP $code）：$msg');
      }
      return CapabilityFailure('生图请求失败：$msg');
    } catch (e) {
      final msg = redactImageGenError('$e', apiKey.trim());
      return CapabilityFailure('生图失败：$msg');
    }
  }
}

/// OpenAI 兼容异步视频生成实现（POST 提交 → 轮询状态 → SSRF 闸下载 MP4）。
class OpenAiVideoGenCapability implements VideoGenCapability {
  OpenAiVideoGenCapability({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    Dio? dio,
    this.pollInterval = const Duration(seconds: 3),
    this.maxPolls = 40,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 20),
                receiveTimeout: const Duration(seconds: 60),
              ),
            );

  final String baseUrl;
  final String apiKey;
  final String model;
  final Duration pollInterval;
  final int maxPolls;
  final Dio _dio;

  @override
  Future<CapabilityResult> generateVideo({
    required String prompt,
    int? durationSeconds,
    String? aspectRatio,
  }) async {
    final endpoint = normalizeVideoGenEndpoint(baseUrl);
    if (endpoint.isEmpty) {
      return const CapabilityFailure('视频生成 Base URL 未配置');
    }
    if (apiKey.trim().isEmpty) {
      return const CapabilityFailure('视频生成 API Key 未配置');
    }
    if (model.trim().isEmpty) {
      return const CapabilityFailure('视频生成模型名未配置');
    }
    final headers = <String, String>{
      'Authorization': 'Bearer ${apiKey.trim()}',
      'Content-Type': 'application/json',
    };
    try {
      final submit = await _dio.post<dynamic>(
        endpoint,
        data: <String, dynamic>{
          'model': model.trim(),
          'prompt': prompt.trim(),
          if (durationSeconds != null) 'duration': durationSeconds,
          if (aspectRatio != null && aspectRatio.trim().isNotEmpty)
            'aspect_ratio': aspectRatio.trim(),
        },
        options: Options(headers: headers),
      );
      final body = submit.data;
      if (body is! Map) {
        return const CapabilityFailure('视频提交响应异常（非 JSON 对象）');
      }
      var videoUrl = body['url']?.toString() ?? body['video_url']?.toString();
      final taskId = body['id']?.toString() ?? body['task_id']?.toString();
      if ((videoUrl == null || videoUrl.isEmpty) && taskId != null && taskId.isNotEmpty) {
        final pollUrl = '$endpoint/$taskId';
        for (var i = 0; i < maxPolls; i++) {
          await Future<void>.delayed(pollInterval);
          final poll = await _dio.get<dynamic>(pollUrl, options: Options(headers: headers));
          final pData = poll.data;
          if (pData is Map) {
            final status = (pData['status']?.toString() ?? '').toLowerCase();
            if (status == 'failed' || status == 'error') {
              return CapabilityFailure('视频生成失败：${pData['error'] ?? status}');
            }
            final candidate = pData['url']?.toString() ??
                pData['video_url']?.toString() ??
                (pData['output'] is Map ? (pData['output'] as Map)['video_url']?.toString() : null);
            if (candidate != null && candidate.isNotEmpty) {
              videoUrl = candidate;
              break;
            }
          }
        }
      }
      if (videoUrl == null || videoUrl.isEmpty) {
        return const CapabilityFailure('视频生成超时或未返回下载地址');
      }
      final uri = Uri.tryParse(videoUrl.trim());
      if (uri == null || isBlockedImageDownloadHost(uri)) {
        return const CapabilityFailure('视频下载链接不合法或被安全策略拦截');
      }
      final dl = await _dio.get<List<int>>(
        uri.toString(),
        options: Options(responseType: ResponseType.bytes),
      );
      final raw = dl.data;
      if (raw == null || raw.isEmpty) {
        return const CapabilityFailure('下载生成的视频失败（响应为空）');
      }
      return CapabilitySuccess(
        '已生成视频',
        metadata: <String, dynamic>{'bytes': Uint8List.fromList(raw)},
      );
    } on DioException catch (e) {
      return CapabilityFailure(
        '视频生成失败（HTTP ${e.response?.statusCode ?? '-'}）：'
        '${redactImageGenError(e.message ?? e.type.name, apiKey.trim())}',
      );
    } catch (e) {
      return CapabilityFailure('视频生成失败：${redactImageGenError('$e', apiKey.trim())}');
    }
  }
}
