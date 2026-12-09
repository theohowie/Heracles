import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/bot_service.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installSecureStorageMock();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('WechatCareConfig.isQuietHour handles overnight and disabled ranges', () {
    const overnight = WechatCareConfig(quietStartHour: 23, quietEndHour: 8);
    expect(overnight.isQuietHour(23), isTrue);
    expect(overnight.isQuietHour(0), isTrue);
    expect(overnight.isQuietHour(7), isTrue);
    expect(overnight.isQuietHour(8), isFalse);
    expect(overnight.isQuietHour(14), isFalse);
    expect(overnight.isQuietHour(22), isFalse);

    const disabled = WechatCareConfig(quietStartHour: 0, quietEndHour: 0);
    expect(disabled.isQuietHour(0), isFalse);
    expect(disabled.isQuietHour(23), isFalse);
  });

  test('heartbeat respects quiet hours, interval, and sends proactive WeChat care', () async {
    var fakeNow = DateTime(2026, 12, 9, 10, 0);
    final sent = <({String peerId, String text, String? contextToken})>[];

    final svc = BotService(
      clock: () => fakeNow,
      wechatProactiveSenderForTest: ({
        required String peerId,
        required String text,
        String? contextToken,
      }) async {
        sent.add((peerId: peerId, text: text, contextToken: contextToken));
        return true;
      },
    );
    addTearDown(svc.dispose);

    await svc.saveWechatClaw(
      botToken: 'tok-test',
      baseUrl: ContractBot.wechatClawDefaultBaseUrl,
      adminsRaw: '',
      enabled: true,
    );
    await svc.saveWechatCareConfig(
      const WechatCareConfig(
        enabled: true,
        intervalMinutes: 60,
        quietStartHour: 23,
        quietEndHour: 8,
      ),
    );

    // 尚未建立微信对话目标，不触发
    expect(await svc.tickWechatCareHeartbeat(now: fakeNow), isFalse);
    expect(sent, isEmpty);

    // 记录用户入站消息（10:00）
    await svc.recordWechatCareTarget(
      peerId: 'wx-user-1',
      contextToken: 'ctx-abc',
      seenAt: fakeNow,
    );

    // 30 分钟后（10:30）：未满 60 分钟间隔，不打扰
    fakeNow = DateTime(2026, 12, 9, 10, 30);
    expect(await svc.tickWechatCareHeartbeat(now: fakeNow), isFalse);
    expect(sent, isEmpty);

    // 60 分钟后（11:00）：满足心跳条件，主动发送
    fakeNow = DateTime(2026, 12, 9, 11, 0);
    expect(await svc.tickWechatCareHeartbeat(now: fakeNow), isTrue);
    expect(sent.length, 1);
    expect(sent.first.peerId, 'wx-user-1');
    expect(sent.first.contextToken, 'ctx-abc');
    expect(sent.first.text, isNotEmpty);
    expect(svc.recentAudit.first.kind, 'proactive_care');
    expect(svc.recentAudit.first.code, 'heartbeat');

    // 紧接着再 tick（11:20）：刚发过，不重复发送
    fakeNow = DateTime(2026, 12, 9, 11, 20);
    expect(await svc.tickWechatCareHeartbeat(now: fakeNow), isFalse);
    expect(sent.length, 1);

    // 夜间勿扰时段（23:30）：即使超过间隔也不发送
    fakeNow = DateTime(2026, 12, 9, 23, 30);
    expect(await svc.tickWechatCareHeartbeat(now: fakeNow), isFalse);
    expect(sent.length, 1);
  });

  test('WeChat care config and target persist across BotService reload', () async {
    final svc1 = BotService();
    addTearDown(svc1.dispose);
    await svc1.saveWechatCareConfig(
      const WechatCareConfig(
        enabled: true,
        intervalMinutes: 120,
        quietStartHour: 23,
        quietEndHour: 8,
        customMessage: '记得休息一下',
      ),
    );
    await svc1.recordWechatCareTarget(
      peerId: 'wx-persisted',
      contextToken: 'ctx-persisted',
    );

    final sent = <({String peerId, String text, String? contextToken})>[];
    final svc2 = BotService(
      wechatProactiveSenderForTest: ({
        required String peerId,
        required String text,
        String? contextToken,
      }) async {
        sent.add((peerId: peerId, text: text, contextToken: contextToken));
        return true;
      },
    );
    addTearDown(svc2.dispose);
    await svc2.load();

    expect(svc2.wechatCareConfig.enabled, isTrue);
    expect(svc2.wechatCareConfig.intervalMinutes, 120);
    expect(svc2.wechatCareConfig.customMessage, '记得休息一下');
    expect(svc2.hasWechatCareTarget, isTrue);

    final res = await svc2.sendWechatCareNow();
    expect(res.ok, isTrue);
    expect(sent.single.peerId, 'wx-persisted');
    expect(sent.single.contextToken, 'ctx-persisted');
    expect(sent.single.text, '记得休息一下');
  });

  test('proactive care uses Agent generator with time, tasks, and custom hint', () async {
    WechatCarePromptContext? capturedCtx;
    final sent = <({String peerId, String text, String? contextToken})>[];
    final svc = BotService(
      clock: () => DateTime(2026, 12, 9, 18, 30),
      wechatCareGeneratorForTest: (ctx) async {
        capturedCtx = ctx;
        return '傍晚降温了，忙完手头代码记得添件外套，早点吃晚饭。';
      },
      wechatProactiveSenderForTest: ({
        required String peerId,
        required String text,
        String? contextToken,
      }) async {
        sent.add((peerId: peerId, text: text, contextToken: contextToken));
        return true;
      },
    );
    addTearDown(svc.dispose);

    await svc.saveWechatCareConfig(
      const WechatCareConfig(
        enabled: true,
        intervalMinutes: 60,
        customMessage: '多提醒天气和下班休息',
      ),
    );
    await svc.recordWechatCareTarget(peerId: 'wx-agent-user', contextToken: 'ctx-1');

    final res = await svc.sendWechatCareNow(now: DateTime(2026, 12, 9, 18, 30));
    expect(res.ok, isTrue);
    expect(capturedCtx, isNotNull);
    expect(capturedCtx!.prompt, contains('18:30（晚上）'));
    expect(capturedCtx!.prompt, contains('多提醒天气和下班休息'));
    expect(capturedCtx!.prompt, contains('用户记忆'));
    expect(sent.single.text, '傍晚降温了，忙完手头代码记得添件外套，早点吃晚饭。');
  });
}
