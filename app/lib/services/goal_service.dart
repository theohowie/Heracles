// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **目标模式（Goal Mode）** —— 2026-12-01 用户七问驱动的设计。
//
// ## 为什么需要这个文件（上一版的错误）
//
// 上一版"目标"只是把「本次任务目标：…」拼在每条消息前面 —— 那不是目标模式：
// 没有完成判据、没有分步、没有状态机、不能暂停/续轮/修改。用户逐条追问后
// 明确要的是**有状态、可判定、可续跑**的目标。
//
// ## 语义（与用户七问一一对应）
//
// | 问题 | 实现 |
// |---|---|
// | 完成依据 | [SessionGoal.criteria]（可验证条目）+ 模型每轮输出的
// |          | `GOAL_STATUS: DONE|CONTINUE|BLOCKED` 与 `GOAL_EVIDENCE:` |
// | 没完成   | CONTINUE 且 pendingRounds>0 ⇒ 自动续轮；预算尽 ⇒ paused |
// | 分步     | [SessionGoal.steps]，第一轮必须先出步骤，未全 done 不许 DONE |
// | 自主激活 | status==active 即激活：每条消息/每次续轮都注入目标上下文 |
// | 中途修改 | [SessionGoal.withObjective]（重置步骤与轮次，保留历史轮数） |
// | 暂停     | status=paused ⇒ 不注入、不续轮 |
// | 删除     | 从存储移除（本文件不持有生命周期，由调用方删） |
//
// ## 关键纪律
//
// · **DONE 必须有证据**：`GOAL_EVIDENCE` 为空时按 CONTINUE 处理（模型不许自嗨）。
// · **步骤未完成不许 DONE**：有未 done 的 step 时，DONE 降级为 CONTINUE。
// · 一切判定都是**结构化解析**，不靠自然语言猜测。

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 目标状态。
enum GoalStatus {
  /// 进行中：注入上下文 + 允许自动续轮。
  active,

  /// 已暂停：不注入、不续轮（用户 `/goal resume` 恢复）。
  paused,

  /// 已完成：模型给出 DONE 且有证据，且步骤全完成。
  done,

  /// 已取消：用户删除/放弃（与 paused 区分：paused 还会回来）。
  cancelled,
}

/// 目标里的一步。
class GoalStep {
  const GoalStep({required this.text, this.done = false});

  final String text;
  final bool done;

  /// 复制当前步骤并按需更新完成状态。
  GoalStep copyWith({bool? done}) =>
      GoalStep(text: text, done: done ?? this.done);

  /// 序列化为 JSON 映射。
  Map<String, Object?> toJson() => {'text': text, 'done': done};

  /// 从原始 JSON 对象反序列化步骤，非法或空文本返回 null。
  static GoalStep? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final text = (raw['text'] as String?)?.trim();
    if (text == null || text.isEmpty) return null;
    return GoalStep(text: text, done: (raw['done'] as bool?) ?? false);
  }
}

/// 会话级目标（持久化到 SharedPreferences，按 sessionId）。
class SessionGoal {
  const SessionGoal({
    required this.objective,
    this.status = GoalStatus.active,
    this.criteria = const [],
    this.steps = const [],
    this.roundsUsed = 0,
    this.maxRounds = defaultMaxRounds,
    this.lastEvidence = '',
    this.blockedReason = '',
  });

  /// 默认自主轮次上限（与"最大轮次"设置分开：这是**目标续轮**的预算）。
  static const int defaultMaxRounds = 8;

  /// 目标正文（用户原话，不改写）。
  final String objective;
  final GoalStatus status;

  /// 完成判据（可验证条目）。空 = 尚未定义（第一轮要求模型给出）。
  final List<String> criteria;

  /// 分步（第一轮由模型给出，之后每轮回报进度）。
  final List<GoalStep> steps;

  final int roundsUsed;
  final int maxRounds;

  /// 上一轮模型给的证据（用于界面展示"凭什么说完成"）。
  final String lastEvidence;

  /// BLOCKED 时的人话原因（为什么走不下去）。
  final String blockedReason;

