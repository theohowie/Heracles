// **恢复执行的说明文本**（2026-12-02，Phase 4 安全补丁）
//
// 方案 §五硬要求：「不要把所有 RUNNING 任务一律重新执行 —— 必须先核对当前步骤
// 是否已经产生实际效果」。工具执行与落盘之间仍有窗口，我们**拿不到**结构化的
// "已生效"证据，所以不假装知道，而是把中断点如实交给模型：
//   · 已完成的步骤不重复；
//   · 有副作用的操作先确认是否已生效；
//   · 无法确认就停下来问用户。
//
// 这里锁住这段文本的语义（以及"首跑不加任何东西"——那会影响前缀缓存）。

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/background/agent_background_entry.dart';
import 'package:heracles/background/agent_runtime.dart';

void main() {
  group('buildResumeNote', () {
    test('首跑（没有中断点）⇒ null，请求逐字节不变', () {
      expect(buildResumeNote(), isNull);
      expect(buildResumeNote(step: 0, lastTool: ''), isNull);
      expect(buildResumeNote(step: 0, lastTool: '   '), isNull);
    });

    test('有中断点 ⇒ 说明里点名步数与工具', () {
      final note = buildResumeNote(step: 3, lastTool: 'write_file');
      expect(note, isNotNull);
      expect(note, contains('恢复执行'));
      expect(note, contains('第 3 步'));
      expect(note, contains('write_file'));
      // 三条纪律必须都在（防重复副作用）
      expect(note, contains('不要重复'));
      expect(note, contains('有副作用'));
      expect(note, contains('问用户'));
    });

    test('只有步数没有工具 ⇒ 也能生成（不编工具名）', () {
      final note = buildResumeNote(step: 2);
      expect(note, contains('第 2 步'));
      expect(note, isNot(contains('最后一个工具')));
    });
  });

  group('BackgroundTask 的恢复字段', () {
    test('toJson/fromJson 保留 resumeFromStep / resumeLastTool', () {
      const t = BackgroundTask(
        id: 't1',
        instruction: '写网页',
        resumeFromStep: 4,
        resumeLastTool: 'write_file',
      );
      final back = BackgroundTask.fromJson(t.toJson())!;
      expect(back.resumeFromStep, 4);
      expect(back.resumeLastTool, 'write_file');
    });

    test('没有恢复信息 ⇒ 字段为 null（不是 0/空串）', () {
      const t = BackgroundTask(id: 't1', instruction: '写网页');
      final back = BackgroundTask.fromJson(t.toJson())!;
      expect(back.resumeFromStep, isNull);
      expect(back.resumeLastTool, isNull);
    });
  });

  group('网络重试策略（方案 §四.3）', () {
    test('连接层错误 ⇒ 可重试', () {
      for (final e in [
        '连接被对端提前中断：服务端或代理在返回完整响应前就关闭了连接',
        'SocketException: Connection reset by peer',
        'network unreachable',
        '请求超时',
        'SSL handshake failed',
      ]) {
        expect(backgroundErrorIsRetryable(e), isTrue, reason: e);
      }
    });

    test('配置/鉴权错误 ⇒ 不重试（重试一万次也没用，必须如实失败）', () {
      expect(backgroundErrorIsRetryable('模型服务返回 HTTP 401: 无效的令牌'), isFalse);
      expect(backgroundErrorIsRetryable('模型服务返回 HTTP 400'), isFalse);
      expect(backgroundErrorIsRetryable('没有可用的模型配置'), isFalse);
      expect(backgroundErrorIsRetryable(null), isFalse);
      expect(backgroundErrorIsRetryable(''), isFalse);
    });

    test('退避：15s → 45s，之后不再重试（不许无限循环）', () {
      expect(backgroundRetryDelay(0), const Duration(seconds: 15));
      expect(backgroundRetryDelay(1), const Duration(seconds: 45));
      expect(backgroundRetryDelay(2), isNull);
      expect(backgroundRetryDelay(-1), isNull);
    });
  });
  group('副作用安全门（方案 §5.3：无法核验则要求确认）', () {
    test('只读工具 ⇒ 允许自动恢复', () {
      for (final t in ['read_file', 'list_dir', 'search', 'health.read']) {
        expect(resumeNeedsUserReview(step: 3, lastTool: t), isNull, reason: t);
      }
    });

    test('副作用工具 ⇒ 拒绝自动恢复，并说明原因', () {
      for (final t in [
        'write_file',
        'delete_file',
        'exec',
        'phone.tap',
        'phone.open_app',
        'send_message',
        'memory.save',
      ]) {
        final r = resumeNeedsUserReview(step: 2, lastTool: t);
        expect(r, isNotNull, reason: '$t 不该自动恢复');
        expect(r, contains('确认'));
        expect(r, contains(t));
      }
    });

    test('首跑（没有恢复信息）⇒ 放行', () {
      expect(resumeNeedsUserReview(), isNull);
      expect(resumeNeedsUserReview(step: 0, lastTool: ''), isNull);
    });

    test('工具名变体也认得出来（大小写/前缀）', () {
      expect(isSideEffectfulTool('WRITE_FILE'), isTrue);
      expect(isSideEffectfulTool('phone.click'), isFalse,
          reason: '不是清单里的工具就不猜（宁可多问也不误判）');
      expect(isSideEffectfulTool(null), isFalse);
    });
  });
  test('userConfirmedResume 能随任务 JSON 往返（用户确认后继续）', () {
    const t = BackgroundTask(
      id: 't1',
      instruction: '发消息给客户',
      resumeFromStep: 2,
      resumeLastTool: 'send_message',
      userConfirmedResume: true,
    );
    final back = BackgroundTask.fromJson(t.toJson())!;
    expect(back.userConfirmedResume, isTrue);
    // 首跑默认 false，不能因为缺失就当真
    final plain = BackgroundTask.fromJson(
        const BackgroundTask(id: 't2', instruction: 'x').toJson())!;
    expect(plain.userConfirmedResume, isFalse);
  });
  // ★ 2026-12-03：真机构造 needs_review 时发现的漏洞 —— 真实工具名是
  //   `run_shell_command`（backend/lib/src/tools/shell_tools.dart），
  //   但副作用名单里只写了 exec/run_command 别名 ⇒ 崩溃恢复把 shell 当只读重跑。
  test('run_shell_command 必须算副作用（不许当只读自动恢复）', () {
    expect(isSideEffectfulTool('run_shell_command'), isTrue);
    expect(isSideEffectfulTool('Run_Shell_Command'), isTrue);
    expect(resumeNeedsUserReview(step: 3, lastTool: 'run_shell_command'),
        isNotNull);
    // 只读工具仍放行
    expect(isSideEffectfulTool('read_file'), isFalse);
    expect(resumeNeedsUserReview(step: 3, lastTool: 'find_files'), isNull);
  });
  // ★ 2026-12-03（方案 §5.3）：工具执行账本 + 幂等键
  group('已执行账本（executionId）', () {
    const steps = [
      CompletedStep(step: 1, tool: 'read_file', executionId: 't:1:read_file'),
      CompletedStep(step: 2, tool: 'write_file', executionId: 't:2:write_file'),
      CompletedStep(step: 3, tool: 'read_file'),
    ];

    test('恢复说明带上"已执行过、可能有副作用"的步骤与执行号', () {
      final note = buildResumeNote(
        step: 3,
        lastTool: 'read_file',
        completedSteps: steps,
      )!;
      expect(note, contains('2.write_file'), reason: '必须点名副作用步骤');
      expect(note, contains('2.write_file(t:2:write_file)'), reason: '要给幂等键');
      expect(note, contains('先核对'), reason: '不许盲跑');
    });

    test('lastTool 丢帧时，用账本最后一条副作用步骤兜底拦截', () {
      final review = resumeNeedsUserReview(
        step: 3,
        lastTool: '',
        completedSteps: steps,
      );
      expect(review, isNotNull, reason: '事件丢帧也不能把副作用当只读');
      expect(review, contains('write_file'));
      expect(review, contains('第 2 步'));
    });

    test('账本里只有只读工具 ⇒ 自动恢复放行', () {
      final review = resumeNeedsUserReview(
        step: 2,
        completedSteps: const [
          CompletedStep(step: 1, tool: 'read_file'),
          CompletedStep(step: 2, tool: 'list_files'),
        ],
      );
      expect(review, isNull);
    });

    test('账本 JSON 往返（executionId 不丢）', () {
      const task = BackgroundTask(
        id: 't1',
        instruction: 'x',
        completedSteps: steps,
      );
      final back = BackgroundTask.fromJson(task.toJson())!;
      expect(back.completedSteps.length, 3);
      expect(back.completedSteps[1].executionId, 't:2:write_file');
      expect(back.completedSteps[2].executionId, isEmpty);
    });
  });}
