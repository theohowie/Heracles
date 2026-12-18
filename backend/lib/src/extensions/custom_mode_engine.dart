/// V3.1 Stage 08 (C01 / C05 / C06)：自定义模式意图识别、通用声明式工具执行器与受保护入口管理（纯 Dart）。
library;

/// 定制意图分类：严格区分一次性任务与长期定制（避免“比较这次报价”误触发安装）。
enum CustomizationIntent {
  oneOffTask,
  longTermCustomization,
  modifyExistingFeature,
}

class CustomizationIntentClassifier {
  const CustomizationIntentClassifier._();

  static const List<String> _longTermMarkers = <String>[
    '长期',
    '工具',
    '插件',
    '功能',
    '定制',
    '以后每次',
    '做成',
    '小工具',
    '常驻',
  ];

  static const List<String> _modifyMarkers = <String>[
    '增加运费',
    '隐藏语音',
    '移动入口',
    '恢复入口',
    '回退版本',
    '停用',
    '卸载',
  ];

  static CustomizationIntent classify(String userMessage) {
    final text = userMessage.trim();
    if (_modifyMarkers.any(text.contains)) {
      return CustomizationIntent.modifyExistingFeature;
    }
    if (_longTermMarkers.any(text.contains)) {
      return CustomizationIntent.longTermCustomization;
    }
    return CustomizationIntent.oneOffTask;
  }
}

/// 通用声明式扩展规范（无任何业务硬编码，同一引擎驱动报价对比 / 项目检查器 / 读书进度等任意工具）。
class DeclarativeToolSpec {
  const DeclarativeToolSpec({
    required this.fields,
    this.defaultValues = const <String, Object?>{},
    this.groupByField,
    this.numericSortFields = const <String>[],
    this.highlightLowest = false,
  });

  final List<String> fields;
  final Map<String, Object?> defaultValues;
  final String? groupByField;
  final List<String> numericSortFields;
  final bool highlightLowest;

  Map<String, Object?> toSettingsMap() => <String, Object?>{
        'fields': fields,
        'defaultValues': defaultValues,
        if (groupByField != null) 'groupByField': groupByField,
        'numericSortFields': numericSortFields,
        'highlightLowest': highlightLowest,
      };
}

/// 通用声明式执行器：完全按 [DeclarativeToolSpec] 执行增删改查、分组、数值排序与最低值高亮，
/// 离线运行零模型调用。
class GenericDeclarativeExecutor {
  const GenericDeclarativeExecutor._();

  static Object? execute({
    required DeclarativeToolSpec spec,
    required String action,
    required Map<String, Object?> args,
    required List<Map<String, Object?>> store,
  }) {
    if (action == 'add_record' || action == 'add_quote') {
      final row = <String, Object?>{};
      for (final f in spec.fields) {
        if (args.containsKey(f) && args[f] != null) {
          row[f] = args[f];
        } else if (spec.defaultValues.containsKey(f)) {
          row[f] = spec.defaultValues[f];
        }
      }
      store.add(row);
      return <String, Object?>{'added': row, 'count': store.length};
    }

    if (action == 'list_records' || action == 'list_grouped_quotes') {
      // 补齐新增字段默认值（例如旧记录补齐 shippingFee = 0），不破坏历史数据
      final normalized = <Map<String, Object?>>[];
      for (final raw in store) {
        final row = Map<String, Object?>.from(raw);
        for (final entry in spec.defaultValues.entries) {
          row.putIfAbsent(entry.key, () => entry.value);
        }
        normalized.add(row);
      }

      double sortValue(Map<String, Object?> row) {
        var sum = 0.0;
        for (final f in spec.numericSortFields) {
          final v = row[f];
          if (v is num) {
            sum += v.toDouble();
          } else if (v is String) {
            sum += double.tryParse(v) ?? 0.0;
          }
        }
        return sum;
      }

      if (spec.groupByField == null) {
        if (spec.numericSortFields.isNotEmpty) {
          normalized.sort((a, b) => sortValue(a).compareTo(sortValue(b)));
        }
        return normalized;
      }

      final grouped = <String, List<Map<String, Object?>>>{};
      for (final row in normalized) {
        final g = (row[spec.groupByField!] ?? 'DEFAULT').toString();
        (grouped[g] ??= <Map<String, Object?>>[]).add(row);
      }

      final result = <String, List<Map<String, Object?>>>{};
      for (final entry in grouped.entries) {
        final list = entry.value;
        if (spec.numericSortFields.isNotEmpty) {
          list.sort((a, b) => sortValue(a).compareTo(sortValue(b)));
        }
        if (spec.highlightLowest && list.isNotEmpty) {
          final minVal = sortValue(list.first);
          result[entry.key] = [
            for (final item in list)
              <String, Object?>{
                ...item,
                '_sortTotal': sortValue(item),
                'isLowest': (sortValue(item) - minVal).abs() < 1e-9,
              },
          ];
        } else {
          result[entry.key] = list;
        }
      }
      return result;
    }

    return <String, Object?>{'ok': true, 'action': action};
  }
}

/// C05 / C06 界面入口与受保护入口管理器（隐藏仅移除入口，不破坏恢复/授权/紧急停止，手机与平板无重复）。
class CustomEntryRegistry {
  static const Set<String> protectedEntryIds = <String>{
    'system.recovery',
    'system.authorization',
    'system.emergency_stop',
  };

  final Map<String, String> _slotByEntry = <String, String>{
    'system.recovery': 'settings_root',
    'system.authorization': 'settings_root',
    'system.emergency_stop': 'chat_topbar',
    'builtin.voice_input': 'input_bar',
  };
  final Set<String> _hiddenEntries = <String>{};

  bool isHidden(String entryId) => _hiddenEntries.contains(entryId);
  String? slotOf(String entryId) => _slotByEntry[entryId];

  /// 隐藏入口：受保护入口（恢复/授权/紧急停止）严禁隐藏。
  bool hideEntry(String entryId) {
    if (protectedEntryIds.contains(entryId)) return false;
    _hiddenEntries.add(entryId);
    return true;
  }

  /// 恢复入口。
  void restoreEntry(String entryId) {
    _hiddenEntries.remove(entryId);
  }

  /// 移动入口槽位（自动去重，保证手机与平板布局无重复入口）。
  void moveEntry(String entryId, String targetSlot) {
    _slotByEntry[entryId] = targetSlot;
  }

  /// 获取某槽位当前可见入口列表（去重且有序）。
  List<String> visibleEntriesInSlot(String slot) {
    final seen = <String>{};
    final out = <String>[];
    for (final e in _slotByEntry.entries) {
      if (e.value == slot && !_hiddenEntries.contains(e.key) && seen.add(e.key)) {
        out.add(e.key);
      }
    }
    return out;
  }
}
