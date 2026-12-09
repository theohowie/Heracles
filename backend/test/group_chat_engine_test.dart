import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  const mLi = GroupMember(
    id: 'm-li',
    name: '小李',
    providerId: 'deepseek',
    modelId: 'deepseek-chat',
    persona: '正方辩手，逻辑严谨',
  );
  const mWang = GroupMember(
    id: 'm-wang',
    name: '小王',
    providerId: 'openai',
    modelId: 'gpt-4o',
    persona: '反方辩手，犀利吐槽',
  );
  const mChen = GroupMember(
    id: 'm-chen',
    name: '小陈',
    providerId: 'gemini',
    modelId: 'gemini-2.5-flash',
    persona: '中立裁判',
    enabled: false,
  );

  final room = GroupRoom(
    id: 'room-1',
    title: '模型辩论赛',
    godRules: '每轮每人不超过 100 字，不得人身攻击。',
    members: const [mLi, mWang, mChen],
    defaultRounds: 2,
    speakOrder: GroupSpeakOrder.sequential,
  );

  test('runs N sequential rounds skipping disabled members and alternating roles', () async {
    final history = <GroupMessage>[
      const GroupMessage(
        id: 'g-0',
        ts: 1,
        round: 0,
        senderKind: GroupSenderKind.god,
        senderId: 'god',
        senderName: 'God',
        content: '辩题：移动端 AI 会取代电脑吗？',
      ),
    ];
    final seenRoles = <String, List<String>>{};

    final engine = GroupChatEngine(
      invokeModel: ({
        required GroupMember member,
        required String systemPrompt,
        required List<GroupTurnPromptMessage> messages,
        required GroupCancelToken cancelToken,
      }) async* {
        // 验证严格交替（不出现连续两个同角色）且以 user 结尾
        for (var i = 1; i < messages.length; i++) {
          expect(messages[i].role, isNot(messages[i - 1].role));
        }
        expect(messages.last.role, 'user');
        expect(systemPrompt, contains(room.godRules));
        seenRoles.putIfAbsent(member.name, () => []).add('${messages.length}');
        yield '${member.name}观点-';
        yield '第${seenRoles[member.name]!.length}次';
      },
    );

    final events = await engine
        .run(
          room: room,
          historyProvider: () => List<GroupMessage>.from(history),
          onMessageCommitted: (m) async => history.add(m),
          cancelToken: GroupCancelToken(),
        )
        .toList();

    // 2 rounds * 2 enabled members = 4 member messages (+1 initial God message)
    expect(history.length, 5);
    expect(history.where((m) => m.senderName == '小陈'), isEmpty);
    expect(history[1].senderName, '小李');
    expect(history[1].modelId, 'deepseek-chat');
    expect(history[2].senderName, '小王');
    expect(history[2].modelId, 'gpt-4o');
    expect(events.last, isA<GroupRunCompletedEvent>());
    expect((events.last as GroupRunCompletedEvent).cancelled, isFalse);
  });

  test('@mention targets only mentioned members for 1 round', () async {
    final history = <GroupMessage>[
      const GroupMessage(
        id: 'g-0',
        ts: 1,
        round: 0,
        senderKind: GroupSenderKind.god,
        senderId: 'god',
        senderName: 'God',
        content: '@小王 请单独总结一下',
      ),
    ];

    final engine = GroupChatEngine(
      invokeModel: ({
        required GroupMember member,
        required String systemPrompt,
        required List<GroupTurnPromptMessage> messages,
        required GroupCancelToken cancelToken,
      }) async* {
        yield '收到，我是${member.name}';
      },
    );

    await engine
        .run(
          room: room,
          triggerText: '@小王 请单独总结一下',
          historyProvider: () => List<GroupMessage>.from(history),
          onMessageCommitted: (m) async => history.add(m),
          cancelToken: GroupCancelToken(),
        )
        .drain<void>();

    expect(history.length, 2);
    expect(history.last.senderName, '小王');
  });

  test('mid-run God interjection is immediately visible to next speaker and errors are isolated', () async {
    final history = <GroupMessage>[
      const GroupMessage(
        id: 'g-0',
        ts: 1,
        round: 0,
        senderKind: GroupSenderKind.god,
        senderId: 'god',
        senderName: 'God',
        content: '开始讨论',
      ),
    ];
    String? wangSaw;

    final engine = GroupChatEngine(
      invokeModel: ({
        required GroupMember member,
        required String systemPrompt,
        required List<GroupTurnPromptMessage> messages,
        required GroupCancelToken cancelToken,
      }) async* {
        if (member.id == 'm-li') {
          throw Exception('HTTP 429 rate limited');
        }
        wangSaw = messages.map((m) => m.content).join('\n');
        yield '我看到插话了';
      },
    );

    await engine
        .run(
          room: room.copyWith(defaultRounds: 1),
          historyProvider: () => List<GroupMessage>.from(history),
          onMessageCommitted: (m) async {
            history.add(m);
            if (m.senderId == 'm-li') {
              // God 运行中插话
              history.add(
                const GroupMessage(
                  id: 'g-interject',
                  ts: 2,
                  round: 1,
                  senderKind: GroupSenderKind.god,
                  senderId: 'god',
                  senderName: 'God',
                  content: '规则变更：现在进入投票',
                ),
              );
            }
          },
          cancelToken: GroupCancelToken(),
        )
        .drain<void>();

    expect(history[1].isError, isTrue);
    expect(history[1].content, contains('429'));
    expect(wangSaw, contains('规则变更：现在进入投票'));
    expect(history.last.senderName, '小王');
    expect(history.last.isError, isFalse);
  });

  test('cancellation stops remaining speakers immediately', () async {
    final history = <GroupMessage>[];
    final token = GroupCancelToken();

    final engine = GroupChatEngine(
      invokeModel: ({
        required GroupMember member,
        required String systemPrompt,
        required List<GroupTurnPromptMessage> messages,
        required GroupCancelToken cancelToken,
      }) async* {
        yield '半句';
        token.cancel();
        yield '不会出现';
      },
    );

    final events = await engine
        .run(
          room: room,
          historyProvider: () => List<GroupMessage>.from(history),
          onMessageCommitted: (m) async => history.add(m),
          cancelToken: token,
        )
        .toList();

    expect(history.length, 1);
    expect(history.single.content, '半句');
    expect(history.single.interrupted, isTrue);
    expect((events.last as GroupRunCompletedEvent).cancelled, isTrue);
  });

  test('race mode runs members concurrently and commits faster speaker first', () async {
    final history = <GroupMessage>[
      const GroupMessage(
        id: 'g-0',
        ts: 1,
        round: 0,
        senderKind: GroupSenderKind.god,
        senderId: 'god',
        senderName: 'God',
        content: '抢答开始！',
      ),
    ];

    final engine = GroupChatEngine(
      invokeModel: ({
        required GroupMember member,
        required String systemPrompt,
        required List<GroupTurnPromptMessage> messages,
        required GroupCancelToken cancelToken,
      }) async* {
        if (member.id == 'm-li') {
          await Future<void>.delayed(const Duration(milliseconds: 60));
          yield '慢一点的回复';
        } else {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          yield '抢答成功！';
        }
      },
    );

    await engine
        .run(
          room: room.copyWith(defaultRounds: 1, speakOrder: GroupSpeakOrder.race),
          historyProvider: () => List<GroupMessage>.from(history),
          onMessageCommitted: (m) async => history.add(m),
          cancelToken: GroupCancelToken(),
        )
        .drain<void>();

    expect(history.length, 3);
    // 小王更快，所以抢先落盘在第一位
    expect(history[1].senderName, '小王');
    expect(history[1].content, '抢答成功！');
    expect(history[2].senderName, '小李');
  });
}
