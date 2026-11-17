// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **工具 schema 全局结构 lint（2026-11-17）**
//
// 历史事故：别名重名让 `tools` 里出现两个同名 function ⇒ 网关直接 400，
// 整轮任务什么都没做就失败。schema 形状错误同理（模型/网关解析不了）。
//
// 现有 `tool_schema_test.dart` 只钉了少数工具；这里对**全部工具**做结构检查：
//   · parameters 必须是 object，properties 必须是 map；
//   · required ⊆ properties；
//   · 每个属性必须声明 type；array 必须有 items.type；object 必须有 properties；
//   · enum 必须是非空字符串数组；每个属性必须有 description。
// 任何一条不满足 ⇒ 该工具在真实端点上有 400 风险，必须在发布前修。
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

const _validTypes = {
  'string',
  'number',
  'integer',
  'boolean',
  'array',
  'object',
};

void main() {
  final agent = HeraclesAgent(
    config: const BackendConfig(
      apiKey: 'test-not-used',
      modelName: 'm',
      baseUrl: 'http://127.0.0.1:1',
    ),
    capabilities: const Capabilities(),
  );
  final tools = agent.toolsForTest();

  test('★★★ 全部工具 schema 结构合法（72 个含别名一起查）', () {
    final problems = <String>[];
    for (final t in tools) {
      final p = t.parameters;
      if (p['type'] != 'object') {
        problems.add('${t.name}: parameters.type 必须是 object');
      }
      final props = p['properties'];
      if (props is! Map) {
        problems.add('${t.name}: parameters.properties 必须是 map');
        continue;
      }
      final required = p['required'];
      if (required != null) {
        if (required is! List) {
          problems.add('${t.name}: required 必须是数组');
        } else {
          for (final k in required) {
            if (!props.containsKey(k)) {
              problems.add('${t.name}: required 含未声明属性 `$k`');
            }
          }
        }
      }
      props.forEach((key, raw) {
        if (raw is! Map) {
          problems.add('${t.name}.$key: 属性定义必须是 map');
          return;
        }
        final propType = raw['type'];
        if (propType == null) {
          problems.add('${t.name}.$key: 缺少 type');
        } else if (propType is! String || !_validTypes.contains(propType)) {
          problems.add('${t.name}.$key: 非法 type `$propType`');
        }
        if (propType == 'array') {
          final items = raw['items'];
          if (items is! Map || items['type'] == null) {
            problems.add('${t.name}.$key: array 必须有 items.type');
          }
        }
        if (propType == 'object') {
          if (raw['properties'] is! Map) {
            problems.add('${t.name}.$key: object 必须有 properties');
          }
        }
        final en = raw['enum'];
        if (en != null) {
          if (en is! List || en.isEmpty || en.any((e) => e is! String)) {
            problems.add('${t.name}.$key: enum 必须是非空字符串数组');
          }
        }
        final desc = raw['description'];
        if (desc is! String || desc.trim().isEmpty) {
          problems.add('${t.name}.$key: 缺少 description（模型靠它理解参数）');
        }
      });
    }

    expect(problems, isEmpty, reason: '发现 ${problems.length} 处 schema 问题：\n${problems.join('\n')}');
  });
}