  /// 目标是否处于进行中状态。
  bool get isActive => status == GoalStatus.active;

  /// 目标是否处于暂停状态。
  bool get isPaused => status == GoalStatus.paused;

  /// 目标是否已完成。
  bool get isDone => status == GoalStatus.done;

  /// **已完成步骤数**（只数 `done == true`）。
  int get doneSteps => steps.where((s) => s.done).length;

  /// **进行中的步骤下标**（0 起）；-1 = 没有进行中的步骤。
  ///
  /// 语义（2026-12-04 用户要求「几项进行中 / 几项待处理 / 几项已完成」）：
  /// · 目标只有在 [isActive] 时才会"在跑" ⇒ 第一项**未完成**的步骤就是进行中；
  /// · 暂停 / 完成 / 没有未完成步骤 ⇒ 没有进行中。
  ///
  /// 这是**派生状态**，不新增持久化字段：`GOAL_STEPS` 协议只报每个步骤
  /// 完成与否，模型没在 wire 上区分"进行中"，所以只能按顺序推。
  int get activeStepIndex {
    if (!isActive) return -1;
    for (var i = 0; i < steps.length; i++) {
      if (!steps[i].done) return i;
    }
    return -1;
  }

  /// **进行中步骤数**（0 或 1）。
  int get activeSteps => activeStepIndex >= 0 ? 1 : 0;

  /// **待处理（未开始）步骤数** = 所有未完成 − 进行中的那 1 项。
  int get pendingSteps {
    final left = steps.where((s) => !s.done).length;
    return left - activeSteps;
  }

  /// 是否已有可分步展示的步骤。
  bool get hasSteps => steps.isNotEmpty;

  /// 剩余可用的自动续轮次数。
  int get pendingRounds => (maxRounds - roundsUsed).clamp(0, maxRounds);

  /// 是否还能自动续轮。
  bool get canAutoContinue => isActive && pendingRounds > 0;

  /// 步骤是否全完成（没有步骤 ⇒ 视为"未分步"，也算没完成）。
  bool get stepsAllDone => steps.isNotEmpty && steps.every((s) => s.done);

  /// 复制当前目标并按需覆盖指定字段。
  SessionGoal copyWith({
    String? objective,
    GoalStatus? status,
    List<String>? criteria,
    List<GoalStep>? steps,
    int? roundsUsed,
    int? maxRounds,
    String? lastEvidence,
    String? blockedReason,
  }) =>
      SessionGoal(
        objective: objective ?? this.objective,
        status: status ?? this.status,
        criteria: criteria ?? this.criteria,
        steps: steps ?? this.steps,
        roundsUsed: roundsUsed ?? this.roundsUsed,
        maxRounds: maxRounds ?? this.maxRounds,
        lastEvidence: lastEvidence ?? this.lastEvidence,
        blockedReason: blockedReason ?? this.blockedReason,
      );

  /// 修改目标：换 objective、重置步骤/轮次/证据，状态回到 active。
  SessionGoal withObjective(String next) => SessionGoal(
        objective: next,
        status: GoalStatus.active,
        maxRounds: maxRounds,
      );

  /// 序列化为 JSON 映射。
  Map<String, Object?> toJson() => {
        'objective': objective,
        'status': status.name,
        'criteria': criteria,
        'steps': steps.map((s) => s.toJson()).toList(),
        'roundsUsed': roundsUsed,
        'maxRounds': maxRounds,
        'lastEvidence': lastEvidence,
        'blockedReason': blockedReason,
      };

  /// 编码为 JSON 字符串以便持久化。
  String encode() => jsonEncode(toJson());

