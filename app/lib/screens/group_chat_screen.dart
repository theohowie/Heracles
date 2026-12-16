// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **群聊模式（Group Chat Arena）**：
// · 微信群聊视觉（圆角方头像 + 可开关昵称 + 尖角气泡 + 抢着发言并发流式）；
// · 输入框对齐主页双层悬浮托盘风格（下方托盘为「最大轮次设置」）；
// · 右上角仅保留「···」按钮，点击进入微信风格「群聊信息」页（成员网格、改群名、
//   加角色、设规则、设发言风格、显示群成员昵称 HSwitch、切换/新建/清空/删除）；
// · 严格两级字号（kTitleSize = 21 / kBodySize = 15），全量使用 HSwitch 与 HButton。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:heracles_backend/heracles_backend.dart';

import '../i18n/l10n.dart';
import '../models/settings.dart';
import '../services/group_chat_store.dart';
import '../services/settings_controller.dart';
import '../services/voice_input.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../widgets/bw_model_sheet.dart';
import '../widgets/h_ui/h_ui.dart';
import '../widgets/settings_kit.dart';
import '../widgets/tool_call_card.dart' show MarkdownLite;

const List<Color> _kGroupAvatarPalette = <Color>[
  Color(0xFF334155),
  Color(0xFF4F46E5),
  Color(0xFF0F766E),
  Color(0xFFB45309),
  Color(0xFF9F1239),
  Color(0xFF1D4ED8),
  Color(0xFF6D28D9),
  Color(0xFF047857),
];

/// 根据成员标识和昵称生成圆角方形头像组件。
Widget _buildMemberAvatar(String seed, String name, {double size = 40}) {
  var hash = 0;
  for (final code in seed.codeUnits) {
    hash = (hash * 31 + code) & 0x7FFFFFFF;
  }
  final bg = _kGroupAvatarPalette[hash % _kGroupAvatarPalette.length];
  final trimmed = name.trim();
  final initial =
      trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase();
  return Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      initial,
      style: const TextStyle(
        fontSize: kBodySize,
        fontWeight: FontWeight.w700,
        color: Colors.white,
      ),
    ),
  );
}

/// 将发言顺序枚举转换为界面展示标签。
String _speakOrderLabel(GroupSpeakOrder order) => switch (order) {
      GroupSpeakOrder.race => tr('抢着发言'),
      GroupSpeakOrder.sequential => tr('顺序发言'),
      GroupSpeakOrder.random => tr('随机发言'),
    };

class GroupChatScreen extends StatefulWidget {
  const GroupChatScreen({
    super.key,
    required this.settingsController,
    this.modelInvokerForTest,
  });

  final SettingsController settingsController;
  final GroupModelStreamInvoker? modelInvokerForTest;

