import 'dart:async';
import 'dart:convert';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

MeetingRow config(
  int n, {
  int budget = 30000,
  int items = 1,
}) => MeetingOrchestrator.create(
  title: '发布评审',
  members: [
    for (int i = 0; i < n; i++)
      GroupMember(id: 'a$i', name: '同事$i', providerId: 'test', modelId: 'test'),
  ],
  host: 'a0',
  agenda: [
    for (int i = 0; i < items; i++) {'title': '议题$i', 'description': '评估风险'},
  ],
  rounds: 3,
  budget: budget,
);
Future<void> sink(MeetingRow s, MeetingRow e) async {}

class Fixture {
  int active = 0, peak = 0, routes = 0, public = 0;
  final requests = <MeetingRequest>[];
  Stream<String> call(MeetingRequest r) async* {
    requests.add(r);
    r.usage = 160;
    switch (r.kind) {
      case 'private':
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 3));
        active--;
        yield '{"conclusion":"独立意见${r.member.id}","confidence":0.8}';
      case 'route':
        yield '{"next_speaker_id":"a${routes++ % 3}","focus_question":"风险"}';
      case 'speech':
        final answers = ['先解决兼容性', '成本超预算', '需要性能基准', '延期交付'];
        yield answers[public++ % 4];
      case 'review':
        yield '【结论】重新判断【修改】是【修改依据】同意';
      case 'summary':
        yield '仍需验证';
      case 'minutes':
        yield '【纪要】分批发布【共识】验证【分歧与少数意见】延期【待决事项】日期【决议建议】试点【建议任务】回归';
      default:
        yield 'NONE';
    }
  }
}