  /// 从持久化字符串解码会话目标，损坏或缺失时返回 null。
  static SessionGoal? decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return null;
      final objective = (m['objective'] as String?)?.trim() ?? '';
      if (objective.isEmpty) return null;
      final statusName = (m['status'] as String?) ?? 'active';
      final status = GoalStatus.values.firstWhere(
        (s) => s.name == statusName,
        orElse: () => GoalStatus.active,
      );
      final criteriaRaw = m['criteria'];
      final stepsRaw = m['steps'];
      return SessionGoal(
        objective: objective,
        status: status,
        criteria: [
          if (criteriaRaw is List)
            ...criteriaRaw
                .whereType<String>()
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty),
        ],
        steps: [
          if (stepsRaw is List)
            ...stepsRaw.map(GoalStep.fromJson).whereType<GoalStep>(),
        ],
        roundsUsed: (m['roundsUsed'] as num?)?.toInt() ?? 0,
        maxRounds: (m['maxRounds'] as num?)?.toInt() ?? defaultMaxRounds,
        lastEvidence: (m['lastEvidence'] as String?) ?? '',
        blockedReason: (m['blockedReason'] as String?) ?? '',
      );
    } catch (_) {
      return null; // 坏数据当没有目标（绝不半信半疑地用半截状态）
    }
  }
}

/// 模型每轮给出的目标判定（`GOAL_STATUS` + `GOAL_EVIDENCE`）。
class GoalDirective {
  const GoalDirective({
    required this.status,
    required this.evidence,
    this.criteria = const [],
    this.steps = const [],
    this.blockedReason = '',
  });

  final GoalStatus status;
  final String evidence;

  /// 模型给出/更新的完成判据（第一轮通常在这里给）。
  final List<String> criteria;

  /// 模型回报的步骤（`[x] 已完成` / `[ ] 未完成`）。
  final List<GoalStep> steps;

  final String blockedReason;
}

/// 从模型输出里解析目标判定（**纯函数**，单测覆盖）。
///
/// 约定（写进注入提示，模型必须遵守）：
/// ```
/// GOAL_STATUS: CONTINUE
/// GOAL_EVIDENCE: <引用工具结果/文件/测试输出>
/// GOAL_CRITERIA: a | b | c          （可选，第一轮给）
/// GOAL_STEPS: [x] 步骤一 | [ ] 步骤二  （可选，回报进度）
/// GOAL_BLOCKED: <为什么走不下去>      （仅 BLOCKED 时）
/// ```
/// 找不到 `GOAL_STATUS` ⇒ 返回 null（本轮没有判定，按"未完成"处理）。
GoalDirective? parseGoalDirective(String text) {
  final lines = text.split('\n');
  String? statusRaw;
  var evidence = '';
  var blocked = '';
  final criteria = <String>[];
  final steps = <GoalStep>[];

  for (final raw in lines) {
    final line = raw.trim();
    // 允许 markdown 装饰（`**GOAL_STATUS:** …` / 列表前缀）
    final cleaned = line
        .replaceAll(RegExp(r'^[-*>\s]+'), '')
        .replaceAll('**', '')
        .replaceAll('`', '');
    final upper = cleaned.toUpperCase();
    String valueOf(String key) => cleaned.length > key.length
        ? cleaned.substring(key.length).trim()
        : '';

    if (upper.startsWith('GOAL_STATUS:')) {
      statusRaw = valueOf('GOAL_STATUS:').toUpperCase();
    } else if (upper.startsWith('GOAL_EVIDENCE:')) {
      evidence = valueOf('GOAL_EVIDENCE:');
    } else if (upper.startsWith('GOAL_BLOCKED:')) {
      blocked = valueOf('GOAL_BLOCKED:');
    } else if (upper.startsWith('GOAL_CRITERIA:')) {
      for (final part in valueOf('GOAL_CRITERIA:').split('|')) {
        final t = part.trim();
        if (t.isNotEmpty) criteria.add(t);
      }
    } else if (upper.startsWith('GOAL_STEPS:')) {
      for (final part in valueOf('GOAL_STEPS:').split('|')) {
        var t = part.trim();
        if (t.isEmpty) continue;
        var done = false;
        if (t.startsWith('[x]') || t.startsWith('[X]')) {
          done = true;
          t = t.substring(3).trim();
        } else if (t.startsWith('[ ]')) {
          t = t.substring(3).trim();
        }
        if (t.isNotEmpty) steps.add(GoalStep(text: t, done: done));
      }
    }
  }

  if (statusRaw == null) return null;
  final status = switch (statusRaw) {
    'DONE' || 'COMPLETE' || 'COMPLETED' => GoalStatus.done,
    'BLOCKED' || 'STUCK' => GoalStatus.paused,
    _ => GoalStatus.active,
  };
  return GoalDirective(
    status: status,
    evidence: evidence,
    criteria: criteria,
    steps: steps,
    blockedReason: blocked,
  );
}

