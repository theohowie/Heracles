/// V3.1 附录 A / X01 / C06：通用声明式功能清单解析、校验与执行引擎（纯 Dart，零业务硬编码）。
///
/// 完全对齐 08-customization.md 附录 A JSON 结构：
/// - `schemaVersion` / `id` / `version` / `title` / `dataSchemaVersion`
/// - `entryPoints`: `[{slot: sidebar | settings.myFeatures, label}]`
/// - `permissions`: `["store.own", ...]`
/// - `data`: `{collection: {fields: {name: type}}}`
/// - `views`: `[{id, components: [form | table | setting]}]`
/// - `actions`: `{actionName: [validate | store.insert | view.refresh]}`
/// - `layoutPatches`: 可选的内置/自定义入口变更（如隐藏语音按钮、移动入口槽位）
library;

import 'dart:convert';

/// 宿主支持的声明式动作与权限目录（C06 机器可读能力目录）。
class HostCapabilityCatalog {
  const HostCapabilityCatalog._();

  static const Set<String> supportedPermissions = <String>{
    'store.own',
    'workspace.read',
    'pdf.export',
    'layout.patch',
  };

  static const Set<String> supportedComponentTypes = <String>{
    'form',
    'table',
    'setting',
  };

  static const Set<String> supportedActionOps = <String>{
    'validate',
    'store.insert',
    'view.refresh',
  };

  static const Set<String> supportedSlots = <String>{
    'sidebar',
    'settings.myFeatures',
  };
}

class FeatureEntryPoint {
  const FeatureEntryPoint({required this.slot, required this.label});

  final String slot;
  final String label;

  Map<String, Object?> toJson() => <String, Object?>{
        'slot': slot,
        'label': label,
      };

  factory FeatureEntryPoint.fromJson(Map<String, Object?> json) =>
      FeatureEntryPoint(
        slot: json['slot']?.toString() ?? 'sidebar',
        label: json['label']?.toString() ?? '',
      );
}

class LayoutPatchOp {
  const LayoutPatchOp({
    required this.action,
    required this.target,
    this.slot,
  });

  /// `hide` | `restore` | `move`
  final String action;

  /// `builtin.voice_input` 或功能 ID
  final String target;
  final String? slot;

  Map<String, Object?> toJson() => <String, Object?>{
        'action': action,
        'target': target,
        if (slot != null) 'slot': slot,
      };

  factory LayoutPatchOp.fromJson(Map<String, Object?> json) => LayoutPatchOp(
        action: json['action']?.toString() ?? '',
        target: json['target']?.toString() ?? '',
        slot: json['slot']?.toString(),
      );
}

/// 附录 A 标准声明式功能清单。
class DeclarativeFeatureSpec {
  const DeclarativeFeatureSpec({
    required this.schemaVersion,
    required this.id,
    required this.version,
    required this.title,
    required this.entryPoints,
    required this.permissions,
    required this.data,
    required this.views,
    required this.actions,
    this.dataSchemaVersion = 1,
    this.layoutPatches = const <LayoutPatchOp>[],
    this.fieldDefaults = const <String, Object?>{},
  });

  final int schemaVersion;
  final String id;
  final String version;
  final String title;
  final List<FeatureEntryPoint> entryPoints;
  final List<String> permissions;
  final Map<String, Map<String, Object?>> data;
  final List<Map<String, Object?>> views;
  final Map<String, List<Map<String, Object?>>> actions;
  final int dataSchemaVersion;
  final List<LayoutPatchOp> layoutPatches;
  final Map<String, Object?> fieldDefaults;

  /// 确定性内容摘要（绑定预览与提交，内容变更必须重新预览）。
  String get digest {
    final canonical = jsonEncode(toJson());
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    for (final b in utf8.encode(canonical)) {
      h1 = ((h1 ^ b) * 0x01000193) & 0xffffffff;
      h2 = ((h2 + b) * 31) & 0xffffffff;
    }
    return '$id@$version:${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  Map<String, Object?>? viewById(String viewId) {
    for (final v in views) {
      if (v['id']?.toString() == viewId) return v;
    }
    return null;
  }

