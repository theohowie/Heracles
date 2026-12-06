// **后台任务客户端 + 事件解析**（2026-12-02，双 Engine 架构 UI 接口）
//
// 两个 Isolate 之间只有 JSON：字段名拼错在运行时才炸，代价很高。
// 这里把"UI 发的任务形状""Kotlin 事件 → 领域对象""进度文案"都钉住。

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/background/agent_runtime.dart';
import 'package:heracles/services/agent_background_client.dart';

void main() {
  group('buildUiBackgroundTask：字段与后台读的逐字一致', () {
    test('id/instruction/workspace/session 都落到 JSON', () {
      final t = buildUiBackgroundTask(
        taskId: 'chat-1',
        instruction: '写网页',
        workspacePath: '/sdcard/ws',
        sessionId: 's1',
      );
      final json = t.toJson();
      expect(json['id'], 'chat-1');
      expect(json['instruction'], '写网页');
      expect(json['workspacePath'], '/sdcard/ws');
      expect(json['sessionId'], 's1');
      // 后台解析回去必须一模一样（roundtrip）
      final back = BackgroundTask.fromJson(json)!;
      expect(back.id, 'chat-1');
      expect(back.sessionId, 's1');
    });

    test('没有会话 id ⇒ JSON 里不出现该键（后台按"新建会话"处理）', () {
      final json = buildUiBackgroundTask(
        taskId: 'chat-2',
        instruction: 'hi',
        workspacePath: '/ws',
      ).toJson();
      expect(json.containsKey('sessionId'), isFalse);
    });
  });

  group('parseTaskEvent：不认识/缺字段 ⇒ null（不编事件）', () {
    test('正常事件解析出全部字段', () {
      final e = parseTaskEvent({
        'taskId': 't1',
        'kind': 'step',
        'step': 3,
        'message': 'write_file',
        'atMs': 123,
      })!;
      expect(e.taskId, 't1');
      expect(e.kind, 'step');
      expect(e.step, 3);
      expect(e.message, 'write_file');
      expect(e.atMs, 123);
    });

    test('缺 taskId / kind ⇒ null', () {
      expect(parseTaskEvent({'kind': 'step'}), isNull);
      expect(parseTaskEvent({'taskId': 't1'}), isNull);
      expect(parseTaskEvent(null), isNull);
      expect(parseTaskEvent('not-a-map'), isNull);
    });
  });

  group('backgroundTaskProgressText：如实、不编', () {
    BackgroundTaskEvent e(String kind, {int? step, String? message}) =>
        BackgroundTaskEvent(
          taskId: 't',
          kind: kind,
          step: step,
          message: message,
          atMs: 0,
        );

    test('step 事件带工具名 ⇒ 「正在：工具」', () {
      expect(backgroundTaskProgressText(e('step', step: 2, message: 'write_file')),
          '正在：write_file');
    });

    test('step 事件没有工具名 ⇒ 只说第几步，不编工具', () {
      expect(backgroundTaskProgressText(e('step', step: 2)), '执行第 2 步');
    });

    test('网络等待/重试有明确文案', () {
      expect(backgroundTaskProgressText(e('network_wait')), contains('网络中断'));
      expect(backgroundTaskProgressText(e('network_retry')), '正在重试…');
    });

    test('终态事件不占进度条（由调用方清掉）', () {
      expect(backgroundTaskProgressText(e('finished')), isNull);
      expect(backgroundTaskProgressText(e('failed', message: 'boom')), isNull);
      expect(backgroundTaskProgressText(e('cancelled')), isNull);
      expect(isTerminalTaskEvent('finished'), isTrue);
      expect(isTerminalTaskEvent('step'), isFalse);
    });
  });
}
