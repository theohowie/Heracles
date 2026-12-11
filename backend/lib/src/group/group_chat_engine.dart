// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 纯 Dart 群聊回合编排引擎（GroupChatEngine）：
// · 支持 God 发话后自动连续多轮讨论/辩论/博弈（1..10 轮）
// · 支持 @成员 精准点名（仅被点名成员发言 1 轮）
// · 支持运行中 God 随时插话（追加进实时历史，下一位发言人立刻感知）
// · 支持随时取消（立即停止当前流与后续轮次）
// · 严格交替 user/assistant 消息折叠，保证各家模型不报 400
// · 单成员异常隔离，不中断其他成员继续发言

import 'dart:async';
import 'dart:math';

import '../contract/contract.dart';
import 'group_chat_models.dart';

/// 取消令牌（由上层/引擎共同检查，避免引入 Flutter/Dio 强耦合）。
class GroupCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = <void Function()>[];

  /// 是否已触发取消。
  bool get isCancelled => _cancelled;

  /// 标记为已取消并执行所有已注册的监听回调。
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final fn in List<void Function()>.from(_listeners)) {
      fn();
    }
    _listeners.clear();
  }

  /// 注册取消监听回调；若当前已取消则立即执行。
  void addListener(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }
}

/// 单个成员发言时的流式模型调用回调（生产由 App 层按 member.providerId + modelId 路由到对应服务商）。
typedef GroupModelStreamInvoker = Stream<String> Function({
  required GroupMember member,
  required String systemPrompt,
  required List<GroupTurnPromptMessage> messages,
  required GroupCancelToken cancelToken,
});

/// 群聊回合编排引擎。
class GroupChatEngine {
  GroupChatEngine({
    required this.invokeModel,
    Random? random,
    DateTime Function()? clock,
  })  : _random = random ?? Random(),
        _clock = clock ?? DateTime.now;

  final GroupModelStreamInvoker invokeModel;
  final Random _random;
  final DateTime Function() _clock;

  /// 解析文本中通过 `@角色名` 点名的成员列表（按首次出现顺序去重）。
  static List<GroupMember> extractMentionedMembers(
    String text,
    List<GroupMember> activeMembers,
  ) {
    if (text.trim().isEmpty || activeMembers.isEmpty) return const [];
    // 按名称长度倒序匹配，避免「小李」抢先匹配掉「小李2」
    final sorted = List<GroupMember>.from(activeMembers)
      ..sort((a, b) => b.name.length.compareTo(a.name.length));
    final found = <(int, GroupMember)>[];
    for (final m in sorted) {
      final name = m.name.trim();
      if (name.isEmpty) continue;
      final idx = text.indexOf('@$name');
      if (idx >= 0) {
        found.add((idx, m));
      }
    }
    found.sort((a, b) => a.$1.compareTo(b.$1));
    final seen = <String>{};
    return [
      for (final pair in found)
        if (seen.add(pair.$2.id)) pair.$2,
    ];
  }

