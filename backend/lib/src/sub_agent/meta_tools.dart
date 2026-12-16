import 'dart:convert';

import 'package:dart_agent_core/dart_agent_core.dart';

import 'store.dart';

typedef MetaHandler = Future<Data> Function(String tool, Data arguments);

const _text = {'type': 'string'};
const _flag = {'type': 'boolean'};
const _strings = {'type': 'array', 'items': _text};

/// The caller binds the authenticated agent. No identity, policy or budget is
/// taken from model-supplied arguments.
List<Tool> metaTools({
  required bool root,
  bool canDelegate = false,
  required MetaHandler handle,
}) {
  Tool define(
    String name,
    String description,
    Data properties,
    List<String> requiredFields,
  ) => Tool(
    name: name,
    description: description,
    parameterMode: ToolParameterMode.object,
    parameters: {
      'type': 'object',
      'additionalProperties': false,
      'properties': properties,
      'required': requiredFields,
    },
    executable: (Map<String, dynamic> args) async {
      if (args.keys.any((key) => !properties.containsKey(key)) ||
          requiredFields.any((key) => args[key] == null)) {
        throw ArgumentError('INVALID_TASK');
      }
      final result = await handle(name, args);
      final stop =
          result['ok'] == true &&
          (name == 'delegate_task' ||
              name == 'submit_task_result' ||
              (name == 'request_parent_input' && args['blocking'] != false));
      return AgentToolResult(
        content: TextPart(jsonEncode(result)),
        stopFlag: stop,
      );
    },
  );
  return [
    if (!root)
      define(
        'submit_task_result',
        '提交最终结果和证据，结束当前任务。',
        {
          'status': {
            'type': 'string',
            'enum': ['completed', 'partial', 'failed'],
          },
          'summary': _text,
          'evidence': _strings,
          'artifacts': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'title': _text,
                'artifact_type': _text,
                'uri_or_content': _text,
              },
              'required': ['title', 'artifact_type', 'uri_or_content'],
            },
          },
        },
        ['status', 'summary', 'evidence', 'artifacts'],
      ),
    if (root || canDelegate) ...[
      define(
        'delegate_task',
        '创建独立子任务。同轮可并行派发最多三个，派发后自动挂起，完成后自动唤醒。'
            '可授权 read_file、list_files、web_search，coder 还可申请 write_file 或宿主提供的 run_shell_command（用户逐次确认，有路径限制时禁用终端）。'
            'target_scope 限定可访问的工作区相对路径。dependencies 填已有同级任务 ID，同轮可用 @1 表示第一个创建的同级任务。',
        {
          'objective': _text,
          'profile_id': {
            'type': 'string',
            'enum': ['researcher', 'coder', 'reviewer'],
          },
          'dependencies': _strings,
          'priority': {'type': 'integer'},
          'failure_policy': {
            'type': 'string',
            'enum': ['SKIP_DOWNSTREAM', 'FAIL_FAST', 'PASS_PARTIAL'],
          },
          'acceptance_criteria': _strings,
          'allowed_tools': _strings,
          'context_summary': const {
            'type': 'string',
            'description': '概述用户的原始目标、必要背景和全局约束。省略无关聊天历史、密钥、未授权文件和其他子代理的内部过程。',
          },
          'target_scope': _strings,
        },
        ['objective', 'profile_id', 'allowed_tools', 'context_summary'],
      ),
      define(
        'update_subtask',
        '修改直接子任务的目标，在下个检查点生效。',
        {
          'task_id': _text,
          'dependencies': _strings,
          'new_objective': _text,
          'reason': _text,
        },
        ['task_id', 'new_objective', 'reason'],
      ),
      define(
        'control_agent',
        '暂停、恢复、取消或返工直接子任务。',
        {
          'agent_id': _text,
          'action': {
            'type': 'string',
            'enum': ['pause', 'resume', 'cancel', 'rework'],
          },
          'cascade': _flag,
          'reason': _text,
        },
        ['agent_id', 'action'],
      ),
      define(
        'query_subtask_status',
        '查询直接子任务的最新摘要和状态。',
        {'task_id': _text},
        ['task_id'],
      ),
    ],
    define(
      'send_agent_message',
      '仅用于发送指令、进度或回复。严格使用已提供的关联代理 ID，禁止编造。回答提问时 message_type 使用 reply。',
      {'target_agent_id': _text, 'message_type': _text, 'content': _text},
      ['target_agent_id', 'message_type', 'content'],
    ),
    if (!root) ...[
      define(
        'request_parent_input',
        '向父代理提问，默认等待答复。',
        {'question': _text, 'blocking': _flag},
        ['question'],
      ),
      define(
        'request_permission_escalation',
        '请求用户批准一次具体工具调用。必须提供完整参数，获批后仅执行该次。',
        {
          'tool_name': _text,
          'reason': _text,
          'resource_scope': _text,
          'arguments': {'type': 'object'},
        },
        ['tool_name', 'reason', 'resource_scope', 'arguments'],
      ),
    ],
  ];
}
