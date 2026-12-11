// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **输入框触发菜单**（2026-11-27 用户要求；2026-12-01 补技能分组）。
//
// ## 形态
//
// 菜单出现在**输入卡上方**：一行一个候选。
//
// ## 两类触发
//
// | 触发 | 数据源 | 选中后 |
// |---|---|---|
// | `@` | 工作区文件（递归 2 层） | 把 `@相对路径` 写进输入框（引用给模型看） |
// | `/`（词首） | 内置命令 + **技能名** | 写入 `/命令 ` 或 `/技能名 `；发送时执行 |
//
// ## 技能的分组（2026-12-01 用户要求）
//
// 「skill 要和上面的计划、目标、压缩之间有分割线。注明下方是技能。
//   分割线下小字右上角写清 skill」
// ⇒ 内置命令与技能之间画一条分割线，线下右上角用**分组标签**标注组名。
//   分组标签与设置页的 `_SectionLabel` 同一套样式（12/w600/dim/字距 0.6），
//   保持全 App 一致的"分组语言"。
//
// ## 为什么技能不放内置清单
//
// 用户明确：「/调用 skill 不是 /skill，而是 /skill名称」—— 技能是"动态清单"，
// 由上层（ChatScreen）从 SkillsService 加载后注入，内置清单里不写死。

import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';

/// 菜单里的一个候选项。
class InputMenuEntry {
  const InputMenuEntry({
    required this.id,
    required this.label,
    this.detail = '',
    this.icon,
    this.isDir = false,
  });

  /// 文件模式 = 相对路径；命令模式 = 命令 id（如 `compact` / 技能名）。
  final String id;
  final String label;

  /// 次要信息（文件大小 / 命令说明），只在有值时显示。
  final String detail;
  final IconData? icon;
  final bool isDir;
}

/// 斜杠命令（内置命令与技能共用这一种形状）。
class InputSlashCommand {
  const InputSlashCommand({
    required this.id,
    required this.label,
    required this.insert,
    this.detail = '',
  });

  /// 命令名（不含 `/`）；技能项 = 技能名。
  final String id;
  final String label;

  /// 选中后写进输入框的文本（多数带尾随空格，方便继续输入）。
  final String insert;

  /// 命令做什么 —— 只在菜单里显示一句，不写进输入框。
  final String detail;
}

/// 全 App 唯一的**内置**斜杠命令清单（技能不在这里，见文件头）。
const List<InputSlashCommand> kInputSlashCommands = [
  InputSlashCommand(
    id: 'plan',
    label: '计划',
    insert: '/plan ',
    detail: '先让模型列出计划再执行',
  ),
  InputSlashCommand(
    id: 'goal',
    label: '目标',
    insert: '/goal ',
    detail: '设定本次任务目标',
  ),
  InputSlashCommand(
    id: 'compact',
    label: '压缩',
    insert: '/compact',
    detail: '压缩当前会话上下文',
  ),
];

/// 输入卡上方的候选菜单。
///
/// 纯展示 + 点击回调：过滤与开关由 [InputBar] 管（它才知道光标位置）。
class InputMentionMenu extends StatelessWidget {
  const InputMentionMenu({
    super.key,
    required this.entries,
    required this.onPick,
    this.emptyHint,
    this.sectionStart,
    this.sectionLabel,
    this.maxHeight = 240,
  });

  final List<InputMenuEntry> entries;
  final ValueChanged<InputMenuEntry> onPick;
  final String? emptyHint;

  /// 从这个下标开始是**另一组**（技能组）。
  ///
  /// 用户要求「技能和上面的计划/目标/压缩之间有分割线」⇒ 在此下标前画线，
  /// 线下右上角标组名。null = 不分段。
  final int? sectionStart;

  /// 分段标签（如 `skill`），左上角小字。
  final String? sectionLabel;

  /// 菜单最大高度。
  ///
  /// 真机 1080×2400 + 键盘弹起时，240 会让「菜单 + 输入卡」底部溢出 10px；
  /// 由 InputBar 传入更保守的值（列表内部可滚动，不丢选项）。
  final double maxHeight;

