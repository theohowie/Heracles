// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 纯 Dart 群聊模式数据模型（零 Flutter 依赖）。

import '../contract/contract.dart';

/// 群聊成员发言顺序策略。
enum GroupSpeakOrder {
  /// 抢着发言：同轮所有成员并发思考与流式输出，谁快谁先上屏。
  race,

  /// 按成员列表顺序轮流发言。
  sequential,

  /// 每轮随机洗牌（适合辩论/博弈防止先手偏置）。
  random,
}

/// 群聊消息发送者类型。
enum GroupSenderKind {
  god,
  member,
  system,
}

/// 群聊成员（每个角色独立绑定用户已配置服务商里的某个真实模型）。
class GroupMember {
  const GroupMember({
    required this.id,
    required this.name,
    required this.providerId,
    required this.modelId,
    this.persona = '',
    this.enabled = true,
  });

  final String id;

  /// 角色昵称（如「小李」「小王」「小陈」）。
  final String name;

  /// 绑定的已配置服务商 ID（运行时由此解析真实 URL 与 Keystore 密钥）。
  final String providerId;

  /// 绑定的服务商真实模型名（直接展示在界面上）。
  final String modelId;

  /// 角色人设/立场/扮演规则。
  final String persona;

  /// 是否参与发言（false = 静音/旁观）。
  final bool enabled;

  /// 返回修改指定字段后的群聊成员副本。
  GroupMember copyWith({
    String? id,
    String? name,
    String? providerId,
    String? modelId,
    String? persona,
    bool? enabled,
  }) =>
      GroupMember(
        id: id ?? this.id,
        name: name ?? this.name,
        providerId: providerId ?? this.providerId,
        modelId: modelId ?? this.modelId,
        persona: persona ?? this.persona,
        enabled: enabled ?? this.enabled,
      );

  /// 序列化为持久化 JSON 对象。
  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'name': name,
        'providerId': providerId,
        'modelId': modelId,
        'persona': persona,
        'enabled': enabled,
      };

  /// 从持久化 JSON 对象反序列化群聊成员配置。
  static GroupMember fromJson(Map<String, dynamic> m) => GroupMember(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? '').toString(),
        providerId: (m['providerId'] ?? '').toString(),
        modelId: (m['modelId'] ?? '').toString(),
        persona: (m['persona'] ?? '').toString(),
        enabled: m['enabled'] != false,
      );
}

/// 一个完全隔离的群聊房间配置。
class GroupRoom {
  const GroupRoom({
    required this.id,
    required this.title,
    this.godRules = '',
    this.members = const <GroupMember>[],
    this.defaultRounds = ContractGroup.defaultRounds,
    this.speakOrder = GroupSpeakOrder.race,
    this.showMemberNames = true,
    this.createdAtMs = 0,
    this.updatedAtMs = 0,
  });

  final String id;
  final String title;

  /// God 设定的全局规则 / 场景剧本 / 裁判标准。
  final String godRules;

  final List<GroupMember> members;

  /// God 发话后默认自动连续跑几轮（1..10）。
  final int defaultRounds;

  final GroupSpeakOrder speakOrder;

  /// 是否在群聊气泡上方显示群成员昵称与模型名（像微信「显示群成员昵称」）。
  final bool showMemberNames;
  final int createdAtMs;
  final int updatedAtMs;

  /// 返回修改指定字段后的群聊房间副本，并自动将轮数限制在契约范围内。
  GroupRoom copyWith({
    String? id,
    String? title,
    String? godRules,
    List<GroupMember>? members,
    int? defaultRounds,
    GroupSpeakOrder? speakOrder,
    bool? showMemberNames,
    int? createdAtMs,
    int? updatedAtMs,
  }) =>
      GroupRoom(
        id: id ?? this.id,
        title: title ?? this.title,
        godRules: godRules ?? this.godRules,
        members: members ?? this.members,
        defaultRounds: (defaultRounds ?? this.defaultRounds)
            .clamp(ContractGroup.minRounds, ContractGroup.maxRounds),
        speakOrder: speakOrder ?? this.speakOrder,
        showMemberNames: showMemberNames ?? this.showMemberNames,
        createdAtMs: createdAtMs ?? this.createdAtMs,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      );