  /// 创建群聊主界面状态对象。
  @override
  State<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen> {
  final TextEditingController _inputCtrl = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();

  List<GroupRoom> _rooms = <GroupRoom>[];
  GroupRoom? _activeRoom;
  List<GroupMessage> _messages = <GroupMessage>[];
  bool _loading = true;
  bool _hasInputText = false;

  // 运行态（支持抢着发言时的多成员并发流式气泡）
  bool _running = false;
  GroupCancelToken? _cancelToken;
  int _streamingRound = 0;
  final Map<String, _StreamingSlot> _streamingSlots = <String, _StreamingSlot>{};

  /// 初始化输入框监听并加载初始群聊房间与消息。
  @override
  void initState() {
    super.initState();
    _inputCtrl.addListener(_onInputChanged);
    unawaited(_loadInitial());
  }

  /// 取消运行中任务并释放输入与滚动控制器。
  @override
  void dispose() {
    _cancelToken?.cancel();
    _inputCtrl.removeListener(_onInputChanged);
    _inputCtrl.dispose();
    _inputFocus.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// 同步输入框是否包含非空文本的状态。
  void _onInputChanged() {
    final has = _inputCtrl.text.trim().isNotEmpty;
    if (has != _hasInputText && mounted) {
      setState(() => _hasInputText = has);
    }
  }

  /// 加载群聊房间列表及首个房间的历史消息。
  Future<void> _loadInitial() async {
    final rooms = await GroupChatStore.listRooms();
    final active = rooms.firstOrNull;
    final msgs = active != null
        ? await GroupChatStore.loadMessages(active.id)
        : <GroupMessage>[];
    if (!mounted) return;
    setState(() {
      _rooms = rooms;
      _activeRoom = active;
      _messages = msgs;
      _loading = false;
    });
    _scrollToBottom();
  }

  /// 切换当前激活的群聊房间并加载其消息记录。
  Future<void> _selectRoom(GroupRoom room) async {
    _cancelToken?.cancel();
    final msgs = await GroupChatStore.loadMessages(room.id);
    if (!mounted) return;
    setState(() {
      _activeRoom = room;
      _messages = msgs;
      _running = false;
      _streamingSlots.clear();
    });
    _scrollToBottom();
  }

  /// 新建群聊房间并按需跳转到群聊信息配置页。
  Future<void> _createRoom({bool openInfoAfter = true}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final room = GroupRoom(
      id: 'room-$now',
      title: '${tr('群聊')} ${_rooms.length + 1}',
      defaultRounds: ContractGroup.defaultRounds,
      createdAtMs: now,
      updatedAtMs: now,
    );
    await GroupChatStore.saveRoom(room);
    final rooms = await GroupChatStore.listRooms();
    if (!mounted) return;
    setState(() {
      _rooms = rooms;
      _activeRoom = room;
      _messages = <GroupMessage>[];
    });
    if (openInfoAfter && mounted) {
      await _openGroupInfoPage();
    }
  }

  /// 删除指定群聊房间并切换到剩余的首个房间。
  Future<void> _deleteRoom(GroupRoom room) async {
    if (_activeRoom?.id == room.id) {
      _cancelToken?.cancel();
    }
    await GroupChatStore.deleteRoom(room.id);
    final rooms = await GroupChatStore.listRooms();
    final next = rooms.firstOrNull;
    final msgs = next != null
        ? await GroupChatStore.loadMessages(next.id)
        : <GroupMessage>[];
    if (!mounted) return;
    setState(() {
      _rooms = rooms;
      _activeRoom = next;
      _messages = msgs;
      _running = false;
      _streamingSlots.clear();
    });
  }

  /// 持久化更新当前群聊房间配置并刷新房间列表。
  Future<void> _persistActiveRoom(GroupRoom updated) async {
    final stamped = updated.copyWith(
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await GroupChatStore.saveRoom(stamped);
    final rooms = await GroupChatStore.listRooms();
    if (!mounted) return;
    setState(() {
      _rooms = rooms;
      _activeRoom = stamped;
    });
  }

  /// 在帧绘制完成后将消息列表平滑滚动到底部。
  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      _scrollCtrl.animateTo(
        _scrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  /// 计算新一轮发言的起始轮次编号。
  int _nextStartRound() {
    var maxR = 0;
    for (final m in _messages) {
      if (m.round > maxR) maxR = m.round;
    }
    return maxR + 1;
  }

  /// 发送 God 消息并在空闲时启动多成员群聊轮次。
  Future<void> _sendGodMessage() async {
    final room = _activeRoom;
    final text = _inputCtrl.text.trim();
    if (room == null || text.isEmpty) return;

    final activeMembers = room.members.where((m) => m.enabled).toList();
    if (activeMembers.isEmpty) {
      showHToast(context, tr('请先添加群成员'), kind: HToastKind.error);
      await _openGroupInfoPage();
      return;
    }

    _inputCtrl.clear();
    final now = DateTime.now().millisecondsSinceEpoch;
    final godMsg = GroupMessage(
      id: 'god-$now',
      ts: now,
      round: _running ? _streamingRound : _nextStartRound(),
      senderKind: GroupSenderKind.god,
      senderId: 'god',
      senderName: 'God',
      content: text,
    );

    await GroupChatStore.appendMessage(room.id, godMsg);
    final updatedRoom = room.copyWith(updatedAtMs: now);
    await GroupChatStore.saveRoom(updatedRoom);
    if (!mounted) return;
    setState(() {
      _activeRoom = updatedRoom;
      _messages = [..._messages, godMsg];
    });
    _scrollToBottom();

    // 若已在运行中，God 的插话已立刻进入 _messages，下一位发言人会自动感知
    if (_running) return;

    await _runGroupRounds(
      room: updatedRoom,
      triggerText: text,
      startRound: godMsg.round,
    );
  }

  /// 驱动群聊引擎按轮次调度成员模型并处理流式事件。
  Future<void> _runGroupRounds({
    required GroupRoom room,
    required String triggerText,
    required int startRound,
  }) async {
    final cancelToken = GroupCancelToken();
    setState(() {
      _running = true;
      _cancelToken = cancelToken;
      _streamingRound = startRound;
    });

    final invoker = widget.modelInvokerForTest ??
        ({
          required GroupMember member,
          required String systemPrompt,
          required List<GroupTurnPromptMessage> messages,
          required GroupCancelToken cancelToken,
        }) =>
            invokeGroupMemberModel(
              settings: widget.settingsController.value,
              member: member,
              systemPrompt: systemPrompt,
              messages: messages,
              cancelToken: cancelToken,
            );

    final engine = GroupChatEngine(invokeModel: invoker);
    try {
      await for (final ev in engine.run(
        room: room,
        triggerText: triggerText,
        startRound: startRound,
        historyProvider: () => List<GroupMessage>.from(_messages),
        onMessageCommitted: (msg) async {
          await GroupChatStore.appendMessage(room.id, msg);
          if (!mounted) return;
          setState(() {
            _messages = [..._messages, msg];
            _streamingSlots.remove(msg.id);
          });
          _scrollToBottom();
        },
        cancelToken: cancelToken,
      )) {
        if (!mounted) break;
        if (ev is GroupRoundStartedEvent) {
          setState(() => _streamingRound = ev.round);
        } else if (ev is GroupSpeakerStartedEvent) {
          setState(() {
            _streamingRound = ev.round;
            _streamingSlots[ev.messageId] = _StreamingSlot(
              messageId: ev.messageId,
              member: ev.member,
              round: ev.round,
            );
          });
          _scrollToBottom();
        } else if (ev is GroupSpeakerDeltaEvent) {
          setState(() {
            _streamingSlots[ev.messageId]?.buffer.write(ev.delta);
          });
          _scrollToBottom();
        } else if (ev is GroupSpeakerSkippedEvent) {
          setState(() {
            _streamingSlots.remove(ev.messageId);
          });
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _cancelToken = null;
          _streamingSlots.clear();
        });
      }
    }
  }

  /// 让指定成员对当前群聊讨论发一条简洁的总结气泡。
  Future<void> _onSummarizeTap() async {
    final room = _activeRoom;
    if (room == null || _running) return;
    final activeMembers = room.members.where((m) => m.enabled).toList();
    if (activeMembers.isEmpty) {
      showHToast(context, tr('请先添加群成员'), kind: HToastKind.error);
      return;
    }
    if (_messages.isEmpty) {
      showHToast(context, tr('暂无可总结的讨论'));
      return;
    }

    GroupMember? chosen;
    if (activeMembers.length == 1) {
      chosen = activeMembers.first;
    } else {
      final pickedId = await showHRadioListSheet<String>(
        context,
        title: tr('选择总结成员'),
        current: activeMembers.first.id,
        options: [for (final m in activeMembers) m.id],
        labelOf: (id) {
          final m = activeMembers.firstWhere((e) => e.id == id);
          return '${m.name} · ${m.modelId}';
        },
      );
      if (pickedId == null || !mounted) return;
      chosen = activeMembers.firstWhere((m) => m.id == pickedId);
    }

    final cancelToken = GroupCancelToken();
    final roundNum = _nextStartRound();
    setState(() {
      _running = true;
      _cancelToken = cancelToken;
      _streamingRound = roundNum;
    });

    final invoker = widget.modelInvokerForTest ??
        ({
          required GroupMember member,
          required String systemPrompt,
          required List<GroupTurnPromptMessage> messages,
          required GroupCancelToken cancelToken,
        }) =>
            invokeGroupMemberModel(
              settings: widget.settingsController.value,
              member: member,
              systemPrompt: systemPrompt,
              messages: messages,
              cancelToken: cancelToken,
            );

    final engine = GroupChatEngine(invokeModel: invoker);
    try {
      await for (final ev in engine.summarize(
        room: room,
        summarizer: chosen,
        round: roundNum,
        historyProvider: () => List<GroupMessage>.from(_messages),
        onMessageCommitted: (msg) async {
          await GroupChatStore.appendMessage(room.id, msg);
          if (!mounted) return;
          setState(() {
            _messages = [..._messages, msg];
            _streamingSlots.remove(msg.id);
          });
          _scrollToBottom();
        },
        cancelToken: cancelToken,
      )) {
        if (!mounted) break;
        if (ev is GroupSpeakerStartedEvent) {
          setState(() {
            _streamingSlots[ev.messageId] = _StreamingSlot(
              messageId: ev.messageId,
              member: ev.member,
              round: ev.round,
            );
          });
          _scrollToBottom();
        } else if (ev is GroupSpeakerDeltaEvent) {
          setState(() {
            _streamingSlots[ev.messageId]?.buffer.write(ev.delta);
          });
          _scrollToBottom();
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _cancelToken = null;
          _streamingSlots.clear();
        });
      }
    }
  }

  /// 取消当前正在进行的群聊并发生成任务。
  void _stopRunning() {
    _cancelToken?.cancel();
  }

  /// 弹出群聊房间切换、删除与新建底部抽屉。
  Future<void> _openRoomsSheet() async {
    final h = Hue.of(context);
    await showHSheet<void>(
      context,
      title: tr('群聊房间'),
      maxHeightFactor: 0.75,
      builder: (sheetCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final r in _rooms)
            Padding(
              padding: const EdgeInsets.only(bottom: HSpace.sm),
              child: Material(
                color: r.id == _activeRoom?.id ? h.surfaceAlt : h.surface,
                borderRadius: BorderRadius.circular(HRadius.md),
                child: InkWell(
                  borderRadius: BorderRadius.circular(HRadius.md),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(_selectRoom(r));
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: HSpace.md,
                      vertical: HSpace.sm + 4,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(HRadius.md),
                      border: Border.all(
                        color: r.id == _activeRoom?.id ? h.text : h.border,
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${r.title}（${r.members.length}）',
                            style: TextStyle(
                              fontSize: kBodySize,
                              fontWeight: r.id == _activeRoom?.id
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: h.text,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          key: ValueKey<String>('group-delete-${r.id}'),
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                            color: h.textDim,
                          ),
                          onPressed: () {
                            Navigator.of(sheetCtx).pop();
                            unawaited(_deleteRoom(r));
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(height: HSpace.sm),
          HButton(
            key: const Key('group-create-room-btn'),
            label: tr('新建群聊房间'),
            variant: HButtonVariant.primary,
            icon: Icons.add_rounded,
            onPressed: () {
              Navigator.of(sheetCtx).pop();
              unawaited(_createRoom());
            },
          ),
        ],
      ),
    );
  }

  /// 弹出最大发言轮次选择底部抽屉。
  Future<void> _openRoundsPickerSheet() async {
    final room = _activeRoom;
    if (room == null) return;
    final h = Hue.of(context);
    final picked = await showHSheet<int>(
      context,
      title: tr('最大轮次'),
      maxHeightFactor: 0.65,
      builder: (sheetCtx) => Wrap(
        spacing: HSpace.sm,
        runSpacing: HSpace.sm,
        children: [
          for (var i = ContractGroup.minRounds;
              i <= ContractGroup.maxRounds;
              i++)
            HPressable(
              child: GestureDetector(
                onTap: () => Navigator.of(sheetCtx).pop(i),
                child: Container(
                  width: 68,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == room.defaultRounds ? h.text : h.surfaceAlt,
                    borderRadius: BorderRadius.circular(HRadius.md),
                    border: Border.all(
                      color: i == room.defaultRounds ? h.text : h.border,
                    ),
                  ),
                  child: Text(
                    '$i ${tr('轮')}',
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: i == room.defaultRounds ? h.bg : h.text,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (picked != null && picked != room.defaultRounds) {
      await _persistActiveRoom(room.copyWith(defaultRounds: picked));
    }
  }

  /// 跳转至群聊信息与成员配置页面并处理返回操作。
  Future<void> _openGroupInfoPage() async {
    final room = _activeRoom;
    if (room == null) return;
    final settings = widget.settingsController.value;
    final models = GroupChatStore.listConfiguredModels(settings);
    final result = await Navigator.of(context).push<_GroupInfoResult>(
      MaterialPageRoute<_GroupInfoResult>(
        builder: (_) => _GroupChatInfoPage(
          room: room,
          providers: settings.providers,
          configuredModels: models,
          onRoomChanged: (next) => unawaited(_persistActiveRoom(next)),
          onClearHistory: () async {
            await GroupChatStore.clearMessages(room.id);
            if (mounted) setState(() => _messages = <GroupMessage>[]);
          },
        ),
      ),
    );
    if (!mounted || result == null) return;
    if (result == _GroupInfoResult.switchRooms) {
      await _openRoomsSheet();
    } else if (result == _GroupInfoResult.deleteRoom) {
      await _deleteRoom(room);
    }
  }

  /// 向输入框末尾插入指定成员的 @提及并聚焦输入。
  void _insertMentionByName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final cur = _inputCtrl.text;
    final prefix = cur.isEmpty || cur.endsWith(' ') ? '' : ' ';
    final next = '$cur$prefix@$trimmed ';
    _inputCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _inputFocus.requestFocus();
  }

  /// 处理麦克风按钮点击，触发或停止语音输入。
  Future<void> _onMicTap() async {
    final voice = VoiceInputController.shared();
    if (voice.phase == VoiceInputPhase.idle) {
      _inputFocus.unfocus();
      FocusScope.of(context).unfocus();
    }
    await voice.onMicTap(
      target: _inputCtrl,
      toast: (m) {
        if (!mounted) return;
        showHToast(context, m);
      },
    );
  }

  /// 弹出快捷操作抽屉以进入群聊信息或切换房间。
  Future<void> _onPlusTap() async {
    await showHSheet<void>(
      context,
      title: tr('快捷操作'),
      maxHeightFactor: 0.45,
      builder: (sheetCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HButton(
            label: tr('群聊信息与角色'),
            variant: HButtonVariant.secondary,
            icon: Icons.groups_2_outlined,
            onPressed: () {
              Navigator.of(sheetCtx).pop();
              unawaited(_openGroupInfoPage());
            },
          ),
          const SizedBox(height: HSpace.sm),
          HButton(
            label: tr('切换 / 新建群聊'),
            variant: HButtonVariant.secondary,
            icon: Icons.add_rounded,
            onPressed: () {
              Navigator.of(sheetCtx).pop();
              unawaited(_openRoomsSheet());
            },
          ),
        ],
      ),
    );
  }

  /// 构建群聊主界面，包含顶栏、消息列表与底部输入托盘。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final room = _activeRoom;
    final activeMembers =
        room?.members.where((m) => m.enabled).toList() ?? const <GroupMember>[];

    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        backgroundColor: h.bg,
        elevation: 0,
        leading: IconButton(
          icon: Icon(AppIcons.back, size: 21, color: h.text),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: GestureDetector(
          key: const Key('group-room-switcher'),
          behavior: HitTestBehavior.opaque,
          onTap: () => unawaited(_openRoomsSheet()),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  room != null
                      ? '${room.title}（${room.members.length}）'
                      : tr('群聊模式'),
                  style: TextStyle(
                    fontSize: kTitleSize,
                    fontWeight: FontWeight.w700,
                    color: h.text,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.keyboard_arrow_down_rounded,
                  size: 22, color: h.textDim),
            ],
          ),
        ),
        actions: [
          if (room != null)
            IconButton(
              key: const Key('group-more-btn'),
              icon: Icon(Icons.more_horiz_rounded, size: 24, color: h.text),
              onPressed: () => unawaited(_openGroupInfoPage()),
            ),
        ],
      ),
      body: _loading
          ? const HSkeletonChat()
          : room == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(HSpace.xl),
                    child: HButton(
                      key: const Key('group-empty-create-btn'),
                      label: tr('新建群聊房间'),
                      variant: HButtonVariant.primary,
                      icon: Icons.add_rounded,
                      onPressed: () => unawaited(_createRoom()),
                    ),
                  ),
                )
              : Column(
                  children: [
                    Expanded(
                      child: _messages.isEmpty && _streamingSlots.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(HSpace.xl),
                                child: activeMembers.isEmpty
                                    ? HButton(
                                        key: const Key('group-add-member-empty'),
                                        label: tr('添加群成员'),
                                        variant: HButtonVariant.primary,
                                        icon: Icons.person_add_alt_1_rounded,
                                        onPressed: () =>
                                            unawaited(_openGroupInfoPage()),
                                      )
                                    : Wrap(
                                        spacing: HSpace.md,
                                        runSpacing: HSpace.md,
                                        alignment: WrapAlignment.center,
                                        children: [
                                          for (final m in activeMembers)
                                            Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                _buildMemberAvatar(
                                                  m.id,
                                                  m.name,
                                                  size: 46,
                                                ),
                                                const SizedBox(height: 6),
                                                Text(
                                                  m.name,
                                                  style: TextStyle(
                                                    fontSize: kBodySize,
                                                    fontWeight: FontWeight.w600,
                                                    color: h.text,
                                                  ),
                                                ),
                                              ],
                                            ),
                                        ],
                                      ),
                              ),
                            )
                          : ListView.builder(
                              controller: _scrollCtrl,
                              padding: const EdgeInsets.fromLTRB(
                                HSpace.md,
                                HSpace.sm,
                                HSpace.md,
                                HSpace.md,
                              ),
                              itemCount:
                                  _messages.length + _streamingSlots.length,
                              itemBuilder: (context, idx) {
                                if (idx >= _messages.length) {
                                  final slot = _streamingSlots.values
                                      .elementAt(idx - _messages.length);
                                  return _buildMemberBubble(
                                    h,
                                    memberId: slot.member.id,
                                    name: slot.member.name,
                                    modelId: slot.member.modelId,
                                    content: slot.buffer.isEmpty
                                        ? '…'
                                        : slot.buffer.toString(),
                                    showName: room.showMemberNames,
                                    streaming: true,
                                  );
                                }
                                final msg = _messages[idx];
                                final prevRound =
                                    idx > 0 ? _messages[idx - 1].round : 0;
                                final showRoundDivider = msg.round > 0 &&
                                    msg.round != prevRound &&
                                    msg.senderKind == GroupSenderKind.member;

                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (showRoundDivider)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: HSpace.sm,
                                        ),
                                        child: Center(
                                          child: Text(
                                            '— ${tr('第')} ${msg.round} ${tr('轮')} —',
                                            style: TextStyle(
                                              fontSize: kBodySize,
                                              color: h.textFaint,
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (msg.senderKind == GroupSenderKind.god)
                                      _buildGodBubble(
                                        h,
                                        msg,
                                        showName: room.showMemberNames,
                                      )
                                    else
                                      _buildMemberBubble(
                                        h,
                                        memberId: msg.senderId,
                                        name: msg.senderName,
                                        modelId: msg.modelId,
                                        content: msg.content,
                                        showName: room.showMemberNames,
                                        isError: msg.isError,
                                        interrupted: msg.interrupted,
                                      ),
                                  ],
                                );
                              },
                            ),
                    ),
                    _buildHomeStyleInputBar(h, room, activeMembers),
                  ],
                ),
    );
  }

  /// 构建 God 用户专属的方形头像组件。
  Widget _godAvatar(Hue h, {double size = 40}) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: h.text,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        'G',
        style: TextStyle(
          fontSize: kBodySize,
          fontWeight: FontWeight.w700,
          color: h.bg,
        ),
      ),
    );
  }

  /// 构建右侧对齐的 God 消息气泡。
  Widget _buildGodBubble(Hue h, GroupMessage msg, {required bool showName}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: HSpace.md, left: 44),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (showName)
                  Padding(
                    padding: const EdgeInsets.only(right: 4, bottom: 4),
                    child: Text(
                      'God',
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight: FontWeight.w600,
                        color: h.textDim,
                      ),
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: HSpace.md,
                    vertical: HSpace.sm + 2,
                  ),
                  decoration: BoxDecoration(
                    color: h.text,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(14),
                      topRight: Radius.circular(4),
                      bottomLeft: Radius.circular(14),
                      bottomRight: Radius.circular(14),
                    ),
                  ),
                  child: Text(
                    msg.content,
                    style: TextStyle(
                      fontSize: kBodySize,
                      color: h.bg,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _godAvatar(h),
        ],
      ),
    );
  }

  /// 构建左侧对齐的群成员消息气泡及流式/错误状态。
  Widget _buildMemberBubble(
    Hue h, {
    required String memberId,
    required String name,
    required String modelId,
    required String content,
    required bool showName,
    bool streaming = false,
    bool isError = false,
    bool interrupted = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: HSpace.md, right: 32),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            key: ValueKey<String>('group-avatar-$memberId'),
            onLongPress: () {
              HapticFeedback.selectionClick();
              _insertMentionByName(name);
            },
            child: _buildMemberAvatar(memberId, name),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showName)
                  Padding(
                    padding: const EdgeInsets.only(left: 2, bottom: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            modelId.isNotEmpty ? '$name · $modelId' : name,
                            style: TextStyle(
                              fontSize: kBodySize,
                              fontWeight: FontWeight.w600,
                              color: h.textDim,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (streaming) ...[
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: h.textDim,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: HSpace.md,
                    vertical: HSpace.sm + 2,
                  ),
                  decoration: BoxDecoration(
                    color: h.surface,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(4),
                      topRight: Radius.circular(14),
                      bottomLeft: Radius.circular(14),
                      bottomRight: Radius.circular(14),
                    ),
                    border: Border.all(color: isError ? h.accent : h.border),
                  ),
                  child: MarkdownLite(
                    text: interrupted ? '$content\n\n（${tr('已停止')}）' : content,
                    fontSize: kBodySize,
                    color: isError ? h.accent : h.text,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 主页同款双层悬浮输入卡（下方托盘为「最大轮次设置」）。
  Widget _buildHomeStyleInputBar(
    Hue h,
    GroupRoom room,
    List<GroupMember> activeMembers,
  ) {
    final showStopIcon = _running && !_hasInputText;
    final canAct = showStopIcon || _hasInputText;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HSpace.md, HSpace.xs, HSpace.md, HSpace.sm),
        child: Stack(
          children: [
            // 外层托盘（对齐主页 InputBar 24px 圆角灰底托盘）
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: h.dark
                      ? h.surface
                      : Color.alphaBlend(
                          Colors.black.withValues(alpha: 0.10),
                          h.surface,
                        ),
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black
                          .withValues(alpha: h.dark ? 0.30 : 0.05),
                      blurRadius: 18,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 上层白色输入卡片
                Container(
                  decoration: BoxDecoration(
                    color: h.dark ? h.surfaceAlt : Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: h.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: const Key('group-god-input'),
                        controller: _inputCtrl,
                        focusNode: _inputFocus,
                        minLines: 1,
                        maxLines: 4,
                        style: TextStyle(fontSize: kBodySize, color: h.text),
                        decoration: InputDecoration(
                          hintText:
                              _running ? tr('插话或改规则…') : tr('抛出话题或 @成员…'),
                          hintStyle: TextStyle(
                            fontSize: kBodySize,
                            color: h.textFaint,
                          ),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.fromLTRB(
                            HSpace.lg,
                            14,
                            HSpace.lg,
                            8,
                          ),
                        ),
                        onSubmitted: (_) => unawaited(_sendGodMessage()),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                        child: Row(
                          children: [
                            // 左侧 ＋ 圆形按钮（对齐主页 InputBar）
                            HPressable(
                              child: GestureDetector(
                                key: const Key('group-plus-btn'),
                                onTap: () => unawaited(_onPlusTap()),
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: h.surfaceAlt,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    AppIcons.add,
                                    size: 20,
                                    color: h.text,
                                  ),
                                ),
                              ),
                            ),
                            const Spacer(),
                            // 右侧麦克风按钮（接入离线语音输入）
                            AnimatedBuilder(
                              animation: VoiceInputController.shared(),
                              builder: (context, _) {
                                final voice = VoiceInputController.shared();
                                final active =
                                    voice.phase != VoiceInputPhase.idle;
                                return HPressable(
                                  child: GestureDetector(
                                    key: const Key('group-mic-btn'),
                                    onTap: () => unawaited(_onMicTap()),
                                    child: Container(
                                      width: 38,
                                      height: 38,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: active ? h.text : h.surfaceAlt,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        active
                                            ? Icons.stop_rounded
                                            : AppIcons.mic,
                                        size: 19,
                                        color: active ? h.bg : h.text,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(width: 8),
                            // 发送 / 停止圆形按钮
                            HPressable(
                              enabled: canAct,
                              child: GestureDetector(
                                key: Key(
                                  showStopIcon
                                      ? 'group-stop-btn'
                                      : 'group-send-btn',
                                ),
                                onTap: !canAct
                                    ? null
                                    : () {
                                        if (showStopIcon) {
                                          _stopRunning();
                                        } else {
                                          unawaited(_sendGodMessage());
                                        }
                                      },
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: canAct ? h.text : h.surfaceAlt,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    showStopIcon
                                        ? Icons.stop_rounded
                                        : Icons.arrow_upward_rounded,
                                    size: 20,
                                    color: canAct ? h.bg : h.textFaint,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                // 下方托盘条（对齐主页工作区栏，改为「最大轮次设置」+ 发言风格）
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 9),
                  child: Row(
                    children: [
                      GestureDetector(
                        key: const Key('group-rounds-pill'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => unawaited(_openRoundsPickerSheet()),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.repeat_rounded,
                              size: 16,
                              color: h.textDim,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '${tr('最大轮次')} · ${room.defaultRounds} ${tr('轮')}',
                              style: TextStyle(
                                fontSize: kBodySize,
                                fontWeight: FontWeight.w500,
                                color: h.text,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 18,
                              color: h.textDim,
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        key: const Key('group-summarize-btn'),
                        behavior: HitTestBehavior.opaque,
                        onTap: _running ? null : () => unawaited(_onSummarizeTap()),
                        child: Text(
                          tr('总结'),
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontWeight: FontWeight.w500,
                            color: _running ? h.textFaint : h.text,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => unawaited(_openGroupInfoPage()),
                        child: Text(
                          _speakOrderLabel(room.speakOrder),
                          style: TextStyle(
                            fontSize: kBodySize,
                            color: h.textDim,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum _GroupInfoResult {
  switchRooms,
  deleteRoom,
}

// ============================================================================
// 微信风格「群聊信息」页面（点击右上角 ··· 进入）
// ============================================================================

class _GroupChatInfoPage extends StatefulWidget {
  const _GroupChatInfoPage({
    required this.room,
    required this.providers,
    required this.configuredModels,
    required this.onRoomChanged,
    required this.onClearHistory,
  });

  final GroupRoom room;
  final List<ModelProviderConfig> providers;
  final List<ConfiguredModelOption> configuredModels;
  final ValueChanged<GroupRoom> onRoomChanged;
  final Future<void> Function() onClearHistory;

  /// 创建群聊信息页状态对象。
  @override
  State<_GroupChatInfoPage> createState() => _GroupChatInfoPageState();
}

class _GroupChatInfoPageState extends State<_GroupChatInfoPage> {
  late GroupRoom _room;

  /// 初始化本地可编辑的群聊房间副本。
  @override
  void initState() {
    super.initState();
    _room = widget.room;
  }

  /// 更新房间状态并回调通知上层持久化。
  void _update(GroupRoom next) {
    setState(() => _room = next);
    widget.onRoomChanged(next);
  }

  /// 弹出角色编辑器以新增、修改或移除群聊成员。
  Future<void> _addOrEditMember([GroupMember? existing]) async {
    if (widget.configuredModels.isEmpty) {
      showHToast(context, tr('请先在模型设置中配置服务商'), kind: HToastKind.error);
      return;
    }
    final result = await showHSheet<_MemberEditResult>(
      context,
      title: existing == null ? tr('添加角色') : existing.name,
      maxHeightFactor: 0.88,
      builder: (_) => _GroupMemberEditorSheet(
        existing: existing,
        providers: widget.providers,
        configuredModels: widget.configuredModels,
      ),
    );
    if (result == null) return;
    final list = List<GroupMember>.from(_room.members);
    if (result.deleted && existing != null) {
      list.removeWhere((m) => m.id == existing.id);
    } else if (result.member != null) {
      if (existing == null) {
        list.add(result.member!);
      } else {
        final idx = list.indexWhere((m) => m.id == existing.id);
        if (idx >= 0) list[idx] = result.member!;
      }
    }
    _update(_room.copyWith(members: list));
  }

  /// 弹出编辑框修改群聊名称。
  Future<void> _editTitle() async {
    final saved = await showHSheet<String>(
      context,
      title: tr('群聊名称'),
      maxHeightFactor: 0.5,
      builder: (ctx) => _GroupTextEditSheet(
        fieldKey: const Key('group-title-field'),
        initialValue: _room.title,
        label: tr('群聊名称'),
        hint: tr('例如：模型辩论赛'),
        onSubmit: (v) => Navigator.of(ctx).pop(v),
      ),
    );
    if (saved != null && saved.isNotEmpty) {
      _update(_room.copyWith(title: saved));
    }
  }

  /// 弹出编辑框修改 God 群规则与场景说明。
  Future<void> _editRules() async {
    final saved = await showHSheet<String>(
      context,
      title: tr('群规则'),
      maxHeightFactor: 0.65,
      builder: (ctx) => _GroupTextEditSheet(
        fieldKey: const Key('group-rules-field'),
        initialValue: _room.godRules,
        label: tr('God 规则与场景'),
        hint: tr('设定规则、辩题或比赛玩法'),
        maxLines: 5,
        onSubmit: (v) => Navigator.of(ctx).pop(v),
      ),
    );
    if (saved != null) {
      _update(_room.copyWith(godRules: saved));
    }
  }

  /// 弹出抽屉选择群成员发言风格。
  Future<void> _pickSpeakOrder() async {
    final picked = await showHSheet<GroupSpeakOrder>(
      context,
      title: tr('发言风格'),
      maxHeightFactor: 0.5,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HSegmentedControl<GroupSpeakOrder>(
            value: _room.speakOrder,
            options: GroupSpeakOrder.values,
            labelOf: _speakOrderLabel,
            onChanged: (o) => Navigator.of(ctx).pop(o),
          ),
        ],
      ),
    );
    if (picked != null) {
      _update(_room.copyWith(speakOrder: picked));
    }
  }

  /// 弹出抽屉选择群聊默认最大轮次。
  Future<void> _pickMaxRounds() async {
    final h = Hue.of(context);
    final picked = await showHSheet<int>(
      context,
      title: tr('最大轮次'),
      maxHeightFactor: 0.6,
      builder: (ctx) => Wrap(
        spacing: HSpace.sm,
        runSpacing: HSpace.sm,
        children: [
          for (var i = ContractGroup.minRounds;
              i <= ContractGroup.maxRounds;
              i++)
            HPressable(
              child: GestureDetector(
                onTap: () => Navigator.of(ctx).pop(i),
                child: Container(
                  width: 68,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == _room.defaultRounds ? h.text : h.surfaceAlt,
                    borderRadius: BorderRadius.circular(HRadius.md),
                    border: Border.all(
                      color: i == _room.defaultRounds ? h.text : h.border,
                    ),
                  ),
                  child: Text(
                    '$i ${tr('轮')}',
                    style: TextStyle(
                      fontSize: kBodySize,
                      fontWeight: FontWeight.w600,
                      color: i == _room.defaultRounds ? h.bg : h.text,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (picked != null) {
      _update(_room.copyWith(defaultRounds: picked));
    }
  }

  /// 构建微信风格的群聊信息设置页面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        backgroundColor: h.bg,
        elevation: 0,
        leading: IconButton(
          icon: Icon(AppIcons.back, size: 21, color: h.text),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          '${tr('群聊信息')}（${_room.members.length}）',
          style: TextStyle(
            fontSize: kTitleSize,
            fontWeight: FontWeight.w700,
            color: h.text,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: HSpace.xl),
        children: [
          // 1. 微信风格成员头像网格 + 添加角色按钮
          Container(
            margin: const EdgeInsets.fromLTRB(
              HSpace.md,
              HSpace.sm,
              HSpace.md,
              HSpace.md,
            ),
            padding: const EdgeInsets.all(HSpace.md),
            decoration: BoxDecoration(
              color: h.surface,
              borderRadius: BorderRadius.circular(HRadius.xl),
              border: Border.all(color: h.border),
            ),
            child: Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (final m in _room.members)
                  SizedBox(
                    width: 58,
                    child: GestureDetector(
                      onTap: () => unawaited(_addOrEditMember(m)),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Opacity(
                            opacity: m.enabled ? 1.0 : 0.4,
                            child: _buildMemberAvatar(m.id, m.name, size: 48),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            m.name,
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: m.enabled ? h.text : h.textFaint,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_room.members.length < ContractGroup.maxMembers)
                  SizedBox(
                    width: 58,
                    child: GestureDetector(
                      key: const Key('group-add-member-btn'),
                      onTap: () => unawaited(_addOrEditMember()),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: h.surfaceAlt,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: h.border),
                            ),
                            child: Icon(
                              Icons.add_rounded,
                              size: 26,
                              color: h.textDim,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            tr('添加'),
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: h.textDim,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // 2. 群聊基础设置
          SettingsGroupCard(
            children: [
              SettingsRow(
                key: const Key('group-info-title-row'),
                title: tr('群聊名称'),
                trailing: Text(
                  _room.title,
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
                onTap: () => unawaited(_editTitle()),
              ),
              SettingsRow(
                key: const Key('group-info-rules-row'),
                title: tr('群规则'),
                subtitle: _room.godRules.isEmpty ? null : _room.godRules,
                trailing: Text(
                  _room.godRules.isEmpty ? tr('未设置') : tr('编辑'),
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
                onTap: () => unawaited(_editRules()),
              ),
              SettingsRow(
                key: const Key('group-info-order-row'),
                title: tr('发言风格'),
                trailing: Text(
                  _speakOrderLabel(_room.speakOrder),
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
                onTap: () => unawaited(_pickSpeakOrder()),
              ),
              SettingsRow(
                key: const Key('group-info-rounds-row'),
                title: tr('最大轮次'),
                trailing: Text(
                  '${_room.defaultRounds} ${tr('轮')}',
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
                onTap: () => unawaited(_pickMaxRounds()),
              ),
            ],
          ),

          const SizedBox(height: HSpace.md),

          // 3. 显示开关（统一使用 HSwitch）
          SettingsGroupCard(
            children: [
              SettingsRow(
                key: const Key('group-info-show-names-row'),
                title: tr('显示群成员昵称'),
                trailing: HSwitch(
                  key: const Key('group-show-names-switch'),
                  value: _room.showMemberNames,
                  onChanged: (v) => _update(_room.copyWith(showMemberNames: v)),
                ),
              ),
            ],
          ),

          const SizedBox(height: HSpace.md),

          // 4. 房间管理
          SettingsGroupCard(
            children: [
              SettingsRow(
                title: tr('切换 / 新建群聊'),
                onTap: () =>
                    Navigator.of(context).pop(_GroupInfoResult.switchRooms),
              ),
              SettingsRow(
                title: tr('清空聊天记录'),
                onTap: () async {
                  await widget.onClearHistory();
                  if (context.mounted) {
                    showHToast(context, tr('已清空记录'), kind: HToastKind.success);
                  }
                },
              ),
              SettingsRow(
                title: tr('删除该群聊'),
                onTap: () =>
                    Navigator.of(context).pop(_GroupInfoResult.deleteRoom),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MemberEditResult {
  const _MemberEditResult({this.member, this.deleted = false});
  final GroupMember? member;
  final bool deleted;
}

class _GroupMemberEditorSheet extends StatefulWidget {
  const _GroupMemberEditorSheet({
    this.existing,
    required this.providers,
    required this.configuredModels,
  });

  final GroupMember? existing;
  final List<ModelProviderConfig> providers;
  final List<ConfiguredModelOption> configuredModels;

  /// 创建角色编辑抽屉状态对象。
  @override
  State<_GroupMemberEditorSheet> createState() =>
      _GroupMemberEditorSheetState();
}

class _GroupMemberEditorSheetState extends State<_GroupMemberEditorSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _personaCtrl;
  late String _selectedProviderId;
  late String _selectedModelId;
  late bool _enabled;

  /// 初始化角色表单控制器及默认选中的服务商与模型。
  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
    _personaCtrl = TextEditingController(text: widget.existing?.persona ?? '');
    _enabled = widget.existing?.enabled ?? true;
    final initial = widget.configuredModels.firstWhere(
      (opt) =>
          widget.existing != null &&
          opt.provider.id == widget.existing!.providerId &&
          opt.modelId == widget.existing!.modelId,
      orElse: () => widget.configuredModels.first,
    );
    _selectedProviderId = initial.provider.id;
    _selectedModelId = initial.modelId;
  }

  /// 获取当前选中服务商的显示名称。
  String _selectedProviderName() {
    final p = widget.providers
        .where((e) => e.id == _selectedProviderId)
        .firstOrNull;
    return p?.name ?? '';
  }

  /// 弹出服务商与模型选择器并更新角色分配的模型。
  Future<void> _pickModel() async {
    final picked = await showProviderModelPickerSheet(
      context,
      providers: widget.providers,
      selectedProviderId: _selectedProviderId,
      selectedModelId: _selectedModelId,
      title: tr('分配模型'),
    );
    if (!mounted || picked == null) return;
    if (picked.providerId != null && picked.modelId != null) {
      setState(() {
        _selectedProviderId = picked.providerId!;
        _selectedModelId = picked.modelId!;
      });
    }
  }

  /// 释放角色昵称与人设文本控制器。
  @override
  void dispose() {
    _nameCtrl.dispose();
    _personaCtrl.dispose();
    super.dispose();
  }

  /// 构建角色信息编辑表单与确认/移除按钮栏。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final providerName = _selectedProviderName();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HTextField(
          key: const Key('group-member-name-field'),
          controller: _nameCtrl,
          label: tr('角色昵称'),
          hint: tr('例如：小李'),
        ),
        const SizedBox(height: HSpace.md),
        Row(
          children: [
            Text(
              tr('允许发言'),
              style: TextStyle(fontSize: kBodySize, color: h.text),
            ),
            const Spacer(),
            HSwitch(
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
          ],
        ),
        const SizedBox(height: HSpace.md),
        Text(
          tr('分配模型'),
          style: TextStyle(fontSize: kBodySize, color: h.textDim),
        ),
        const SizedBox(height: HSpace.sm),
        HPressable(
          child: GestureDetector(
            key: const Key('group-member-model-picker'),
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(_pickModel()),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: HSpace.md,
                vertical: HSpace.sm + 4,
              ),
              decoration: BoxDecoration(
                color: h.surface,
                borderRadius: BorderRadius.circular(HRadius.md),
                border: Border.all(color: h.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _selectedModelId.isNotEmpty
                              ? _selectedModelId
                              : providerName,
                          style: TextStyle(
                            fontSize: kBodySize,
                            fontWeight: FontWeight.w600,
                            color: h.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (providerName.isNotEmpty &&
                            _selectedModelId.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            providerName,
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: h.textDim,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(AppIcons.chevronRight, size: 18, color: h.textFaint),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: HSpace.md),
        HTextField(
          key: const Key('group-member-persona-field'),
          controller: _personaCtrl,
          label: tr('角色人设'),
          hint: tr('立场、风格或扮演角色'),
          maxLines: 3,
        ),
        const SizedBox(height: HSpace.lg),
        HButtonRow(
          children: [
            if (widget.existing != null)
              HButton(
                label: tr('移除角色'),
                variant: HButtonVariant.dangerOutlined,
                onPressed: () => Navigator.of(context).pop(
                  const _MemberEditResult(deleted: true),
                ),
              ),
            HButton(
              key: const Key('group-member-confirm-btn'),
              label: tr('确认'),
              variant: HButtonVariant.primary,
              onPressed: () {
                final name = _nameCtrl.text.trim();
                if (name.isEmpty) {
                  showHToast(context, tr('请输入角色昵称'), kind: HToastKind.error);
                  return;
                }
                final id = widget.existing?.id ??
                    'mem-${DateTime.now().millisecondsSinceEpoch}';
                Navigator.of(context).pop(
                  _MemberEditResult(
                    member: GroupMember(
                      id: id,
                      name: name,
                      providerId: _selectedProviderId,
                      modelId: _selectedModelId,
                      persona: _personaCtrl.text.trim(),
                      enabled: _enabled,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _StreamingSlot {
  _StreamingSlot({
    required this.messageId,
    required this.member,
    required this.round,
  });

  final String messageId;
  final GroupMember member;
  final int round;
  final StringBuffer buffer = StringBuffer();
}

/// 文本编辑抽屉主体 —— 自行管理 `TextEditingController` 生命周期，
/// 避免在抽屉退场动画结束前提前 `dispose()` 触发 `_dependents.isEmpty` 崩溃。
class _GroupTextEditSheet extends StatefulWidget {
  const _GroupTextEditSheet({
    required this.fieldKey,
    required this.initialValue,
    required this.label,
    required this.hint,
    required this.onSubmit,
    this.maxLines = 1,
  });

  final Key fieldKey;
  final String initialValue;
  final String label;
  final String hint;
  final int maxLines;
  final ValueChanged<String> onSubmit;

  /// 创建文本编辑抽屉状态对象。
  @override
  State<_GroupTextEditSheet> createState() => _GroupTextEditSheetState();
}

class _GroupTextEditSheetState extends State<_GroupTextEditSheet> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialValue);

  /// 释放文本输入控制器。
  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// 构建单字段文本编辑表单及保存按钮。
  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HTextField(
          key: widget.fieldKey,
          controller: _ctrl,
          label: widget.label,
          hint: widget.hint,
          maxLines: widget.maxLines,
        ),
        const SizedBox(height: HSpace.lg),
        HButton(
          label: tr('保存'),
          variant: HButtonVariant.primary,
          onPressed: () => widget.onSubmit(_ctrl.text.trim()),
        ),
      ],
    );
  }
}
