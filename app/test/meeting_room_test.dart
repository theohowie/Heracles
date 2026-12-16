import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/meeting/workspace.dart';
import 'package:heracles/meeting/store.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/secure_storage_mock.dart';

class _MemoryStore extends Fake implements MeetingStore {
  final events = <MeetingRow>[];
  @override
  Future<void> save(MeetingRow state, MeetingRow event) async {
    events.add(event);
  }
}

void main() {
  testWidgets(
    'small meeting room shows live speech, pause, resume and approval',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      installSecureStorageMock();
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsController.load();
      final db = _MemoryStore();
      final data = MeetingOrchestrator.create(
        title: '发布评审',
        members: [
          for (int i = 0; i < 3; i++)
            GroupMember(
              id: 'a$i',
              name: '成员$i',
              providerId: 'test',
              modelId: 'test',
            ),
        ],
        host: 'a0',
        agenda: [
          {'title': '周五能否上线', 'description': '检查风险'},
        ],
        rounds: 1,
      );
      final end = Completer<void>();
      Stream<String> model(MeetingRequest r) async* {
        if (r.kind == 'speech') {
          yield '仍有两个缺陷';
          await end.future;
          yield '过期消息';
          return;
        }
        yield switch (r.kind) {
          'private' => '【结论】推迟【风险】回归测试',
          'route' => '{"next_speaker_id":"a0"}',
          'review' => '【结论】推迟',
          'minutes' => '【共识】延期【决议建议】下周复查',
          _ => '有风险',
        };
      }

      await tester.pumpWidget(
        MaterialApp(
          home: MeetingRoom(settings, data, db, start: true, model: model),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('仍有两个缺陷'), findsOneWidget);
      await tester.tap(find.byTooltip('暂停'));
      await tester.pumpAndSettle();
      end.complete();
      expect(find.text('仍有两个缺陷 [已打断]'), findsOneWidget);
      await tester.tap(find.text('继续会议'));
      await tester.pumpAndSettle();
      expect(find.text('过期消息'), findsNothing);
      expect(find.text('确认决议'), findsOneWidget);
      await tester.tap(find.text('确认决议'));
      await tester.pumpAndSettle();
      expect(data['status'], 'APPROVED');
      expect(db.events.last['approved'], true);
      expect(tester.takeException(), isNull);
    },
  );
}