void main() {
  test('only unanimous explicit agreements enter consensus', () async {
    final f = Fixture();
    Stream<String> model(MeetingRequest r) async* {
      if (r.kind == 'review') {
        yield jsonEncode({
          'conclusion': '延期',
          'agreements': ['完成回归', '只属于${r.member.id}'],
          'disagreements': '无',
        });
        return;
      }
      if (r.kind == 'minutes') {
        yield '{"raw":"invalid"}';
        return;
      }
      yield* f.call(r);
    }

    final e = MeetingOrchestrator(config(3), model, sink);
    await e.resume();
    expect(e.messages.last['text'], contains('【共识】议程 1 · 完成回归'));
    expect(e.messages.last['text'], isNot(contains('只属于')));
    expect(e.messages.last['text'], isNot(contains('invalid')));
  });
  test('style resolves ties within a priority tier', () {
    final e = MeetingOrchestrator(config(3), Fixture().call, sink);
    final decision = {
      'candidates': [
        {'agent_id': 'a0', 'reason': 'RESPONSIBILITY'},
        {'agent_id': 'a1', 'reason': 'REBUTTAL'},
      ],
    };
    String first(String style) => e.scheduler
        .rank(e.members, {'a0': 2, 'a1': 3, 'a2': 1}, decision, style, '', {})
        .first['id'];
    expect(first('STANDARD'), 'a0');
    expect(first('DEBATE'), 'a1');
    expect(first('FREE_DISCUSSION'), 'a1');
  });
  test('route ranks multiple candidates and stops after agreement', () async {
    final f = Fixture();
    Stream<String> model(MeetingRequest r) async* {
      if (r.kind == 'route') {
        yield '{"next_speaker_id":"a1","reason":"ADDITION","candidates":[{"agent_id":"a0","reason":"CORRECTION"},{"agent_id":"a2","reason":"DIRECT"}]}';
        return;
      }
      if (r.kind == 'speech') {
        yield '我同意，无补充。';
        return;
      }
      yield* f.call(r);
    }

    final e = MeetingOrchestrator(config(3), model, sink);
    await e.resume();
    expect(e.messages.singleWhere((m) => m['kind'] == 'speech')['agent'], 'a0');
    expect(e.state['calls']['route'], 1);
    expect(
      (e.state['ledger'] as List).fold<int>(
        0,
        (a, r) => a + (r['total'] as int),
      ),
      e.usage,
    );
  });
  test(
    'linked evidence, invalid references and dissent survive minutes',
    () async {
      final f = Fixture();
      late MeetingOrchestrator e;
      Stream<String> model(MeetingRequest r) async* {
        if (r.kind == 'review') {
          final id = e.messages.firstWhere((m) => m['kind'] == 'initial')['id'];
          yield jsonEncode({
            'conclusion': '暂缓',
            'opinion_changed': true,
            'evidence': r.member.id == 'a0'
                ? id
                : 'deadbeef-0000-0000-0000-000000000000',
            'agreements': '上线',
            'disagreements': '暂缓至周三',
            'risks': '资源不足',
          });
          return;
        }
        yield* f.call(r);
      }

      e = MeetingOrchestrator(config(3), model, sink);
      await e.resume();
      expect(
        e.opinions.where((o) => o['weak_justification'] == true),
        hasLength(2),
      );
      expect(
        e.opinions.firstWhere(
          (o) => o['phase'] == 3 && o['agent'] == 'a0',
        )['sources'],
        hasLength(1),
      );
      expect(e.messages.last['text'], contains('同事1：暂缓至周三'));
      expect(e.messages.last['text'], contains('资源不足'));
      expect(e.messages.last['text'], contains('未确认共识'));
    },
  );

  test(
    'resume a granted turn without rerouting or skipping the final round',
    () async {
      final f = Fixture();
      MeetingRow? granted, spoken, summarized;
      final initial = MeetingOrchestrator(config(3)..['rounds'] = 1, f.call, (
        s,
        event,
      ) async {
        if (event['type'] == 'meeting.scheduled') granted = s;
        if (event['type'] == 'agent.message_committed') {
          final kind = s['messages'].last['kind'];
          if (kind == 'speech') spoken = s;
          if (kind == 'summary') summarized = s;
        }
      });
      await initial.resume();
      for (final checkpoint in [granted!, spoken!, summarized!]) {
        final models = Fixture();
        final recovered = MeetingOrchestrator(
          checkpoint..['status'] = 'PAUSED',
          models.call,
          sink,
        );
        await recovered.resume();
        expect(models.routes, 0);
        expect(models.public, identical(checkpoint, granted) ? 1 : 0);
        expect(
          models.requests.where((r) => r.kind == 'summary'),
          hasLength(identical(checkpoint, summarized) ? 0 : 1),
        );
        expect(
          recovered.messages.where((m) => m['kind'] == 'speech'),
          hasLength(1),
        );
        expect(
          recovered.messages.where((m) => m['kind'] == 'summary'),
          hasLength(1),
        );
        expect(recovered.status, 'WAITING_APPROVAL');
      }
    },
  );
  test(
    'a single oversized stream frame is bounded before UI and storage',
    () async {
      final f = Fixture();
      final deltas = StringBuffer();
      int limit = 0;
      Stream<String> call(MeetingRequest r) async* {
        if (r.kind == 'speech') {
          limit = r.limit;
          yield '审议🌿' * 4096;
          return;
        }
        yield* f.call(r);
      }

      late MeetingOrchestrator engine;
      engine = MeetingOrchestrator(
        config(3)..['rounds'] = 1,
        call,
        sink,
        notify: (event) {
          if (event['type'] == 'agent.token_delta' && engine.phase == 2) {
            deltas.write(event['delta']);
          }
        },
      );
      await engine.resume();
      final speech =
          engine.messages.singleWhere((m) => m['kind'] == 'speech')['text']
              as String;
      expect(speech, isNotEmpty);
      expect(deltas.toString(), speech);
      expect(speech, isNot(contains('�')));
      expect(utf8.encode(speech).length, lessThanOrEqualTo(limit * 2.5));
    },
  );
  test(
    'pending output reservations do not drop affordable private calls',
    () async {
      final f = Fixture();
      Stream<String> cheap(MeetingRequest r) async* {
        await for (final chunk in f.call(r)) {
          r.usage = 70;
          yield chunk;
        }
      }

      final engine = MeetingOrchestrator(config(4, budget: 1800), cheap, sink);
      await engine.resume();
      expect(f.requests.where((r) => r.kind == 'private'), hasLength(4));
      expect(
        engine.opinions.where((o) => o['phase'] == 0 && o['failed'] == true),
        isEmpty,
      );
    },
  );
  test('member IDs alone are not consensus or recommendations', () async {
    final f = Fixture();
    Stream<String> call(MeetingRequest r) async* {
      if (r.kind == 'minutes') {
        yield '【纪要】a1、a2【共识】a1、a2【决议建议】a0';
        return;
      }
      yield* f.call(r);
    }

    final e = MeetingOrchestrator(config(3), call, sink);
    await e.resume();
    final text = e.messages.last['text'] as String;
    expect(text, contains('未确认共识'));
    expect(text, contains('尚无明确建议'));
    expect(text, contains('同事0'));
  });
  test('translated JSON keys and percentage confidence are accepted', () {
    final opinion = parseOpinion(
      '{"结论":"延期","依据":"需两天","风险":["导出失败"],"置信度":"90%"}',
    )!;
    expect(opinion['conclusion'], '延期');
    expect(opinion['risks'], '导出失败');
    expect(opinion['confidence'], .9);
  });
  test('plain headings produce unique minutes sections', () async {
    final fixture = Fixture();
    Stream<String> plain(MeetingRequest r) async* {
      if (r.kind == 'minutes') {
        yield '纪要：发布评审\n共识：需回归\n决议建议：延期';
        return;
      }
      yield* fixture.call(r);
    }

    final e = MeetingOrchestrator(config(3), plain, sink);
    await e.resume();
    final minutes = e.messages.last['text'] as String;
    expect(minutes, contains('主持人归纳（待核实）：需回归'));
    expect(minutes, contains('【决议建议】延期'));
    expect(minutes, contains('未确认共识'));
  });
  for (final n in [3, 5, 10]) {
    test('$n agents isolated, bounded and serial', () async {
      final f = Fixture();
      final engine = MeetingOrchestrator(config(n), f.call, sink);
      await engine.resume();
      expect(engine.status, 'WAITING_APPROVAL');
      expect(f.peak, 3);
      expect(f.routes, 3);
      expect(f.requests.length, 2 * n + 8);
      expect(
        f.requests
            .where((r) => r.kind == 'private')
            .every((r) => !r.prompt.contains('独立意见')),
        isTrue,
      );
      expect(
        engine.opinions.where((o) => o['weak_justification'] == true).length,
        n,
      );
      expect(engine.messages.last['text'], contains('分批发布'));
      expect(engine.usage, 160 * (2 * n + 8));
      print(
        '模拟 $n 人 ${engine.elapsed}ms ${engine.usage} tokens ${engine.state["calls"]}',
      );
      await engine.approve(true);
      expect(engine.status, 'APPROVED');
      await engine.clearChat();
      expect(engine.opinions.length, 2 * n);
      expect(engine.messages.length, 2);
    });
  }
  test('multi agenda resets quotas and isolates prompts', () async {
    final f = Fixture();
    final e = MeetingOrchestrator(config(3, items: 2), f.call, sink);
    await e.resume();
    expect(e.messages.where((m) => m['kind'] == 'summary').length, 2);
    expect(e.opinions.length, 12);
    expect(f.requests.where((r) => r.kind == 'minutes').length, 1);
  });
  test('weak models get at most one repair', () async {
    final f = Fixture();
    Stream<String> weak(MeetingRequest r) async* {
      if (r.kind == 'private' || r.kind == 'repair') {
        yield '未经格式化';
        return;
      }
      yield* f.call(r);
    }

    final e = MeetingOrchestrator(config(3), weak, sink);
    await e.resume();
    expect(e.state['calls']['repair'], 3);
    expect(e.opinions.first['parse_degraded'], true);
    expect(e.opinions.first['conclusion'], '未经格式化');
  });
  test('budget preserves minutes', () async {
    final f = Fixture();
    final events = <String>[];
    Stream<String> costly(MeetingRequest r) async* {
      await for (final s in f.call(r)) {
        r.usage = r.kind == 'minutes' ? 230 : 430;
        yield s;
      }
    }

    final e = MeetingOrchestrator(config(5, budget: 4000), costly, (
      s,
      v,
    ) async {
      events.add(v['type']);
    });
    await e.resume();
    expect(events, contains('meeting.budget_warning'));
    expect(e.usage, lessThanOrEqualTo(4000));
    expect(e.messages.last['text'], contains('分批发布'));
  });
  test('interrupt drops stale chunks and prioritizes owner', () async {
    final f = Fixture();
    final start = Completer<void>();
    final lateChunk = Completer<void>();
    bool first = true;
    Stream<String> delayed(MeetingRequest r) async* {
      if (r.kind == 'speech' && first) {
        first = false;
        yield '半截';
        start.complete();
        await lateChunk.future;
        yield '过期';
        return;
      }
      yield* f.call(r);
    }

    final e = MeetingOrchestrator(config(3), delayed, sink);
    final run = e.resume();
    await start.future;
    final next = e.intervene('@同事2 请回应');
    lateChunk.complete();
    await Future.wait([run, next]);
    final i = e.messages.indexWhere((m) => m['interrupted']);
    expect(e.messages[i]['text'], '半截 [已打断]');
    expect(e.messages[i + 1]['kind'], 'owner');
    expect(e.messages[i + 2]['agent'], 'a2');
    expect(jsonEncode(e.messages), isNot(contains('过期')));
  });
  test('pause and recover completed opinions', () async {
    final f = Fixture();
    late MeetingOrchestrator e;
    e = MeetingOrchestrator(
      config(3),
      f.call,
      sink,
      notify: (v) {
        if (v['type'] == 'agent.opinion_saved') unawaited(e.pause());
      },
    );
    await e.resume();
    expect(e.status, 'PAUSED');
    final restored = MeetingOrchestrator(
      jsonDecode(jsonEncode(e.state)),
      f.call,
      sink,
    );
    await restored.resume();
    expect(restored.opinions.length, 6);
    expect(restored.status, 'WAITING_APPROVAL');
  });
  test('new topic cancels every pending private request', () async {
    final f = Fixture();
    final ready = Completer<void>(), gate = Completer<void>();
    final old = <MeetingRequest>[];
    Stream<String> call(MeetingRequest r) async* {
      if (r.kind == 'private' && r.system.contains('议题0')) {
        old.add(r);
        if (old.length == 3) ready.complete();
        await gate.future;
        yield '【结论】过期';
      } else {
        yield* f.call(r);
      }
    }

    final e = MeetingOrchestrator(config(3), call, sink);
    final first = e.resume();
    await ready.future;
    final second = e.intervene('替换议题', change: true);
    gate.complete();
    await Future.wait([first, second]);
    expect(old.every((r) => r.token.isCancelled), isTrue);
    expect(e.opinions.length, 6);
    expect(jsonEncode(e.opinions), isNot(contains('过期')));
    expect(f.requests.every((r) => r.system.contains('替换议题')), isTrue);
  });
  test('direct response bypasses routing and duplicate converges', () async {
    final f = Fixture();
    final speakers = <String>[];
    Stream<String> call(MeetingRequest r) async* {
      if (r.kind == 'speech') {
        speakers.add(r.member.id);
        yield '@同事2 请量化交付风险';
      } else {
        yield* f.call(r);
      }
    }

    final e = MeetingOrchestrator(config(3), call, sink);
    await e.resume();
    expect(f.routes, 1);
    expect(speakers, ['a0', 'a2']);
    expect(e.messages.where((m) => m['kind'] == 'speech'), hasLength(1));
  });
  test('retry twice then advance past failed member', () async {
    final f = Fixture();
    var attempts = 0;
    Stream<String> call(MeetingRequest r) async* {
      if (r.kind == 'private' && r.member.id == 'a1') {
        attempts++;
        throw TimeoutException('model');
      }
      yield* f.call(r);
    }

    final e = MeetingOrchestrator(config(3), call, sink);
    await e.resume();
    expect(attempts, 3);
    expect(e.opinions.where((o) => o['failed'] == true), hasLength(1));
    expect(e.status, 'WAITING_APPROVAL');
  });
  test('late owner comment restarts minutes and preserves dissent', () async {
    final f = Fixture();
    final gate = Completer<void>(), ready = Completer<void>();
    var count = 0;
    String prompt = '';
    Stream<String> call(MeetingRequest r) async* {
      if (r.kind == 'minutes') {
        count++;
        if (count == 1) {
          yield '草稿';
          ready.complete();
          await gate.future;
          yield '废弃';
        } else {
          prompt = r.prompt;
          yield '【决议建议】延后';
        }
      } else {
        yield* f.call(r);
      }
    }

    final e = MeetingOrchestrator(config(3), call, sink);
    final first = e.resume();
    await ready.future;
    final second = e.intervene('补充：需要人工复核');
    gate.complete();
    await Future.wait([first, second]);
    expect(prompt, contains('需要人工复核'));
    expect(e.messages.last['text'], contains('未确认共识'));
    expect(e.messages.last['text'], contains('分歧与少数意见'));
    expect(jsonEncode(e.messages), isNot(contains('废弃')));
  });
}
