// SPDX-License-Identifier: GPL-3.0
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:heracles_backend/heracles_backend.dart';

import '../i18n/l10n.dart';
import '../services/group_chat_store.dart';
import '../services/settings_controller.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../widgets/h_ui/h_ui.dart';
import '../widgets/settings_kit.dart';
import 'organization.dart';
import 'store.dart';

Widget _ensureHueScope(BuildContext context, Widget child) {
  if (context.dependOnInheritedWidgetOfExactType<HueScope>() != null) {
    return child;
  }
  final dark = Theme.of(context).brightness == Brightness.dark;
  return HueScope(hue: dark ? Hue.darkHue : Hue.lightHue, child: child);
}

AppBar _meetingAppBar(
  Hue h,
  String title, {
  List<Widget>? actions,
}) => AppBar(
  backgroundColor: h.bg,
  surfaceTintColor: Colors.transparent,
  elevation: 0,
  scrolledUnderElevation: 0,
  iconTheme: IconThemeData(color: h.text),
  title: Text(
    title,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: kTitleSize,
      fontWeight: FontWeight.w700,
      color: h.text,
    ),
  ),
  actions: actions,
);

Widget _statusPill(Hue h, String status, String label) {
  final Color fg;
  final Color bg;
  switch (status) {
    case 'RUNNING':
      fg = HColors.successDeep;
      bg = HColors.success.withValues(alpha: h.dark ? 0.16 : 0.18);
    case 'WAITING_APPROVAL':
    case 'PAUSED':
      fg = HColors.warnDeep;
      bg = HColors.warn.withValues(alpha: h.dark ? 0.16 : 0.20);
    case 'REJECTED':
    case 'TERMINATED':
      fg = HColors.errorOn(h.dark);
      bg = HColors.error.withValues(alpha: h.dark ? 0.16 : 0.12);
    default:
      fg = h.textDim;
      bg = h.surface;
  }
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(HRadius.pill),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: kBodySize,
        fontWeight: FontWeight.w500,
        color: fg,
      ),
    ),
  );
}

Future<T?> _showMeetingSheet<T>(
  BuildContext context, {
  required Widget Function(BuildContext sheetCtx) builder,
  String? title,
}) => showModalBottomSheet<T>(
  context: context,
  backgroundColor: Colors.transparent,
  barrierColor: HSheet.defaultBarrierColor,
  isScrollControlled: true,
  enableDrag: false,
  sheetAnimationStyle: HSheet.routeAnimationStyle,
  shape: const RoundedRectangleBorder(),
  builder: (sheetCtx) => _ensureHueScope(
    sheetCtx,
    HSheet(
      title: title,
      onDismissRequest: () => Navigator.of(sheetCtx).maybePop(),
      child: builder(sheetCtx),
    ),
  ),
);

Future<void> recoverMeetings(
  NavigatorState nav,
  SettingsController settings,
) async {
  if (defaultTargetPlatform != TargetPlatform.android) return;
  final store = await MeetingStore.shared;
  for (final row in store.recovered.toList()) {
    if (!nav.mounted) return;
    final choice = await _showMeetingSheet<bool>(
      nav.context,
      title: tr('会议意外中断，已暂停'),
      builder: (ctx) {
        final h = Hue.of(ctx);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${row['title'] ?? ''}',
              style: TextStyle(fontSize: kBodySize, color: h.textDim),
            ),
            const SizedBox(height: HSpace.lg),
            HButtonRow(
              children: [
                HButton(
                  label: tr('终止归档'),
                  variant: HButtonVariant.secondary,
                  onPressed: () => Navigator.pop(ctx, false),
                ),
                HButton(
                  label: tr('继续会议'),
                  variant: HButtonVariant.primary,
                  onPressed: () => Navigator.pop(ctx, true),
                ),
              ],
            ),
          ],
        );
      },
    );
    store.recovered.remove(row);
    if (choice == null) continue;
    final data = await store.load(row['id']);
    if (!choice) {
      await MeetingOrchestrator(
        data,
        (_) => const Stream.empty(),
        store.save,
      ).terminate();
    } else if (nav.mounted) {
      await nav.push<void>(
        MaterialPageRoute(
          builder: (_) => MeetingRoom(settings, data, store, start: true),
        ),
      );
    }
  }
}

Map<String, String> get _statuses => {
  'RUNNING': tr('进行中'),
  'PAUSED': tr('已暂停'),
  'TERMINATED': tr('已终止'),
  'COMPLETED': tr('已完成'),
  'WAITING_APPROVAL': tr('待审批'),
  'APPROVED': tr('已通过'),
  'REJECTED': tr('已驳回'),
};

class MeetingWorkspace extends StatefulWidget {
  const MeetingWorkspace(this.settings, this.rooms, {super.key});
  final SettingsController settings;
  final List<GroupRoom> rooms;
  @override
  State<MeetingWorkspace> createState() => _Workspace();
}

