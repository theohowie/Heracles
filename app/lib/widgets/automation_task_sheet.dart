// **新建/编辑自动化任务的上拉表单**（2026-12-02 重做）。
//
// ## 用户定的任务模型（原话整理）
//
// > 要填写一个任务名称；然后你希望赫拉克勒斯去做什么；然后这个在哪个仓库、
// > 在哪个工作区；然后执行时间——重复每天/每周/每月/按间隔，然后填个时间；
// > 或者下面再选一个选项，说每次运行的时候都开启一个新的会话（可选）；
// > 还要确认他的模型选的是哪个；有效期可以选择什么时候开始、什么时候结束
// > （选日期），不填就是长期有效。
//
// 所以一条任务 = 名称 + 提示词 + 工作区 + 模型 + 执行时间 + 有效期(可选)
//                + 每次开新会话(可选)。
//
// 表单校验放在这里（返回 null 前把原因写在表单里），保存由调用方落库 ——
// 本组件**不碰通道**，方便 widget 测试。
library;

import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../models/settings.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/elastic_switch.dart';
import '../widgets/bw_approval.dart';
import '../widgets/h_ui/h_ui.dart';
import '../widgets/settings_kit.dart';

/// 执行时间的重复方式。
enum AutomationRepeat { daily, weekly, monthly, interval }

class AutomationTaskSheetResult {
  const AutomationTaskSheetResult(this.task);
  final Map<String, dynamic> task;
}

/// 弹出表单；用户取消返回 null。
Future<Map<String, dynamic>?> showAutomationTaskSheet(
  BuildContext context, {
  required List<Map<String, dynamic>> workspaces,
  required List<ModelProviderConfig> providers,
  String? defaultWorkspacePath,
  Map<String, dynamic>? initial,
}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    enableDrag: false,
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => AutomationTaskForm(
      workspaces: workspaces,
      providers: providers,
      defaultWorkspacePath: defaultWorkspacePath,
      initial: initial,
    ),
  );
}

/// 表单本体（公开：widget 测试直接泵它）。
class AutomationTaskForm extends StatefulWidget {
  const AutomationTaskForm({
    super.key,
    required this.workspaces,
    required this.providers,
    this.defaultWorkspacePath,
    this.initial,
  });

  /// 可选工作区（`[{path,name}]`）。
  final List<Map<String, dynamic>> workspaces;

  /// 可选模型（已配置 Key 的 provider）。
  final List<ModelProviderConfig> providers;

  final String? defaultWorkspacePath;
  final Map<String, dynamic>? initial;

  @override
  State<AutomationTaskForm> createState() => _AutomationTaskFormState();
}

class _AutomationTaskFormState extends State<AutomationTaskForm> {
  late final TextEditingController _title;
  late final TextEditingController _prompt;
  late final TextEditingController _timeOfDay;
  late final TextEditingController _dayOfMonth;
  late final TextEditingController _interval;
  late final TextEditingController _startDate;
  late final TextEditingController _endDate;

  late AutomationRepeat _repeat;
  late int _weekday; // 1=周一 … 7=周日
  String _workspacePath = '';
  String _providerId = '';
  bool _newSessionPerRun = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final t = widget.initial ?? const <String, dynamic>{};
    _title = TextEditingController(text: (t['title'] as String?) ?? '');
    _prompt = TextEditingController(text: (t['prompt'] as String?) ?? '');
    _timeOfDay =
        TextEditingController(text: (t['timeOfDay'] as String?) ?? '09:00');
    _dayOfMonth =
        TextEditingController(text: '${(t['dayOfMonth'] as num?)?.toInt() ?? 1}');
    _interval = TextEditingController(
        text: '${(t['intervalMinutes'] as num?)?.toInt() ?? 60}');
    _startDate = TextEditingController(text: _fmtDate(t['startAtMs']));
    _endDate = TextEditingController(text: _fmtDate(t['endAtMs']));

    _repeat = switch ((t['schedule'] as String?) ?? 'daily') {
      'weekly' => AutomationRepeat.weekly,
      'monthly' => AutomationRepeat.monthly,
      'interval' => AutomationRepeat.interval,
      _ => AutomationRepeat.daily,
    };
    _weekday = (t['weekday'] as num?)?.toInt() ?? 1;
    if (_weekday < 1 || _weekday > 7) _weekday = 1;
    _newSessionPerRun = t['newSessionPerRun'] == true;

