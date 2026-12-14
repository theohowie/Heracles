// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **新建 / 编辑自动化任务的上拉抽屉**（2026-12-08 严格对齐设计语言重做）。
//
// 设计规范：
// · 全抽屉内容统一 horizontal: 24，与 HSheet 标题及关闭按钮严格左右对齐；
// · 所有表单分区装在 HRadius.xl(24) 圆角卡片内，卡内输入项统一用 HTextField（上方自带标题）；
// · 提示词输入区复用主页 InputBar 同款「两层等宽 24 圆角错位托盘 + 纯白输入卡」形态，
//   底行保留「＋ / 模型胶囊 / 麦克风」（相对主页仅去掉审批盾与发送键），托盘下沿带为工作区选择；
// · 执行频率恢复 4 段滑轨：每天 / 每周 / 每月 / 按间隔，动态联动对应输入项；
// · 严守两级字号（kTitleSize / kBodySize），不写多余说明性文案。
library;

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:heracles_backend/heracles_backend.dart' show nextCronTime;

import '../i18n/l10n.dart';
import '../models/settings.dart';
import '../services/voice_input.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/elastic_switch.dart';
import '../theme/pressable.dart';
import '../widgets/bw_approval.dart';
import '../widgets/h_ui/h_ui.dart';

/// 执行时间的重复方式（5 档，与持久化字段 `schedule` 对齐，含 #16 Cron）。
enum AutomationRepeat { daily, weekly, monthly, interval, cron }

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
    barrierColor: HSheet.defaultBarrierColor,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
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

  /// 创建状态对象。
  @override
  State<AutomationTaskForm> createState() => _AutomationTaskFormState();
}

class _AutomationTaskFormState extends State<AutomationTaskForm> {
  late final TextEditingController _title;
  late final TextEditingController _prompt;
  late final TextEditingController _timeOfDay;
  late final TextEditingController _dayOfMonth;
  late final TextEditingController _interval;
  late final TextEditingController _cron;
  late final TextEditingController _startDate;
  late final TextEditingController _endDate;

  late AutomationRepeat _repeat;
  late int _weekday; // 1=周一 … 7=周日
  String _workspacePath = '';
  String _providerId = '';
  bool _newSessionPerRun = false;
  String? _error;

  /// 根据初始任务数据初始化各输入控制器与表单状态。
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
    _cron = TextEditingController(
        text: (t['cron'] as String?)?.trim().isNotEmpty == true
            ? (t['cron'] as String).trim()
            : '0 9 * * 1-5');
    _startDate = TextEditingController(text: _fmtDate(t['startAtMs']));
    _endDate = TextEditingController(text: _fmtDate(t['endAtMs']));

    _repeat = switch ((t['schedule'] as String?) ?? 'daily') {
      'weekly' => AutomationRepeat.weekly,
      'monthly' => AutomationRepeat.monthly,
      'interval' => AutomationRepeat.interval,
      'cron' => AutomationRepeat.cron,
      _ => AutomationRepeat.daily,
    };
    _weekday = (t['weekday'] as num?)?.toInt() ?? 1;
    if (_weekday < 1 || _weekday > 7) _weekday = 1;
    _newSessionPerRun = t['newSessionPerRun'] == true;