class _Workspace extends State<MeetingWorkspace> {
  List<MeetingRow>? history;
  String search = '';
  final _searchCtrl = TextEditingController();
  late final agents = {
    for (final room in widget.rooms)
      for (final m in room.members)
        if (m.enabled) m.id: m,
  };

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    final rows = await (await MeetingStore.shared).list();
    if (mounted) setState(() => history = rows);
  }

  Future<void> open([String? id]) async {
    final store = await MeetingStore.shared;
    final orgs = await store.organizations();
    final people = {
      for (final o in orgs) o['id'] as String: await store.staff(o['id']),
    };
    if (!mounted) return;
    final state = id == null
        ? await Navigator.push<MeetingRow>(
            context,
            MaterialPageRoute(
              builder: (_) => _Setup(agents.values.toList(), orgs, people),
            ),
          )
        : await store.load(id);
    if (!mounted || state == null) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            MeetingRoom(widget.settings, state, store, start: id == null),
      ),
    );
    await reload();
  }

  @override
  Widget build(BuildContext context) {
    return _ensureHueScope(
      context,
      Builder(
        builder: (ctx) {
          final h = Hue.of(ctx);
          final rows = history
              ?.where(
                (r) => [
                  r['title'],
                  r['org'],
                  r['minutes'],
                ].any((v) => v != null && v.toString().contains(search)),
              )
              .toList();
          return Scaffold(
            backgroundColor: h.bg,
            appBar: _meetingAppBar(
              h,
              tr('会议工作台'),
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: HSpace.sm),
                  child: HIconButton(
                    icon: CupertinoIcons.person_2_fill,
                    tooltip: tr('组织与职责'),
                    onPressed: () async {
                      await Navigator.push<void>(
                        ctx,
                        MaterialPageRoute(
                          builder: (_) => OrganizationPage(agents),
                        ),
                      );
                      await reload();
                    },
                  ),
                ),
              ],
            ),
            body: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      HSpace.lg,
                      HSpace.sm,
                      HSpace.lg,
                      HSpace.md,
                    ),
                    child: HTextField(
                      controller: _searchCtrl,
                      hint: tr('搜索会议与决议'),
                      radius: HRadius.pill,
                      prefixIcon: Icon(
                        AppIcons.search,
                        size: 18,
                        color: h.textDim,
                      ),
                      showClearButton: true,
                      onChanged: (s) => setState(() => search = s),
                    ),
                  ),
                  Expanded(
                    child: rows == null
                        ? Center(
                            child: CircularProgressIndicator(
                              color: h.text,
                              strokeWidth: 2,
                            ),
                          )
                        : rows.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(HSpace.xl),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 64,
                                    height: 64,
                                    decoration: BoxDecoration(
                                      color: h.surfaceAlt,
                                      borderRadius: BorderRadius.circular(
                                        HRadius.lg,
                                      ),
                                    ),
                                    child: Icon(
                                      CupertinoIcons.chat_bubble_2_fill,
                                      size: 28,
                                      color: h.textDim,
                                    ),
                                  ),
                                  const SizedBox(height: HSpace.md),
                                  Text(
                                    tr('暂无会议'),
                                    style: TextStyle(
                                      fontSize: kBodySize,
                                      color: h.textDim,
                                    ),
                                  ),
                                  const SizedBox(height: HSpace.lg),
                                  HButton(
                                    label: tr('发起会议'),
                                    icon: CupertinoIcons.add,
                                    pill: true,
                                    onPressed: agents.isEmpty ? null : open,
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView(
                            padding: const EdgeInsets.only(bottom: 96),
                            children: [
                              SettingsGroupCard(
                                children: [
                                  for (final r in rows)
                                    Material(
                                      color: Colors.transparent,
                                      child: InkWell(
                                        onTap: () => open(r['id']),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 18,
                                            vertical: 15,
                                          ),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      '${r["org"] ?? tr("临时团队")} · ${r["title"]}',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: kBodySize,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: h.text,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 4),
                                                    Text(
                                                      DateTime.fromMillisecondsSinceEpoch(
                                                        r['created_at'],
                                                      ).toString().substring(
                                                        0,
                                                        16,
                                                      ),
                                                      style: TextStyle(
                                                        fontSize: kBodySize,
                                                        color: h.textFaint,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: HSpace.sm),
                                              _statusPill(
                                                h,
                                                r['status'] as String,
                                                _statuses[r['status']] ?? '',
                                              ),
                                              const SizedBox(width: 6),
                                              Icon(
                                                CupertinoIcons.chevron_right,
                                                size: 16,
                                                color: h.textFaint,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                  ),
                  if (rows != null && rows.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        HSpace.lg,
                        HSpace.sm,
                        HSpace.lg,
                        HSpace.md,
                      ),
                      child: HButton(
                        label: tr('发起会议'),
                        icon: CupertinoIcons.add,
                        expand: true,
                        onPressed: agents.isEmpty ? null : open,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Setup extends StatefulWidget {
  const _Setup(this.agents, this.orgs, this.people);
  final List<MeetingRow> orgs;
  final Map<String, List<MeetingRow>> people;
  final List<GroupMember> agents;
  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _agendaCtrl = TextEditingController();
  final _roundsCtrl = TextEditingController(text: '5');
  final _budgetCtrl = TextEditingController(text: '30000');
  final _reserveCtrl = TextEditingController(text: '15');
  final _timeoutCtrl = TextEditingController(text: '1800');

  final Map<String, String?> _errors = {};
  late final selected = widget.agents.map((m) => m.id).toSet();
  late String host = selected.first;
  String style = 'STANDARD';
  String org = '', type = 'ALL_HANDS', department = '';
  bool approval = true, alerts = false, polish = false;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _agendaCtrl.dispose();
    _roundsCtrl.dispose();
    _budgetCtrl.dispose();
    _reserveCtrl.dispose();
    _timeoutCtrl.dispose();
    super.dispose();
  }

  void selectParticipants() {
    final staff = widget.people[org] ?? [];
    if (type == 'DEPARTMENT' &&
        !staff.any((a) => a['department_id'] == department)) {
      department = staff.firstOrNull?['department_id'] ?? '';
    }
    selected
      ..clear()
      ..addAll(
        staff
            .where(
              (a) =>
                  (type != 'EXECUTIVE' || a['level'] == 1) &&
                  (type != 'DEPARTMENT' || a['department_id'] == department),
            )
            .map<String>((a) => a['agent_id'])
            .where((id) => widget.agents.any((m) => m.id == id)),
      );
    host = selected.firstOrNull ?? '';
  }

  Map<String, String> get positions => {
    for (final a in widget.people[org] ?? <MeetingRow>[])
      a['agent_id']:
          '${widget.orgs.firstWhere((o) => o["id"] == org)["name"]} · ${a["department"]} L${a["level"]} ${a["position"]}',
  };

  Map<String, String> get _typeLabels => {
    'ALL_HANDS': tr('全员会议'),
    'EXECUTIVE': tr('管理层会议'),
    'DEPARTMENT': tr('部门会议'),
    'CROSS_DEPARTMENT': tr('跨部门会议'),
  };

  Map<String, String> get _departmentMap => {
    for (final a in widget.people[org] ?? [])
      a['department_id'] as String: a['department'] as String,
  };

  bool _validate() {
    final errs = <String, String?>{};
    if (_titleCtrl.text.trim().isEmpty) {
      errs['title'] = '${tr("请填写")} ${tr("会议名称")}';
    }
    final agendaRaw = _agendaCtrl.text.trim();
    if (agendaRaw.isEmpty) {
      errs['agenda'] = '${tr("请填写")} ${tr("议程（每行一项，标题｜说明）")}';
    } else if (agendaRaw
        .split('\n')
        .any(
          (line) =>
              line.trim().isNotEmpty &&
              line.split(RegExp('[|｜]')).first.trim().isEmpty,
        )) {
      errs['agenda'] = tr('每条议程都需要标题');
    }
    void checkInt(String key, String raw, int min, [int? max]) {
      final n = int.tryParse(raw.trim());
      if (n == null || n < min) {
        errs[key] = '${tr("最小值")} $min';
      } else if (max != null && n > max) {
        errs[key] = '${tr("最大值")} $max';
      }
    }

    checkInt('rounds', _roundsCtrl.text, 1);
    checkInt('budget', _budgetCtrl.text, 500);
    checkInt('reserve', _reserveCtrl.text, 1, 99);
    checkInt('timeout', _timeoutCtrl.text, 1);
    setState(() {
      _errors
        ..clear()
        ..addAll(errs);
    });
    return errs.isEmpty;
  }

  Future<void> _pickOrg(BuildContext ctx) async {
    final opts = <String>['', ...widget.orgs.map((o) => o['id'] as String)];
    final picked = await showHRadioListSheet<String>(
      ctx,
      title: tr('组织与职责'),
      current: org,
      options: opts,
      labelOf: (id) => id.isEmpty
          ? tr('临时团队')
          : '${widget.orgs.firstWhere((o) => o["id"] == id)["name"]}',
    );
    if (picked == null || picked == org) return;
    setState(() {
      org = picked;
      selected
        ..clear()
        ..addAll(
          widget.agents
              .where((m) => org.isEmpty || positions.containsKey(m.id))
              .map((m) => m.id),
        );
      type = 'ALL_HANDS';
      host = selected.firstOrNull ?? '';
    });
  }

  Future<void> _pickType(BuildContext ctx) async {
    final picked = await showHRadioListSheet<String>(
      ctx,
      title: tr('会议类型'),
      current: type,
      options: _typeLabels.keys.toList(),
      labelOf: (k) => _typeLabels[k]!,
    );
    if (picked == null || picked == type) return;
    setState(() {
      type = picked;
      selectParticipants();
    });
  }

  Future<void> _pickDepartment(BuildContext ctx) async {
    final map = _departmentMap;
    if (map.isEmpty) return;
    final picked = await showHRadioListSheet<String>(
      ctx,
      title: tr('部门'),
      current: department,
      options: map.keys.toList(),
      labelOf: (k) => map[k] ?? '',
    );
    if (picked == null || picked == department) return;
    setState(() {
      department = picked;
      selectParticipants();
    });
  }

  Widget _pickerRow(Hue h, String label, String value, VoidCallback onTap) =>
      Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
            child: Row(
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w500,
                    color: h.text,
                  ),
                ),
                const SizedBox(width: HSpace.md),
                Expanded(
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: kBodySize, color: h.textDim),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 16,
                  color: h.textFaint,
                ),
              ],
            ),
          ),
        ),
      );

  Widget _switchRow(
    Hue h,
    String label,
    bool value,
    ValueChanged<bool> onChanged,
  ) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w500,
              color: h.text,
            ),
          ),
        ),
        const SizedBox(width: HSpace.md),
        HSwitch(value: value, onChanged: onChanged),
      ],
    ),
  );

  void _submit() {
    if (selected.isEmpty || !_validate()) return;
    final agenda = <Map<String, String>>[];
    for (final line in _agendaCtrl.text.trim().split('\n')) {
      if (line.trim().isEmpty) continue;
      final parts = line.split(RegExp('[|｜]'));
      agenda.add({
        'title': parts.first.trim(),
        'description': parts.skip(1).join(' '),
      });
    }
    Navigator.pop(
      context,
      MeetingOrchestrator.create(
        organization: org.isEmpty ? null : org,
        type: org.isEmpty ? 'TEMPORARY' : type,
        english: isEnglish,
        positions: positions,
        title: _titleCtrl.text.trim(),
        description: _descCtrl.text.trim(),
        members: widget.agents.where((m) => selected.contains(m.id)).toList(),
        host: host,
        agenda: agenda,
        style: style,
        rounds: int.parse(_roundsCtrl.text.trim()),
        budget: int.parse(_budgetCtrl.text.trim()),
        reserve: int.parse(_reserveCtrl.text.trim()) / 100,
        timeout: int.parse(_timeoutCtrl.text.trim()),
        approval: approval,
        polish: polish,
        alerts: alerts,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _ensureHueScope(
      context,
      Builder(
        builder: (ctx) {
          final h = Hue.of(ctx);
          final orgLabel = org.isEmpty
              ? tr('临时团队')
              : '${widget.orgs.firstWhere((o) => o["id"] == org)["name"]}';
          return Scaffold(
            backgroundColor: h.bg,
            appBar: _meetingAppBar(h, tr('发起会议')),
            body: SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: HSpace.xl),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            HSpace.lg,
                            HSpace.sm,
                            HSpace.lg,
                            HSpace.md,
                          ),
                          child: Column(
                            children: [
                              HTextField(
                                controller: _titleCtrl,
                                label: tr('会议名称'),
                                hint: tr('会议名称'),
                                errorText: _errors['title'],
                              ),
                              const SizedBox(height: HSpace.md),
                              HTextField(
                                controller: _descCtrl,
                                label: tr('会议背景'),
                                hint: tr('会议背景'),
                                maxLines: 2,
                              ),
                              const SizedBox(height: HSpace.md),
                              HTextField(
                                controller: _agendaCtrl,
                                label: tr('议程（每行一项，标题｜说明）'),
                                hint: tr('议程（每行一项，标题｜说明）'),
                                maxLines: 4,
                                errorText: _errors['agenda'],
                              ),
                            ],
                          ),
                        ),
                        SettingsGroupCard(
                          children: [
                            _pickerRow(
                              h,
                              tr('组织与职责'),
                              orgLabel,
                              () => _pickOrg(ctx),
                            ),
                            if (org.isNotEmpty)
                              _pickerRow(
                                h,
                                tr('会议类型'),
                                _typeLabels[type] ?? '',
                                () => _pickType(ctx),
                              ),
                            if (org.isNotEmpty &&
                                type == 'DEPARTMENT' &&
                                department.isNotEmpty)
                              _pickerRow(
                                h,
                                tr('部门'),
                                _departmentMap[department] ?? '',
                                () => _pickDepartment(ctx),
                              ),
                          ],
                        ),
                        SettingsSectionLabel(tr('参会成员')),
                        SettingsGroupCard(
                          children: [
                            for (final m in widget.agents)
                              Builder(
                                builder: (_) {
                                  final isSelected = selected.contains(m.id);
                                  final isHost = host == m.id;
                                  return Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      onTap: () => setState(() {
                                        if (!isSelected) {
                                          if (selected.isEmpty) host = m.id;
                                          selected.add(m.id);
                                        } else if (selected.length > 1) {
                                          selected.remove(m.id);
                                          if (host == m.id) {
                                            host = selected.first;
                                          }
                                        }
                                      }),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 18,
                                          vertical: 14,
                                        ),
                                        child: Row(
                                          children: [
                                            AnimatedContainer(
                                              duration: const Duration(
                                                milliseconds: 180,
                                              ),
                                              width: 22,
                                              height: 22,
                                              decoration: BoxDecoration(
                                                color: isSelected
                                                    ? h.text
                                                    : Colors.transparent,
                                                shape: BoxShape.circle,
                                                border: Border.all(
                                                  color: isSelected
                                                      ? h.text
                                                      : h.border,
                                                  width: 1.8,
                                                ),
                                              ),
                                              child: isSelected
                                                  ? Icon(
                                                      CupertinoIcons.checkmark,
                                                      size: 13,
                                                      color: h.bg,
                                                    )
                                                  : null,
                                            ),
                                            const SizedBox(width: HSpace.md),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    m.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: kBodySize,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: h.text,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    positions[m.id] ??
                                                        m.modelId,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: kBodySize,
                                                      color: h.textFaint,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: HSpace.sm),
                                            Tooltip(
                                              message: tr('主持人'),
                                              child: HPressable(
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      HRadius.pill,
                                                    ),
                                                child: Material(
                                                  color: Colors.transparent,
                                                  child: InkWell(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          HRadius.pill,
                                                        ),
                                                    onTap: () => setState(() {
                                                      host = m.id;
                                                      selected.add(host);
                                                    }),
                                                    child: Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 10,
                                                            vertical: 6,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: isHost
                                                            ? h.text
                                                            : h.surface,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              HRadius.pill,
                                                            ),
                                                        border: isHost
                                                            ? null
                                                            : Border.all(
                                                                color: h.border,
                                                              ),
                                                      ),
                                                      child: Icon(
                                                        isHost
                                                            ? CupertinoIcons
                                                                  .mic_fill
                                                            : CupertinoIcons
                                                                  .mic,
                                                        size: 16,
                                                        color: isHost
                                                            ? h.bg
                                                            : h.textDim,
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
                                  );
                                },
                              ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            HSpace.lg,
                            HSpace.sm,
                            HSpace.lg,
                            HSpace.md,
                          ),
                          child: HSegmentedControl<String>(
                            value: style,
                            options: const [
                              'STANDARD',
                              'DEBATE',
                              'FREE_DISCUSSION',
                            ],
                            labelOf: (s) => switch (s) {
                              'DEBATE' => tr('深度辩论'),
                              'FREE_DISCUSSION' => tr('自由研讨'),
                              _ => tr('常规协作'),
                            },
                            onChanged: (s) => setState(() => style = s),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            HSpace.lg,
                            0,
                            HSpace.lg,
                            HSpace.md,
                          ),
                          child: Column(
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: HTextField(
                                      controller: _roundsCtrl,
                                      label: tr('每项讨论轮次'),
                                      keyboardType: TextInputType.number,
                                      errorText: _errors['rounds'],
                                    ),
                                  ),
                                  const SizedBox(width: HSpace.md),
                                  Expanded(
                                    child: HTextField(
                                      controller: _budgetCtrl,
                                      label: tr('总 Token 预算'),
                                      keyboardType: TextInputType.number,
                                      errorText: _errors['budget'],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: HSpace.md),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: HTextField(
                                      controller: _reserveCtrl,
                                      label: tr('总结预留比例（%）'),
                                      keyboardType: TextInputType.number,
                                      errorText: _errors['reserve'],
                                    ),
                                  ),
                                  const SizedBox(width: HSpace.md),
                                  Expanded(
                                    child: HTextField(
                                      controller: _timeoutCtrl,
                                      label: tr('会议时限（秒）'),
                                      keyboardType: TextInputType.number,
                                      errorText: _errors['timeout'],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        SettingsGroupCard(
                          children: [
                            _switchRow(
                              h,
                              tr('决议需我审批'),
                              approval,
                              (v) => setState(() => approval = v),
                            ),
                            _switchRow(
                              h,
                              tr('口语化播报（额外调用模型）'),
                              polish,
                              (v) => setState(() => polish = v),
                            ),
                            if (style == 'STANDARD')
                              _switchRow(
                                h,
                                tr('汇报后允许风险质疑'),
                                alerts,
                                (v) => setState(() => alerts = v),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.fromLTRB(
                      HSpace.lg,
                      HSpace.md,
                      HSpace.lg,
                      HSpace.md,
                    ),
                    decoration: BoxDecoration(
                      color: h.bg,
                      border: Border(top: BorderSide(color: h.border)),
                    ),
                    child: HButton(
                      label: tr('开始会议'),
                      variant: HButtonVariant.primary,
                      expand: true,
                      onPressed: selected.isEmpty ? null : _submit,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class MeetingRoom extends StatefulWidget {
  const MeetingRoom(
    this.settings,
    this.data,
    this.store, {
    super.key,
    this.start = false,
    this.model,
  });
  final MeetingModel? model;
  final SettingsController settings;
  final MeetingRow data;
  final MeetingStore store;
  final bool start;
  @override
  State<MeetingRoom> createState() => _Room();
}

class _Room extends State<MeetingRoom> {
  static const service = MethodChannel('heracles/meeting');
  String progress = '';
  Future<void> syncService() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final next = engine.running
        ? '${tr(phaseLabels[engine.phase])} · ${tr("议程")} ${engine.index + 1}/${engine.state["agenda"].length} · ${tr("轮次")} ${engine.round}'
        : '';
    if (progress == next) return;
    progress = next;
    try {
      await service.invokeMethod<void>(
        next.isEmpty ? 'end' : 'progress',
        isEnglish ? 'en|$next' : next,
      );
    } on PlatformException {
      if (mounted) {
        setState(() => engine.state['error'] = tr('无法启动后台服务，请保持应用在前台'));
      }
    } on MissingPluginException {
      return;
    }
  }

  final input = TextEditingController();
  final stream = ValueNotifier('');
  late final MeetingOrchestrator engine;
  String name(String? id) =>
      engine.members.where((m) => m.id == id).firstOrNull?.name ?? tr('我');

  @override
  void initState() {
    super.initState();
    engine = MeetingOrchestrator(
      widget.data,
      widget.model ??
          (r) => invokeGroupMemberModel(
            settings: widget.settings.value,
            member: r.member,
            systemPrompt: r.system,
            messages: [GroupTurnPromptMessage(role: 'user', content: r.prompt)],
            cancelToken: r.token,
            meeting: r,
          ),
      widget.store.save,
      notify: (v) {
        if (!mounted) return;
        stream.value = engine.live;
        if (v['type'] != 'agent.token_delta') {
          unawaited(syncService());
          setState(() {});
        }
      },
    );
    service.setMethodCallHandler((call) async {
      if (call.method == 'pause') await engine.pause();
      if (call.method == 'stop') await engine.terminate();
    });
    if (widget.start) unawaited(engine.resume());
  }

  @override
  void dispose() {
    engine.notify = null;
    if (engine.running) unawaited(engine.pause());
    service.setMethodCallHandler(null);
    unawaited(syncService());
    input.dispose();
    stream.dispose();
    super.dispose();
  }

  Future<bool> confirm(BuildContext ctx, String action) async =>
      await _showMeetingSheet<bool>(
        ctx,
        title: action,
        builder: (sheetCtx) => HButtonRow(
          children: [
            HButton(
              label: tr('取消'),
              variant: HButtonVariant.secondary,
              onPressed: () => Navigator.pop(sheetCtx, false),
            ),
            HButton(
              label: tr('确认操作'),
              variant: HButtonVariant.danger,
              onPressed: () => Navigator.pop(sheetCtx, true),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> send(BuildContext ctx, {bool change = false}) async {
    final text = input.text.trim();
    if (text.isEmpty) return;
    if (change && !await confirm(ctx, tr('替换本议题并重新思考？'))) return;
    if (!mounted || !engine.running) return;
    input.clear();
    unawaited(engine.intervene(text, change: change));
  }

  Future<void> editDraft(BuildContext ctx, String minutes) async {
    final id = widget.data['id'] as String;
    final initial =
        await widget.store.draft(id) ?? minutes.split('【建议任务】').last.trim();
    if (!ctx.mounted) return;
    final ctrl = TextEditingController(text: initial);
    final save = await _showMeetingSheet<bool>(
      ctx,
      title: tr('决议任务草稿'),
      builder: (sheetCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HTextField(controller: ctrl, maxLines: 5),
          const SizedBox(height: HSpace.lg),
          HButtonRow(
            children: [
              HButton(
                label: tr('取消'),
                variant: HButtonVariant.secondary,
                onPressed: () => Navigator.pop(sheetCtx, false),
              ),
              HButton(
                label: tr('保存'),
                variant: HButtonVariant.primary,
                onPressed: () {
                  if (ctrl.text.trim().isNotEmpty) {
                    Navigator.pop(sheetCtx, true);
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
    final value = ctrl.text.trim();
    ctrl.dispose();
    if (save != true || !ctx.mounted) return;
    await widget.store.saveDraft(id, value);
    if (ctx.mounted) {
      showHToast(ctx, tr('已保存到本次会议'), kind: HToastKind.success);
    }
  }

  Widget bubble(
    Hue h,
    String title,
    Widget body, {
    bool mine = false,
  }) => Align(
    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.only(bottom: HSpace.md),
      constraints: const BoxConstraints(maxWidth: 520),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        color: mine ? h.text : h.surface,
        borderRadius: BorderRadius.circular(HRadius.lg),
        border: mine ? null : Border.all(color: h.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w600,
              color: mine ? h.bg.withValues(alpha: 0.72) : h.textDim,
            ),
          ),
          const SizedBox(height: 6),
          DefaultTextStyle(
            style: TextStyle(
              fontSize: kBodySize,
              height: 1.5,
              color: mine ? h.bg : h.text,
            ),
            child: body,
          ),
        ],
      ),
    ),
  );

  Widget card(BuildContext ctx, Hue h, MeetingRow m) {
    final raw = m['text'] as String;
    final text = isEnglish && m['interrupted'] == true
        ? raw.replaceFirst(RegExp(r'\[已打断\]$'), '[Interrupted]')
        : raw;
    final who = name(m['agent']);
    switch (m['kind']) {
      case 'phase':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: HSpace.md),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              decoration: BoxDecoration(
                color: h.surfaceAlt,
                borderRadius: BorderRadius.circular(HRadius.pill),
              ),
              child: Text(
                '— ${tr(phaseLabels[m["phase"]])} —',
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
            ),
          ),
        );
      case 'initial':
        final o = m['detail'];
        return Container(
          margin: const EdgeInsets.only(bottom: HSpace.md),
          decoration: BoxDecoration(
            color: h.surface,
            borderRadius: BorderRadius.circular(HRadius.xl),
            border: Border.all(color: h.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: Theme(
              data: Theme.of(ctx).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                iconColor: h.textDim,
                collapsedIconColor: h.textFaint,
                tilePadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 6,
                ),
                childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                title: Text(
                  '$who · ${tr("初始观点")}',
                  style: TextStyle(
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w600,
                    color: h.text,
                  ),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '${text.split("\n").first}\n${tr("置信度")} ${o["confidence"] ?? "—"} · ${tr("风险")} ${o["risks"] ?? tr("未列出")}',
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: kBodySize, color: h.textDim),
                  ),
                ),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SelectableText(
                      text,
                      style: TextStyle(
                        fontSize: kBodySize,
                        height: 1.5,
                        color: h.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      case 'minutes':
        return Container(
          margin: const EdgeInsets.only(bottom: HSpace.md),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: h.surface,
            borderRadius: BorderRadius.circular(HRadius.xl),
            border: Border.all(color: h.border, width: 1.2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('会议纪要与决议'),
                style: TextStyle(
                  fontSize: kBodySize,
                  fontWeight: FontWeight.w700,
                  color: h.text,
                ),
              ),
              const SizedBox(height: HSpace.md),
              for (final section in text.split(RegExp(r'(?=【)')))
                if (section.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: SelectableText(
                      section.replaceFirstMapped(
                        RegExp(r'^【([^】]+)】'),
                        (match) => '【${tr(match[1]!)}】',
                      ),
                      style: TextStyle(
                        fontSize: kBodySize,
                        height: 1.5,
                        color: h.text,
                      ),
                    ),
                  ),
              if (engine.status == 'WAITING_APPROVAL') ...[
                const SizedBox(height: HSpace.sm),
                HButtonRow(
                  children: [
                    HButton(
                      label: tr('驳回'),
                      variant: HButtonVariant.outlined,
                      compact: true,
                      onPressed: () => engine.approve(false),
                    ),
                    HButton(
                      label: tr('确认决议'),
                      variant: HButtonVariant.primary,
                      compact: true,
                      onPressed: () => engine.approve(true),
                    ),
                  ],
                ),
              ],
              if (['APPROVED', 'COMPLETED'].contains(engine.status)) ...[
                const SizedBox(height: HSpace.sm),
                HButton(
                  label: tr('转为任务草稿'),
                  icon: CupertinoIcons.doc_text,
                  variant: HButtonVariant.secondary,
                  compact: true,
                  expand: true,
                  onPressed: () => editDraft(ctx, text),
                ),
              ],
            ],
          ),
        );
      default:
        return bubble(
          h,
          m['kind'] == 'summary'
              ? '${tr("议程小结")} · $who'
              : '$who · ${m["id"].toString().substring(0, 8)}',
          SelectableText(text),
          mine: m['kind'] == 'owner',
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return _ensureHueScope(
      context,
      Builder(
        builder: (ctx) {
          final h = Hue.of(ctx);
          final e = engine, s = e.state;
          final active = e.speaker.isNotEmpty;
          final progressRatio = (e.usage / e.budget).clamp(0.0, 1.0);
          final nearSoftLimit = s['land'] == true || e.usage >= e.soft;
          return Scaffold(
            backgroundColor: h.bg,
            appBar: _meetingAppBar(
              h,
              s['title'],
              actions: [
                Builder(
                  builder: (drawerCtx) => IconButton(
                    onPressed: () => Scaffold.of(drawerCtx).openEndDrawer(),
                    icon: Icon(Icons.tune, color: h.text),
                  ),
                ),
              ],
            ),
            endDrawer: Drawer(
              backgroundColor: h.bg,
              child: SafeArea(
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: HSpace.md),
                  children: [
                    SettingsGroupCard(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 15,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _statusPill(h, e.status, _statuses[e.status]!),
                              const SizedBox(height: 8),
                              Text(
                                s['forced'] != null
                                    ? 'P0 · ${name(s["forced"])}'
                                    : e.running && s['scheduled'] != null
                                    ? 'P${s["priority"]} · ${name(s["scheduled"])}\n${s["focus"]}'
                                    : tr('下一位：动态调度'),
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  color: h.textDim,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (e.running && s['queue'] != null)
                          for (final candidate in (s['queue'] as List).skip(1))
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 12,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'P${candidate["priority"]} · ${name(candidate["id"])}',
                                    style: TextStyle(
                                      fontSize: kBodySize,
                                      fontWeight: FontWeight.w600,
                                      color: h.text,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${candidate['reason']}',
                                    style: TextStyle(
                                      fontSize: kBodySize,
                                      color: h.textFaint,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                      ],
                    ),
                    SettingsGroupCard(
                      children: [
                        Material(
                          type: MaterialType.transparency,
                          child: Theme(
                            data: Theme.of(
                              ctx,
                            ).copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              iconColor: h.textDim,
                              collapsedIconColor: h.textFaint,
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 4,
                              ),
                              title: Text(
                                tr('用量明细'),
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  fontWeight: FontWeight.w600,
                                  color: h.text,
                                ),
                              ),
                              subtitle: Text(
                                '${e.usage}/${e.budget} tokens · ${e.elapsed ~/ 1000}s',
                                style: TextStyle(
                                  fontSize: kBodySize,
                                  color: h.textFaint,
                                ),
                              ),
                              children: [
                                for (final r
                                    in (s['ledger'] as List? ?? const [])
                                        .reversed)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      18,
                                      4,
                                      18,
                                      12,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${name(r["agent"])} · ${r["kind"]} · ${r["outcome"]}',
                                          style: TextStyle(
                                            fontSize: kBodySize,
                                            fontWeight: FontWeight.w500,
                                            color: h.text,
                                          ),
                                        ),
                                        Text(
                                          '${r["estimated"] == true ? "≈" : ""}${r["total"]} tokens · ↑${r["input"] ?? "—"} ↓${r["output"] ?? "—"} · cache ${r["cached"]}',
                                          style: TextStyle(
                                            fontSize: kBodySize,
                                            color: h.textFaint,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    SettingsGroupCard(
                      children: [
                        for (final m in e.members)
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: e.running
                                  ? () {
                                      input.text = '@${m.name} ';
                                      Navigator.pop(ctx);
                                    }
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 14,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      m.name,
                                      style: TextStyle(
                                        fontSize: kBodySize,
                                        fontWeight: FontWeight.w600,
                                        color: h.text,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${e.thinking.contains(m.id)
                                          ? tr("思考中")
                                          : e.speaker == m.id
                                          ? tr("发言中")
                                          : s["failed"][m.id] ?? "${tr("剩余发言")} ${e.quotas[m.id]}"} · ${s["costs"][m.id] ?? 0} tokens',
                                      style: TextStyle(
                                        fontSize: kBodySize,
                                        color: h.textFaint,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    SettingsGroupCard(
                      children: [
                        if (e.running || e.status == 'PAUSED')
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () async {
                                Navigator.pop(ctx);
                                if (await confirm(ctx, tr('终止并归档')) &&
                                    mounted) {
                                  await e.terminate();
                                }
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 15,
                                ),
                                child: Text(
                                  tr('终止并归档'),
                                  style: TextStyle(
                                    fontSize: kBodySize,
                                    fontWeight: FontWeight.w600,
                                    color: HColors.errorOn(h.dark),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (!e.running && e.status != 'PAUSED')
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () async {
                                Navigator.pop(ctx);
                                if (await confirm(ctx, tr('清空对话，保留决议与观点')) &&
                                    mounted) {
                                  await e.clearChat();
                                }
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 15,
                                ),
                                child: Text(
                                  tr('清空对话，保留决议与观点'),
                                  style: TextStyle(
                                    fontSize: kBodySize,
                                    fontWeight: FontWeight.w500,
                                    color: HColors.errorOn(h.dark),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    for (final o in e.opinions.where(
                      (o) =>
                          o['phase'] == 0 &&
                          (o['index'] != e.index ||
                              e.phase != 0 ||
                              e.status == 'TERMINATED'),
                    ))
                      SettingsGroupCard(
                        children: [
                          Material(
                            type: MaterialType.transparency,
                            child: Theme(
                              data: Theme.of(
                                ctx,
                              ).copyWith(dividerColor: Colors.transparent),
                              child: ExpansionTile(
                                iconColor: h.textDim,
                                collapsedIconColor: h.textFaint,
                                tilePadding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 4,
                                ),
                                childrenPadding: const EdgeInsets.fromLTRB(
                                  18,
                                  0,
                                  18,
                                  14,
                                ),
                                title: Text(
                                  '${name(o["agent"])} · ${tr("议程")} ${o["index"] + 1} ${tr("观点演变")}',
                                  style: TextStyle(
                                    fontSize: kBodySize,
                                    fontWeight: FontWeight.w600,
                                    color: h.text,
                                  ),
                                ),
                                subtitle: Text(
                                  o['topic'] ?? tr('议程记录'),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: kBodySize,
                                    color: h.textFaint,
                                  ),
                                ),
                                children: [
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          tr('初始观点'),
                                          style: TextStyle(
                                            fontSize: kBodySize,
                                            fontWeight: FontWeight.w600,
                                            color: h.text,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        SelectableText(
                                          e.opinionText(o),
                                          style: TextStyle(
                                            fontSize: kBodySize,
                                            color: h.textDim,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  for (final review in e.opinions.where(
                                    (r) =>
                                        r['phase'] == 3 &&
                                        r['agent'] == o['agent'] &&
                                        r['index'] == o['index'] &&
                                        r['revision'] == o['revision'],
                                  )) ...[
                                    const SizedBox(height: HSpace.md),
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${tr("复审")} ${review["version"] + 1} · ${review["failed"] == true
                                                ? tr("未取得结果")
                                                : review["opinion_changed"] == true
                                                ? tr("立场已修改")
                                                : tr("未声明修改")}',
                                            style: TextStyle(
                                              fontSize: kBodySize,
                                              fontWeight: FontWeight.w600,
                                              color: h.text,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          SelectableText(
                                            e.opinionText(review),
                                            style: TextStyle(
                                              fontSize: kBodySize,
                                              color: h.textDim,
                                            ),
                                          ),
                                          if (review['external_evidence'] ==
                                              true)
                                            Text(
                                              tr('外部证据待核实'),
                                              style: TextStyle(
                                                fontSize: kBodySize,
                                                color: HColors.warnDeep,
                                              ),
                                            ),
                                          if (review['invalid_reference'] ==
                                              true)
                                            Text(
                                              tr('引用无效或不唯一'),
                                              style: TextStyle(
                                                fontSize: kBodySize,
                                                color: HColors.errorOn(h.dark),
                                              ),
                                            ),
                                          for (final id
                                              in review['sources'] ?? [])
                                            Builder(
                                              builder: (_) {
                                                final src = e.messages
                                                    .where((m) => m['id'] == id)
                                                    .firstOrNull;
                                                if (src == null) {
                                                  return Text(
                                                    tr('引用消息已清除'),
                                                    style: TextStyle(
                                                      fontSize: kBodySize,
                                                      color: h.textFaint,
                                                    ),
                                                  );
                                                }
                                                return Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        top: 6,
                                                      ),
                                                  child: HButton(
                                                    label:
                                                        '${name(src["agent"])} · ${id.substring(0, 8)}',
                                                    icon: CupertinoIcons
                                                        .quote_bubble,
                                                    variant: HButtonVariant
                                                        .secondary,
                                                    compact: true,
                                                    onPressed: () =>
                                                        _showMeetingSheet<void>(
                                                          ctx,
                                                          title: name(
                                                            src['agent'],
                                                          ),
                                                          builder: (_) =>
                                                              SingleChildScrollView(
                                                                child: SelectableText(
                                                                  src['text'],
                                                                  style: TextStyle(
                                                                    fontSize:
                                                                        kBodySize,
                                                                    height: 1.5,
                                                                    color:
                                                                        h.text,
                                                                  ),
                                                                ),
                                                              ),
                                                        ),
                                                  ),
                                                );
                                              },
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            body: SafeArea(
              child: Column(
                children: [
                  Container(
                    margin: const EdgeInsets.fromLTRB(
                      HSpace.lg,
                      HSpace.xs,
                      HSpace.lg,
                      HSpace.sm,
                    ),
                    padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                    decoration: BoxDecoration(
                      color: h.surfaceAlt,
                      borderRadius: BorderRadius.circular(HRadius.lg),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${e.index + 1}/${s["agenda"].length} · ${e.agenda["title"]}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: kBodySize,
                                      fontWeight: FontWeight.w600,
                                      color: h.text,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${tr(phaseLabels[e.phase])} · ${tr("轮次")} ${e.round} · ${s["estimated"] == true ? "≈" : ""}${e.usage}/${e.budget}',
                                    style: TextStyle(
                                      fontSize: kBodySize,
                                      color: h.textDim,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: HSpace.sm),
                            if (e.running)
                              HIconButton(
                                icon: CupertinoIcons.pause_fill,
                                tooltip: tr('暂停'),
                                variant: HIconButtonVariant.tinted,
                                onPressed: e.pause,
                              )
                            else if (e.status == 'PAUSED')
                              HButton(
                                label: tr('继续会议'),
                                variant: HButtonVariant.primary,
                                compact: true,
                                pill: true,
                                onPressed: e.resume,
                              )
                            else
                              _statusPill(h, e.status, _statuses[e.status]!),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(HRadius.pill),
                          child: Container(
                            height: 4,
                            color: h.border,
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: progressRatio,
                              child: Container(
                                color: nearSoftLimit ? HColors.warn : h.text,
                              ),
                            ),
                          ),
                        ),
                        if (s['error'] != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            tr(s['error']),
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: HColors.errorOn(h.dark),
                            ),
                          ),
                        ],
                        if (nearSoftLimit) ...[
                          const SizedBox(height: 6),
                          Text(
                            tr('已为总结预留预算'),
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: HColors.warnDeep,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(
                        HSpace.lg,
                        HSpace.sm,
                        HSpace.lg,
                        HSpace.md,
                      ),
                      itemCount: e.messages.length + (active ? 1 : 0),
                      itemBuilder: (_, i) {
                        if (active && i == 0) {
                          return bubble(
                            h,
                            name(e.speaker),
                            ValueListenableBuilder<String>(
                              valueListenable: stream,
                              builder: (_, text, _) =>
                                  Text(text.isEmpty ? '…' : text),
                            ),
                          );
                        }
                        return card(
                          ctx,
                          h,
                          e.messages[e.messages.length -
                              1 -
                              i +
                              (active ? 1 : 0)],
                        );
                      },
                    ),
                  ),
                  if (e.running)
                    Container(
                      margin: const EdgeInsets.fromLTRB(
                        HSpace.md,
                        HSpace.xs,
                        HSpace.md,
                        HSpace.sm,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: h.surface,
                        borderRadius: BorderRadius.circular(HRadius.xl),
                        border: Border.all(color: h.border),
                      ),
                      child: Row(
                        children: [
                          HIconButton(
                            icon: CupertinoIcons.pencil_ellipsis_rectangle,
                            tooltip: tr('将输入内容设为新议题'),
                            variant: HIconButtonVariant.ghost,
                            onPressed: () => send(ctx, change: true),
                          ),
                          Expanded(
                            child: TextField(
                              controller: input,
                              style: TextStyle(
                                fontSize: kBodySize,
                                color: h.text,
                              ),
                              decoration: InputDecoration(
                                hintText: tr('插话或 @成员'),
                                hintStyle: TextStyle(
                                  fontSize: kBodySize,
                                  color: h.textFaint,
                                ),
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 10,
                                ),
                              ),
                              onSubmitted: (_) => send(ctx),
                            ),
                          ),
                          HIconButton(
                            icon: CupertinoIcons.arrow_up,
                            variant: HIconButtonVariant.primary,
                            onPressed: () => send(ctx),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