  /// 序列化为持久化 JSON 对象。
  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'title': title,
        'godRules': godRules,
        'members': members.map((e) => e.toJson()).toList(),
        'defaultRounds': defaultRounds,
        'speakOrder': speakOrder.name,
        'showMemberNames': showMemberNames,
        'createdAtMs': createdAtMs,
        'updatedAtMs': updatedAtMs,
      };

  /// 从持久化 JSON 对象反序列化群聊房间配置。
  static GroupRoom fromJson(Map<String, dynamic> m) {
    final rawMembers = m['members'];
    final members = <GroupMember>[];
    if (rawMembers is List) {
      for (final item in rawMembers) {
        if (item is Map) {
          members.add(GroupMember.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final orderStr = (m['speakOrder'] ?? '').toString();
    final order = GroupSpeakOrder.values.firstWhere(
      (o) => o.name == orderStr,
      orElse: () => GroupSpeakOrder.race,
    );
    final rounds = ((m['defaultRounds'] as num?)?.toInt() ??
            ContractGroup.defaultRounds)
        .clamp(ContractGroup.minRounds, ContractGroup.maxRounds);
    return GroupRoom(
      id: (m['id'] ?? '').toString(),
      title: (m['title'] ?? '群聊房间').toString(),
      godRules: (m['godRules'] ?? '').toString(),
      members: members,
      defaultRounds: rounds,
      speakOrder: order,
      showMemberNames: m['showMemberNames'] != false,
      createdAtMs: (m['createdAtMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: (m['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 一条严格 append-only 的群聊消息记录。
class GroupMessage {
  const GroupMessage({
    required this.id,
    required this.ts,
    required this.round,
    required this.senderKind,
    required this.senderId,
    required this.senderName,
    this.modelId = '',
    required this.content,
    this.latencyMs,
    this.isError = false,
    this.interrupted = false,
    this.visibleTo,
  });

  final String id;
  final int ts;
  final int round;
  final GroupSenderKind senderKind;
  final String senderId;
  final String senderName;

  /// 服务商真实模型名（成员发言时填入，God/system 为空）。
  final String modelId;

  final String content;
  final int? latencyMs;
  final bool isError;
  final bool interrupted;

  /// 可见成员 ID 列表（null = 全员公开；预留给后续私密手牌/博弈扩展）。
  final List<String>? visibleTo;

  /// 判断该消息对指定 [memberId] 是否可见（`visibleTo` 为空时对全员可见）。
  bool isVisibleTo(String memberId) {
    if (visibleTo == null || visibleTo!.isEmpty) return true;
    return visibleTo!.contains(memberId);
  }

  /// 序列化为持久化 JSON 对象。
  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'ts': ts,
        'round': round,
        'senderKind': senderKind.name,
        'senderId': senderId,
        'senderName': senderName,
        'modelId': modelId,
        'content': content,
        if (latencyMs != null) 'latencyMs': latencyMs,
        if (isError) 'isError': true,
        if (interrupted) 'interrupted': true,
        if (visibleTo != null) 'visibleTo': visibleTo,
      };

  /// 从持久化 JSON 对象反序列化群聊消息记录。
  static GroupMessage fromJson(Map<String, dynamic> m) {
    final kindStr = (m['senderKind'] ?? 'member').toString();
    final kind = GroupSenderKind.values.firstWhere(
      (k) => k.name == kindStr,
      orElse: () => GroupSenderKind.member,
    );
    final visRaw = m['visibleTo'];
    final vis = visRaw is List
        ? visRaw.map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
        : null;
    return GroupMessage(
      id: (m['id'] ?? '').toString(),
      ts: (m['ts'] as num?)?.toInt() ?? 0,
      round: (m['round'] as num?)?.toInt() ?? 0,
      senderKind: kind,
      senderId: (m['senderId'] ?? '').toString(),
      senderName: (m['senderName'] ?? '').toString(),
      modelId: (m['modelId'] ?? '').toString(),
      content: (m['content'] ?? '').toString(),
      latencyMs: (m['latencyMs'] as num?)?.toInt(),
      isError: m['isError'] == true,
      interrupted: m['interrupted'] == true,
      visibleTo: vis,
    );
  }
}

/// 组装给单个群聊成员模型调用的交替角色消息（user / assistant）。
class GroupTurnPromptMessage {
  const GroupTurnPromptMessage({
    required this.role,
    required this.content,
  });

  /// `'user'` 或 `'assistant'`（严格交替，兼容 OpenAI / Anthropic / Gemini / DeepSeek）。
  final String role;
  final String content;
}

/// 群聊引擎发出的实时流式事件。
sealed class GroupChatEvent {
  const GroupChatEvent();
}

class GroupRoundStartedEvent extends GroupChatEvent {
  const GroupRoundStartedEvent({required this.round, required this.totalRounds});
  final int round;
  final int totalRounds;
}

class GroupSpeakerStartedEvent extends GroupChatEvent {
  const GroupSpeakerStartedEvent({
    required this.round,
    required this.member,
    required this.messageId,
  });
  final int round;
  final GroupMember member;
  final String messageId;
}

class GroupSpeakerDeltaEvent extends GroupChatEvent {
  const GroupSpeakerDeltaEvent({
    required this.messageId,
    required this.memberId,
    required this.delta,
  });
  final String messageId;
  final String memberId;
  final String delta;
}

class GroupSpeakerFinishedEvent extends GroupChatEvent {
  const GroupSpeakerFinishedEvent({required this.message});
  final GroupMessage message;
}

class GroupSpeakerSkippedEvent extends GroupChatEvent {
  const GroupSpeakerSkippedEvent({
    required this.messageId,
    required this.memberId,
  });
  final String messageId;
  final String memberId;
}

class GroupRunCompletedEvent extends GroupChatEvent {
  const GroupRunCompletedEvent({required this.cancelled});
  final bool cancelled;
}