/// **从被注入过的消息文本里还原用户原话**（2026-12-01）。
///
/// ## 为什么需要它
///
/// 会话落盘存的是**发给模型的那份 wire 文本**（Kotlin 侧按实际请求记录）：
/// · 目标模式会前置一大段 `## 当前任务目标 …`
/// · `/技能名` 会前置 `## 本轮使用技能 …`
/// · `/plan` 会被包成「请先给出完成这件事的计划…要求：X」
///
/// 于是**重开会话/重新读回历史**时，那条用户消息的正文变成了注入模板 ——
/// 真机表现就是「目标完成后，用户发的气泡没了」（上一版直接隐藏了它）。
///
/// 正确做法是**还原**：把注入块剥掉、保留/重建用户原话；
/// 只有确实还原不出原话时（老脏数据）才返回 null 交给调用方跳过。
///
/// 返回 null = 这条记录没有可展示的用户原话（应跳过）。
String? recoverUserText(String raw) {
  var t = raw.trimLeft();
  if (t.isEmpty) return null;

  // ---- 目标模式注入：`## 当前任务目标 …` + `---` + 用户原话 ----
  if (t.startsWith('## 当前任务目标')) {
    final sep = t.indexOf('\n---\n');
    if (sep < 0) return null;
    final rest = t.substring(sep + 5).trim();
    return rest.isEmpty ? null : rest;
  }

  // ---- 技能注入：`## 本轮使用技能 …` + 技能全文 + `---` + 用户要求 ----
  if (t.startsWith('## 本轮使用技能')) {
    final sep = t.lastIndexOf('\n---\n');
    if (sep < 0) return null;
    final head = t.substring(0, sep);
    final skillName = RegExp(r'## 本轮使用技能：(\S+)').firstMatch(head)?.group(1);
    final rest = t.substring(sep + 5).trim();
    if (skillName == null) return rest.isEmpty ? null : rest;
    // 还原成用户实际下的命令：`/技能名 要求`
    return rest.isEmpty ? '/$skillName' : '/$skillName $rest';
  }

  // ---- `/plan` 的包装提示：还原成 `/plan 要求` ----
  const planPrefix = '请先给出完成这件事的计划（用 write_todos 记录），再开始执行。';
  if (t.startsWith(planPrefix)) {
    final rest = t.substring(planPrefix.length).trim();
    if (rest.startsWith('要求：')) {
      final ask = rest.substring('要求：'.length).trim();
      return ask.isEmpty ? '/plan' : '/plan $ask';
    }
    return '/plan';
  }

  return t;
}

