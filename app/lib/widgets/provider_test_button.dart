// **「测试连接」按钮**（2026-10-12 起在设置页；2026-12-02 抽成公共组件）。
//
// 使用与真实聊天链路一致的 Dio 传输层，支持三轨协议（OpenAI Chat / Anthropic /
// OpenAI Responses）与 URL 归一化，发一次无副作用的最小连通性探测请求：
//   · 200 + 正常响应  → ✅ 连接成功（顺带显示模型回的第一段字）
//   · 401 / 403       → ❌ API Key 不对或无权限
//   · 404             → ❌ 路径不对（检查 Base URL 与协议）
//   · 其它状态码      → ❌ HTTP xxx + 响应片段
//   · 握手/网络中断   → 自动重建连接重试一次，仍失败则给出可读原因
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../models/settings.dart';
import '../theme/app_theme.dart';
import 'h_ui/h_ui.dart';

/// 根据服务商协议与 Base URL 解析「测试连接」目标端点（三轨一致，可单测）。
String resolveProviderTestEndpoint(
  String rawBaseUrl,
  ProviderProtocol protocol,
) {
  final base = rawBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  if (base.isEmpty) return '';
  final uri = Uri.tryParse(base);
  final path = (uri?.path ?? '').replaceAll(RegExp(r'/+$'), '');
  final hasVersionSuffix = RegExp(r'/v\d+$').hasMatch(path);

  switch (protocol) {
    case ProviderProtocol.anthropic:
      if (path.endsWith('/messages')) return base;
      if (hasVersionSuffix) return '$base/messages';
      return '$base/v1/messages';
    case ProviderProtocol.openaiResponses:
      if (path.endsWith('/responses')) return base;
      if (hasVersionSuffix) return '$base/responses';
      return '$base/v1/responses';
    case ProviderProtocol.openaiChat:
      if (path.endsWith('/chat/completions')) return base;
      if (path.isNotEmpty) return '$base/chat/completions';
      return '$base/v1/chat/completions';
  }
}

class ProviderTestButton extends StatefulWidget {
  const ProviderTestButton({
    super.key,
    required this.h,
    required this.getBaseUrl,
    required this.getApiKey,
    required this.getModel,
    this.getProtocol,
    this.onSuccess,
    this.pairedButton,
  });

  final Hue h;
  final String Function() getBaseUrl;
  final String Function() getApiKey;
  final String Function() getModel;

  /// 当前编辑的服务商协议（未传时默认 [ProviderProtocol.openaiChat]）。
  final ProviderProtocol Function()? getProtocol;

  /// 真实连通成功时回调（引导页用它点亮「下一步」）。
  final VoidCallback? onSuccess;

  /// 可选并排按钮（如引导页第 3 步的「保存」按钮），与「测试连接」等宽同行。
  final Widget? pairedButton;

  /// 创建测试连接按钮的状态对象。
  @override
  State<ProviderTestButton> createState() => _ProviderTestButtonState();
}

class _ProviderTestButtonState extends State<ProviderTestButton> {
  bool _testing = false;
  String? _result;
  bool _ok = false;