  /// 是否需要分段：有技能组、且下标合法（0 / 末尾不画线）。
  bool get _hasDivider {
    final s = sectionStart;
    return s != null && s > 0 && s < entries.length;
  }

  /// 分割线 + 右对齐组名。
  Widget _sectionHeader(Hue h, String label) {
    return Column(
      key: const Key('input-menu-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: 1, color: h.border),
        Padding(
          padding: const EdgeInsets.fromLTRB(HSpace.md, 4, HSpace.md, 2),
          // 2026-12-01 用户纠正：标签放**左上角**（此前在右）。
          child: Text(
            label,
            key: const Key('input-menu-section-label'),
            textAlign: TextAlign.left,
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w600,
              color: h.textFaint,
              letterSpacing: 0.6,
            ),
          ),
        ),
      ],
    );
  }

  /// 构建输入框上方的候选菜单界面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Container(
      key: const Key('input-mention-menu'),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(HRadius.md),
        border: Border.all(color: h.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: h.dark ? 0.35 : 0.06),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        // 最高 ≈ 5 行，多了内部滚动（不把输入框顶飞）
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: entries.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: HSpace.md, vertical: HSpace.sm),
                child: Text(
                  emptyHint ?? tr('没有匹配项'),
                  style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                ),
              )
            : ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: entries.length + (_hasDivider ? 1 : 0),
                itemBuilder: (context, i) {
                  if (_hasDivider && i == sectionStart) {
                    return _sectionHeader(h, sectionLabel ?? '');
                  }
                  final index = _hasDivider && i > sectionStart! ? i - 1 : i;
                  final e = entries[index];
                  return IosTap(
                    onTap: () => onPick(e),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: HSpace.md, vertical: 9),
                      child: Row(
                        children: [
                          Icon(
                            e.icon ??
                                (e.isDir ? AppIcons.folder : AppIcons.file),
                            size: 17,
                            color: e.isDir ? h.textDim : h.textFaint,
                          ),
                          const SizedBox(width: HSpace.sm),
                          Expanded(
                            child: Text(
                              e.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: kBodySize,
                                color: h.text,
                              ),
                            ),
                          ),
                          // ★ 2026-11-27 真机修：detail 用 Flexible 让位，
                          //   label 优先完整显示（此前 `/goal` 被挤成 `/go…`）。
                          if (e.detail.isNotEmpty) ...[
                            const SizedBox(width: HSpace.sm),
                            Flexible(
                              child: Text(
                                e.detail,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                    fontSize: kBodySize, color: h.textFaint),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

/// 这段文本是不是**斜杠命令**（`/goal …`、`/技能名 …`）。
///
/// 2026-12-01 用户要求：「/goal 这些工具注明没有在用户气泡里面变成其他颜色？
/// 分不清楚啊」⇒ 命令气泡要有独立样式。判定放在这里（唯一口径）：
/// 首个 token 是 `/` + 字母数字/短横线 ⇒ 命令气泡。
///
/// 为什么用**文本形态**而不是在消息上存字段：历史消息落盘在宿主侧，
/// 加字段要改会话格式；而"/ 开头"本来就是命令的定义，读回后同样成立。
bool isSlashCommandText(String text) {
  final t = text.trimLeft();
  if (!t.startsWith('/')) return false;
  final first = t.split(RegExp(r'\s+')).first;
  // 允许中文技能名（如 /周报流程），但排除路径（/storage/emulated 含第二个 /）
  return RegExp(r'^/[^\s/]+$').hasMatch(first);
}
/// 光标前正在输入的"触发词"。
///
/// 返回 `(kind, query, start, end)`：`start..end` 是**要被替换掉的区间**
/// （含 `@` / `/`），`query` 是触发符后面已输入的部分（用于过滤）。
/// 不在触发态时返回 null。
class InputTrigger {
  const InputTrigger({
    required this.kind,
    required this.query,
    required this.start,
    required this.end,
  });

  final InputTriggerKind kind;
  final String query;
  final int start;
  final int end;

  /// 当前触发词是否为 `@` 文件引用。
  bool get isFile => kind == InputTriggerKind.file;

  /// 当前触发词是否为 `/` 斜杠命令。
  bool get isCommand => kind == InputTriggerKind.command;
}

enum InputTriggerKind { file, command }

/// 从"光标前文本"里识别触发词（`@` 文件 / `/` 命令）。
///
/// 规则：
/// · `@` —— 必须是**词首**（前一个字符是空白或没有），后面不能有空格；
/// · `/` —— 也允许**词首**（2026-11-30 用户反馈：「只有一个 / 会生效，第二个
///   至后面的就不生效了」）。只允许行首会把"第二条命令"彻底挡在门外；
///   URL 里的 `/` 仍然不会被误判 —— 它前面不是空白。
InputTrigger? detectInputTrigger(String text, int cursor) {
  final safeCursor = cursor.clamp(0, text.length);
  final before = text.substring(0, safeCursor);

  // ---- `@` 文件：从光标往前找到最近的词首 ----
  final at = before.lastIndexOf('@');
  if (at >= 0) {
    final prevOk = at == 0 || RegExp(r'\s').hasMatch(before[at - 1]);
    final tail = before.substring(at + 1);
    if (prevOk && !tail.contains(' ') && !tail.contains('\n')) {
      return InputTrigger(
        kind: InputTriggerKind.file,
        query: tail,
        start: at,
        end: safeCursor,
      );
    }
  }

  // ---- `/` 命令：取**最近的**一个 `/`，要求词首且后面还没空格 ----
  final slash = before.lastIndexOf('/');
  if (slash >= 0) {
    final prevOk = slash == 0 || RegExp(r'[\s\n]').hasMatch(before[slash - 1]);
    final tail = before.substring(slash + 1);
    if (prevOk && !tail.contains(' ') && !tail.contains('\n')) {
      return InputTrigger(
        kind: InputTriggerKind.command,
        query: tail,
        start: slash,
        end: safeCursor,
      );
    }
  }
  return null;
}

/// 一条消息解析后的命令结构（2026-11-30：支持一条消息里多条命令）。
class ParsedCommands {
  const ParsedCommands({
    required this.commands,
    required this.sawPlan,
    required this.planArg,
    required this.freeText,
  });

  /// 非 `/plan` 的命令行（按出现顺序；已 trim）。
  final List<String> commands;

  /// 出现过 `/plan`（它的参数要与剩余正文合并成同一轮请求）。
  final bool sawPlan;

  /// `/plan` 后面跟的参数（多行 `/plan` 会拼在一起）。
  final String planArg;

  /// 不是命令的行（用户的请求正文）。
  final String freeText;

  /// 是否既没有斜杠命令也没有正文内容。
  bool get isEmpty => commands.isEmpty && !sawPlan && freeText.isEmpty;
}

/// **按行拆分命令与正文**（`_runAgent` 用的就是这一份，别在页面里另写一套）。
///
/// 规则：
/// · 以 `/plan` 开头的行 ⇒ 记下参数，不算正文；
/// · 其他以 `/` 开头的行 ⇒ 视为命令（是否真认识由调用方判断）；
/// · 其余行 ⇒ 正文。
ParsedCommands parseCommandLines(String text) {
  final commands = <String>[];
  final free = <String>[];
  var sawPlan = false;
  var planArg = '';
  for (final line in text.split('\n')) {
    final t = line.trim();
    final lower = t.toLowerCase();
    if (lower == '/plan' || lower.startsWith('/plan ')) {
      sawPlan = true;
      final arg = t.substring('/plan'.length).trim();
      if (arg.isNotEmpty) {
        planArg = planArg.isEmpty ? arg : '$planArg $arg';
      }
      continue;
    }
    if (t.length > 1 && t.startsWith('/')) {
      commands.add(t);
      continue;
    }
    free.add(line);
  }
  return ParsedCommands(
    commands: commands,
    sawPlan: sawPlan,
    planArg: planArg,
    freeText: free.join('\n').trim(),
  );
}