  /// 为当前发言成员构造 `systemPrompt` 与严格交替的 `messages`（user/assistant）。
  static ({String systemPrompt, List<GroupTurnPromptMessage> messages})
      buildMemberPrompt({
    required GroupRoom room,
    required GroupMember speaker,
    required List<GroupMessage> history,
  }) {
    final activeNames = room.members
        .where((m) => m.enabled)
        .map((m) => '${m.name}（模型：${m.modelId}）')
        .join('、');

    final sys = StringBuffer()
      ..writeln('你正在参与一个名为「${room.title}」的多角色群聊，由 God（主持人/上帝）主持。')
      ..writeln('你的角色名：${speaker.name}。')
      ..writeln('群内成员：$activeNames。');
    if (room.godRules.trim().isNotEmpty) {
      sys
        ..writeln()
        ..writeln('【God 设定的群规则与场景】')
        ..writeln(room.godRules.trim());
    }
    if (speaker.persona.trim().isNotEmpty) {
      sys
        ..writeln()
        ..writeln('【你的角色人设与立场】')
        ..writeln(speaker.persona.trim());
    }
    sys
      ..writeln()
      ..writeln('【发言纪律】')
      ..writeln('1. 你只代表「${speaker.name}」发言，绝不要替 God 或其他成员发言。')
      ..writeln('2. 直接输出你的发言内容，不要在开头加「[${speaker.name}]:」或自己的名字前缀。')
      ..writeln('3. 认真回应 God 的规则、话题以及其他成员的最新观点，保持鲜明立场与逻辑。');

    // 过滤出对当前成员可见且非错误的历史，裁剪最近 N 条
    final visible = history
        .where((m) => !m.isError && m.content.trim().isNotEmpty && m.isVisibleTo(speaker.id))
        .toList();
    final sliced = visible.length > ContractGroup.maxContextMessages
        ? visible.sublist(visible.length - ContractGroup.maxContextMessages)
        : visible;

    // 合并相邻同角色消息，确保严格 user / assistant 交替且以 user 开头与结尾
    final msgs = <GroupTurnPromptMessage>[];
    void push(String role, String text) {
      if (msgs.isNotEmpty && msgs.last.role == role) {
        final prev = msgs.removeLast();
        msgs.add(
          GroupTurnPromptMessage(
            role: role,
            content: '${prev.content}\n\n$text',
          ),
        );
      } else {
        msgs.add(GroupTurnPromptMessage(role: role, content: text));
      }
    }

    for (final m in sliced) {
      if (m.senderKind == GroupSenderKind.member && m.senderId == speaker.id) {
        if (msgs.isEmpty) {
          push('user', '[系统]: 讨论开始。');
        }
        push('assistant', m.content.trim());
      } else {
        final tag = switch (m.senderKind) {
          GroupSenderKind.god => 'God',
          GroupSenderKind.system => '系统',
          GroupSenderKind.member => m.senderName,
        };
        push('user', '[$tag]: ${m.content.trim()}');
      }
    }

    if (msgs.isEmpty) {
      push('user', '[系统]: 请开始你的发言。');
    } else if (msgs.last.role == 'assistant') {
      push('user', '[系统]: 请继续你的下一轮发言。');
    }

    return (systemPrompt: sys.toString().trim(), messages: msgs);
  }

