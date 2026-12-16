import 'dart:async';
import 'package:heracles/i18n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  testWidgets('English meeting controls', (tester) async {
    setAppLocale('en');
    addTearDown(() => setAppLocale('zh'));
    installSecureStorageMock();
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsController.load();
    final data = MeetingOrchestrator.create(
      title: 'Quality',
      members: [
        const GroupMember(
          id: 'a',
          name: 'QA',
          providerId: 'test',
          modelId: 'test',
        ),
      ],
      host: 'a',
      agenda: [
        {'title': 'Launch'},
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: MeetingRoom(settings, data, _MemoryStore())),
    );
    expect(find.text('Resume'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    expect(find.text('Usage details'), findsOneWidget);
    expect(find.text('End and archive'), findsOneWidget);
  });
  testWidgets(
    'notification channel publishes progress and accepts pause and stop',
    (tester) async {
      const channel = MethodChannel('heracles/meeting');
      final messenger = tester.binding.defaultBinaryMessenger;
      final sent = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> command(String name) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(name)),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      installSecureStorageMock();
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsController.load();
      final db = _MemoryStore();
      final data = MeetingOrchestrator.create(
        title: '通知控制',
        members: [
          const GroupMember(
            id: 'a',
            name: '成员',
            providerId: 'test',
            modelId: 'test',
          ),
        ],
        host: 'a',
        agenda: [
          {'title': '议题', 'description': ''},
        ],
      );
      final tokens = <GroupCancelToken>[];
      Stream<String> pending(MeetingRequest request) async* {
        tokens.add(request.token);
        final wait = Completer<void>();
        request.token.addListener(wait.complete);
        await wait.future;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: MeetingRoom(settings, data, db, start: true, model: pending),
        ),
      );
      await tester.pumpAndSettle();
      expect(sent.first.method, 'progress');
      expect(sent.first.arguments, contains('独立思考'));
      await command('pause');
      expect(tokens.single.isCancelled, isTrue);
      expect(data['status'], 'PAUSED');
      expect(sent.last.method, 'end');
      await tester.tap(find.text('继续会议'));
      await tester.pumpAndSettle();
      expect(sent.last.method, 'progress');
      expect(tokens.length, 2);
      await command('stop');
      expect(tokens.last.isCancelled, isTrue);
      expect(data['status'], 'TERMINATED');
      expect(sent.last.method, 'end');
      expect(db.events.last['type'], 'meeting.completed');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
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
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空对话，保留决议与观点'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();
      await tester.tap(find.text('成员0 · 议程 1 观点演变'));
      await tester.pumpAndSettle();
      expect(find.text('初始观点'), findsOneWidget);
      expect(find.textContaining('复审 1 ·'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
