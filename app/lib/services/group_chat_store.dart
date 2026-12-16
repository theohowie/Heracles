// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 群聊模式多房间隔离存储 + 多服务商实时流式路由服务：
// · 支持创建/切换/重命名/删除多个群聊房间，每个房间的配置与消息历史完全隔离；
// · 角色模型均来自用户已配置的服务商列表（真实模型名）；
// · API Key 仅从 SettingsController（Android Keystore）读取并仅进入请求头，绝不落盘到群聊文件或日志。

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/settings.dart';

/// 已配置服务商中的一个可选真实模型项。
class ConfiguredModelOption {
  const ConfiguredModelOption({required this.provider, required this.modelId});

  final ModelProviderConfig provider;
  final String modelId;

  /// 拼接服务商名与模型 ID 作为展示标签。
  String get displayLabel => '${provider.name} · $modelId';
}

/// 多群聊房间隔离存储。
class GroupChatStore {
  GroupChatStore._();

  static const String _kRoomIndexKey = 'heracles.group.rooms.index.v1';

  /// 生成指定房间配置在存储中的键名。
  static String _roomKey(String roomId) => 'heracles.group.room.$roomId.v1';

  /// 生成指定房间消息列表在存储中的键名。
  static String _msgKey(String roomId) => 'heracles.group.msgs.$roomId.v1';

  /// 列出用户所有已配置（有 API Key）的服务商及其真实模型名。
  static List<ConfiguredModelOption> listConfiguredModels(
    AppSettings settings,
  ) {
    final out = <ConfiguredModelOption>[];
    for (final p in settings.providers) {
      if (!p.isConfigured) continue;
      final seen = <String>{};
      final ids = <String>[
        if (p.model.trim().isNotEmpty) p.model.trim(),
        for (final m in p.modelCatalog)
          if (m.trim().isNotEmpty) m.trim(),
      ];
      for (final id in ids) {
        if (seen.add(id)) {
          out.add(ConfiguredModelOption(provider: p, modelId: id));
        }
      }
    }
    return out;
  }

  /// 读取全部群聊房间元数据（按最近更新时间倒序）。
  static Future<List<GroupRoom>> listRooms() async {
    final prefs = await SharedPreferences.getInstance();
    final ids = prefs.getStringList(_kRoomIndexKey) ?? const <String>[];
    final rooms = <GroupRoom>[];
    for (final id in ids) {
      final raw = prefs.getString(_roomKey(id));
      if (raw == null || raw.isEmpty) continue;
      try {
        final map = jsonDecode(raw);
        if (map is Map) {
          rooms.add(GroupRoom.fromJson(Map<String, dynamic>.from(map)));
        }
      } catch (_) {}
    }
    rooms.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return rooms;
  }

  /// 保存单个房间配置（新建或更新），互不影响其他房间。
  static Future<void> saveRoom(GroupRoom room) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = (prefs.getStringList(_kRoomIndexKey) ?? const <String>[])
        .toSet();
    ids.add(room.id);
    await prefs.setStringList(_kRoomIndexKey, ids.toList());
    await prefs.setString(_roomKey(room.id), jsonEncode(room.toJson()));
  }

  /// 删除指定群聊房间及其独立消息历史。
  static Future<void> deleteRoom(String roomId) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = (prefs.getStringList(_kRoomIndexKey) ?? const <String>[])
        .where((id) => id != roomId)
        .toList();
    await prefs.setStringList(_kRoomIndexKey, ids);
    await prefs.remove(_roomKey(roomId));
    await prefs.remove(_msgKey(roomId));
  }

  /// 读取指定房间的全部消息历史（按落盘顺序）。
  static Future<List<GroupMessage>> loadMessages(String roomId) async {
    final prefs = await SharedPreferences.getInstance();
    final lines = prefs.getStringList(_msgKey(roomId)) ?? const <String>[];
    final out = <GroupMessage>[];
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      try {
        final map = jsonDecode(line);
        if (map is Map) {
          out.add(GroupMessage.fromJson(Map<String, dynamic>.from(map)));
        }
      } catch (_) {}
    }
    return out;
  }

  /// 严格 append-only 追加一条消息到指定房间。
  static Future<void> appendMessage(String roomId, GroupMessage msg) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = List<String>.from(
      prefs.getStringList(_msgKey(roomId)) ?? const [],
    );
    existing.add(jsonEncode(msg.toJson()));
    await prefs.setStringList(_msgKey(roomId), existing);
  }

  /// 清空指定房间的聊天记录（保留房间配置与成员）。
  static Future<void> clearMessages(String roomId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_msgKey(roomId));
  }
}