/// **从展示文本里去掉 `GOAL_*` 指令行**（它们是给状态机读的，不该出现在气泡里）。
String stripGoalDirective(String text) {
  final kept = <String>[];
  for (final raw in text.split('\n')) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'^[-*>\s]+'), '')
        .replaceAll('**', '')
        .replaceAll('`', '');
    if (cleaned.toUpperCase().startsWith('GOAL_STATUS:') ||
        cleaned.toUpperCase().startsWith('GOAL_EVIDENCE:') ||
        cleaned.toUpperCase().startsWith('GOAL_STEPS:') ||
        cleaned.toUpperCase().startsWith('GOAL_CRITERIA:') ||
        cleaned.toUpperCase().startsWith('GOAL_BLOCKED:')) {
      continue;
    }
    kept.add(raw);
  }
  // 去掉尾部空行/分隔线
  while (kept.isNotEmpty && kept.last.trim().isEmpty) {
    kept.removeLast();
  }
  while (kept.isNotEmpty && RegExp(r'^-{3,}$').hasMatch(kept.last.trim())) {
    kept.removeLast();
    while (kept.isNotEmpty && kept.last.trim().isEmpty) {
      kept.removeLast();
    }
  }
  return kept.join('\n').trimRight();
}
/// **把模型判定应用到目标上** —— 状态机就这一处（纯函数，可单测）。
///
/// 规则（用户七问的直接答案）：
/// 1. `DONE` **必须**有证据，否则降级为 CONTINUE；
/// 2. `DONE` 时步骤必须全完成（有步骤但未全完成 ⇒ 降级 CONTINUE）；
/// 3. `BLOCKED` ⇒ paused（原因写入 blockedReason，界面可展示/继续）；
/// 4. CONTINUE ⇒ 轮次 +1；轮次用尽 ⇒ paused（预算尽，需用户决定）。
SessionGoal applyGoalDirective(SessionGoal goal, GoalDirective? directive) {
  final nextCriteria = (directive?.criteria.isNotEmpty ?? false)
      ? directive!.criteria
      : goal.criteria;
  final nextSteps = (directive?.steps.isNotEmpty ?? false)
      ? directive!.steps
      : goal.steps;

  // 没有判定 ⇒ 视为"还在进行中"，只累加轮次
  if (directive == null) {
    final used = goal.roundsUsed + 1;
    return goal.copyWith(
      roundsUsed: used,
      criteria: nextCriteria,
      steps: nextSteps,
      status: used >= goal.maxRounds ? GoalStatus.paused : goal.status,
      blockedReason: used >= goal.maxRounds ? '轮次预算用尽，等你决定' : '',
    );
  }

  final evidence = directive.evidence.trim();

  if (directive.status == GoalStatus.done) {
    final hasEvidence = evidence.isNotEmpty;
    final stepsOk = nextSteps.isEmpty || nextSteps.every((s) => s.done);
    if (hasEvidence && stepsOk) {
      return goal.copyWith(
        criteria: nextCriteria,
        steps: nextSteps,
        roundsUsed: goal.roundsUsed + 1,
        status: GoalStatus.done,
        lastEvidence: evidence,
        blockedReason: '',
      );
    }
    // 证据/步骤不满足 ⇒ **不许判完成**，按继续处理
    final used = goal.roundsUsed + 1;
    return goal.copyWith(
      criteria: nextCriteria,
      steps: nextSteps,
      roundsUsed: used,
      status: used >= goal.maxRounds ? GoalStatus.paused : GoalStatus.active,
      lastEvidence: evidence,
      blockedReason: !hasEvidence
          ? '模型声称完成但没有给出证据，已按"未完成"处理'
          : '还有步骤未完成，已按"未完成"处理',
    );
  }

  if (directive.status == GoalStatus.paused) {
    // BLOCKED：转暂停，保留原因（不是失败，是"需要人决定"）
    return goal.copyWith(
      criteria: nextCriteria,
      steps: nextSteps,
      status: GoalStatus.paused,
      lastEvidence: evidence,
      blockedReason: directive.blockedReason.isNotEmpty
          ? directive.blockedReason
          : (evidence.isNotEmpty ? evidence : '模型报告无法继续'),
    );
  }

  final used = goal.roundsUsed + 1;
  return goal.copyWith(
    criteria: nextCriteria,
    steps: nextSteps,
    roundsUsed: used,
    status: used >= goal.maxRounds ? GoalStatus.paused : GoalStatus.active,
    lastEvidence: evidence,
    blockedReason: used >= goal.maxRounds ? '轮次预算用尽，等你决定' : '',
  );
}

/// **目标步骤计数的一行文案**（2026-12-04 用户要求）。
///
/// 用户原话：「目标任务分解成多步，几项进行中，几项待处理，几项已完成」。
/// 没有步骤 ⇒ 返回空串（UI 不渲染空计数行，不写"0 项"这种噪音）。
///
/// 放在这里而不是 UI 里：`/goal status`（文本）、目标条（胶囊）、目标操作
/// 面板三处必须**同一个口径**，不允许各拼一份。
String goalStepProgressLabel(SessionGoal g) {
  if (!g.hasSteps) return '';
  return '进行中 ${g.activeSteps} · 待处理 ${g.pendingSteps} · 已完成 ${g.doneSteps}';
}