  DeclarativeFeatureSpec copyWith({
    String? version,
    String? title,
    List<FeatureEntryPoint>? entryPoints,
    List<String>? permissions,
    Map<String, Map<String, Object?>>? data,
    List<Map<String, Object?>>? views,
    Map<String, List<Map<String, Object?>>>? actions,
    int? dataSchemaVersion,
    List<LayoutPatchOp>? layoutPatches,
    Map<String, Object?>? fieldDefaults,
  }) =>
      DeclarativeFeatureSpec(
        schemaVersion: schemaVersion,
        id: id,
        version: version ?? this.version,
        title: title ?? this.title,
        entryPoints: entryPoints ?? this.entryPoints,
        permissions: permissions ?? this.permissions,
        data: data ?? this.data,
        views: views ?? this.views,
        actions: actions ?? this.actions,
        dataSchemaVersion: dataSchemaVersion ?? this.dataSchemaVersion,
        layoutPatches: layoutPatches ?? this.layoutPatches,
        fieldDefaults: fieldDefaults ?? this.fieldDefaults,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'schemaVersion': schemaVersion,
        'id': id,
        'version': version,
        'title': title,
        'entryPoints': [for (final e in entryPoints) e.toJson()],
        'permissions': permissions,
        'data': data,
        'views': views,
        'actions': actions,
        'dataSchemaVersion': dataSchemaVersion,
        if (layoutPatches.isNotEmpty)
          'layoutPatches': [for (final p in layoutPatches) p.toJson()],
        if (fieldDefaults.isNotEmpty) 'fieldDefaults': fieldDefaults,
      };

  factory DeclarativeFeatureSpec.fromJson(Map<String, Object?> json) {
    final rawEntries = (json['entryPoints'] as List? ?? const []);
    final rawPerms = (json['permissions'] as List? ?? const []);
    final rawData = <String, Map<String, Object?>>{};
    if (json['data'] is Map) {
      for (final e in (json['data'] as Map).entries) {
        if (e.value is Map) {
          rawData[e.key.toString()] = Map<String, Object?>.from(e.value as Map);
        }
      }
    }
    final rawViews = <Map<String, Object?>>[
      for (final v in (json['views'] as List? ?? const []))
        if (v is Map) Map<String, Object?>.from(v),
    ];
    final rawActions = <String, List<Map<String, Object?>>>{};
    if (json['actions'] is Map) {
      for (final e in (json['actions'] as Map).entries) {
        if (e.value is List) {
          rawActions[e.key.toString()] = [
            for (final step in e.value as List)
              if (step is Map) Map<String, Object?>.from(step),
          ];
        }
      }
    }
    final rawPatches = <LayoutPatchOp>[
      for (final p in (json['layoutPatches'] as List? ?? const []))
        if (p is Map) LayoutPatchOp.fromJson(Map<String, Object?>.from(p)),
    ];
    final rawDefaults = json['fieldDefaults'] is Map
        ? Map<String, Object?>.from(json['fieldDefaults'] as Map)
        : const <String, Object?>{};

    return DeclarativeFeatureSpec(
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
      id: json['id']?.toString().trim() ?? '',
      version: json['version']?.toString().trim() ?? '1.0.0',
      title: json['title']?.toString().trim() ?? '',
      entryPoints: [
        for (final item in rawEntries)
          if (item is Map)
            FeatureEntryPoint.fromJson(Map<String, Object?>.from(item)),
      ],
      permissions: [for (final p in rawPerms) p.toString()],
      data: rawData,
      views: rawViews,
      actions: rawActions,
      dataSchemaVersion: (json['dataSchemaVersion'] as num?)?.toInt() ?? 1,
      layoutPatches: rawPatches,
      fieldDefaults: rawDefaults,
    );
  }
}

/// 校验错误（对齐 X01 返回约定：`code`, `field`, `message`, `retryable`）。
class SpecValidationIssue {
  const SpecValidationIssue({
    required this.code,
    required this.field,
    required this.message,
    this.retryable = false,
  });

  final String code; // INVALID_SPEC | CAPABILITY_MISSING
  final String field;
  final String message;
  final bool retryable;
}

/// 附录 A 清单校验器（含反例校验：表单引用不存在动作指向具体表单位置；缺能力明确报错）。
class DeclarativeFeatureValidator {
  const DeclarativeFeatureValidator._();