/// 按成员绑定的 `providerId + modelId` 直连云端模型流式输出（支持三轨协议）。
Stream<String> invokeGroupMemberModel({
  required AppSettings settings,
  required GroupMember member,
  required String systemPrompt,
  required List<GroupTurnPromptMessage> messages,
  required GroupCancelToken cancelToken,
  Dio? dioOverride,
  MeetingRequest? meeting,
}) async* {
  final provider = settings.providers
      .where((p) => p.id == member.providerId && p.isConfigured)
      .firstOrNull;
  if (provider == null) {
    throw Exception('服务商未配置或缺少 API Key（${member.modelId}）');
  }

  final dioCancel = CancelToken();
  cancelToken.addListener(() {
    if (!dioCancel.isCancelled) dioCancel.cancel('group_cancelled');
  });

  final dio =
      dioOverride ??
      Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 120),
          responseType: ResponseType.stream,
        ),
      );

  final base = provider.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final String url;
  final Map<String, String> headers;
  final Map<String, Object?> payload;

  if (provider.protocol == ProviderProtocol.anthropic) {
    url = base.endsWith('/v1') ? '$base/messages' : '$base/v1/messages';
    headers = <String, String>{
      'x-api-key': provider.apiKey,
      'anthropic-version': '2023-06-01',
      'content-type': 'application/json',
    };
    payload = <String, Object?>{
      'model': member.modelId,
      'max_tokens': 2048,
      'stream': true,
      'system': systemPrompt,
      'messages': [
        for (final m in messages) {'role': m.role, 'content': m.content},
      ],
    };
  } else if (provider.protocol == ProviderProtocol.openaiResponses) {
    url = base.endsWith('/v1') ? '$base/responses' : '$base/v1/responses';
    headers = <String, String>{
      'Authorization': 'Bearer ${provider.apiKey}',
      'Content-Type': 'application/json',
    };
    payload = <String, Object?>{
      'model': member.modelId,
      'stream': true,
      'instructions': systemPrompt,
      'input': [
        for (final m in messages) {'role': m.role, 'content': m.content},
      ],
    };
  } else {
    url = base.endsWith('/v1')
        ? '$base/chat/completions'
        : '$base/v1/chat/completions';
    headers = <String, String>{
      'Authorization': 'Bearer ${provider.apiKey}',
      'Content-Type': 'application/json',
    };
    payload = <String, Object?>{
      'model': member.modelId,
      'stream': true,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        for (final m in messages) {'role': m.role, 'content': m.content},
      ],
    };
  }

  if (meeting != null) {
    if (provider.protocol == ProviderProtocol.openaiResponses) {
      payload['max_output_tokens'] = meeting.limit;
      if (meeting.jsonMode) {
        payload['text'] = {
          'format': {'type': 'json_object'},
        };
      }
    } else {
      payload['max_tokens'] = meeting.limit;
      if (provider.protocol != ProviderProtocol.anthropic) {
        if (meeting.jsonMode) {
          payload['response_format'] = {'type': 'json_object'};
        }
        if (meeting.includeUsage) {
          payload['stream_options'] = {'include_usage': true};
        }
      }
    }
  }
  final Response<ResponseBody> resp;
  try {
    resp = await dio.post<ResponseBody>(
      url,
      data: payload,
      options: Options(headers: headers, responseType: ResponseType.stream),
      cancelToken: dioCancel,
    );
  } on DioException catch (e) {
    if (e.type == DioExceptionType.cancel || cancelToken.isCancelled) return;
    final code = e.response?.statusCode;
    throw Exception(code != null ? 'HTTP $code' : '网络连接失败');
  }

  final stream = resp.data?.stream;
  if (stream == null) return;

  // Providers may close immediately after the usage event without a newline.
  final lines = stream
      .cast<List<int>>()
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  await for (final rawLine in lines) {
    if (cancelToken.isCancelled) return;
    final line = rawLine.trim();
    if (!line.startsWith('data:')) continue;
    final data = line.substring(5).trim();
    if (data.isEmpty || data == '[DONE]') continue;
    final dynamic obj;
    try {
      obj = jsonDecode(data);
    } on FormatException {
      continue;
    }
    if (obj is! Map) continue;
    if (meeting != null) {
      final envelope = obj['response'] ?? obj['message'];
      final usage =
          obj['usage'] ?? (envelope is Map ? envelope['usage'] : null);
      if (usage is Map) {
        final total = usage['total_tokens'];
        final input = usage['input_tokens'] ?? usage['prompt_tokens'];
        final output = usage['output_tokens'] ?? usage['completion_tokens'];
        int count(dynamic n) => n is int && n > 0 ? n : 0;
        final details =
            usage['input_tokens_details'] ?? usage['prompt_tokens_details'];
        if (input is int && input >= 0) {
          final anthropic = provider.protocol == ProviderProtocol.anthropic;
          meeting.cachedTokens = anthropic
              ? count(usage['cache_read_input_tokens'])
              : details is Map
              ? count(details['cached_tokens'])
              : 0;
          meeting.inputTokens =
              input +
              (anthropic
                  ? meeting.cachedTokens +
                        count(usage['cache_creation_input_tokens'])
                  : 0);
        }
        if (output is int && output >= 0 && obj['type'] != 'message_start') {
          meeting.outputTokens = output;
        }
        if (total is int && total > 0) {
          meeting.usage = total;
        } else if (meeting.inputTokens != null &&
            meeting.outputTokens != null &&
            meeting.inputTokens! + meeting.outputTokens! > 0) {
          meeting.usage = meeting.inputTokens! + meeting.outputTokens!;
        }
      }
    }
    final delta = _extractStreamDelta(obj, provider.protocol);
    if (delta != null && delta.isNotEmpty) yield delta;
  }
}

/// 按服务商协议从 SSE JSON 对象中提取增量文本片段。
String? _extractStreamDelta(Map obj, ProviderProtocol protocol) {
  if (protocol == ProviderProtocol.anthropic) {
    if (obj['type'] == 'content_block_delta') {
      final d = obj['delta'];
      if (d is Map && d['type'] == 'text_delta') {
        return d['text']?.toString();
      }
    }
    return null;
  }
  if (protocol == ProviderProtocol.openaiResponses) {
    if (obj['type'] == 'response.output_text.delta') {
      return obj['delta']?.toString();
    }
    return null;
  }
  // OpenAI Chat Completions
  final choices = obj['choices'];
  if (choices is List && choices.isNotEmpty) {
    final first = choices.first;
    if (first is Map) {
      final d = first['delta'];
      if (d is Map && d['content'] != null) {
        return d['content'].toString();
      }
    }
  }
  return null;
}