    _workspacePath = (t['workspacePath'] as String?) ??
        widget.defaultWorkspacePath ??
        (widget.workspaces.isNotEmpty
            ? (widget.workspaces.first['path'] as String? ?? '')
            : '');
    _providerId = (t['providerId'] as String?) ??
        (widget.providers.isNotEmpty ? widget.providers.first.id : '');
  }

  /// 释放表单中的所有文本控制器。
  @override
  void dispose() {
    for (final c in [
      _title,
      _prompt,
      _timeOfDay,
      _dayOfMonth,
      _interval,
      _cron,
      _startDate,
      _endDate,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// 将毫秒时间戳格式化为日期字符串，无效时返回空串。
  static String _fmtDate(Object? ms) {
    final n = ms is num ? ms.toInt() : int.tryParse('${ms ?? ''}');
    if (n == null || n <= 0) return '';
    return formatHDate(DateTime.fromMillisecondsSinceEpoch(n));
  }

  /// 校验表单输入并组装自动化任务数据返回给调用方。
  void _submit() {
    final title = _title.text.trim();
    final prompt = _prompt.text.trim();
    if (title.isEmpty || prompt.isEmpty) {
      setState(() => _error = '任务名称和提示词都要填');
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

    String? timeOfDay;
    int? dayOfMonth;
    int? intervalMinutes;
    String? cronExpr;
    if (_repeat == AutomationRepeat.interval) {
      final v = int.tryParse(_interval.text.trim()) ?? 0;
      if (v <= 0) {
        setState(() => _error = '间隔必须是正整数分钟');
        return;
      }
      intervalMinutes = v;
    } else if (_repeat == AutomationRepeat.cron) {
      final expr = _cron.text.trim();
      try {
        final next = nextCronTime(expr, DateTime.now());
        if (next == null) {
          setState(() => _error = 'Cron 表达式不会触发，请检查格式');
          return;
        }
      } on FormatException catch (e) {
        setState(() => _error = e.message);
        return;
      }
      cronExpr = expr;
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
      setState(() => _error = '日期格式应为 YYYY-MM-DD');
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
        AutomationRepeat.cron => 'cron',
      },
      'timeOfDay': ?timeOfDay,
      if (_repeat == AutomationRepeat.weekly) 'weekday': _weekday,
      'dayOfMonth': ?dayOfMonth,
      'intervalMinutes': ?intervalMinutes,
      'cron': ?cronExpr,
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
    final dt =
        endOfDay ? DateTime(y, mo, d, 23, 59, 59) : DateTime(y, mo, d);
    if (dt.year != y || dt.month != mo || dt.day != d) return -1;
    return dt.millisecondsSinceEpoch;
  }

  /// 弹出时间选择器并更新执行时间输入框。
  Future<void> _pickTime() async {
    final init =
        tryParseHTime(_timeOfDay.text) ?? const TimeOfDay(hour: 9, minute: 0);
    final picked = await showHTimePicker(
      context,
      initialTime: init,
      title: tr('执行时间'),
    );
    if (picked != null && mounted) {
      setState(() => _timeOfDay.text = formatHTime(picked));
    }
  }

  /// 弹出滚轮日期选择器并回填对应日期控制器。
  Future<void> _pickWheelDate(TextEditingController ctrl, String title) async {
    final init = tryParseHDate(ctrl.text) ?? DateTime.now();
    final picked = await showHWheelDatePicker(
      context,
      initialDate: init,
      title: title,
    );
    if (picked != null && mounted) {
      setState(() => ctrl.text = formatHDate(picked));
    }
  }

  /// 收起键盘并触发语音输入以填充提示词。
  Future<void> _onMicTap() async {
    FocusScope.of(context).unfocus();
    await VoiceInputController.shared().onMicTap(
      target: _prompt,
      toast: (m) {
        if (mounted) showIosToast(context, m, icon: AppIcons.mic);
      },
    );
  }

  /// 返回重复周期枚举对应的本地化显示文案。
  String _repeatLabel(AutomationRepeat r) => switch (r) {
        AutomationRepeat.daily => tr('每天'),
        AutomationRepeat.weekly => tr('每周'),
        AutomationRepeat.monthly => tr('每月'),
        AutomationRepeat.interval => tr('按间隔'),
        AutomationRepeat.cron => 'Cron',
      };

  /// 构建自动化任务新建或编辑弹窗的完整表单界面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final wsName = widget.workspaces
            .where((w) => w['path'] == _workspacePath)
            .map((w) => (w['name'] as String?) ?? _workspacePath)
            .firstOrNull ??
        tr('工作区');
    final modelName = widget.providers
            .where((p) => p.id == _providerId)
            .map((p) => p.model.isNotEmpty ? p.model : p.name)
            .firstOrNull ??
        tr('选择模型');

    return BwSheetShell(
        title: widget.initial == null ? tr('新建自动化任务') : tr('编辑自动化任务'),
        maxHeightFactor: 0.90,
        onDismissRequest: () => Navigator.of(context).pop(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // ---- 1. 任务名称卡片 ----
              _sectionCard(
                h,
                child: HTextField(
                  key: const Key('automation-title'),
                  controller: _title,
                  label: tr('任务名称'),
                  hint: tr('例如：每日提交汇报'),
                ),
              ),
              const SizedBox(height: 10),

              // ---- 2. 提示词卡片（主页输入框同款：去掉审批与发送按钮）----
              _sectionCard(
                h,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 2, bottom: 6),
                      child: Text(
                        tr('提示词'),
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w500,
                          color: h.textDim,
                        ),
                      ),
                    ),
                    _buildHomeStylePromptCard(
                      h,
                      modelName: modelName,
                      wsName: wsName,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // ---- 3. 执行频率卡片（4 段：每天 / 每周 / 每月 / 按间隔）----
              _sectionCard(
                h,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 2, bottom: 8),
                      child: Text(
                        tr('执行频率'),
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w500,
                          color: h.textDim,
                        ),
                      ),
                    ),
                    HSegmentedControl<AutomationRepeat>(
                      value: _repeat,
                      options: AutomationRepeat.values,
                      labelOf: _repeatLabel,
                      itemKeyOf: (r) => Key('automation-repeat-${r.name}'),
                      trackColor: h.surface,
                      blockColor: h.text,
                      selectedLabelColor: h.bg,
                      labelColor: h.textDim,
                      onChanged: (r) => setState(() => _repeat = r),
                    ),
                    const SizedBox(height: 10),
                    _buildScheduleFields(h),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // ---- 4. 有效期卡片（开始日期与结束日期同一行）----
              _sectionCard(
                h,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 2, bottom: 8),
                      child: Text(
                        tr('有效期'),
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w500,
                          color: h.textDim,
                        ),
                      ),
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: HTextField(
                            key: const Key('automation-start-date'),
                            controller: _startDate,
                            label: tr('开始日期'),
                            hint: tr('YYYY-MM-DD'),
                            suffix: GestureDetector(
                              key: const Key('automation-start-date-picker'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () =>
                                  _pickWheelDate(_startDate, tr('开始日期')),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(
                                  CupertinoIcons.calendar,
                                  size: 18,
                                  color: h.textDim,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: HTextField(
                            key: const Key('automation-end-date'),
                            controller: _endDate,
                            label: tr('结束日期'),
                            hint: tr('YYYY-MM-DD'),
                            suffix: GestureDetector(
                              key: const Key('automation-end-date-picker'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () =>
                                  _pickWheelDate(_endDate, tr('结束日期')),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(
                                  CupertinoIcons.calendar,
                                  size: 18,
                                  color: h.textDim,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // ---- 5. 每次运行开启新会话卡片 ----
              GestureDetector(
                key: const Key('automation-new-session'),
                behavior: HitTestBehavior.opaque,
                onTap: () =>
                    setState(() => _newSessionPerRun = !_newSessionPerRun),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: h.surfaceAlt,
                    borderRadius: BorderRadius.circular(HRadius.xl),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('每次运行都开启新会话'),
                          style: TextStyle(fontSize: kBodySize, color: h.text),
                        ),
                      ),
                      const SizedBox(width: HSpace.sm),
                      ElasticSwitch(
                        key: const Key('automation-new-session-switch'),
                        value: _newSessionPerRun,
                        onChanged: (v) =>
                            setState(() => _newSessionPerRun = v),
                      ),
                    ],
                  ),
                ),
              ),

              if (_error != null) ...[
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    _error!,
                    key: const Key('automation-form-error'),
                    style: TextStyle(
                      fontSize: kBodySize,
                      color: HColors.errorOn(h.dark),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),

              // ---- 6. 保存按钮（与上方卡片左右严格对齐）----
              HButton(
                key: const Key('automation-save'),
                label: tr('保存'),
                variant: HButtonVariant.primary,
                expand: true,
                onPressed: _submit,
              ),
            ],
          ),
        ),
    );
  }

  /// 统一分组圆角卡片（`h.surfaceAlt` + `HRadius.xl` 24 圆角 + 12 内边距）。
  Widget _sectionCard(Hue h, {required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: h.surfaceAlt,
        borderRadius: BorderRadius.circular(HRadius.xl),
      ),
      child: child,
    );
  }

  /// 主页 `InputBar` 同款输入卡片：两层等宽 24 圆角错位托盘 + 纯白输入卡，
  /// 底行保留「＋ / 模型胶囊 / 麦克风」（相对主页去掉了审批盾与发送按钮），
  /// 托盘下沿露出高 44 的工作区信息条带。
  Widget _buildHomeStylePromptCard(
    Hue h, {
    required String modelName,
    required String wsName,
  }) {
    final pillBg = h.dark ? const Color(0xFF2C2C2E) : h.surfaceAlt;
    final trayBg = h.dark
        ? h.surface
        : Color.alphaBlend(
            Colors.black.withValues(alpha: 0.12),
            h.surface,
          );

    return Stack(
      children: [
        // 后层等宽托盘（与 InputBar 同色同圆角）
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: trayBg,
              borderRadius: BorderRadius.circular(HRadius.xl),
            ),
          ),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 前层纯白输入卡（与 InputBar 同规格）
            Container(
              decoration: BoxDecoration(
                color: h.dark ? h.surfaceAlt : Colors.white,
                borderRadius: BorderRadius.circular(HRadius.xl),
                border: Border.all(color: h.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 多行提示词输入区
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 140),
                    child: TextField(
                      key: const Key('automation-prompt'),
                      controller: _prompt,
                      minLines: 3,
                      maxLines: null,
                      style: TextStyle(
                        fontSize: kBodySize,
                        height: 1.45,
                        color: h.text,
                      ),
                      cursorColor: h.text,
                      decoration: InputDecoration(
                        hintText: tr('让赫拉克勒斯做什么…'),
                        hintStyle: TextStyle(
                          fontSize: kBodySize,
                          color: h.textFaint,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.fromLTRB(
                          HSpace.lg,
                          HSpace.md,
                          HSpace.lg,
                          HSpace.sm,
                        ),
                      ),
                    ),
                  ),
                  // 底行控件：＋ / 模型胶囊 / Spacer / 麦克风（去掉审批与发送）
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                    child: Row(
                      children: [
                        // 模型选择胶囊（高 38，pill，同 InputBar）
                        Flexible(
                          child: Pressable(
                            borderRadius: BorderRadius.circular(HRadius.pill),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                key: const Key('automation-provider'),
                                onTap: widget.providers.isEmpty
                                    ? null
                                    : _pickProvider,
                                borderRadius:
                                    BorderRadius.circular(HRadius.pill),
                                child: Container(
                                  height: 38,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: pillBg,
                                    borderRadius:
                                        BorderRadius.circular(HRadius.pill),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          modelName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: kBodySize,
                                            color: h.text,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const Spacer(),
                        const SizedBox(width: 8),
                        // 麦克风圆钮（38×38，同 InputBar，接入语音输入）
                        _buildMicButton(h, pillBg),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // 下沿托盘信息条带（高 44，工作区选择，同 InputBar _EnvStrip）
            SizedBox(
              height: 44,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            key: const Key('automation-workspace'),
                            onTap: widget.workspaces.isEmpty
                                ? null
                                : _pickWorkspace,
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 6),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    CupertinoIcons.folder,
                                    size: 15,
                                    color: h.textDim,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      wsName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: kBodySize,
                                        color: h.text,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  Icon(
                                    AppIcons.chevronDown,
                                    size: 11,
                                    color: h.textFaint,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 构建随录音状态变化的主页同款圆形麦克风按钮。
  Widget _buildMicButton(Hue h, Color pillBg) {
    final voice = VoiceInputController.shared();
    return AnimatedBuilder(
      animation: voice,
      builder: (context, _) {
        final recording = voice.recording;
        final recognizing = voice.busy;
        final tappable = !recognizing;
        return Pressable(
          borderRadius: BorderRadius.circular(HRadius.pill),
          enabled: tappable,
          child: SizedBox(
            width: 38,
            height: 38,
            child: Material(
              color: recording ? const Color(0xFFFF3B30) : pillBg,
              shape: const CircleBorder(),
              child: InkWell(
                onTap: tappable ? () => unawaited(_onMicTap()) : null,
                customBorder: const CircleBorder(),
                child: recognizing
                    ? CupertinoActivityIndicator(radius: 9, color: h.textDim)
                    : Icon(
                        recording ? AppIcons.stop : AppIcons.mic,
                        size: 19,
                        color: recording ? Colors.white : h.textDim,
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 执行频率对应的动态输入字段（全部使用带上方标题的 HTextField）。
  Widget _buildScheduleFields(Hue h) {
    if (_repeat == AutomationRepeat.interval) {
      return HTextField(
        key: const Key('automation-interval'),
        controller: _interval,
        keyboardType: TextInputType.number,
        label: tr('间隔（分钟）'),
        hint: tr('例如 60'),
      );
    }
    if (_repeat == AutomationRepeat.cron) {
      return HTextField(
        key: const Key('automation-cron'),
        controller: _cron,
        label: 'Cron（分 时 日 月 周）',
        hint: '0 9 * * 1-5',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_repeat == AutomationRepeat.weekly) ...[
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Text(
              tr('执行星期'),
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: FontWeight.w500,
                color: h.textDim,
              ),
            ),
          ),
          _weekdayBar(h),
          const SizedBox(height: 12),
        ],
        if (_repeat == AutomationRepeat.monthly) ...[
          HTextField(
            key: const Key('automation-day-of-month'),
            controller: _dayOfMonth,
            keyboardType: TextInputType.number,
            label: tr('每月几号'),
            hint: tr('1–31'),
          ),
          const SizedBox(height: 12),
        ],
        HTextField(
          key: const Key('automation-time'),
          controller: _timeOfDay,
          label: tr('执行时间'),
          hint: '09:30',
          suffix: HIconButton(
            key: const Key('automation-time-picker'),
            icon: CupertinoIcons.clock,
            size: 34,
            iconSize: 18,
            onPressed: _pickTime,
          ),
        ),
      ],
    );
  }

  /// 星期选择行（黑白简约风：选中黑底反色字，未选中白底细边框，7 格等宽对齐）。
  Widget _weekdayBar(Hue h) {
    const names = ['一', '二', '三', '四', '五', '六', '日'];
    return Row(
      children: [
        for (var i = 1; i <= 7; i++) ...[
          if (i > 1) const SizedBox(width: 6),
          Expanded(
            child: GestureDetector(
              key: Key('automation-weekday-$i'),
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _weekday = i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _weekday == i ? h.text : h.surface,
                  borderRadius: BorderRadius.circular(HRadius.md - 2),
                  border: Border.all(
                    color: _weekday == i ? h.text : h.border,
                    width: 1,
                  ),
                ),
                child: Text(
                  names[i - 1],
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight:
                        _weekday == i ? FontWeight.w600 : FontWeight.w400,
                    color: _weekday == i ? h.bg : h.text,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 弹出工作区选择抽屉并更新当前选中的工作区路径。
  Future<void> _pickWorkspace() async {
    final chosen = await showModalBottomSheet<String>(
      enableDrag: false,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      barrierColor: HSheet.defaultBarrierColor,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => BwSheetShell(
        title: tr('选择工作区'),
        onDismissRequest: () => Navigator.of(ctx).pop(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            HSheet.horizontalPadding,
            4,
            HSheet.horizontalPadding,
            24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < widget.workspaces.length; i++) ...[
                if (i > 0) const SizedBox(height: HSpace.sm),
                HRadioOptionCard(
                  key: Key('automation-ws-${widget.workspaces[i]['path']}'),
                  selected: widget.workspaces[i]['path'] == _workspacePath,
                  title: (widget.workspaces[i]['name'] as String?) ??
                      '${widget.workspaces[i]['path']}',
                  subtitle: '${widget.workspaces[i]['path']}',
                  onTap: () =>
                      Navigator.of(ctx).pop('${widget.workspaces[i]['path']}'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (chosen != null && mounted) {
      setState(() => _workspacePath = chosen);
    }
  }

  /// 弹出模型选择抽屉并更新当前选中的模型提供方。
  Future<void> _pickProvider() async {
    final chosen = await showModalBottomSheet<String>(
      enableDrag: false,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      barrierColor: HSheet.defaultBarrierColor,
      sheetAnimationStyle: HSheet.routeAnimationStyle,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => BwSheetShell(
        title: tr('选择模型'),
        onDismissRequest: () => Navigator.of(ctx).pop(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            HSheet.horizontalPadding,
            4,
            HSheet.horizontalPadding,
            24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < widget.providers.length; i++) ...[
                if (i > 0) const SizedBox(height: HSpace.sm),
                HRadioOptionCard(
                  key: Key('automation-provider-${widget.providers[i].id}'),
                  selected: widget.providers[i].id == _providerId,
                  title: widget.providers[i].name,
                  subtitle: widget.providers[i].model,
                  onTap: () => Navigator.of(ctx).pop(widget.providers[i].id),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (chosen != null && mounted) {
      setState(() => _providerId = chosen);
    }
  }
}
