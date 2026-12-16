// SPDX-License-Identifier: GPL-3.0
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:heracles_backend/heracles_backend.dart';

import '../services/group_chat_store.dart';
import '../services/settings_controller.dart';
import 'store.dart';
import 'organization.dart';

Future<void> recoverMeetings(
  NavigatorState nav,
  SettingsController settings,
) async {
  if (defaultTargetPlatform != TargetPlatform.android) return;
  final store = await MeetingStore.shared;
  for (final row in store.recovered.toList()) {
    if (!nav.mounted) return;
    final choice = await showDialog<bool>(
      context: nav.context,
      builder: (ctx) => AlertDialog(
        title: const Text('会议意外中断，已暂停'),
        content: Text(row['title']),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('终止归档'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('继续会议'),
          ),
        ],
      ),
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

const _statuses = {
  'RUNNING': '进行中',
  'PAUSED': '已暂停',
  'TERMINATED': '已终止',
  'COMPLETED': '已完成',
  'WAITING_APPROVAL': '待审批',
  'APPROVED': '已通过',
  'REJECTED': '已驳回',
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
      appBar: AppBar(
        title: const Text('会议工作台'),
        actions: [
          IconButton(
            tooltip: '组织与职责',
            icon: const Icon(Icons.account_tree_outlined),
            onPressed: () async {
              await Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => OrganizationPage(agents)),
              );
              await reload();
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: agents.isEmpty ? null : () => open(),
        label: const Text('发起会议'),
        icon: const Icon(Icons.add),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (agents.isEmpty) const ListTile(title: Text('请先在群聊中添加并启用成员')),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SearchBar(
                hintText: '搜索会议与决议',
                leading: const Icon(Icons.search),
                onChanged: (s) => setState(() => search = s),
              ),
            ),
            Expanded(
              child: rows == null
                  ? const Center(child: CircularProgressIndicator())
                  : rows.isEmpty
                  ? const Center(child: Text('暂无会议'))
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 96),
                      itemCount: rows.length,
                      itemBuilder: (_, i) {
                        final r = rows[i];
                        return ListTile(
                          leading: const Icon(Icons.forum_outlined),
                          title: Text('${r["org"] ?? "临时团队"} · ${r["title"]}'),
                          subtitle: Text(
                            '${DateTime.fromMillisecondsSinceEpoch(r["created_at"]).toString().substring(0, 16)} · ${_statuses[r["status"]]}',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => open(r['id']),
                        );
                      },
                    ),
            ),
          ],
        ),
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
  final form = GlobalKey<FormState>();
  final values = <String, String>{};
  late final selected = widget.agents.map((m) => m.id).toSet();
  late String host = selected.first;
  String style = 'STANDARD';
  String org = '', type = 'ALL_HANDS';
  Map<String, String> get positions => {
    for (final a in widget.people[org] ?? <MeetingRow>[])
      a['agent_id']:
          '${widget.orgs.firstWhere((o) => o["id"] == org)["name"]} · ${a["department"]} L${a["level"]} ${a["position"]}，上级 ${a["manager_id"] ?? "Owner"}',
  };
  bool approval = true, alerts = false, polish = false;
  Widget field(
    String key,
    String label, {
    String initial = '',
    int? minimum,
    int? maximum,
    bool required = false,
    int lines = 1,
  }) => TextFormField(
    initialValue: initial,
    decoration: InputDecoration(labelText: label),
    maxLines: lines,
    keyboardType: minimum == null ? null : TextInputType.number,
    validator: (s) => minimum != null && (int.tryParse(s ?? '') ?? 0) < minimum
        ? '最小值 $minimum'
        : maximum != null && (int.tryParse(s ?? '') ?? 0) > maximum
        ? '最大值 $maximum'
        : key == 'agenda' &&
              (s ?? '')
                  .split('\n')
                  .any(
                    (line) =>
                        line.trim().isNotEmpty &&
                        line.split(RegExp('[|｜]')).first.trim().isEmpty,
                  )
        ? '每条议程都需要标题'
        : required && (s ?? '').trim().isEmpty
        ? '请填写$label'
        : null,
    onSaved: (s) => values[key] = s!.trim(),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('发起会议')),
    body: SafeArea(
      child: Form(
        key: form,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              field('title', '会议名称', required: true),
              DropdownButtonFormField<String>(
                initialValue: org,
                isExpanded: true,
                items: [
                  const DropdownMenuItem(value: '', child: Text('临时团队')),
                  for (final o in widget.orgs)
                    DropdownMenuItem(
                      value: o['id'] as String,
                      child: Text(o['name']),
                    ),
                ],
                onChanged: (v) => setState(() {
                  org = v!;
                  selected
                    ..clear()
                    ..addAll(
                      widget.agents
                          .where(
                            (m) => org.isEmpty || positions.containsKey(m.id),
                          )
                          .map((m) => m.id),
                    );
                  if (selected.isEmpty) selected.add(widget.agents.first.id);
                  host = selected.first;
                }),
              ),
              if (org.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: type,
                  items: [
                    for (final p in {
                      'ALL_HANDS': '全员会议',
                      'EXECUTIVE': '管理层会议',
                      'DEPARTMENT': '部门会议',
                      'CROSS_DEPARTMENT': '跨部门会议',
                    }.entries)
                      DropdownMenuItem(value: p.key, child: Text(p.value)),
                  ],
                  onChanged: (v) => setState(() => type = v!),
                ),
              field('description', '会议背景', lines: 2),
              field('agenda', '议程（每行一项，标题｜说明）', required: true, lines: 4),
              const SizedBox(height: 20),
              const Text('参会成员 · 点击麦克风指定主持人'),
              for (final m in widget.agents)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Checkbox(
                    value: selected.contains(m.id),
                    onChanged: (v) => setState(() {
                      if (v!) {
                        selected.add(m.id);
                      } else if (selected.length > 1) {
                        selected.remove(m.id);
                        if (host == m.id) host = selected.first;
                      }
                    }),
                  ),
                  title: Text(m.name),
                  subtitle: Text(m.modelId),
                  trailing: IconButton(
                    tooltip: '主持人',
                    onPressed: () => setState(() {
                      host = m.id;
                      selected.add(host);
                    }),
                    icon: Icon(host == m.id ? Icons.mic : Icons.mic_none),
                  ),
                ),
              DropdownButtonFormField(
                initialValue: style,
                items: [
                  for (final e in {
                    'STANDARD': '常规协作',
                    'DEBATE': '深度辩论',
                    'FREE_DISCUSSION': '自由研讨',
                  }.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (s) => setState(() => style = s!),
              ),
              field('rounds', '每项讨论轮次', initial: '5', minimum: 1),
              field('budget', '总 Token 预算', initial: '30000', minimum: 500),
              field(
                'reserve',
                '总结预留比例（%）',
                initial: '15',
                minimum: 1,
                maximum: 99,
              ),
              field('timeout', '会议时限（秒）', initial: '1800', minimum: 1),
              SwitchListTile(
                title: const Text('决议需我审批'),
                value: approval,
                onChanged: (v) => setState(() => approval = v),
              ),
              SwitchListTile(
                title: const Text('口语化播报（额外调用模型）'),
                value: polish,
                onChanged: (v) => setState(() => polish = v),
              ),
              if (style == 'STANDARD')
                SwitchListTile(
                  title: const Text('汇报后允许风险质疑'),
                  value: alerts,
                  onChanged: (v) => setState(() => alerts = v),
                ),
              FilledButton(
                onPressed: () {
                  if (!form.currentState!.validate()) return;
                  form.currentState!.save();
                  final agenda = <Map<String, String>>[];
                  for (final line in values['agenda']!.split('\n')) {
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
                      positions: positions,
                      title: values['title']!,
                      description: values['description']!,
                      members: widget.agents
                          .where((m) => selected.contains(m.id))
                          .toList(),
                      host: host,
                      agenda: agenda,
                      style: style,
                      rounds: int.parse(values['rounds']!),
                      budget: int.parse(values['budget']!),
                      reserve: int.parse(values['reserve']!) / 100,
                      timeout: int.parse(values['timeout']!),
                      approval: approval,
                      polish: polish,
                      alerts: alerts,
                    ),
                  );
                },
                child: const Text('开始会议'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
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
        ? '${phaseLabels[engine.phase]} · 议程 ${engine.index + 1}/${engine.state["agenda"].length} · 第 ${engine.round} 轮'
        : '';
    if (progress == next) return;
    progress = next;
    try {
      await service.invokeMethod<void>(next.isEmpty ? 'end' : 'progress', next);
    } on PlatformException {
      if (mounted) setState(() => engine.state['error'] = '无法启动后台服务，请保持应用在前台');
    } on MissingPluginException {
      return;
    }
  }

  final input = TextEditingController();
  final stream = ValueNotifier('');
  late final MeetingOrchestrator engine;
  String name(String? id) =>
      engine.members.where((m) => m.id == id).firstOrNull?.name ?? '我';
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

  void send({bool change = false}) {
    final text = input.text.trim();
    if (text.isEmpty) return;
    input.clear();
    unawaited(engine.intervene(text, change: change));
  }

  Future<void> editDraft(String minutes) async {
    final id = widget.data['id'] as String;
    var value =
        await widget.store.draft(id) ?? minutes.split('【建议任务】').last.trim();
    if (!mounted) return;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('决议任务草稿'),
        content: TextFormField(
          initialValue: value,
          minLines: 3,
          maxLines: 6,
          onChanged: (text) => value = text.trim(),
          decoration: const InputDecoration(helperText: '仅保存到本次会议，不派发'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (value.isNotEmpty) Navigator.pop(ctx, true);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (save != true || !mounted) return;
    await widget.store.saveDraft(id, value);
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已保存到本次会议')));
    }
  }

  Widget bubble(String title, Widget body, {bool mine = false}) => Align(
    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
    child: Card(
      color: mine ? Theme.of(context).colorScheme.primaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            body,
          ],
        ),
      ),
    ),
  );
  Widget card(MeetingRow m) {
    final text = m['text'] as String;
    final who = name(m['agent']);
    switch (m['kind']) {
      case 'phase':
        return Padding(
          padding: const EdgeInsets.all(10),
          child: Center(child: Text('— $text —')),
        );
      case 'initial':
        final o = m['detail'];
        return Card(
          child: ExpansionTile(
            title: Text('$who · 初始观点'),
            subtitle: Text(
              '${text.split("\n").first}\n置信度 ${o["confidence"] ?? "—"} · 风险 ${o["risks"] ?? "未列出"}',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            children: [ListTile(title: SelectableText(text))],
          ),
        );
      case 'minutes':
        return bubble(
          '会议纪要与决议',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final section in text.split(RegExp(r'(?=【)')))
                if (section.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SelectableText(section),
                  ),
              if (engine.status == 'WAITING_APPROVAL')
                Wrap(
                  children: [
                    FilledButton(
                      onPressed: () => engine.approve(true),
                      child: const Text('确认决议'),
                    ),
                    TextButton(
                      onPressed: () => engine.approve(false),
                      child: const Text('驳回'),
                    ),
                  ],
                ),
              if (['APPROVED', 'COMPLETED'].contains(engine.status))
                TextButton.icon(
                  icon: const Icon(Icons.playlist_add),
                  label: const Text('转为任务草稿'),
                  onPressed: () => editDraft(text),
                ),
            ],
          ),
        );
      default:
        return bubble(
          m['kind'] == 'summary'
              ? '议程小结 · $who'
              : '$who · ${m["id"].toString().substring(0, 8)}',
          SelectableText(text),
          mine: m['kind'] == 'owner',
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = engine, s = e.state;
    final active = e.speaker.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(s['title']),
        actions: [
          Builder(
            builder: (ctx) => IconButton(
              onPressed: () => Scaffold.of(ctx).openEndDrawer(),
              icon: const Icon(Icons.tune),
            ),
          ),
        ],
      ),
      endDrawer: Drawer(
        child: SafeArea(
          child: ListView(
            children: [
              ListTile(
                title: Text(_statuses[e.status]!),
                subtitle: Text(
                  s["forced"] != null
                      ? 'P0 · ${name(s["forced"])}'
                      : e.running && s["scheduled"] != null
                      ? 'P${s["priority"]} · ${name(s["scheduled"])}\n${s["focus"]}'
                      : '下一位：动态调度',
                ),
              ),
              for (final m in e.members)
                ListTile(
                  title: Text(m.name),
                  subtitle: Text(
                    '${e.thinking.contains(m.id)
                        ? "思考中"
                        : e.speaker == m.id
                        ? "发言中"
                        : s["failed"][m.id] ?? "剩余发言 ${e.quotas[m.id]} 次"} · ${s["costs"][m.id] ?? 0} tokens',
                  ),
                  onTap: () {
                    input.text = '@${m.name} ';
                    Navigator.pop(context);
                  },
                ),
              if (e.running || e.status == 'PAUSED')
                ListTile(
                  title: const Text('终止并归档'),
                  onTap: () {
                    Navigator.pop(context);
                    e.terminate();
                  },
                ),
              if (!e.running && e.status != 'PAUSED')
                ListTile(
                  title: const Text('清空对话，保留决议与观点'),
                  onTap: () {
                    Navigator.pop(context);
                    e.clearChat();
                  },
                ),
              for (final o in e.opinions.where(
                (o) =>
                    o['phase'] == 0 &&
                    (o['index'] != e.index ||
                        e.phase != 0 ||
                        e.status == 'TERMINATED'),
              ))
                ExpansionTile(
                  title: Text(
                    '${name(o["agent"])} · 议程 ${o["index"] + 1} 观点演变',
                  ),
                  subtitle: Text(
                    o['topic'] ?? '议程记录',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  children: [
                    ListTile(
                      title: const Text('初始观点'),
                      subtitle: SelectableText(e.opinionText(o)),
                    ),
                    for (final review in e.opinions.where(
                      (r) =>
                          r['phase'] == 3 &&
                          r['agent'] == o['agent'] &&
                          r['index'] == o['index'] &&
                          r['revision'] == o['revision'],
                    ))
                      ListTile(
                        title: Text(
                          '复审 ${review["version"] + 1} · ${review["failed"] == true
                              ? "未取得结果"
                              : review["opinion_changed"] == true
                              ? "立场已修改"
                              : "未声明修改"}',
                        ),
                        subtitle: SelectableText(e.opinionText(review)),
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
            ListTile(
              title: Text(
                '${e.index + 1}/${s["agenda"].length} · ${e.agenda["title"]}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${phaseLabels[e.phase]} · ${e.round} 轮 · ${s["estimated"] == true ? "约" : ""}${e.usage}/${e.budget}',
              ),
              trailing: e.running
                  ? IconButton(
                      tooltip: '暂停',
                      onPressed: e.pause,
                      icon: const Icon(Icons.pause),
                    )
                  : e.status == 'PAUSED'
                  ? TextButton(onPressed: e.resume, child: const Text('继续会议'))
                  : Text(_statuses[e.status]!),
            ),
            LinearProgressIndicator(value: (e.usage / e.budget).clamp(0, 1)),
            if (s['error'] != null) Text(s['error']),
            if (s['land'] == true || e.usage >= e.soft) const Text('已为总结预留预算'),
            Expanded(
              child: ListView.builder(
                reverse: true,
                padding: const EdgeInsets.all(12),
                itemCount: e.messages.length + (active ? 1 : 0),
                itemBuilder: (_, i) {
                  if (active && i == 0) {
                    return bubble(
                      name(e.speaker),
                      ValueListenableBuilder<String>(
                        valueListenable: stream,
                        builder: (_, text, _) =>
                            Text(text.isEmpty ? '…' : text),
                      ),
                    );
                  }
                  return card(
                    e.messages[e.messages.length - 1 - i + (active ? 1 : 0)],
                  );
                },
              ),
            ),
            if (e.running)
              Row(
                children: [
                  IconButton(
                    tooltip: '将输入内容设为新议题',
                    onPressed: () => send(change: true),
                    icon: const Icon(Icons.edit_note),
                  ),
                  Expanded(
                    child: TextField(
                      controller: input,
                      decoration: const InputDecoration(hintText: '插话或 @成员'),
                      onSubmitted: (_) => send(),
                    ),
                  ),
                  IconButton(onPressed: send, icon: const Icon(Icons.send)),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
