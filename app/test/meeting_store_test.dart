import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/meeting/store.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  test(
    'upgrade v1, recover interrupted session and retain decisions and staff',
    () async {
      final dir = await Directory.systemTemp.createTemp('meeting_test');
      final path = '${dir.path}/old.db';
      final old = await openDatabase(
        path,
        version: 1,
        onCreate: (db, v) => MeetingStore.migrate(db, 0, v),
      );
      await old.execute('CREATE TABLE legacy(content TEXT)');
      await old.insert('legacy', {'content': '旧消息'});
      await old.close();
      final first = await MeetingStore.open(path: path);
      await first.db.insert('organizations', {'id': 'org', 'name': '研发'});
      await first.db.insert('departments', {
        'id': 'd',
        'name': '开发',
        'organization_id': 'org',
      });
      await first.assign('org', 'a', 'd', '主管', 1, null);
      await first.assign('org', 'b', 'd', '测试', 2, 'a');
      await expectLater(
        first.assign('org', 'a', 'd', '主管', 1, 'b'),
        throwsArgumentError,
      );
      final data = MeetingOrchestrator.create(
        title: '发布',
        organization: 'org',
        type: 'DEPARTMENT',
        members: [
          for (final id in ['a', 'b'])
            GroupMember(id: id, name: id, providerId: 'test', modelId: 'mock'),
        ],
        host: 'a',
        agenda: [
          {'title': '质量', 'description': '交付'},
        ],
      );
      Stream<String> model(MeetingRequest r) async* {
        yield switch (r.kind) {
          'route' => 'NONE',
          'minutes' => '【共识】延后',
          'summary' => '核对',
          'review' => '【结论】延期【异议】需复核',
          _ => '【结论】评估${r.member.name}',
        };
      }

      final running = MeetingOrchestrator(data, model, first.save);
      await running.resume();
      expect(running.state['error'], isNull);
      final id = data['id'];
      expect((await first.load(id))['status'], 'WAITING_APPROVAL');
      await first.db.update(
        'meetings',
        {'status': 'RUNNING'},
        where: 'id=?',
        whereArgs: [id],
      );
      await first.db.close();
      final db = await MeetingStore.open(path: path);
      expect(db.recovered.single['id'], id);
      final restored = await db.load(id);
      expect(restored['status'], 'PAUSED');
      expect(restored['messages'], data['messages']);
      expect(restored['opinions'], data['opinions']);
      expect((await db.db.query('legacy')).single['content'], '旧消息');
      expect((await db.staff('org')).length, 2);
      final events = await db.db.query(
        'meeting_events',
        orderBy: 'sequence_number',
      );
      expect(
        events.map((e) => e['sequence_number']),
        List.generate(events.length, (i) => i + 1),
      );
      restored['status'] = 'WAITING_APPROVAL';
      final e = MeetingOrchestrator(restored, model, db.save);
      await e.approve(false);
      await e.clearChat();
      final archived = await db.load(id);
      expect(archived['status'], 'REJECTED');
      await expectLater(db.saveDraft(id, '不能派发'), throwsStateError);
      await db.db.update(
        'meetings',
        {'status': 'APPROVED'},
        where: 'id=?',
        whereArgs: [id],
      );
      await db.saveDraft(id, '检查风险');
      await db.saveDraft(id, '检查导出风险');
      expect(await db.draft(id), '检查导出风险');
      expect((await db.db.query('tasks')).single['status'], 'DRAFT');
      expect(archived['messages'], hasLength(2));
      expect(archived['opinions'], hasLength(4));
      expect((await db.list()).single['minutes'], contains('延后'));
      expect(await db.staff('org'), hasLength(2));
      await db.saveDepartment('org', 'child', '测试', '', 'd');
      await expectLater(
        db.saveDepartment('org', 'd', '开发', '', 'child'),
        throwsArgumentError,
      );
      await db.assign('org', 'b', 'child', '测试', 2, 'a');
      await db.removeDepartment('org', 'child');
      await expectLater(db.removeDepartment('org', 'd'), throwsArgumentError);
      await db.removeMember('org', 'a');
      final member = (await db.staff('org')).single;
      expect(member['manager_id'], isNull);
      expect(member['department_id'], 'd');
      await db.archiveOrganization('org');
      expect(await db.organizations(), isEmpty);
      expect((await db.list()).single['org'], '研发');
      expect((await db.load(id))['opinions'], hasLength(4));
      await db.db.close();
      await dir.delete(recursive: true);
    },
  );
}