  static List<SpecValidationIssue> validate(DeclarativeFeatureSpec spec) {
    final issues = <SpecValidationIssue>[];
    if (spec.id.isEmpty) {
      issues.add(const SpecValidationIssue(
        code: 'INVALID_SPEC',
        field: 'id',
        message: '功能 ID 不能为空',
      ));
    }
    if (spec.title.isEmpty) {
      issues.add(const SpecValidationIssue(
        code: 'INVALID_SPEC',
        field: 'title',
        message: '功能名称不能为空',
      ));
    }
    for (var i = 0; i < spec.permissions.length; i++) {
      final p = spec.permissions[i];
      if (!HostCapabilityCatalog.supportedPermissions.contains(p)) {
        issues.add(SpecValidationIssue(
          code: 'CAPABILITY_MISSING',
          field: 'permissions[$i]',
          message: '宿主尚未开放能力：$p',
        ));
      }
    }
    for (var i = 0; i < spec.entryPoints.length; i++) {
      final slot = spec.entryPoints[i].slot;
      if (!HostCapabilityCatalog.supportedSlots.contains(slot)) {
        issues.add(SpecValidationIssue(
          code: 'CAPABILITY_MISSING',
          field: 'entryPoints[$i].slot',
          message: '不支持的入口位置：$slot',
        ));
      }
    }

    for (var vi = 0; vi < spec.views.length; vi++) {
      final view = spec.views[vi];
      final vid = view['id']?.toString() ?? '$vi';
      final comps = (view['components'] as List? ?? const []);
      for (var ci = 0; ci < comps.length; ci++) {
        final comp = comps[ci];
        if (comp is! Map) continue;
        final type = comp['type']?.toString() ?? '';
        if (!HostCapabilityCatalog.supportedComponentTypes.contains(type)) {
          issues.add(SpecValidationIssue(
            code: 'CAPABILITY_MISSING',
            field: 'views[$vid].components[$ci].type',
            message: '宿主暂不支持组件类型：$type',
          ));
          continue;
        }
        if (type == 'form') {
          final submit = comp['submit']?.toString() ?? '';
          if (submit.isEmpty || !spec.actions.containsKey(submit)) {
            issues.add(SpecValidationIssue(
              code: 'INVALID_SPEC',
              field: 'views[$vid].components[$ci].submit',
              message: '表单引用的动作「$submit」未在 actions 中定义',
            ));
          }
        }
        if (type == 'table') {
          final source = comp['source']?.toString() ?? '';
          if (source.isEmpty || !spec.data.containsKey(source)) {
            issues.add(SpecValidationIssue(
              code: 'INVALID_SPEC',
              field: 'views[$vid].components[$ci].source',
              message: '表格引用的数据集合「$source」未在 data 中定义',
            ));
          }
        }
      }
    }

    for (final entry in spec.actions.entries) {
      for (var si = 0; si < entry.value.length; si++) {
        final step = entry.value[si];
        final op = step['op']?.toString() ?? '';
        if (!HostCapabilityCatalog.supportedActionOps.contains(op)) {
          issues.add(SpecValidationIssue(
            code: 'CAPABILITY_MISSING',
            field: 'actions.${entry.key}[$si].op',
            message: '不支持的动作操作：$op',
          ));
        }
      }
    }
    return issues;
  }
}

/// 声明式动作执行结果。
class DeclarativeActionOutcome {
  const DeclarativeActionOutcome({
    required this.ok,
    this.code,
    this.field,
    this.message,
    this.shouldRefreshTarget,
  });

  final bool ok;
  final String? code;
  final String? field;
  final String? message;
  final String? shouldRefreshTarget;
}

/// 附录 A 动作与表格查询通用执行器（支持十进制金额比较、分组最低值高亮、计算字段、权限门禁）。
class DeclarativeFeatureEngine {
  const DeclarativeFeatureEngine._();

