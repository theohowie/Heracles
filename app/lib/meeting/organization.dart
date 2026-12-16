// SPDX-License-Identifier: GPL-3.0
import 'package:flutter/material.dart';
import 'package:heracles_backend/heracles_backend.dart';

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
    String name = edit?['name'] ?? '', description = edit?['description'] ?? '';
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${edit == null ? "新建" : "编辑"}${team ? "部门" : "组织"}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                decoration: const InputDecoration(labelText: '名称'),
                onChanged: (v) => name = v.trim(),
              ),
              TextFormField(
                initialValue: description,
                decoration: const InputDecoration(labelText: '职责说明'),
                onChanged: (v) => description = v.trim(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (name.isNotEmpty) Navigator.pop(ctx, true);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    final db = (await MeetingStore.shared).db;
    final values = {'name': name, 'description': description};
    final id = edit?['id'] ?? meetingId();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (edit != null) {
      await db.update(
        team ? 'departments' : 'organizations',
        {...values, if (!team) 'updated_at': now},
        where: 'id=?',
        whereArgs: [id],
      );
    } else if (team) {
      await db.insert('departments', {
        'id': id,
        'organization_id': org,
        'parent_id': parent,
        ...values,
      });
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
                decoration: const InputDecoration(labelText: '部门'),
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
                decoration: const InputDecoration(labelText: '职位与职责'),
                onChanged: (v) => position = v.trim(),
              ),
              DropdownButtonFormField<int>(
                initialValue: level,
                items: const [
                  DropdownMenuItem(value: 1, child: Text('L1 管理层')),
                  DropdownMenuItem(value: 2, child: Text('L2 执行层')),
                ],
                onChanged: (v) => level = v!,
              ),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: manager,
                decoration: const InputDecoration(labelText: '汇报对象'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('Owner · 我')),
                  for (final a in staff)
                    if (a['agent_id'] != m.id)
                      DropdownMenuItem(
                        value: a['agent_id'] as String,
                        child: Text(
                          widget.agents[a['agent_id']]?.name ?? '已停用成员',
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
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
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
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('组织与职责'),
      actions: [
        IconButton(
          tooltip: '新建组织',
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
            FilledButton(onPressed: add, child: const Text('新建组织')),
          for (final row in orgs)
            ListTile(
              selected: org == row['id'],
              title: Text(row['name']),
              subtitle: Text(row['description'] ?? ''),
              onTap: () {
                org = row['id'];
                refresh();
              },
              trailing: IconButton(
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => add(edit: row),
              ),
            ),
          if (org != null) ...[
            const Divider(),
            ListTile(
              title: const Text('部门'),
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
                      '直属部门',
                ),
                onTap: () => add(team: true, edit: d),
                trailing: IconButton(
                  tooltip: '添加下级部门',
                  icon: const Icon(Icons.account_tree_outlined),
                  onPressed: () => add(team: true, parent: d['id']),
                ),
              ),
            const Divider(),
            const ListTile(
              title: Text('L0 · 我（Owner）'),
              subtitle: Text('选择成员设置职位和汇报对象，职位不授予工具权限。'),
            ),
            if (departments.isEmpty) const Text('请先添加部门'),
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
                            ? '未加入'
                            : '${a["department"]} · L${a["level"]} ${a["position"]} → ${widget.agents[a["manager_id"]]?.name ?? "Owner"}',
                      ),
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