  /// 运行一次群聊讨论（自动多轮或 `@` 点名），持续通过 Stream 发出实时事件。
  ///
  /// [historyProvider] 每次成员发言前都会实时读取最新群历史，从而支持 God 运行中随时插话！
  /// [onMessageCommitted] 每当一名成员发言结束（成功/中断/失败）时回调落盘。
  Stream<GroupChatEvent> run({
    required GroupRoom room,
    required List<GroupMessage> Function() historyProvider,
    required Future<void> Function(GroupMessage msg) onMessageCommitted,
    required GroupCancelToken cancelToken,
    String triggerText = '',
    int? roundsOverride,
    int startRound = 1,
  }) async* {
    final activeMembers = room.members.where((m) => m.enabled).toList();
    if (activeMembers.isEmpty) {
      yield const GroupRunCompletedEvent(cancelled: false);
      return;
    }

    final mentioned = extractMentionedMembers(triggerText, activeMembers);
    final isTargeted = mentioned.isNotEmpty;
    final totalRounds = isTargeted
        ? 1
        : (roundsOverride ?? room.defaultRounds)
            .clamp(ContractGroup.minRounds, ContractGroup.maxRounds);

    var seq = 0;
    for (var r = 0; r < totalRounds; r++) {
      if (cancelToken.isCancelled) break;
      final roundNum = startRound + r;
      yield GroupRoundStartedEvent(round: roundNum, totalRounds: totalRounds);

      final speakers = isTargeted
          ? List<GroupMember>.from(mentioned)
          : List<GroupMember>.from(activeMembers);
      if (!isTargeted && room.speakOrder == GroupSpeakOrder.race) {
        // 抢着发言：本轮所有活跃成员并发请求，谁先吐字谁先上屏，谁先说完谁先落盘
        final roundController = StreamController<GroupChatEvent>();
        final snapshotHistory = historyProvider();

        Future<void> runOne(GroupMember speaker, int localSeq) async {
          if (cancelToken.isCancelled) return;
          final msgId = 'gmsg-${_clock().millisecondsSinceEpoch}-$localSeq';
          if (!roundController.isClosed) {
            roundController.add(
              GroupSpeakerStartedEvent(
                round: roundNum,
                member: speaker,
                messageId: msgId,
              ),
            );
          }

          final built = buildMemberPrompt(
            room: room,
            speaker: speaker,
            history: snapshotHistory,
          );
          final startedAt = _clock();
          final buf = StringBuffer();
          var isError = false;
          String? errMsg;

          try {
            await for (final delta in invokeModel(
              member: speaker,
              systemPrompt: built.systemPrompt,
              messages: built.messages,
              cancelToken: cancelToken,
            )) {
              if (cancelToken.isCancelled) break;
              if (delta.isEmpty) continue;
              if (buf.length < ContractGroup.maxReplyChars) {
                buf.write(delta);
                if (!roundController.isClosed) {
                  roundController.add(
                    GroupSpeakerDeltaEvent(
                      messageId: msgId,
                      memberId: speaker.id,
                      delta: delta,
                    ),
                  );
                }
              }
            }
          } catch (e) {
            if (!cancelToken.isCancelled) {
              isError = true;
              errMsg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
            }
          }

          final elapsedMs = _clock().difference(startedAt).inMilliseconds;
          final text = buf.toString().trim();
          final interrupted = cancelToken.isCancelled;
          if (interrupted && text.isEmpty) return;

          final committed = GroupMessage(
            id: msgId,
            ts: _clock().millisecondsSinceEpoch,
            round: roundNum,
            senderKind: GroupSenderKind.member,
            senderId: speaker.id,
            senderName: speaker.name,
            modelId: speaker.modelId,
            content: isError
                ? '发言失败：${errMsg ?? '请求异常'}'
                : (text.isEmpty ? '（无回复）' : text),
            latencyMs: elapsedMs,
            isError: isError,
            interrupted: interrupted,
          );
          await onMessageCommitted(committed);
          if (!roundController.isClosed) {
            roundController.add(GroupSpeakerFinishedEvent(message: committed));
          }
        }

        final futures = <Future<void>>[];
        for (final speaker in speakers) {
          seq++;
          futures.add(runOne(speaker, seq));
        }
        unawaited(
          Future.wait(futures).whenComplete(() {
            if (!roundController.isClosed) roundController.close();
          }),
        );
        yield* roundController.stream;
        continue;
      }

      if (!isTargeted && room.speakOrder == GroupSpeakOrder.random) {
        speakers.shuffle(_random);
      }

      for (final speaker in speakers) {
        if (cancelToken.isCancelled) break;
        seq++;
        final msgId = 'gmsg-${_clock().millisecondsSinceEpoch}-$seq';
        yield GroupSpeakerStartedEvent(
          round: roundNum,
          member: speaker,
          messageId: msgId,
        );

        final currentHistory = historyProvider();
        final built = buildMemberPrompt(
          room: room,
          speaker: speaker,
          history: currentHistory,
        );

        final startedAt = _clock();
        final buf = StringBuffer();
        var isError = false;
        String? errMsg;

        try {
          await for (final delta in invokeModel(
            member: speaker,
            systemPrompt: built.systemPrompt,
            messages: built.messages,
            cancelToken: cancelToken,
          )) {
            if (cancelToken.isCancelled) break;
            if (delta.isEmpty) continue;
            if (buf.length < ContractGroup.maxReplyChars) {
              buf.write(delta);
              yield GroupSpeakerDeltaEvent(
                messageId: msgId,
                memberId: speaker.id,
                delta: delta,
              );
            }
          }
        } catch (e) {
          if (!cancelToken.isCancelled) {
            isError = true;
            errMsg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
          }
        }

        final elapsedMs = _clock().difference(startedAt).inMilliseconds;
        final text = buf.toString().trim();
        final interrupted = cancelToken.isCancelled;

        // 若被取消且一个字都没吐出来，就不落垃圾空行
        if (interrupted && text.isEmpty) {
          break;
        }

        final committed = GroupMessage(
          id: msgId,
          ts: _clock().millisecondsSinceEpoch,
          round: roundNum,
          senderKind: GroupSenderKind.member,
          senderId: speaker.id,
          senderName: speaker.name,
          modelId: speaker.modelId,
          content: isError
              ? '发言失败：${errMsg ?? '请求异常'}'
              : (text.isEmpty ? '（无回复）' : text),
          latencyMs: elapsedMs,
          isError: isError,
          interrupted: interrupted,
        );
        await onMessageCommitted(committed);
        yield GroupSpeakerFinishedEvent(message: committed);
      }
    }

    yield GroupRunCompletedEvent(cancelled: cancelToken.isCancelled);
  }
}