  /// 执行清单中声明的动作流水线（`validate` → `store.insert` → `view.refresh`）。
  static DeclarativeActionOutcome runAction({
    required DeclarativeFeatureSpec spec,
    required String actionName,
    required Map<String, Object?> input,
    required Map<String, List<Map<String, Object?>>> collections,
    required Set<String> grantedPermissions,
  }) {
    final steps = spec.actions[actionName];
    if (steps == null) {
      return DeclarativeActionOutcome(
        ok: false,
        code: 'INVALID_SPEC',
        field: 'actions.$actionName',
        message: '未找到动作定义：$actionName',
      );
    }

    String? refreshTarget;
    for (final step in steps) {
      final op = step['op']?.toString() ?? '';
      if (op == 'validate') {
        final requiredFields = (step['required'] as List? ?? const [])
            .map((e) => e.toString());
        for (final req in requiredFields) {
          final v = input[req];
          if (v == null || v.toString().trim().isEmpty) {
            return DeclarativeActionOutcome(
              ok: false,
              code: 'INVALID_SPEC',
              field: req,
              message: '请填写必填项：$req',
            );
          }
        }
        if (step['decimalMin'] is Map) {
          for (final e in (step['decimalMin'] as Map).entries) {
            final field = e.key.toString();
            final minVal = _parseDecimalScaled(e.value);
            final raw = input[field];
            if (raw == null || raw.toString().trim().isEmpty) continue;
            final actual = _parseDecimalScaled(raw);
            if (actual == null) {
              return DeclarativeActionOutcome(
                ok: false,
                code: 'INVALID_SPEC',
                field: field,
                message: '$field 必须是有效数字',
              );
            }
            if (minVal != null && actual < minVal) {
              return DeclarativeActionOutcome(
                ok: false,
                code: 'INVALID_SPEC',
                field: field,
                message: '$field 不能小于 ${e.value}',
              );
            }
          }
        }
        if (step['allowed'] is Map) {
          for (final e in (step['allowed'] as Map).entries) {
            final field = e.key.toString();
            final allowed = (e.value as List? ?? const [])
                .map((x) => x.toString())
                .toSet();
            final actual = input[field]?.toString().trim() ?? '';
            if (actual.isNotEmpty && !allowed.contains(actual)) {
              return DeclarativeActionOutcome(
                ok: false,
                code: 'INVALID_SPEC',
                field: field,
                message: '$field 仅支持：${allowed.join(" / ")}',
              );
            }
          }
        }
      } else if (op == 'store.insert') {
        if (!grantedPermissions.contains('store.own')) {
          return const DeclarativeActionOutcome(
            ok: false,
            code: 'PERMISSION_DENIED',
            field: 'permissions',
            message: '缺少 store.own 存储权限，未写入新记录',
          );
        }
        final colName = step['collection']?.toString() ?? '';
        final fields = (step['fields'] as List? ?? const [])
            .map((e) => e.toString())
            .toList();
        final row = <String, Object?>{};
        for (final f in fields) {
          if (input.containsKey(f) &&
              input[f] != null &&
              input[f].toString().trim().isNotEmpty) {
            row[f] = input[f];
          } else if (spec.fieldDefaults.containsKey(f)) {
            row[f] = spec.fieldDefaults[f];
          } else {
            row[f] = '';
          }
        }
        (collections[colName] ??= <Map<String, Object?>>[]).add(row);
      } else if (op == 'view.refresh') {
        refreshTarget = step['target']?.toString();
      }
    }

    return DeclarativeActionOutcome(
      ok: true,
      shouldRefreshTarget: refreshTarget,
    );
  }

