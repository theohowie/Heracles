// SPDX-License-Identifier: GPL-3.0
import 'dart:convert';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:sqflite/sqflite.dart';

class MeetingStore {
  MeetingStore(this.db);
  final Database db;
  final List<MeetingRow> recovered = [];
  static final shared = open();
  static Future<MeetingStore> open({String path = 'meetings.db'}) async {
    final interrupted = <MeetingRow>[];
    final db = await openDatabase(
      path,
      version: 3,
      onCreate: (db, v) => migrate(db, 0, v),
      onUpgrade: migrate,
      onOpen: (db) => db.transaction((tx) async {
        interrupted.addAll(
          await tx.query(
            'meetings',
            columns: ['id', 'title'],
            where: "status='RUNNING'",
          ),
        );
        await tx.execute(
          "UPDATE meetings SET status='PAUSED' WHERE status='RUNNING'",
        );
      }),
    );
    return MeetingStore(db)..recovered.addAll(interrupted);
  }

  static Future<void> migrate(Database db, int old, int version) async {
    if (old < 1 && version >= 1) {
      for (final sql in [
        'CREATE TABLE meetings(id TEXT PRIMARY KEY,organization_id TEXT,title TEXT,description TEXT,meeting_type TEXT,discussion_style TEXT,host_agent_id TEXT,owner_id TEXT,status TEXT,current_agenda_index INTEGER,current_phase TEXT,current_round INTEGER,total_token_usage INTEGER,config_json TEXT,created_at INTEGER,started_at INTEGER,ended_at INTEGER)',
        'CREATE TABLE meeting_participants(id TEXT PRIMARY KEY,meeting_id TEXT,agent_id TEXT,participant_role TEXT,participation_status TEXT,speaking_count INTEGER,token_usage INTEGER,last_spoken_at INTEGER)',
        'CREATE TABLE meeting_messages(id TEXT PRIMARY KEY,meeting_id TEXT,agent_id TEXT,role TEXT,message_type TEXT,content TEXT,metadata_json TEXT,phase TEXT,round INTEGER,reply_to TEXT,artifact_id TEXT,is_interrupted INTEGER,created_at INTEGER)',
        'CREATE TABLE meeting_opinions(id TEXT PRIMARY KEY,meeting_id TEXT,agenda_index INTEGER,agent_id TEXT,phase TEXT,conclusion TEXT,reasoning_summary TEXT,evidence_json TEXT,agreements_json TEXT,disagreements_json TEXT,questions_json TEXT,risks_json TEXT,confidence REAL,opinion_changed INTEGER,change_reason TEXT,weak_justification INTEGER,parse_degraded INTEGER,created_at INTEGER,metadata_json TEXT)',
        'CREATE INDEX timeline ON meeting_messages(meeting_id,created_at)',
        'CREATE INDEX evolution ON meeting_opinions(meeting_id,agenda_index,phase)',
      ]) {
        await db.execute(sql);
      }
    }
    if (old < 2 && version >= 2) {
      for (final sql in [
        'CREATE TABLE organizations(id TEXT PRIMARY KEY,name TEXT NOT NULL,owner_id TEXT,description TEXT,created_at INTEGER,updated_at INTEGER)',
        'CREATE TABLE departments(id TEXT PRIMARY KEY,organization_id TEXT,name TEXT,parent_id TEXT,description TEXT)',
        'CREATE TABLE organization_members(id TEXT PRIMARY KEY,organization_id TEXT,agent_id TEXT,department_id TEXT,position TEXT,level INTEGER,manager_id TEXT,permissions TEXT,joined_at INTEGER,UNIQUE(organization_id,agent_id))',
        'CREATE TABLE meeting_events(id TEXT PRIMARY KEY,meeting_id TEXT,event_type TEXT,actor_id TEXT,payload_json TEXT,sequence_number INTEGER,created_at INTEGER)',
        'CREATE UNIQUE INDEX event_sequence ON meeting_events(meeting_id,sequence_number)',
        'CREATE TABLE tasks(id TEXT PRIMARY KEY,meeting_id TEXT,parent_task_id TEXT,title TEXT,description TEXT,assignee_id TEXT,assigner_id TEXT,status TEXT,priority INTEGER,deliverables_json TEXT,created_at INTEGER,updated_at INTEGER)',
      ]) {
        await db.execute(sql);
      }
    }
    if (old < 3 && version >= 3) {
      await db.execute(
        'ALTER TABLE organizations ADD COLUMN archived INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  Future<List<MeetingRow>> list() => db.rawQuery("""
    SELECT m.id,m.title,m.status,m.created_at,m.organization_id,o.name AS org,
      (SELECT content FROM meeting_messages WHERE meeting_id=m.id AND message_type='minutes' LIMIT 1) AS minutes
    FROM meetings m LEFT JOIN organizations o ON m.organization_id=o.id
    ORDER BY m.created_at DESC
  """);
  Future<List<MeetingRow>> organizations() => db.query(
    'organizations',
    where: 'archived=0',
    orderBy: 'updated_at DESC',
  );

  // One editable draft per decision. Dispatch and execution are separate features.
  Future<String?> draft(String id) async {
    final rows = await db.query(
      'tasks',
      columns: ['description'],
      where: "id=? AND status='DRAFT'",
      whereArgs: ['decision:$id'],
    );
    return rows.firstOrNull?['description'] as String?;
  }

  Future<void> saveDraft(String id, String text) => db.transaction((tx) async {
    final rows = await tx.query(
      'meetings',
      columns: ['title'],
      where: "id=? AND status IN ('APPROVED','COMPLETED')",
      whereArgs: [id],
    );
    if (rows.isEmpty || text.trim().isEmpty) {
      throw StateError('只能从已确认的决议生成任务草稿');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final values = {'description': text.trim(), 'updated_at': now};
    final key = 'decision:$id';
    final updated = await tx.update(
      'tasks',
      values,
      where: "id=? AND status='DRAFT'",
      whereArgs: [key],
    );
    if (updated == 0) {
      await tx.insert('tasks', {
        'id': key,
        'meeting_id': id,
        'title': rows.single['title'],
        'assigner_id': 'local',
        'status': 'DRAFT',
        'created_at': now,
        ...values,
      });
    }
  });
  Future<List<MeetingRow>> departments(String org) =>
      db.query('departments', where: 'organization_id=?', whereArgs: [org]);
  Future<List<MeetingRow>> staff(String org) => db.rawQuery(
    'SELECT a.*, d.name AS department FROM organization_members a LEFT JOIN departments d ON a.department_id=d.id WHERE a.organization_id=?',
    [org],
  );

  Future<void> archiveOrganization(String org) => db.transaction((tx) async {
    await tx.update(
      'organizations',
      {'archived': 1},
      where: 'id=?',
      whereArgs: [org],
    );
    for (final table in ['organization_members', 'departments']) {
      await tx.delete(table, where: 'organization_id=?', whereArgs: [org]);
    }
  });

  Future<void> saveDepartment(
    String org,
    String id,
    String name,
    String description,
    String? parent,
  ) => db.transaction((tx) async {
    final rows = await tx.query(
      'departments',
      where: 'organization_id=?',
      whereArgs: [org],
    );
    final parents = {for (final row in rows) row['id']: row['parent_id']};
    final seen = <Object>{id};
    for (Object? p = parent; p != null; p = parents[p]) {
      if (!parents.containsKey(p) || !seen.add(p)) {
        throw ArgumentError('上级部门无效或形成循环');
      }
    }
    final values = {
      'name': name,
      'description': description,
      'parent_id': parent,
    };
    if (parents.containsKey(id)) {
      await tx.update(
        'departments',
        values,
        where: 'id=? AND organization_id=?',
        whereArgs: [id, org],
      );
    } else {
      await tx.insert('departments', {
        'id': id,
        'organization_id': org,
        ...values,
      });
    }
  });

  Future<void> removeDepartment(String org, String id) =>
      db.transaction((tx) async {
        final row = (await tx.query(
          'departments',
          where: 'organization_id=? AND id=?',
          whereArgs: [org, id],
        )).single;
        final args = [org, id];
        if (row['parent_id'] == null &&
            (await tx.query(
              'organization_members',
              where: 'organization_id=? AND department_id=?',
              whereArgs: args,
              limit: 1,
            )).isNotEmpty) {
          throw ArgumentError('请先调离直属部门的成员');
        }
        await tx.update(
          'organization_members',
          {'department_id': row['parent_id']},
          where: 'organization_id=? AND department_id=?',
          whereArgs: args,
        );
        await tx.update(
          'departments',
          {'parent_id': row['parent_id']},
          where: 'organization_id=? AND parent_id=?',
          whereArgs: args,
        );
        await tx.delete(
          'departments',
          where: 'organization_id=? AND id=?',
          whereArgs: args,
        );
      });

  Future<void> removeMember(String org, String agent) =>
      db.transaction((tx) async {
        final args = [org, agent];
        final row = (await tx.query(
          'organization_members',
          where: 'organization_id=? AND agent_id=?',
          whereArgs: args,
        )).single;
        await tx.update(
          'organization_members',
          {'manager_id': row['manager_id']},
          where: 'organization_id=? AND manager_id=?',
          whereArgs: args,
        );
        await tx.delete(
          'organization_members',
          where: 'organization_id=? AND agent_id=?',
          whereArgs: args,
        );
      });

  Future<void> assign(
    String org,
    String agent,
    String department,
    String position,
    int level,
    String? manager,
  ) => db.transaction((tx) async {
    final rows = await tx.query(
      'organization_members',
      where: 'organization_id=?',
      whereArgs: [org],
    );
    final parents = {for (final r in rows) r['agent_id']: r['manager_id']};
    final seen = <Object>{agent};
    for (Object? p = manager; p != null; p = parents[p]) {
      if (!parents.containsKey(p) || !seen.add(p)) {
        throw ArgumentError('上级不存在或汇报关系形成循环');
      }
    }
    if (![1, 2].contains(level) ||
        (await tx.query(
          'departments',
          where: 'id=? AND organization_id=?',
          whereArgs: [department, org],
        )).isEmpty) {
      throw ArgumentError('职位或部门无效');
    }
    final existing = rows.where((r) => r['agent_id'] == agent).firstOrNull;
    await tx.insert('organization_members', {
      'id': existing?['id'] ?? meetingId(),
      'organization_id': org,
      'agent_id': agent,
      'department_id': department,
      'position': position,
      'level': level,
      'manager_id': manager,
      'permissions': existing?['permissions'] ?? '[]',
      'joined_at':
          existing?['joined_at'] ?? DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  });
  Future<MeetingRow> load(String id) => db.transaction((tx) async {
    final row = (await tx.query(
      'meetings',
      where: 'id=?',
      whereArgs: [id],
    )).single;
    final state = jsonDecode(row['config_json'] as String) as MeetingRow;
    state['status'] = row['status'];
    for (final k in ['messages', 'opinions']) {
      final rows = await tx.query(
        'meeting_$k',
        columns: ['metadata_json'],
        where: 'meeting_id=?',
        whereArgs: [id],
        orderBy: 'rowid',
      );
      state[k] = [
        for (final r in rows) jsonDecode(r['metadata_json'] as String),
      ];
    }
    return state;
  });
  Future<void> save(MeetingRow s, MeetingRow event) =>
      db.transaction((tx) async {
        final id = s['id'];
        final batch = tx.batch();
        final messages = (s['messages'] as List).cast<MeetingRow>();
        final opinions = (s['opinions'] as List).cast<MeetingRow>();
        final config = {...s}
          ..remove('messages')
          ..remove('opinions');
        batch.insert('meetings', {
          'id': id,
          'title': s['title'],
          'organization_id': s['organization_id'],
          'description': s['description'],
          'meeting_type': s['type'],
          'discussion_style': s['style'],
          'host_agent_id': s['host'],
          'owner_id': 'local',
          'status': s['status'],
          'current_agenda_index': s['index'],
          'current_phase': meetingPhases[s['phase']],
          'current_round': s['round'],
          'total_token_usage': s['usage'],
          'config_json': jsonEncode(config),
          'created_at': s['created'],
          'started_at': s['started'],
          'ended_at': s['ended'],
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        for (final member in s['members']) {
          final a = member['id'];
          final spoken = messages.where((m) => m['agent'] == a);
          batch.insert('meeting_participants', {
            'id': '$id:$a',
            'meeting_id': id,
            'agent_id': a,
            'participant_role': a == s['host'] ? 'HOST' : 'MEMBER',
            'participation_status': s['failed'][a] ?? s['status'],
            'speaking_count': spoken.length,
            'token_usage': s['costs'][a] ?? 0,
            'last_spoken_at': spoken.lastOrNull?['time'],
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        if (event['type'] == 'meeting.cleared') {
          batch.delete(
            'meeting_messages',
            where: "meeting_id=? AND message_type NOT IN ('summary','minutes')",
            whereArgs: [id],
          );
        }
        for (final m in messages.where((m) => m['id'] == event['message_id'])) {
          batch.insert('meeting_messages', {
            'id': m['id'],
            'meeting_id': id,
            'agent_id': m['agent'],
            'role': m['kind'] == 'owner'
                ? 'user'
                : m['agent'] == null
                ? 'system'
                : 'assistant',
            'message_type': m['kind'],
            'content': m['text'],
            'metadata_json': jsonEncode(m),
            'phase': meetingPhases[m['phase']],
            'round': m['round'],
            'reply_to': m['reply_to'],
            'is_interrupted': m['interrupted'] ? 1 : 0,
            'created_at': m['time'],
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        for (final o in opinions.where((o) => o['id'] == event['opinion_id'])) {
          batch.insert('meeting_opinions', {
            'id': o['id'],
            'meeting_id': id,
            'agenda_index': o['index'],
            'agent_id': o['agent'],
            'phase': meetingPhases[o['phase']],
            'conclusion': o['conclusion'],
            'reasoning_summary': o['reasoning_summary'],
            for (final k in [
              'evidence',
              'agreements',
              'disagreements',
              'questions',
              'risks',
            ])
              '${k}_json': jsonEncode(o[k]),
            'confidence': o['confidence'],
            'change_reason': o['change_reason'],
            for (final k in [
              'opinion_changed',
              'weak_justification',
              'parse_degraded',
            ])
              k: o[k] == true ? 1 : 0,
            'created_at': o['time'],
            'metadata_json': jsonEncode(o),
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        batch.insert('meeting_events', {
          'id': meetingId(),
          'meeting_id': id,
          'event_type': event['type'],
          'actor_id': event['actor'],
          'payload_json': jsonEncode(event),
          'sequence_number': event['seq'],
          'created_at': event['time'],
        });
        await batch.commit(noResult: true);
      });
}