    // 默认选中：任务里记的 > 默认工作区 > 第一个；模型同理
    _workspacePath = (t['workspacePath'] as String?) ??
        widget.defaultWorkspacePath ??
        (widget.workspaces.isNotEmpty
            ? (widget.workspaces.first['path'] as String? ?? '')
            : '');
    _providerId = (t['providerId'] as String?) ??
        (widget.providers.isNotEmpty ? widget.providers.first.id : '');
  }

  @override
  void dispose() {
    for (final c in [
      _title,
      _prompt,
      _timeOfDay,
      _dayOfMonth,
      _interval,
      _startDate,
      _endDate,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _fmtDate(Object? ms) {
    final n = ms is num ? ms.toInt() : int.tryParse('${ms ?? ''}');
    if (n == null || n <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(n);
    return '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
  }

  void _submit() {
    final title = _title.text.trim();
    final prompt = _prompt.text.trim();
    if (title.isEmpty || prompt.isEmpty) {
      setState(() => _error = '任务名称和「让它做什么」都要填');
      return;
    }
    if (_workspacePath.trim().isEmpty) {
      setState(() => _error = '请选择工作区');
      return;
    }
    if (_providerId.trim().isEmpty) {
      setState(() => _error = '请选择模型');
      return;
    }

    // 时间/间隔校验
    String? timeOfDay;
    int? dayOfMonth;
    int? intervalMinutes;
    if (_repeat == AutomationRepeat.interval) {
      final v = int.tryParse(_interval.text.trim()) ?? 0;
      if (v <= 0) {
        setState(() => _error = '间隔必须是正整数分钟');
        return;
      }
      intervalMinutes = v;
    } else {
      final t = _timeOfDay.text.trim();
      if (!RegExp(r'^([01]?\d|2[0-3]):[0-5]\d$').hasMatch(t)) {
        setState(() => _error = '时间格式应为 HH:mm（例如 09:30）');
        return;
      }
      timeOfDay = t.padLeft(5, '0');
      if (_repeat == AutomationRepeat.monthly) {
        final d = int.tryParse(_dayOfMonth.text.trim()) ?? 0;
        if (d < 1 || d > 31) {
          setState(() => _error = '每月几号必须是 1 到 31');
          return;
        }
        dayOfMonth = d;
      }
    }

    final startMs = _parseDate(_startDate.text.trim(), endOfDay: false);
    final endMs = _parseDate(_endDate.text.trim(), endOfDay: true);
    if (startMs == -1 || endMs == -1) {
      setState(() => _error = '日期格式应为 YYYY-MM-DD（留空表示不限制）');
      return;
    }
    if (startMs > 0 && endMs > 0 && endMs < startMs) {
      setState(() => _error = '结束日期不能早于开始日期');
      return;
    }

    final task = <String, dynamic>{
      'id': (widget.initial?['id'] as String?) ??
          'auto-${DateTime.now().millisecondsSinceEpoch}',
      'title': title,
      'prompt': prompt,
      'workspacePath': _workspacePath,
      'providerId': _providerId,
      'schedule': switch (_repeat) {
        AutomationRepeat.daily => 'daily',
        AutomationRepeat.weekly => 'weekly',
        AutomationRepeat.monthly => 'monthly',
        AutomationRepeat.interval => 'interval',
      },
      'timeOfDay': ?timeOfDay,
      if (_repeat == AutomationRepeat.weekly) 'weekday': _weekday,
      'dayOfMonth': ?dayOfMonth,
      'intervalMinutes': ?intervalMinutes,
      if (startMs > 0) 'startAtMs': startMs,
      if (endMs > 0) 'endAtMs': endMs,
      'newSessionPerRun': _newSessionPerRun,
      'enabled': (widget.initial?['enabled'] as bool?) ?? true,
    };
    Navigator.of(context).pop(task);
  }

  /// 返回 0 = 留空；-1 = 格式错；否则毫秒时间戳。
  static int _parseDate(String raw, {required bool endOfDay}) {
    if (raw.isEmpty) return 0;
    final m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(raw);
    if (m == null) return -1;
    final y = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    final d = int.parse(m.group(3)!);
    final dt = endOfDay
        ? DateTime(y, mo, d, 23, 59, 59)
        : DateTime(y, mo, d);
    // 反向校验（DateTime 会把 2026-02-31 滚到 3 月）
    if (dt.year != y || dt.month != mo || dt.day != d) return -1;
    return dt.millisecondsSinceEpoch;
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final wsName = widget.workspaces
            .where((w) => w['path'] == _workspacePath)
            .map((w) => (w['name'] as String?) ?? _workspacePath)
            .firstOrNull ??
        '未选择';
    final providerLabel = widget.providers
            .where((p) => p.id == _providerId)
            .map((p) => '${p.name} · ${p.model}')
            .firstOrNull ??
        '未选择';

    // ★ 2026-12-03（用户报「自动化任务没有保存按钮」）：
    //   旧版在 `BwSheetShell` **里面**又套了一层
    //   `ConstrainedBox + SingleChildScrollView` —— 抽屉壳自己已经有一层
    //   滚动，内层滚动到尽头后**不会把拖动交给外层**：保存按钮被夹在
    //   两层之间，用户在表单上怎么拖都停在 y=1039/891 之外（真机同形）。
    //   现在只保留抽屉壳那**唯一**一层滚动，保存按钮一定能滚到。
    //   `maxHeightFactor` 给 0.88：这是长表单，不是列表抽屉。
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: BwSheetShell(
        onDismissRequest: () => Navigator.of(context).pop(),
        maxHeightFactor: 0.88,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              HSpace.lg, HSpace.sm, HSpace.lg, HSpace.xl),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(widget.initial == null ? '新建自动化任务' : '编辑自动化任务'),
                  style: TextStyle(
                      fontSize: kTitleSize,
                      fontWeight: FontWeight.w700,
                      color: h.text),
                ),
                const SizedBox(height: HSpace.md),
                HTextField(
                  key: const Key('automation-title'),
                  controller: _title,
                  label: tr('任务名称'),
                  hint: tr('例如：每日提交汇报'),
                ),
                const SizedBox(height: HSpace.md),
                HTextField(
                  key: const Key('automation-prompt'),
                  controller: _prompt,
                  label: tr('让它做什么'),
                  hint: tr('例如：汇总今天的提交并写进日报'),
                  maxLines: 3,
                ),
                const SizedBox(height: HSpace.md),

                // ---- 工作区 / 模型 ----
                const SettingsSectionLabel('运行位置'),
                SettingsGroupCard(children: [
                  SettingsRow(
                    key: const Key('automation-workspace'),
                    icon: AppIcons.folder,
                    title: tr('工作区'),
                    subtitle: wsName,
                    onTap: widget.workspaces.isEmpty
                        ? null
                        : () async => _pickWorkspace(context),
                    trailing: Icon(kSettingsChevron,
                        size: 16, color: h.textFaint),
                  ),
                  SettingsRow(
                    key: const Key('automation-provider'),
                    icon: AppIcons.settings,
                    title: tr('模型'),
                    subtitle: providerLabel,
                    onTap: widget.providers.isEmpty
                        ? null
                        : () async => _pickProvider(context),
                    trailing: Icon(kSettingsChevron,
                        size: 16, color: h.textFaint),
                  ),
                ]),

                // ---- 执行时间 ----
                const SettingsSectionLabel('执行时间'),
                SettingsGroupCard(children: [
                  for (final r in AutomationRepeat.values)
                    SettingsRow(
                      key: Key('automation-repeat-${r.name}'),
                      icon: _repeat == r ? AppIcons.check : AppIcons.clock,
                      title: _repeatLabel(r),
                      onTap: () => setState(() => _repeat = r),
                    ),
                ]),
                const SizedBox(height: HSpace.sm),
                if (_repeat == AutomationRepeat.interval)
                  HTextField(
                    key: const Key('automation-interval'),
                    controller: _interval,
                    keyboardType: TextInputType.number,
                    label: tr('间隔（分钟）'),
                    hint: tr('例如 60'),
                  )
                else ...[
                  HTextField(
                    key: const Key('automation-time'),
                    controller: _timeOfDay,
                    label: tr('时间'),
                    hint: tr('09:30（24 小时制）'),
                    suffix: HIconButton(
                      key: const Key('automation-time-picker'),
                      icon: AppIcons.clock,
                      size: 34,
                      iconSize: 18,
                      onPressed: () async {
                        final cur = tryParseHTime(_timeOfDay.text) ??
                            const TimeOfDay(hour: 9, minute: 0);
                        final picked = await showHTimePicker(
                          context,
                          initialTime: cur,
                          title: tr('执行时间'),
                        );
                        if (picked != null && mounted) {
                          setState(() => _timeOfDay.text = formatHTime(picked));
                        }
                      },
                    ),
                  ),
                  if (_repeat == AutomationRepeat.weekly) ...[
                    const SizedBox(height: HSpace.sm),
                    _weekdayPicker(h),
                  ],
                  if (_repeat == AutomationRepeat.monthly) ...[
                    const SizedBox(height: HSpace.sm),
                    HTextField(
                      key: const Key('automation-day-of-month'),
                      controller: _dayOfMonth,
                      keyboardType: TextInputType.number,
                      label: tr('每月几号'),
                      hint: tr('1-31'),
                    ),
                  ],
                ],

                // ---- 有效期 ----
                const SettingsSectionLabel('有效期（留空＝长期有效）'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 0),
                  child: Column(children: [
                    HTextField(
                      key: const Key('automation-start-date'),
                      controller: _startDate,
                      label: tr('开始日期'),
                      hint: tr('2026-12-01'),
                      suffix: HIconButton(
                        key: const Key('automation-start-date-picker'),
                        icon: AppIcons.clock,
                        size: 34,
                        iconSize: 18,
                        onPressed: () async {
                          final cur = tryParseHDate(_startDate.text) ??
                              DateTime.now();
                          final picked = await showHDatePicker(
                            context,
                            initialDate: cur,
                            title: tr('开始日期'),
                          );
                          if (picked != null && mounted) {
                            setState(
                                () => _startDate.text = formatHDate(picked));
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: HSpace.sm),
                    HTextField(
                      key: const Key('automation-end-date'),
                      controller: _endDate,
                      label: tr('结束日期'),
                      hint: tr('2027-01-31'),
                      suffix: HIconButton(
                        key: const Key('automation-end-date-picker'),
                        icon: AppIcons.clock,
                        size: 34,
                        iconSize: 18,
                        onPressed: () async {
                          final cur = tryParseHDate(_endDate.text) ??
                              tryParseHDate(_startDate.text) ??
                              DateTime.now();
                          final picked = await showHDatePicker(
                            context,
                            initialDate: cur,
                            title: tr('结束日期'),
                          );
                          if (picked != null && mounted) {
                            setState(() => _endDate.text = formatHDate(picked));
                          }
                        },
                      ),
                    ),
                  ]),
                ),

                // ---- 每次运行开新会话 ----
                const SizedBox(height: HSpace.md),
                SettingsGroupCard(children: [
                  SettingsRow(
                    key: const Key('automation-new-session'),
                    icon: AppIcons.add,
                    title: tr('每次运行都开启新会话'),
                    onTap: () => setState(
                        () => _newSessionPerRun = !_newSessionPerRun),
                    trailing: ElasticSwitch(
                      key: const Key('automation-new-session-switch'),
                      value: _newSessionPerRun,
                      onChanged: (v) =>
                          setState(() => _newSessionPerRun = v),
                    ),
                  ),
                ]),

                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: HSpace.sm),
                    child: Text(
                      _error!,
                      key: const Key('automation-form-error'),
                      style: TextStyle(
                          fontSize: kBodySize, color: h.accent),
                    ),
                  ),
                const SizedBox(height: HSpace.lg),
                HButton(
                  key: const Key('automation-save'),
                  label: tr('保存'),
                  expand: true,
                  onPressed: _submit,
                ),
              ],
            ),
          ),
        ),
      );
  }

  String _repeatLabel(AutomationRepeat r) => switch (r) {
        AutomationRepeat.daily => tr('每天'),
        AutomationRepeat.weekly => tr('每周'),
        AutomationRepeat.monthly => tr('每月'),
        AutomationRepeat.interval => tr('按间隔'),
      };

  Widget _weekdayPicker(Hue h) {
    const labels = ['一', '二', '三', '四', '五', '六', '日'];
    return Wrap(
      spacing: 8,
      children: [
        for (var i = 1; i <= 7; i++)
          GestureDetector(
            key: Key('automation-weekday-$i'),
            onTap: () => setState(() => _weekday = i),
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _weekday == i ? h.text : Colors.transparent,
                border: Border.all(
                    color: _weekday == i ? h.text : h.border),
                borderRadius: BorderRadius.circular(HRadius.sm),
              ),
              child: Text(
                labels[i - 1],
                style: TextStyle(
                  fontSize: kBodySize,
                  color: _weekday == i ? h.bg : h.text,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _pickWorkspace(BuildContext context) async {
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => BwSheetShell(
        onDismissRequest: () => Navigator.of(ctx).pop(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              HSpace.lg, HSpace.sm, HSpace.lg, HSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final w in widget.workspaces) ...[
                HRadioOptionCard(
                  key: Key('automation-ws-${w['path']}'),
                  selected: w['path'] == _workspacePath,
                  title: (w['name'] as String?) ?? (w['path'] as String? ?? ''),
                  onTap: () => Navigator.of(ctx).pop(w),
                ),
                const SizedBox(height: HSpace.sm),
              ],
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    setState(() {
      _workspacePath = (picked['path'] as String?) ?? _workspacePath;
    });
  }

  Future<void> _pickProvider(BuildContext context) async {
    final picked = await showModalBottomSheet<ModelProviderConfig>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => BwSheetShell(
        onDismissRequest: () => Navigator.of(ctx).pop(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              HSpace.lg, HSpace.sm, HSpace.lg, HSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final p in widget.providers) ...[
                HRadioOptionCard(
                  key: Key('automation-provider-${p.id}'),
                  selected: p.id == _providerId,
                  title: p.name,
                  subtitle: p.model,
                  onTap: () => Navigator.of(ctx).pop(p),
                ),
                const SizedBox(height: HSpace.sm),
              ],
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    setState(() => _providerId = picked.id);
  }
}