  /// 按表格组件定义查询、补齐默认值、计算派生列、分组、按十进制排序并标记每组最小值。
  static Map<String, List<Map<String, Object?>>> queryTable({
    required DeclarativeFeatureSpec spec,
    required Map<String, Object?> tableComponent,
    required Map<String, List<Map<String, Object?>>> collections,
  }) {
    final source = tableComponent['source']?.toString() ?? '';
    final rawRows = collections[source] ?? const <Map<String, Object?>>[];
    final groupBy = tableComponent['groupBy']?.toString();
    final orderBy = tableComponent['orderBy']?.toString();
    final desc = tableComponent['order']?.toString().toLowerCase() == 'desc';
    final highlight = tableComponent['highlight']?.toString();
    final sumFields = (tableComponent['sumFields'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();

    final rows = <Map<String, Object?>>[];
    for (final raw in rawRows) {
      final copy = Map<String, Object?>.from(raw);
      for (final d in spec.fieldDefaults.entries) {
        final cur = copy[d.key];
        if (cur == null || cur.toString().trim().isEmpty) {
          copy[d.key] = d.value;
        }
      }
      if (sumFields.isNotEmpty) {
        var sumScaled = 0;
        for (final f in sumFields) {
          sumScaled += _parseDecimalScaled(copy[f]) ?? 0;
        }
        copy['_computedOrderVal'] = _formatScaledDecimal(sumScaled);
      }
      rows.add(copy);
    }

    int compareVal(Map<String, Object?> a, Map<String, Object?> b) {
      if (sumFields.isNotEmpty) {
        final sa = _parseDecimalScaled(a['_computedOrderVal']) ?? 0;
        final sb = _parseDecimalScaled(b['_computedOrderVal']) ?? 0;
        return desc ? sb.compareTo(sa) : sa.compareTo(sb);
      }
      if (orderBy == null || orderBy.isEmpty) return 0;
      final da = _parseDecimalScaled(a[orderBy]);
      final db = _parseDecimalScaled(b[orderBy]);
      if (da != null && db != null) {
        return desc ? db.compareTo(da) : da.compareTo(db);
      }
      final sa = a[orderBy]?.toString() ?? '';
      final sb = b[orderBy]?.toString() ?? '';
      return desc ? sb.compareTo(sa) : sa.compareTo(sb);
    }

    final grouped = <String, List<Map<String, Object?>>>{};
    for (final r in rows) {
      final key = (groupBy != null && groupBy.isNotEmpty)
          ? (r[groupBy]?.toString().trim().isNotEmpty == true
              ? r[groupBy]!.toString().trim()
              : '默认')
          : '';
      (grouped[key] ??= <Map<String, Object?>>[]).add(r);
    }

    final out = <String, List<Map<String, Object?>>>{};
    for (final entry in grouped.entries) {
      final list = entry.value;
      list.sort(compareVal);
      if (highlight == 'minPerGroup' && list.isNotEmpty) {
        final firstVal = sumFields.isNotEmpty
            ? _parseDecimalScaled(list.first['_computedOrderVal'])
            : (orderBy != null ? _parseDecimalScaled(list.first[orderBy]) : null);
        out[entry.key] = [
          for (final item in list)
            <String, Object?>{
              ...item,
              '_isMin': firstVal != null &&
                  (sumFields.isNotEmpty
                          ? _parseDecimalScaled(item['_computedOrderVal'])
                          : _parseDecimalScaled(item[orderBy!])) ==
                      firstVal,
            },
        ];
      } else {
        out[entry.key] = list;
      }
    }
    return out;
  }

  /// 十进制定点解析（保留 6 位小数精度，避免二进制浮点误差）。
  static int? _parseDecimalScaled(Object? raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    final neg = s.startsWith('-');
    final body = neg ? s.substring(1) : s;
    final parts = body.split('.');
    if (parts.length > 2) return null;
    final intPart = int.tryParse(parts[0].isEmpty ? '0' : parts[0]);
    if (intPart == null) return null;
    var fracStr = parts.length == 2 ? parts[1] : '';
    if (fracStr.length > 6) fracStr = fracStr.substring(0, 6);
    fracStr = fracStr.padRight(6, '0');
    final fracPart = int.tryParse(fracStr);
    if (fracPart == null) return null;
    final scaled = intPart * 1000000 + fracPart;
    return neg ? -scaled : scaled;
  }

  static String _formatScaledDecimal(int scaled) {
    final neg = scaled < 0;
    final abs = scaled.abs();
    final intPart = abs ~/ 1000000;
    final fracPart = abs % 1000000;
    if (fracPart == 0) return '${neg ? '-' : ''}$intPart';
    final fracStr =
        fracPart.toString().padLeft(6, '0').replaceFirst(RegExp(r'0+$'), '');
    return '${neg ? '-' : ''}$intPart.$fracStr';
  }

  /// 从模型输出或自然语言回复中提取 ```heracles-feature-spec ... ``` 声明式清单 JSON。
  static DeclarativeFeatureSpec? tryExtractSpecFromMarkdown(String text) {
    final re = RegExp(
      r'```heracles-feature-spec\s*([\s\S]*?)```',
      multiLine: true,
    );
    final match = re.firstMatch(text);
    if (match == null) return null;
    final rawJson = match.group(1)?.trim() ?? '';
    if (rawJson.isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      return DeclarativeFeatureSpec.fromJson(
        Map<String, Object?>.from(decoded),
      );
    } catch (_) {
      return null;
    }
  }
}
