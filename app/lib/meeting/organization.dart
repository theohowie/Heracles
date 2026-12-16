// SPDX-License-Identifier: GPL-3.0
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:heracles_backend/heracles_backend.dart';

import '../i18n/l10n.dart';
import '../theme/app_theme.dart';
import '../widgets/h_ui/h_ui.dart';
import '../widgets/settings_kit.dart';
import 'store.dart';

Widget _ensureHueScope(BuildContext context, Widget child) {
  if (context.dependOnInheritedWidgetOfExactType<HueScope>() != null) {
    return child;
  }
  final dark = Theme.of(context).brightness == Brightness.dark;
  return HueScope(hue: dark ? Hue.darkHue : Hue.lightHue, child: child);
}

class OrganizationPage extends StatefulWidget {
  const OrganizationPage(this.agents, {super.key});
  final Map<String, GroupMember> agents;
  @override
  State<OrganizationPage> createState() => _Organizations();
}

class _Organizations extends State<OrganizationPage> {
  List<MeetingRow> orgs = [], departments = [], staff = [];
  String? org;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    final db = await MeetingStore.shared;
    final rows = await db.organizations();
    org ??= rows.firstOrNull?['id'];
    final selected = org;
    final teams = selected == null
        ? <MeetingRow>[]
        : await db.departments(selected);
    final people = selected == null ? <MeetingRow>[] : await db.staff(selected);
    if (mounted && org == selected) {
      setState(() {
        orgs = rows;
        departments = teams;
        staff = people;
      });
    }
  }

  void warn(BuildContext ctx, ArgumentError error) {
    if (ctx.mounted) {
      showHToast(ctx, tr(error.message), kind: HToastKind.error);
    }
  }

  Future<void> add(
    BuildContext ctx, {
    bool team = false,
    String? parent,
    MeetingRow? edit,
  }) async {
    parent ??= edit?['parent_id'];
    final nameCtrl = TextEditingController(text: edit?['name'] ?? '');
    final descCtrl = TextEditingController(text: edit?['description'] ?? '');
    final parentOptions = <String>[
      '',
      for (final d in departments)
        if (d['id'] != edit?['id']) d['id'] as String,
    ];
    String selectedParent = parent ?? '';

    final yes = await showHSheet<bool>(
      ctx,
      title: edit == null
          ? (team ? tr('新建部门') : tr('新建组织'))
          : (team ? tr('编辑部门') : tr('编辑组织')),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (innerCtx, setSheetState) {
          final h = Hue.of(innerCtx);
          final parentLabel = selectedParent.isEmpty
              ? tr('直属部门')
              : '${departments.where((d) => d['id'] == selectedParent).firstOrNull?['name'] ?? tr('直属部门')}';
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (team) ...[
                Material(
                  color: h.surfaceAlt,
                  borderRadius: BorderRadius.circular(HRadius.md),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(HRadius.md),
                    onTap: () async {
                      final picked = await showHRadioListSheet<String>(
                        innerCtx,
                        title: tr('上级部门'),
                        current: selectedParent,
                        options: parentOptions,
                        labelOf: (id) => id.isEmpty
                            ? tr('直属部门')
                            : '${departments.firstWhere((d) => d['id'] == id)['name']}',
                      );
                      if (picked != null) {
                        setSheetState(() => selectedParent = picked);
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          Text(
                            tr('上级部门'),
                            style: TextStyle(
                              fontSize: kBodySize,
                              fontWeight: FontWeight.w500,
                              color: h.text,
                            ),
                          ),
                          const SizedBox(width: HSpace.md),
                          Expanded(
                            child: Text(
                              parentLabel,
                              textAlign: TextAlign.end,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: kBodySize,
                                color: h.textDim,
                              ),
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
                ),
                const SizedBox(height: HSpace.md),
              ],
              HTextField(
                controller: nameCtrl,
                label: tr('名称'),
                hint: tr('名称'),
              ),
              const SizedBox(height: HSpace.md),
              HTextField(
                controller: descCtrl,
                label: tr('职责说明'),
                hint: tr('职责说明'),
                maxLines: 2,
              ),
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
                      if (nameCtrl.text.trim().isNotEmpty) {
                        Navigator.pop(sheetCtx, true);
                      }
                    },
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
    final name = nameCtrl.text.trim();
    final description = descCtrl.text.trim();
    nameCtrl.dispose();
    descCtrl.dispose();
    if (yes != true) return;

    final db = (await MeetingStore.shared).db;
    final values = {'name': name, 'description': description};
    final id = edit?['id'] ?? meetingId();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (team) {
      try {
        await (await MeetingStore.shared).saveDepartment(
          org!,
          id,
          name,
          description,
          selectedParent.isEmpty ? null : selectedParent,
        );
      } on ArgumentError catch (error) {
        if (ctx.mounted) warn(ctx, error);
        return;
      }
    } else if (edit != null) {
      await db.update(
        'organizations',
        {...values, 'updated_at': now},
        where: 'id=?',
        whereArgs: [id],
      );
    } else {
      await db.insert('organizations', {
        'id': id,
        'owner_id': 'local',
        'created_at': now,
        'updated_at': now,
        ...values,
      });
      org = id;
    }
    await refresh();
  }

  Widget remove(BuildContext ctx, Hue h, MeetingRow row, String kind) =>
      HIconButton(
        icon: CupertinoIcons.trash,
        tooltip: tr('移除'),
        variant: HIconButtonVariant.ghost,
        onPressed: () async {
          final yes = await showHSheet<bool>(
            ctx,
            title:
                row['name'] ??
                widget.agents[row['agent_id']]?.name ??
                tr('已停用成员'),
            builder: (sheetCtx) {
              final sh = Hue.of(sheetCtx);
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    switch (kind) {
                      'org' => tr('移除组织及全部部门和成员关系，保留历史会议。'),
                      'team' => tr('删除部门，下级部门和成员移至上一级。'),
                      _ => tr('移出组织，下属改向原上级汇报。'),
                    },
                    style: TextStyle(fontSize: kBodySize, color: sh.textDim),
                  ),
                  const SizedBox(height: HSpace.lg),
                  HButtonRow(
                    children: [
                      HButton(
                        label: tr('取消'),
                        variant: HButtonVariant.secondary,
                        onPressed: () => Navigator.pop(sheetCtx, false),
                      ),
                      HButton(
                        label: tr('移除'),
                        variant: HButtonVariant.danger,
                        onPressed: () => Navigator.pop(sheetCtx, true),
                      ),
                    ],
                  ),
                ],
              );
            },
          );
          if (yes != true) return;
          final db = await MeetingStore.shared;
          try {
            switch (kind) {
              case 'org':
                await db.archiveOrganization(row['id']);
                if (org == row['id']) org = null;
              case 'team':
                await db.removeDepartment(org!, row['id']);
              default:
                await db.removeMember(org!, row['agent_id']);
            }
            await refresh();
          } on ArgumentError catch (error) {
            if (ctx.mounted) warn(ctx, error);
          }
        },
      );

  Future<void> assign(BuildContext ctx, GroupMember m) async {
    final current = staff.where((a) => a['agent_id'] == m.id).firstOrNull;
    final posCtrl = TextEditingController(text: current?['position'] ?? '');
    String team = current?['department_id'] ?? departments.first['id'];
    int level = current?['level'] ?? 2;
    String manager = current?['manager_id'] ?? '';
    final managerOptions = <String>[
      '',
      for (final a in staff)
        if (a['agent_id'] != m.id) a['agent_id'] as String,
    ];

    final yes = await showHSheet<bool>(
      ctx,
      title: m.name,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (innerCtx, setSheetState) {
          final h = Hue.of(innerCtx);
          final deptName =
              '${departments.where((d) => d['id'] == team).firstOrNull?['name'] ?? ''}';
          final managerName = manager.isEmpty
              ? tr('Owner · 我')
              : widget.agents[manager]?.name ?? tr('已停用成员');
          Widget rowPicker(String label, String val, VoidCallback onTap) =>
              Material(
                color: h.surfaceAlt,
                borderRadius: BorderRadius.circular(HRadius.md),
                child: InkWell(
                  borderRadius: BorderRadius.circular(HRadius.md),
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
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
                            val,
                            textAlign: TextAlign.end,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: kBodySize,
                              color: h.textDim,
                            ),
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

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              rowPicker(tr('部门'), deptName, () async {
                final picked = await showHRadioListSheet<String>(
                  innerCtx,
                  title: tr('部门'),
                  current: team,
                  options: departments.map((d) => d['id'] as String).toList(),
                  labelOf: (id) =>
                      '${departments.firstWhere((d) => d['id'] == id)['name']}',
                );
                if (picked != null) setSheetState(() => team = picked);
              }),
              const SizedBox(height: HSpace.md),
              HTextField(
                controller: posCtrl,
                label: tr('职位与职责'),
                hint: tr('职位与职责'),
              ),
              const SizedBox(height: HSpace.md),
              HSegmentedControl<int>(
                value: level,
                options: const [1, 2],
                labelOf: (l) => l == 1 ? tr('L1 管理层') : tr('L2 执行层'),
                onChanged: (l) => setSheetState(() => level = l),
              ),
              const SizedBox(height: HSpace.md),
              rowPicker(tr('汇报对象'), managerName, () async {
                final picked = await showHRadioListSheet<String>(
                  innerCtx,
                  title: tr('汇报对象'),
                  current: manager,
                  options: managerOptions,
                  labelOf: (id) => id.isEmpty
                      ? tr('Owner · 我')
                      : widget.agents[id]?.name ?? tr('已停用成员'),
                );
                if (picked != null) setSheetState(() => manager = picked);
              }),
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
                    onPressed: () => Navigator.pop(sheetCtx, true),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
    final position = posCtrl.text.trim();
    posCtrl.dispose();
    if (yes != true) return;
    try {
      await (await MeetingStore.shared).assign(
        org!,
        m.id,
        team,
        position,
        level,
        manager.isEmpty ? null : manager,
      );
      await refresh();
    } on ArgumentError catch (error) {
      if (ctx.mounted) warn(ctx, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _ensureHueScope(
      context,
      Builder(
        builder: (ctx) {
          final h = Hue.of(ctx);
          return Scaffold(
            backgroundColor: h.bg,
            appBar: AppBar(
              backgroundColor: h.bg,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              scrolledUnderElevation: 0,
              iconTheme: IconThemeData(color: h.text),
              title: Text(
                tr('组织与职责'),
                style: TextStyle(
                  fontSize: kTitleSize,
                  fontWeight: FontWeight.w700,
                  color: h.text,
                ),
              ),
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: HSpace.sm),
                  child: HIconButton(
                    icon: CupertinoIcons.add,
                    tooltip: tr('新建组织'),
                    onPressed: () => add(ctx),
                  ),
                ),
              ],
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.only(
                  top: HSpace.sm,
                  bottom: HSpace.xxl,
                ),
                children: [
                  if (orgs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(HSpace.xl),
                      child: Column(
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: BoxDecoration(
                              color: h.surfaceAlt,
                              borderRadius: BorderRadius.circular(HRadius.lg),
                            ),
                            child: Icon(
                              CupertinoIcons.building_2_fill,
                              size: 28,
                              color: h.textDim,
                            ),
                          ),
                          const SizedBox(height: HSpace.lg),
                          HButton(
                            label: tr('新建组织'),
                            icon: CupertinoIcons.add,
                            pill: true,
                            onPressed: () => add(ctx),
                          ),
                        ],
                      ),
                    )
                  else
                    SettingsGroupCard(
                      children: [
                        for (final row in orgs)
                          Builder(
                            builder: (_) {
                              final selected = org == row['id'];
                              return Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () {
                                    org = row['id'];
                                    refresh();
                                  },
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
                                          width: 10,
                                          height: 10,
                                          decoration: BoxDecoration(
                                            color: selected
                                                ? h.text
                                                : h.border,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: HSpace.md),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                row['name'],
                                                style: TextStyle(
                                                  fontSize: kBodySize,
                                                  fontWeight: selected
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                  color: h.text,
                                                ),
                                              ),
                                              if ((row['description'] ?? '')
                                                  .toString()
                                                  .isNotEmpty) ...[
                                                const SizedBox(height: 2),
                                                Text(
                                                  row['description'],
                                                  style: TextStyle(
                                                    fontSize: kBodySize,
                                                    color: h.textFaint,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        remove(ctx, h, row, 'org'),
                                        HIconButton(
                                          icon: CupertinoIcons.pencil,
                                          variant: HIconButtonVariant.ghost,
                                          onPressed: () =>
                                              add(ctx, edit: row),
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
                  if (org != null) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        HSpace.lg,
                        HSpace.md,
                        HSpace.lg,
                        HSpace.sm,
                      ),
                      child: Row(
                        children: [
                          Text(
                            tr('部门'),
                            style: TextStyle(
                              fontSize: kBodySize,
                              fontWeight: FontWeight.w600,
                              color: h.textFaint,
                              letterSpacing: 0.6,
                            ),
                          ),
                          const Spacer(),
                          HIconButton(
                            icon: CupertinoIcons.add,
                            variant: HIconButtonVariant.tinted,
                            onPressed: () => add(ctx, team: true),
                          ),
                        ],
                      ),
                    ),
                    if (departments.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: HSpace.lg,
                          vertical: HSpace.sm,
                        ),
                        child: HButton(
                          label: tr('新建部门'),
                          icon: CupertinoIcons.add,
                          variant: HButtonVariant.secondary,
                          expand: true,
                          onPressed: () => add(ctx, team: true),
                        ),
                      )
                    else
                      SettingsGroupCard(
                        children: [
                          for (final d in departments)
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => add(ctx, team: true, edit: d),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 14,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              d['name'],
                                              style: TextStyle(
                                                fontSize: kBodySize,
                                                fontWeight: FontWeight.w600,
                                                color: h.text,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              departments
                                                      .where(
                                                        (p) =>
                                                            p['id'] ==
                                                            d['parent_id'],
                                                      )
                                                      .firstOrNull?['name'] ??
                                                  tr('直属部门'),
                                              style: TextStyle(
                                                fontSize: kBodySize,
                                                color: h.textFaint,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      remove(ctx, h, d, 'team'),
                                      HIconButton(
                                        icon: CupertinoIcons.add_circled,
                                        tooltip: tr('添加下级部门'),
                                        variant: HIconButtonVariant.ghost,
                                        onPressed: () => add(
                                          ctx,
                                          team: true,
                                          parent: d['id'],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    SettingsSectionLabel(tr('L0 · 我（Owner）')),
                    if (departments.isNotEmpty)
                      SettingsGroupCard(
                        children: [
                          for (final a in staff)
                            if (!widget.agents.containsKey(a['agent_id']))
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 14,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            tr('已停用成员'),
                                            style: TextStyle(
                                              fontSize: kBodySize,
                                              fontWeight: FontWeight.w500,
                                              color: h.textDim,
                                            ),
                                          ),
                                          if ((a['position'] ?? '')
                                              .toString()
                                              .isNotEmpty)
                                            Text(
                                              a['position'],
                                              style: TextStyle(
                                                fontSize: kBodySize,
                                                color: h.textFaint,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    remove(ctx, h, a, 'member'),
                                  ],
                                ),
                              ),
                          for (final m in widget.agents.values)
                            Builder(
                              builder: (_) {
                                final a = staff
                                    .where((s) => s['agent_id'] == m.id)
                                    .firstOrNull;
                                return Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: () => assign(ctx, m),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                        vertical: 14,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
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
                                                  a == null
                                                      ? tr('未加入')
                                                      : '${a["department"]} · L${a["level"]} ${a["position"]} → ${widget.agents[a["manager_id"]]?.name ?? "Owner"}',
                                                  style: TextStyle(
                                                    fontSize: kBodySize,
                                                    color: h.textFaint,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (a != null)
                                            remove(ctx, h, a, 'member'),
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
                              },
                            ),
                        ],
                      ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