/// **目标上下文注入文本**（发给模型的那份，**不进用户气泡**）。
///
/// 只描述"现在是什么状态、这轮要交付什么"，不写鼓励话（AGENTS：不要说明性文案）。
String buildGoalPrompt(SessionGoal goal, {int round = 0}) {
  final b = StringBuffer()
    ..writeln('## 当前任务目标（Goal Mode，状态：${_statusLabel(goal.status)}）')
    ..writeln('目标：${goal.objective}')
    ..writeln('轮次：${goal.roundsUsed}/${goal.maxRounds}');
  if (goal.criteria.isNotEmpty) {
    b.writeln('完成判据（全部满足才算完成）：');
    for (final c in goal.criteria) {
      b.writeln('- $c');
    }
  } else {
    b.writeln('完成判据：**尚未定义** —— 本轮必须先给出可验证的判据'
        '（GOAL_CRITERIA，用 | 分隔）。');
  }
  if (goal.steps.isNotEmpty) {
    b.writeln('步骤进度：');
    for (final s in goal.steps) {
      b.writeln('- ${s.done ? '[x]' : '[ ]'} ${s.text}');
    }
  } else {
    b.writeln('步骤：**尚未拆分** —— 本轮先给步骤（GOAL_STEPS，用 | 分隔）。');
  }
  if (goal.blockedReason.isNotEmpty) {
    b.writeln('上次卡点：${goal.blockedReason}');
  }
  b
    ..writeln()
    ..writeln('本轮结束**必须**在回复最后输出（逐行，不要加别的修饰）：')
    ..writeln('GOAL_STATUS: CONTINUE | DONE | BLOCKED')
    ..writeln('GOAL_EVIDENCE: <支撑判定的证据：工具结果/文件路径/测试输出>')
    ..writeln('GOAL_STEPS: [x] 已完成的步骤 | [ ] 未完成的步骤')
    ..writeln('GOAL_BLOCKED: <仅 BLOCKED 时写原因>')
    ..writeln('（DONE 必须有证据，且步骤全完成；否则会被判为未完成。）');
  return b.toString();
}

/// 将目标状态映射为中文展示标签。
String _statusLabel(GoalStatus s) => switch (s) {
      GoalStatus.active => '进行中',
      GoalStatus.paused => '已暂停',
      GoalStatus.done => '已完成',
      GoalStatus.cancelled => '已取消',
    };

/// 目标存储（按会话持久化）。
///
/// 键：`session_goal_v2.<sessionId>`（v2：与上一版纯字符串目标不兼容，
/// 老键 `session_goal_v1.*` 直接弃用 —— 读旧值得到 null 即"没有目标"，
/// 不会把老格式误解析成新状态机）。
class GoalStore {
  const GoalStore();

  static const String _prefix = 'session_goal_v2';

  /// 生成指定会话对应的持久化存储键名。
  String _key(String sessionId) => '$_prefix.$sessionId';

  /// 按会话读取并解码持久化目标，异常或不存在时返回 null。
  Future<SessionGoal?> load(String sessionId) async {
    if (sessionId.isEmpty) return null;
    try {
      final p = await SharedPreferences.getInstance();
      return SessionGoal.decode(p.getString(_key(sessionId)));
    } catch (_) {
      return null;
    }
  }

  /// 保存或清除指定会话的持久化目标。
  Future<void> save(String sessionId, SessionGoal? goal) async {
    if (sessionId.isEmpty) return;
    try {
      final p = await SharedPreferences.getInstance();
      if (goal == null) {
        await p.remove(_key(sessionId));
      } else {
        await p.setString(_key(sessionId), goal.encode());
      }
    } catch (_) {
      // 存不进去不影响本轮（只是重开 App 会丢）
    }
  }
}