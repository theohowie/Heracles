// SPDX-License-Identifier: GPL-3.0
import 'package:flutter/material.dart';
import 'package:heracles_backend/heracles_backend.dart';

import '../i18n/l10n.dart';
import 'store.dart';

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

  Future<void> add({
    bool team = false,
    String? parent,
    MeetingRow? edit,
  }) async {
    parent ??= edit?['parent_id'];
    String name = edit?['name'] ?? '', description = edit?['description'] ?? '';
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          edit == null
              ? (team ? tr('新建部门') : tr('新建组织'))
              : (team ? tr('编辑部门') : tr('编辑组织')),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (team)
                DropdownButtonFormField<String>(
                  initialValue: parent ?? '',
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('上级部门')),
                  items: [
                    DropdownMenuItem(value: '', child: Text(tr('直属部门'))),
                    for (final d in departments)
                      if (d['id'] != edit?['id'])
                        DropdownMenuItem(
                          value: d['id'] as String,
                          child: Text(d['name']),
                        ),
                  ],
                  onChanged: (v) => parent = v == '' ? null : v,
                ),
              TextFormField(
                initialValue: name,
                decoration: InputDecoration(labelText: tr('名称')),
                onChanged: (v) => name = v.trim(),
              ),
              TextFormField(
                initialValue: description,
                decoration: InputDecoration(labelText: tr('职责说明')),
                onChanged: (v) => description = v.trim(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () {
              if (name.isNotEmpty) Navigator.pop(ctx, true);
            },
            child: Text(tr('保存')),
          ),
        ],
      ),
    );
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
          parent,
        );
      } on ArgumentError catch (error) {
        warn(error);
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

  void warn(ArgumentError error) {
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr(error.message))));
  }

  Widget remove(MeetingRow row, String kind) => IconButton(
    icon: Icon(Icons.delete_outline),
    tooltip: tr('移除'),
    onPressed: () async {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            row['name'] ?? widget.agents[row['agent_id']]?.name ?? tr('已停用成员'),
          ),
          content: Text(switch (kind) {
            'org' => tr('移除组织及全部部门和成员关系，保留历史会议。'),
            'team' => tr('删除部门，下级部门和成员移至上一级。'),
            _ => tr('移出组织，下属改向原上级汇报。'),
          }),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('移除')),
            ),
          ],
        ),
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
        warn(error);
      }
    },
  );

  Future<void> assign(GroupMember m) async {
    final current = staff.where((a) => a['agent_id'] == m.id).firstOrNull;
    String position = current?['position'] ?? '';
    String team = current?['department_id'] ?? departments.first['id'];
    int level = current?['level'] ?? 2;
    String manager = current?['manager_id'] ?? '';
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(m.name),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: team,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr('部门')),
                items: [
                  for (final d in departments)
                    DropdownMenuItem(
                      value: d['id'] as String,
                      child: Text(d['name']),
                    ),
                ],
                onChanged: (v) => team = v!,
              ),
              TextFormField(
                initialValue: position,
                decoration: InputDecoration(labelText: tr('职位与职责')),
                onChanged: (v) => position = v.trim(),
              ),
              DropdownButtonFormField<int>(
                initialValue: level,
                items: [
                  DropdownMenuItem(value: 1, child: Text(tr('L1 管理层'))),
                  DropdownMenuItem(value: 2, child: Text(tr('L2 执行层'))),
                ],
                onChanged: (v) => level = v!,
              ),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: manager,
                decoration: InputDecoration(labelText: tr('汇报对象')),
                items: [
                  DropdownMenuItem(value: '', child: Text(tr('Owner · 我'))),
                  for (final a in staff)
                    if (a['agent_id'] != m.id)
                      DropdownMenuItem(
                        value: a['agent_id'] as String,
                        child: Text(
                          widget.agents[a['agent_id']]?.name ?? tr('已停用成员'),
                        ),
                      ),
                ],
                onChanged: (v) => manager = v!,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('保存')),
          ),
        ],
      ),
    );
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
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr(error.message))));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(tr('组织与职责')),
      actions: [
        IconButton(
          tooltip: tr('新建组织'),
          icon: const Icon(Icons.add_business),
          onPressed: add,
        ),
      ],
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (orgs.isEmpty)
            FilledButton(onPressed: add, child: Text(tr('新建组织'))),
          for (final row in orgs)
            ListTile(
              selected: org == row['id'],
              title: Text(row['name']),
              subtitle: Text(row['description'] ?? ''),
              onTap: () {
                org = row['id'];
                refresh();
              },
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  remove(row, 'org'),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => add(edit: row),
                  ),
                ],
              ),
            ),
          if (org != null) ...[
            const Divider(),
            ListTile(
              title: Text(tr('部门')),
              trailing: IconButton(
                onPressed: () => add(team: true),
                icon: const Icon(Icons.add),
              ),
            ),
            for (final d in departments)
              ListTile(
                title: Text(d['name']),
                subtitle: Text(
                  departments
                          .where((p) => p['id'] == d['parent_id'])
                          .firstOrNull?['name'] ??
                      tr('直属部门'),
                ),
                onTap: () => add(team: true, edit: d),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    remove(d, 'team'),
                    IconButton(
                      tooltip: tr('添加下级部门'),
                      icon: const Icon(Icons.account_tree_outlined),
                      onPressed: () => add(team: true, parent: d['id']),
                    ),
                  ],
                ),
              ),
            const Divider(),
            ListTile(
              title: Text(tr('L0 · 我（Owner）')),
              subtitle: Text(tr('选择成员设置职位和汇报对象，职位不授予工具权限。')),
            ),
            for (final a in staff)
              if (!widget.agents.containsKey(a['agent_id']))
                ListTile(
                  title: Text(tr('已停用成员')),
                  subtitle: Text(a['position'] ?? ''),
                  trailing: remove(a, 'member'),
                ),
            if (departments.isEmpty) Text(tr('请先添加部门')),
            if (departments.isNotEmpty)
              for (final m in widget.agents.values)
                Builder(
                  builder: (_) {
                    final a = staff
                        .where((s) => s['agent_id'] == m.id)
                        .firstOrNull;
                    return ListTile(
                      title: Text(m.name),
                      subtitle: Text(
                        a == null
                            ? tr('未加入')
                            : '${a["department"]} · L${a["level"]} ${a["position"]} → ${widget.agents[a["manager_id"]]?.name ?? "Owner"}',
                      ),
                      trailing: a == null ? null : remove(a, 'member'),
                      onTap: () => assign(m),
                    );
                  },
                ),
          ],
        ],
      ),
    ),
  );
}