  /// 创建带超时配置与全状态码透传的 Dio 实例。
  Dio _newDio() => Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          sendTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 25),
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );

  /// 判断异常是否属于可重试的瞬时 TLS 握手或连接重置错误。
  bool _isTransientHandshakeError(Object e) {
    final msg = e.toString().toLowerCase();
    return msg.contains('handshakeexception') ||
        msg.contains('connection terminated during handshake') ||
        msg.contains('connection reset by peer') ||
        msg.contains('connection closed before full header');
  }

  /// 发送 JSON POST 请求，遇到瞬时握手错误时自动延迟重试一次。
  Future<({int statusCode, String body})> _postJson({
    required String url,
    required Map<String, String> headers,
    required Map<String, Object?> payload,
  }) async {
    Object? lastErr;
    for (var attempt = 0; attempt < 2; attempt++) {
      final dio = _newDio();
      try {
        final resp = await dio.post<String>(
          url,
          data: jsonEncode(payload),
          options: Options(headers: headers),
        );
        return (
          statusCode: resp.statusCode ?? 0,
          body: resp.data ?? '',
        );
      } catch (e) {
        lastErr = e;
        if (attempt == 0 && _isTransientHandshakeError(e)) {
          await Future<void>.delayed(const Duration(milliseconds: 450));
          continue;
        }
        rethrow;
      } finally {
        dio.close(force: true);
      }
    }
    throw lastErr ?? Exception('unknown error');
  }

  /// 按目标服务商协议构建鉴权与内容类型请求头。
  Map<String, String> _headersFor(ProviderProtocol protocol, String apiKey) {
    if (protocol == ProviderProtocol.anthropic) {
      return <String, String>{
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'anthropic-version': '2023-06-01',
        if (apiKey.isNotEmpty) 'x-api-key': apiKey,
      };
    }
    return <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
    };
  }

  /// 按目标服务商协议构造最小连通性探测请求体。
  Map<String, Object?> _payloadFor(ProviderProtocol protocol, String model) {
    return switch (protocol) {
      ProviderProtocol.anthropic => <String, Object?>{
          'model': model,
          'max_tokens': 16,
          'messages': <Map<String, String>>[
            {'role': 'user', 'content': 'hi'},
          ],
        },
      ProviderProtocol.openaiResponses => <String, Object?>{
          'model': model,
          'input': 'hi',
          'max_output_tokens': 16,
        },
      ProviderProtocol.openaiChat => <String, Object?>{
          'model': model,
          'messages': <Map<String, String>>[
            {'role': 'user', 'content': 'hi'},
          ],
          'max_tokens': 16,
          'stream': false,
        },
    };
  }

  /// 从服务商响应 JSON 中提取模型返回的首段文本或思考内容。
  String _extractEcho(String body, ProviderProtocol protocol) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return '';
      if (protocol == ProviderProtocol.anthropic) {
        final content = decoded['content'];
        if (content is List) {
          for (final item in content) {
            if (item is Map && item['text'] is String) {
              final t = (item['text'] as String).trim();
              if (t.isNotEmpty) return t;
            }
          }
        }
        return '';
      }
      if (protocol == ProviderProtocol.openaiResponses) {
        final direct = decoded['output_text'];
        if (direct is String && direct.trim().isNotEmpty) return direct.trim();
        final output = decoded['output'];
        if (output is List) {
          for (final item in output) {
            if (item is! Map) continue;
            final parts = item['content'];
            if (parts is List) {
              for (final p in parts) {
                if (p is Map && p['text'] is String) {
                  final t = (p['text'] as String).trim();
                  if (t.isNotEmpty) return t;
                }
              }
            }
          }
        }
        return '';
      }
      final c = (decoded['choices'] as List?)?.firstOrNull;
      if (c is Map) {
        final msg = c['message'] as Map<String, dynamic>?;
        final delta = c['delta'] as Map<String, dynamic>?;
        final content =
            (msg?['content'] ?? delta?['content'] ?? '')?.toString() ?? '';
        if (content.trim().isNotEmpty) return content.trim();
        final reasoning =
            (msg?['reasoning_content'] ?? delta?['reasoning_content'])
                ?.toString();
        if (reasoning != null && reasoning.trim().isNotEmpty) {
          return reasoning.trim();
        }
      }
    } catch (_) {}
    return '';
  }

  /// 发起连通性测试并在 404 或 token 参数不兼容时自动降级重试后展示结果。
  Future<void> _test() async {
    // 输入抓快照 —— async gap 后界面可能变化
    final baseUrl = widget.getBaseUrl().trim();
    final apiKey = widget.getApiKey().trim();
    final model = widget.getModel().trim();
    final protocol = widget.getProtocol?.call() ?? ProviderProtocol.openaiChat;
    if (baseUrl.isEmpty || model.isEmpty) {
      setState(() {
        _ok = false;
        _result = '先填 Base URL 和模型名';
      });
      return;
    }
    setState(() {
      _testing = true;
      _result = null;
    });
    try {
      var url = resolveProviderTestEndpoint(baseUrl, protocol);
      final headers = _headersFor(protocol, apiKey);
      var payload = _payloadFor(protocol, model);

      var res = await _postJson(
        url: url,
        headers: headers,
        payload: payload,
      );

      // 兼容处理 1：部分 OpenAI 兼容端点不带 /v1 或需要补 /v1，404 时自动切一次再试
      if (res.statusCode == 404 && protocol == ProviderProtocol.openaiChat) {
        final trimmed = baseUrl.replaceAll(RegExp(r'/+$'), '');
        final altUrl = url == '$trimmed/v1/chat/completions'
            ? '$trimmed/chat/completions'
            : (!trimmed.endsWith('/v1') && !trimmed.endsWith('/chat/completions')
                ? '$trimmed/v1/chat/completions'
                : '');
        if (altUrl.isNotEmpty && altUrl != url) {
          url = altUrl;
          res = await _postJson(
            url: url,
            headers: headers,
            payload: payload,
          );
        }
      }

      // 兼容处理 2：部分推理模型（如 o1/o3/gpt-5）拒绝 max_tokens 参数，
      // 要求 max_completion_tokens 或不传 token 上限 —— 自动降级重试一次
      if (res.statusCode == 400 && protocol == ProviderProtocol.openaiChat) {
        final lower = res.body.toLowerCase();
        if (lower.contains('max_tokens') ||
            lower.contains('max_completion_tokens')) {
          payload = <String, Object?>{
            'model': model,
            'messages': <Map<String, String>>[
              {'role': 'user', 'content': 'hi'},
            ],
            'max_completion_tokens': 16,
            'stream': false,
          };
          res = await _postJson(
            url: url,
            headers: headers,
            payload: payload,
          );
          if (res.statusCode == 400 &&
              res.body.toLowerCase().contains('max_completion_tokens')) {
            payload = <String, Object?>{
              'model': model,
              'messages': <Map<String, String>>[
                {'role': 'user', 'content': 'hi'},
              ],
              'stream': false,
            };
            res = await _postJson(
              url: url,
              headers: headers,
              payload: payload,
            );
          }
        }
      }

      if (!mounted) return;
      if (res.statusCode == 200) {
        final echo = _extractEcho(res.body, protocol);
        setState(() {
          _ok = true;
          _result = echo.isEmpty
              ? tr('✅ 连接成功（HTTP 200）')
              : '✅ 连接成功，模型回：${echo.substring(0, echo.length.clamp(0, 60))}';
        });
        widget.onSuccess?.call();
      } else if (res.statusCode == 401 || res.statusCode == 403) {
        setState(() {
          _ok = false;
          _result = '❌ API Key 不对或无权限（${res.statusCode}）';
        });
      } else if (res.statusCode == 404) {
        setState(() {
          _ok = false;
          _result = '❌ 路径不对（404）—— 请检查 Base URL 与协议类型';
        });
      } else {
        final snippet =
            res.body.length > 100 ? res.body.substring(0, 100) : res.body;
        setState(() {
          _ok = false;
          _result = '❌ HTTP ${res.statusCode}：$snippet';
        });
      }
    } catch (e) {
      if (!mounted) return;
      final detail = e is DioException
          ? (e.error?.toString() ?? e.message ?? e.toString())
          : e.toString();
      final hint = _isTransientHandshakeError(detail)
          ? 'TLS 握手被中断（若开着 VPN/代理，建议切节点或给该域名直连后重试）'
          : detail.split('\n').first;
      setState(() {
        _ok = false;
        _result = '❌ 连不上：$hint';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  /// 构建测试连接按钮、可选并排按钮及探测结果提示区域。
  @override
  Widget build(BuildContext context) {
    final h = widget.h;
    final testBtn = HButton(
      label: _testing ? tr('测试中…') : tr('测试连接'),
      variant: HButtonVariant.secondary,
      busy: _testing,
      onPressed: _testing ? null : _test,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.pairedButton != null)
          HButtonRow(children: [testBtn, widget.pairedButton!])
        else
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(width: 140, child: testBtn),
          ),
        if (_result != null) ...[
          const SizedBox(height: HSpace.sm),
          Text(
            _result!,
            style: TextStyle(
              fontSize: kBodySize,
              height: 1.45,
              color: _ok ? HColors.successOn(h.dark) : HColors.errorOn(h.dark),
            ),
          ),
        ],
      ],
    );
  }
}
