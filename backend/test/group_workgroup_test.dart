import 'dart:math';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  GroupRoom makeRoom() => const GroupRoom(
    id: 'r1',
    title: '研发工作群',
    defaultRounds: 2,
    speakOrder: GroupSpeakOrder.sequential,
    members: [
      GroupMember(
        id: 'fe',
        name: '前端',
        providerId: 'p',
        modelId: 'm1',
        persona: '负责 Flutter UI 与交互',
      ),
      GroupMember(
        id: 'be',
        name: '后端',
        providerId: 'p',
        modelId: 'm2',
        persona: '负责 API 与数据库',
      ),
      GroupMember(
        id: 'qa',
        name: '测试',
        providerId: 'p',
        modelId: 'm3',
        persona: '负责回归测试与验收',
      ),
    ],
  );

  test('non-mentioned member replying [PASS] is skipped silently', () async {
    final history = <GroupMessage>[
      const GroupMessage(
        id: 'g0',
        ts: 1,
        round: 1,
        senderKind: GroupSenderKind.god,
        senderId: 'god',
        senderName: 'God',
        content: '数据库索引慢了怎么查？',
      ),
    ];
    final engine = GroupChatEngine(
      random: Random(1),
      invokeModel: ({
        required member,
        required systemPrompt,
        required messages,
        required cancelToken,
      }) async* {
        if (member.id == 'fe') {
          yield '[PASS]';
        } else if (member.id == 'be') {
          yield '我来查慢查询日志，@测试 帮忙复现一下';
        } else {
          yield '收到，马上建压测用例';
        }
      },
    );

    final events = await engine
        .run(
          room: makeRoom(),
          roundsOverride: 1,
          historyProvider: () => List<GroupMessage>.from(history),
          onMessageCommitted: (m) async => history.add(m),
          cancelToken: GroupCancelToken(),
        )
        .toList();

    expect(events.whereType<GroupSpeakerSkippedEvent>().length, 1);
    expect(
      events.whereType<GroupSpeakerStartedEvent>().where((e) => e.member.id == 'fe'),
      isEmpty,
    );
    expect(history.where((m) => m.senderId == 'fe'), isEmpty);
    expect(history.where((m) => m.senderId == 'be').length, 1);
    expect(history.where((m) => m.senderId == 'qa').length, 1);
  });

  test('stops remaining rounds early when everyone passes in a round', () async {
    final history = <GroupMessage>[
      const GroupMessage(
        id: 'g0',
        ts: 1,
        round: 1,
        senderKind: GroupSenderKind.god,
        senderId: 'god',
        senderName: 'God',
        content: '大家看下这个方案',
      ),
    ];
    var calls = 0;
    final engine = GroupChatEngine(
      random: Random(2),
      invokeModel: ({
        required member,
        required systemPrompt,
        required messages,
        required cancelToken,
      }) async* {
        calls++;
        // Round 1: only 'be' speaks; Round 2: everyone passes -> should NOT run Round 3
        if (calls <= 3 && member.id == 'be') {
          yield '这个方案没问题，按计划执行即可。';
        } else {
          yield '[PASS]';
        }
      },
    );

    final events = await engine
        .run(
          room: makeRoom().copyWith(defaultRounds: 3),
          historyProvider: () => List<GroupMessage>.from(history),
          onMessageCommitted: (m) async => history.add(m),
          cancelToken: GroupCancelToken(),
        )
        .toList();

    final roundsStarted = events.whereType<GroupRoundStartedEvent>().length;
    expect(roundsStarted, 2);
    expect(history.length, 2);
  });

  test('summarize streams one summary bubble from chosen member', () async {
    final room = makeRoom();
    final history = <GroupMessage>[
      const GroupMessage(
        id: 'g0',
        ts: 1,
        round: 1,
        senderKind: GroupSenderKind.god,
        senderId: 'god',
        senderName: 'God',
        content: '定一下上线方案',
      ),
      const GroupMessage(
        id: 'm1',
        ts: 2,
        round: 1,
        senderKind: GroupSenderKind.member,
        senderId: 'be',
        senderName: '后端',
        modelId: 'm2',
        content: '今晚先灰发 10%',
      ),
    ];
    final engine = GroupChatEngine(
      invokeModel: ({
        required member,
        required systemPrompt,
        required messages,
        required cancelToken,
      }) async* {
        expect(systemPrompt, contains('总结任务'));
        yield '总结：今晚灰发 10%，后端负责监控。';
      },
    );

    await engine
        .summarize(
          room: room,
          summarizer: room.members.first,
          round: 2,
          historyProvider: () => List<GroupMessage>.from(history),
          onMessageCommitted: (m) async => history.add(m),
          cancelToken: GroupCancelToken(),
        )
        .drain<void>();

    expect(history.last.senderId, 'fe');
    expect(history.last.content, contains('今晚灰发 10%'));
  });
}
