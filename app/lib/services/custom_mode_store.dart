import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_agent.dart';

/// 受保护系统入口：任何自定义模式操作或布局补丁均不可隐藏或移除（08-customization.md）。
const Set<String> kProtectedCustomModeEntries = <String>{
  'system.recovery',
  'system.authorization',
  'system.emergency_stop',
};

/// 宿主支持的内置可隐藏入口展示名。
const Map<String, String> kBuiltinCustomEntryLabels = <String, String>{
  'builtin.voice_input': '语音输入',
};

/// 已安装的附录 A 声明式功能记录。
class InstalledDeclarativeFeature {
  InstalledDeclarativeFeature({
    required this.spec,
    this.enabled = true,
    this.hidden = false,
    Set<String>? grantedPermissions,
    Map<String, Object?>? settings,
    List<DeclarativeFeatureSpec>? history,
    String? installedAtIso,
    String? updatedAtIso,
  })  : grantedPermissions =
            grantedPermissions ?? spec.permissions.toSet(),
        settings = settings ?? _defaultSettingsFromSpec(spec),
        history = history ?? <DeclarativeFeatureSpec>[],
        installedAtIso = installedAtIso ?? DateTime.now().toIso8601String(),
        updatedAtIso = updatedAtIso ?? DateTime.now().toIso8601String();

  final DeclarativeFeatureSpec spec;
  final bool enabled;
  final bool hidden;
  final Set<String> grantedPermissions;
  final Map<String, Object?> settings;
  final List<DeclarativeFeatureSpec> history;
  final String installedAtIso;
  final String updatedAtIso;

  bool get hasSidebarEntry =>
      spec.entryPoints.any((e) => e.slot == 'sidebar');

  String get sidebarLabel {
    for (final e in spec.entryPoints) {
      if (e.slot == 'sidebar' && e.label.trim().isNotEmpty) {
        return e.label.trim();
      }
    }
    return spec.title;
  }

  Map<String, Object?>? get mainView =>
      spec.viewById('main') ??
      (spec.views.isNotEmpty ? spec.views.first : null);

  Map<String, Object?>? get preferencesView => spec.viewById('preferences');

  InstalledDeclarativeFeature copyWith({
    DeclarativeFeatureSpec? spec,
    bool? enabled,
    bool? hidden,
    Set<String>? grantedPermissions,
    Map<String, Object?>? settings,
    List<DeclarativeFeatureSpec>? history,
    String? updatedAtIso,
  }) =>
      InstalledDeclarativeFeature(
        spec: spec ?? this.spec,
        enabled: enabled ?? this.enabled,
        hidden: hidden ?? this.hidden,
        grantedPermissions:
            grantedPermissions ?? Set<String>.from(this.grantedPermissions),
        settings: settings ?? Map<String, Object?>.from(this.settings),
        history: history ?? List<DeclarativeFeatureSpec>.from(this.history),
        installedAtIso: installedAtIso,
        updatedAtIso: updatedAtIso ?? DateTime.now().toIso8601String(),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'spec': spec.toJson(),
        'enabled': enabled,
        'hidden': hidden,
        'grantedPermissions': grantedPermissions.toList(),
        'settings': settings,
        'history': [for (final h in history) h.toJson()],
        'installedAtIso': installedAtIso,
        'updatedAtIso': updatedAtIso,
      };

  factory InstalledDeclarativeFeature.fromJson(Map<String, Object?> json) {
    final spec = DeclarativeFeatureSpec.fromJson(
      Map<String, Object?>.from(json['spec'] as Map),
    );
    return InstalledDeclarativeFeature(
      spec: spec,
      enabled: json['enabled'] != false,
      hidden: json['hidden'] == true,
      grantedPermissions: {
        for (final p in (json['grantedPermissions'] as List? ?? const []))
          p.toString(),
      },
      settings: json['settings'] is Map
          ? Map<String, Object?>.from(json['settings'] as Map)
          : _defaultSettingsFromSpec(spec),
      history: [
        for (final h in (json['history'] as List? ?? const []))
          if (h is Map)
            DeclarativeFeatureSpec.fromJson(Map<String, Object?>.from(h)),
      ],
      installedAtIso: json['installedAtIso']?.toString(),
      updatedAtIso: json['updatedAtIso']?.toString(),
    );
  }

  static Map<String, Object?> _defaultSettingsFromSpec(
    DeclarativeFeatureSpec spec,
  ) {
    final out = <String, Object?>{};
    for (final v in spec.views) {
      final comps = v['components'] as List? ?? const [];
      for (final c in comps) {
        if (c is Map && c['type']?.toString() == 'setting') {
          final key = c['key']?.toString() ?? '';
          if (key.isNotEmpty && c.containsKey('default')) {
            out[key] = c['default'];
          }
        }
      }
    }
    return out;
  }
}

/// 会话中或导入产生的声明式草稿（支持隔离预览与摘要绑定提交）。
class FeatureDraft {
  FeatureDraft({
    required this.draftId,
    required this.spec,
    required this.issues,
    required this.diffSummary,
    required this.dataDestinationSummary,
    required this.permissionSummary,
    required this.entryChangesSummary,
    this.baseVersion,
    this.committed = false,
    this.discarded = false,
  });

  final String draftId;
  final DeclarativeFeatureSpec spec;
  final List<SpecValidationIssue> issues;
  final String diffSummary;
  final String dataDestinationSummary;
  final String permissionSummary;
  final String entryChangesSummary;
  final String? baseVersion;
  bool committed;
  bool discarded;

  String get digest => spec.digest;
  bool get isValid => issues.isEmpty;
}

/// 统一变更记录条目（记住了 / 修复了 / 新增了），支持确定性撤销。
class ChangeLogRecord {
  ChangeLogRecord({
    required this.changeId,
    required this.category,
    required this.title,
    required this.summary,
    required this.timestampIso,
    this.undone = false,
    this.undoMeta = const <String, Object?>{},
  });

  final String changeId;

  /// `learned` | `repaired` | `added`
  final String category;
  final String title;
  final String summary;
  final String timestampIso;
  bool undone;
  final Map<String, Object?> undoMeta;

  Map<String, Object?> toJson() => <String, Object?>{
        'changeId': changeId,
        'category': category,
        'title': title,
        'summary': summary,
        'timestampIso': timestampIso,
        'undone': undone,
        'undoMeta': undoMeta,
      };

  factory ChangeLogRecord.fromJson(Map<String, Object?> json) =>
      ChangeLogRecord(
        changeId: json['changeId']?.toString() ?? '',
        category: json['category']?.toString() ?? 'added',
        title: json['title']?.toString() ?? '',
        summary: json['summary']?.toString() ?? '',
        timestampIso: json['timestampIso']?.toString() ?? '',
        undone: json['undone'] == true,
        undoMeta: json['undoMeta'] is Map
            ? Map<String, Object?>.from(json['undoMeta'] as Map)
            : const <String, Object?>{},
      );
}

/// 提交或布局操作结果。
class CustomModeOpResult {
  const CustomModeOpResult({required this.ok, this.message});

  final bool ok;
  final String? message;
}

/// 自定义模式宿主状态存储（严格遵循 08-customization.md + 附录 A，零业务硬编码）。
class CustomModeStore extends ChangeNotifier {
  CustomModeStore._();

  static final CustomModeStore instance = CustomModeStore._();

  static const String _prefsKey = 'heracles_custom_mode_v2';

  final SelfLearningEngine learning = SelfLearningEngine();
  final ImageAssetSizeChecker imageChecker = ImageAssetSizeChecker();

  bool _loaded = false;
  bool get loaded => _loaded;

  bool safeModeSkipExtensions = false;

  final Map<String, InstalledDeclarativeFeature> _installed =
      <String, InstalledDeclarativeFeature>{};

  /// 真实持久化集合：`featureId -> collectionName -> rows`
  final Map<String, Map<String, List<Map<String, Object?>>>> _realCollections =
      <String, Map<String, List<Map<String, Object?>>>>{};

  /// 预览隔离集合：`draftId -> collectionName -> rows`（永不污染真实集合）
  final Map<String, Map<String, List<Map<String, Object?>>>>
      _previewCollections =
      <String, Map<String, List<Map<String, Object?>>>>{};

  final Map<String, FeatureDraft> _draftsById = <String, FeatureDraft>{};
  final Map<String, String> _draftIdByDigest = <String, String>{};

  final Set<String> _hiddenBuiltins = <String>{};
  final List<ChangeLogRecord> _changeLog = <ChangeLogRecord>[];

  List<InstalledDeclarativeFeature> get installedFeatures =>
      List.unmodifiable(_installed.values);

  List<InstalledDeclarativeFeature> get visibleInstalledFeatures =>
      List.unmodifiable(_installed.values.where((f) => !f.hidden));

  List<InstalledDeclarativeFeature> get hiddenFeatures =>
      List.unmodifiable(_installed.values.where((f) => f.hidden));

  /// 当前应动态挂载到左侧边栏的自定义功能（安全模式下跳过扩展）。
  List<InstalledDeclarativeFeature> get sidebarFeatures {
    if (safeModeSkipExtensions) return const <InstalledDeclarativeFeature>[];
    return List.unmodifiable(
      _installed.values
          .where((f) => f.enabled && !f.hidden && f.hasSidebarEntry),
    );
  }

  Set<String> get hiddenBuiltinEntries => Set.unmodifiable(_hiddenBuiltins);

  bool isBuiltinHidden(String entryId) => _hiddenBuiltins.contains(entryId);

  List<ChangeLogRecord> get changeLog => List.unmodifiable(_changeLog);

  InstalledDeclarativeFeature? featureById(String id) => _installed[id];

  /// 供测试重置内存状态。
  @visibleForTesting
  void resetForTest() {
    _loaded = false;
    safeModeSkipExtensions = false;
    _installed.clear();
    _realCollections.clear();
    _previewCollections.clear();
    _draftsById.clear();
    _draftIdByDigest.clear();
    _hiddenBuiltins.clear();
    _changeLog.clear();
    learning.extraModelExtractEnabled = false;
    learning.proactiveSuggestionsEnabled = false;
    imageChecker.enabled = true;
    notifyListeners();
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final map = Map<String, Object?>.from(decoded);
          if (map['installed'] is List) {
            for (final item in map['installed'] as List) {
              if (item is Map) {
                final feat = InstalledDeclarativeFeature.fromJson(
                  Map<String, Object?>.from(item),
                );
                _installed[feat.spec.id] = feat;
              }
            }
          }
          if (map['collections'] is Map) {
            for (final fe in (map['collections'] as Map).entries) {
              final fid = fe.key.toString();
              if (fe.value is Map) {
                final colMap = <String, List<Map<String, Object?>>>{};
                for (final ce in (fe.value as Map).entries) {
                  if (ce.value is List) {
                    colMap[ce.key.toString()] = [
                      for (final r in ce.value as List)
                        if (r is Map) Map<String, Object?>.from(r),
                    ];
                  }
                }
                _realCollections[fid] = colMap;
              }
            }
          }
          if (map['hiddenBuiltins'] is List) {
            for (final b in map['hiddenBuiltins'] as List) {
              final id = b.toString();
              if (!kProtectedCustomModeEntries.contains(id)) {
                _hiddenBuiltins.add(id);
              }
            }
          }
          if (map['changeLog'] is List) {
            for (final item in map['changeLog'] as List) {
              if (item is Map) {
                _changeLog.add(
                  ChangeLogRecord.fromJson(Map<String, Object?>.from(item)),
                );
              }
            }
          }
          learning.extraModelExtractEnabled =
              map['extraModelExtractEnabled'] == true;
          learning.proactiveSuggestionsEnabled =
              map['proactiveSuggestionsEnabled'] == true;
          imageChecker.enabled = map['imageCheckEnabled'] != false;
          safeModeSkipExtensions = map['safeModeSkipExtensions'] == true;
          LocalAgentExecutor.autoExtractEnabled =
              learning.shouldInvokeExtractModel;
        }
      }
    } catch (_) {
      // prefs 不可用时保持安全默认值
    }
    notifyListeners();
  }

  /// 为声明式规格创建或复用预览草稿（同一 digest 复用同一草稿，避免消息重绘重复建草稿）。
  FeatureDraft ensureDraftForSpec(DeclarativeFeatureSpec spec) {
    final digest = spec.digest;
    final existingId = _draftIdByDigest[digest];
    if (existingId != null && _draftsById.containsKey(existingId)) {
      return _draftsById[existingId]!;
    }

    final issues = DeclarativeFeatureValidator.validate(spec);
    final existing = _installed[spec.id];
    final draftId = 'draft_${DateTime.now().microsecondsSinceEpoch}_${_draftsById.length}';

    // 预览集合深拷贝自真实集合（若有），完全隔离真实存储
    final seeded = <String, List<Map<String, Object?>>>{};
    final realCols = _realCollections[spec.id];
    if (realCols != null) {
      for (final e in realCols.entries) {
        seeded[e.key] = [
          for (final r in e.value) Map<String, Object?>.from(r),
        ];
      }
    }
    _previewCollections[draftId] = seeded;

    final diff = existing == null
        ? '新增功能「${spec.title}」v${spec.version}'
        : '升级功能「${spec.title}」v${existing.spec.version} → v${spec.version}';

    final dataDest = spec.data.isEmpty
        ? '无本地数据表'
        : '仅本地私有存储（${spec.data.keys.join("、")}），不自动上传';

    final perms = spec.permissions.isEmpty
        ? '无需额外权限'
        : spec.permissions.map(_permissionLabel).join('、');

    final entryParts = <String>[
      for (final ep in spec.entryPoints)
        '${ep.slot == 'sidebar' ? '侧边栏' : '设置 → 我的功能'}：${ep.label}',
      for (final patch in spec.layoutPatches) _describePatch(patch),
    ];

    final draft = FeatureDraft(
      draftId: draftId,
      spec: spec,
      issues: issues,
      diffSummary: diff,
      dataDestinationSummary: dataDest,
      permissionSummary: perms,
      entryChangesSummary:
          entryParts.isEmpty ? '无入口变更' : entryParts.join('；'),
      baseVersion: existing?.spec.version,
    );
    _draftsById[draftId] = draft;
    _draftIdByDigest[digest] = draftId;
    return draft;
  }

  /// 从 JSON 字符串导入草稿（支持直接粘贴附录 A JSON）。
  FeatureDraft? importDraftFromJson(String rawJson) {
    try {
      final trimmed = rawJson.trim();
      final extracted = DeclarativeFeatureEngine.tryExtractSpecFromMarkdown(
        trimmed,
      );
      if (extracted != null) {
        return ensureDraftForSpec(extracted);
      }
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map) return null;
      final spec = DeclarativeFeatureSpec.fromJson(
        Map<String, Object?>.from(decoded),
      );
      return ensureDraftForSpec(spec);
    } catch (_) {
      return null;
    }
  }

  /// 提交草稿为正式功能（校验摘要绑定、基线版本、受保护入口与幂等性）。
  CustomModeOpResult commitDraft(String draftId, String expectedDigest) {
    final draft = _draftsById[draftId];
    if (draft == null) {
      return const CustomModeOpResult(ok: false, message: '草稿已过期，请重新生成');
    }
    if (draft.discarded) {
      return const CustomModeOpResult(ok: false, message: '该草稿已放弃');
    }
    if (draft.digest != expectedDigest) {
      return const CustomModeOpResult(
        ok: false,
        message: '草稿内容已变化，请重新预览后再保存',
      );
    }
    if (!draft.isValid) {
      return CustomModeOpResult(
        ok: false,
        message: draft.issues.first.message,
      );
    }

    // 检查布局补丁是否试图隐藏受保护系统入口
    for (final patch in draft.spec.layoutPatches) {
      if (patch.action == 'hide' &&
          kProtectedCustomModeEntries.contains(patch.target)) {
        return CustomModeOpResult(
          ok: false,
          message: '系统核心入口「${patch.target}」受保护，不可隐藏',
        );
      }
    }

    final existing = _installed[draft.spec.id];
    if (draft.baseVersion != null &&
        existing != null &&
        existing.spec.version != draft.baseVersion) {
      return CustomModeOpResult(
        ok: false,
        message: '目标功能版本已变化（当前 v${existing.spec.version}），请重新预览',
      );
    }

    // 幂等保护：已安装同摘要版本则不再重复安装
    if (existing != null && existing.spec.digest == draft.digest) {
      draft.committed = true;
      notifyListeners();
      return const CustomModeOpResult(ok: true, message: '该版本已启用');
    }

    final history = existing == null
        ? <DeclarativeFeatureSpec>[]
        : <DeclarativeFeatureSpec>[...existing.history, existing.spec];

    final mergedSettings = <String, Object?>{
      ...InstalledDeclarativeFeature._defaultSettingsFromSpec(draft.spec),
      if (existing != null) ...existing.settings,
    };

    _installed[draft.spec.id] = InstalledDeclarativeFeature(
      spec: draft.spec,
      enabled: true,
      hidden: false,
      grantedPermissions: draft.spec.permissions.toSet(),
      settings: mergedSettings,
      history: history,
      installedAtIso: existing?.installedAtIso,
    );

    // 若之前没有真实集合，初始化空集合（预览试算数据不混入真实存储）
    _realCollections.putIfAbsent(
      draft.spec.id,
      () => <String, List<Map<String, Object?>>>{},
    );

    // 应用声明的布局补丁
    final appliedPatches = <Map<String, Object?>>[];
    for (final patch in draft.spec.layoutPatches) {
      if (patch.action == 'hide') {
        if (_installed.containsKey(patch.target)) {
          _installed[patch.target] =
              _installed[patch.target]!.copyWith(hidden: true);
          appliedPatches.add(patch.toJson());
        } else if (!kProtectedCustomModeEntries.contains(patch.target)) {
          _hiddenBuiltins.add(patch.target);
          appliedPatches.add(patch.toJson());
        }
      } else if (patch.action == 'restore') {
        if (_installed.containsKey(patch.target)) {
          _installed[patch.target] =
              _installed[patch.target]!.copyWith(hidden: false);
          appliedPatches.add(patch.toJson());
        } else {
          _hiddenBuiltins.remove(patch.target);
          appliedPatches.add(patch.toJson());
        }
      }
    }

    draft.committed = true;
    _previewCollections.remove(draftId);

    _addChangeLog(
      category: 'added',
      title: existing == null
          ? '新增功能：${draft.spec.title}'
          : '更新功能：${draft.spec.title} v${draft.spec.version}',
      summary: draft.entryChangesSummary,
      undoMeta: <String, Object?>{
        'kind': existing == null ? 'uninstall_feature' : 'rollback_feature',
        'featureId': draft.spec.id,
        'patches': appliedPatches,
      },
    );

    _save();
    notifyListeners();
    return const CustomModeOpResult(ok: true);
  }

  void discardDraft(String draftId) {
    final draft = _draftsById[draftId];
    if (draft == null) return;
    draft.discarded = true;
    _previewCollections.remove(draftId);
    notifyListeners();
  }

  /// 执行声明式动作（预览草稿写隔离预览存储；正式功能写持久化真实存储）。
  DeclarativeActionOutcome runAction({
    required DeclarativeFeatureSpec spec,
    required String actionName,
    required Map<String, Object?> input,
    String? draftId,
  }) {
    final isPreview = draftId != null;
    final collections = isPreview
        ? (_previewCollections[draftId] ??=
            <String, List<Map<String, Object?>>>{})
        : (_realCollections[spec.id] ??=
            <String, List<Map<String, Object?>>>{});

    final granted = isPreview
        ? spec.permissions.toSet()
        : (_installed[spec.id]?.grantedPermissions ?? const <String>{});

    final effectiveSpec = _specWithFeatureSettings(spec);
    final outcome = DeclarativeFeatureEngine.runAction(
      spec: effectiveSpec,
      actionName: actionName,
      input: input,
      collections: collections,
      grantedPermissions: granted,
    );

    if (outcome.ok) {
      if (!isPreview) _save();
      notifyListeners();
    }
    return outcome;
  }

  /// 查询声明式表格（按 groupBy / orderBy / sumFields / minPerGroup 实时计算）。
  Map<String, List<Map<String, Object?>>> queryTable({
    required DeclarativeFeatureSpec spec,
    required Map<String, Object?> tableComponent,
    String? draftId,
  }) {
    final collections = draftId != null
        ? (_previewCollections[draftId] ??
            const <String, List<Map<String, Object?>>>{})
        : (_realCollections[spec.id] ??
            const <String, List<Map<String, Object?>>>{});
    return DeclarativeFeatureEngine.queryTable(
      spec: _specWithFeatureSettings(spec),
      tableComponent: tableComponent,
      collections: collections,
    );
  }

  DeclarativeFeatureSpec _specWithFeatureSettings(DeclarativeFeatureSpec spec) {
    final installed = _installed[spec.id];
    if (installed == null || installed.settings.isEmpty) return spec;
    final mergedDefaults = Map<String, Object?>.from(spec.fieldDefaults);
    // 将 defaultXxx 设置项自动映射到同名字段 xxx（例如 defaultCurrency -> currency）
    for (final e in installed.settings.entries) {
      if (e.key.startsWith('default') && e.key.length > 7) {
        final field =
            e.key[7].toLowerCase() + e.key.substring(8);
        mergedDefaults[field] = e.value;
      } else {
        mergedDefaults[e.key] = e.value;
      }
    }
    return spec.copyWith(fieldDefaults: mergedDefaults);
  }

  void updateFeatureSetting(String featureId, String key, Object? value) {
    final feat = _installed[featureId];
    if (feat == null) return;
    final next = Map<String, Object?>.from(feat.settings)..[key] = value;
    _installed[featureId] = feat.copyWith(settings: next);
    _save();
    notifyListeners();
  }

  void setFeatureEnabled(String featureId, bool enabled) {
    final feat = _installed[featureId];
    if (feat == null) return;
    _installed[featureId] = feat.copyWith(enabled: enabled);
    _save();
    notifyListeners();
  }

  void hideFeature(String featureId) {
    final feat = _installed[featureId];
    if (feat == null) return;
    _installed[featureId] = feat.copyWith(hidden: true);
    _addChangeLog(
      category: 'added',
      title: '隐藏功能入口：${feat.spec.title}',
      summary: '可在「自定义模式 → 已隐藏」一键恢复',
      undoMeta: <String, Object?>{
        'kind': 'restore_feature',
        'featureId': featureId,
      },
    );
    _save();
    notifyListeners();
  }

  void restoreFeature(String featureId) {
    final feat = _installed[featureId];
    if (feat == null) return;
    _installed[featureId] = feat.copyWith(hidden: false);
    _save();
    notifyListeners();
  }

  /// 隐藏内置入口（例如 `builtin.voice_input`），受保护入口拒绝隐藏。
  CustomModeOpResult hideBuiltinEntry(String entryId) {
    if (kProtectedCustomModeEntries.contains(entryId)) {
      return CustomModeOpResult(
        ok: false,
        message: '系统核心入口「$entryId」不可隐藏',
      );
    }
    if (_hiddenBuiltins.add(entryId)) {
      final label = kBuiltinCustomEntryLabels[entryId] ?? entryId;
      _addChangeLog(
        category: 'added',
        title: '隐藏界面入口：$label',
        summary: '可在「自定义模式 → 已隐藏」一键恢复',
        undoMeta: <String, Object?>{
          'kind': 'restore_builtin',
          'entryId': entryId,
        },
      );
      _save();
      notifyListeners();
    }
    return const CustomModeOpResult(ok: true);
  }

  void restoreBuiltinEntry(String entryId) {
    if (_hiddenBuiltins.remove(entryId)) {
      _save();
      notifyListeners();
    }
  }

  /// 回退到上一个已保存版本（保留用户历史数据不丢失）。
  CustomModeOpResult rollbackFeature(String featureId) {
    final feat = _installed[featureId];
    if (feat == null || feat.history.isEmpty) {
      return const CustomModeOpResult(ok: false, message: '没有可回退的历史版本');
    }
    final nextHistory = List<DeclarativeFeatureSpec>.from(feat.history);
    final prevSpec = nextHistory.removeLast();
    _installed[featureId] = feat.copyWith(
      spec: prevSpec,
      history: nextHistory,
    );
    _addChangeLog(
      category: 'repaired',
      title: '回退功能：${prevSpec.title} → v${prevSpec.version}',
      summary: '保留既有数据，恢复上一版本视图与规则',
      undoMeta: const <String, Object?>{},
    );
    _save();
    notifyListeners();
    return const CustomModeOpResult(ok: true);
  }

  /// 卸载功能（独立确认是否清除用户数据）。
  void uninstallFeature(String featureId, {required bool clearUserData}) {
    final removed = _installed.remove(featureId);
    if (clearUserData) {
      _realCollections.remove(featureId);
    }
    if (removed != null) {
      _addChangeLog(
        category: 'added',
        title: '卸载功能：${removed.spec.title}',
        summary: clearUserData ? '已同时清除该功能数据' : '已保留该功能历史数据',
        undoMeta: const <String, Object?>{},
      );
      _save();
      notifyListeners();
    }
  }

  /// 记录自学习/自修复条目到统一变更记录。
  void recordChange({
    required String category,
    required String title,
    required String summary,
    Map<String, Object?> undoMeta = const <String, Object?>{},
  }) {
    _addChangeLog(
      category: category,
      title: title,
      summary: summary,
      undoMeta: undoMeta,
    );
    _save();
    notifyListeners();
  }

  /// 确定性撤销变更记录中的某一条。
  CustomModeOpResult undoChange(String changeId) {
    final idx = _changeLog.indexWhere((c) => c.changeId == changeId);
    if (idx < 0) {
      return const CustomModeOpResult(ok: false, message: '未找到该变更记录');
    }
    final rec = _changeLog[idx];
    if (rec.undone) {
      return const CustomModeOpResult(ok: false, message: '该变更已撤销');
    }

    final kind = rec.undoMeta['kind']?.toString() ?? '';
    if (kind == 'uninstall_feature') {
      final fid = rec.undoMeta['featureId']?.toString() ?? '';
      _installed.remove(fid);
    } else if (kind == 'rollback_feature') {
      final fid = rec.undoMeta['featureId']?.toString() ?? '';
      final feat = _installed[fid];
      if (feat != null && feat.history.isNotEmpty) {
        final hist = List<DeclarativeFeatureSpec>.from(feat.history);
        final prev = hist.removeLast();
        _installed[fid] = feat.copyWith(spec: prev, history: hist);
      }
    } else if (kind == 'restore_feature') {
      final fid = rec.undoMeta['featureId']?.toString() ?? '';
      final feat = _installed[fid];
      if (feat != null) {
        _installed[fid] = feat.copyWith(hidden: false);
      }
    } else if (kind == 'restore_builtin') {
      final eid = rec.undoMeta['entryId']?.toString() ?? '';
      _hiddenBuiltins.remove(eid);
    }

    // 反向还原附带的布局补丁
    if (rec.undoMeta['patches'] is List) {
      for (final rawPatch in rec.undoMeta['patches'] as List) {
        if (rawPatch is! Map) continue;
        final action = rawPatch['action']?.toString() ?? '';
        final target = rawPatch['target']?.toString() ?? '';
        if (action == 'hide') {
          if (_installed.containsKey(target)) {
            _installed[target] = _installed[target]!.copyWith(hidden: false);
          } else {
            _hiddenBuiltins.remove(target);
          }
        } else if (action == 'restore') {
          if (_installed.containsKey(target)) {
            _installed[target] = _installed[target]!.copyWith(hidden: true);
          } else if (!kProtectedCustomModeEntries.contains(target)) {
            _hiddenBuiltins.add(target);
          }
        }
      }
    }

    rec.undone = true;
    _save();
    notifyListeners();
    return const CustomModeOpResult(ok: true);
  }

  void setExtraModelExtract(bool value) {
    learning.extraModelExtractEnabled = value;
    LocalAgentExecutor.autoExtractEnabled = learning.shouldInvokeExtractModel;
    _save();
    notifyListeners();
  }

  void setProactiveSuggestions(bool value) {
    learning.proactiveSuggestionsEnabled = value;
    _save();
    notifyListeners();
  }

  void setImageCheckEnabled(bool value) {
    imageChecker.enabled = value;
    _save();
    notifyListeners();
  }

  void setSafeMode(bool value) {
    safeModeSkipExtensions = value;
    _save();
    notifyListeners();
  }

  /// 导出无凭据、无用户数据的功能清单分享包 JSON。
  String exportShareJson() {
    return const JsonEncoder.withIndent('  ').convert(<String, Object?>{
      'format': 'heracles.feature_share.v1',
      'exportedAt': DateTime.now().toIso8601String(),
      'features': [for (final f in _installed.values) f.spec.toJson()],
    });
  }

  /// 生成会话内「自定义模式」系统指令，引导模型输出附录 A 标准 JSON 草稿。
  String buildCustomModePromptContext({String? editingFeatureId}) {
    final buf = StringBuffer()
      ..writeln('[Heracles 自定义模式已开启]')
      ..writeln('你正在协助用户通过自然语言定制 Heracles 的功能或界面入口。')
      ..writeln('当用户要求新增功能、修改已有功能字段/规则、或隐藏/移动入口时，请在回复中包含一个标准代码块：')
      ..writeln('```heracles-feature-spec')
      ..writeln('{ ... 附录 A 声明式 JSON ... }')
      ..writeln('```')
      ..writeln('严格遵守以下宿主能力目录：')
      ..writeln('- schemaVersion: 1')
      ..writeln('- entryPoints[].slot: 仅限 "sidebar" | "settings.myFeatures"')
      ..writeln('- permissions: 仅限 "store.own" | "workspace.read" | "pdf.export" | "layout.patch"')
      ..writeln('- views[].components[].type: 仅限 "form" | "table" | "setting"')
      ..writeln('  - form: {type:"form", fields:[{name, label, input:"text"|"decimal"|"select", options?, required?}], submit:"动作名"}')
      ..writeln('  - table: {type:"table", source:"集合名", columns:[...], groupBy?, orderBy?, sumFields?, order?:"asc"|"desc", highlight?:"minPerGroup"}')
      ..writeln('  - setting: {type:"setting", key, label, options:[...], default}')
      ..writeln('- actions: {动作名: [{op:"validate", required?, decimalMin?, allowed?}, {op:"store.insert", collection, fields:[...]}, {op:"view.refresh", target}]}')
      ..writeln('- layoutPatches (可选): [{action:"hide"|"restore", target:"builtin.voice_input" 或功能ID}]（不可隐藏 system.recovery / system.authorization / system.emergency_stop）')
      ..writeln('生成后提示用户在下方试用卡片中试用并点击「保存并启用」。');

    if (editingFeatureId != null && _installed.containsKey(editingFeatureId)) {
      final feat = _installed[editingFeatureId]!;
      buf
        ..writeln()
        ..writeln('当前正在修改已有功能（请保持相同 id 并递增 version，如 ${feat.spec.version} → 下一版本）：')
        ..writeln(jsonEncode(feat.spec.toJson()));
    } else if (_installed.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('当前已安装的功能列表（若用户要修改其中某项，请复用其 id 并递增 version）：');
      for (final f in _installed.values) {
        buf.writeln('- ${f.spec.id} (${f.spec.title}, v${f.spec.version})');
      }
    }
    return buf.toString();
  }

  void _addChangeLog({
    required String category,
    required String title,
    required String summary,
    required Map<String, Object?> undoMeta,
  }) {
    _changeLog.insert(
      0,
      ChangeLogRecord(
        changeId: 'chg_${DateTime.now().microsecondsSinceEpoch}_${_changeLog.length}',
        category: category,
        title: title,
        summary: summary,
        timestampIso: DateTime.now().toIso8601String(),
        undoMeta: undoMeta,
      ),
    );
    if (_changeLog.length > 200) {
      _changeLog.removeRange(200, _changeLog.length);
    }
  }

  static String _permissionLabel(String perm) => switch (perm) {
        'store.own' => '仅读写本功能私有存储',
        'workspace.read' => '只读当前工作区',
        'pdf.export' => '导出 PDF',
        'layout.patch' => '调整界面入口',
        _ => perm,
      };

  static String _describePatch(LayoutPatchOp p) {
    final name = kBuiltinCustomEntryLabels[p.target] ?? p.target;
    return switch (p.action) {
      'hide' => '隐藏入口：$name',
      'restore' => '恢复入口：$name',
      'move' => '移动入口：$name → ${p.slot ?? ""}',
      _ => '${p.action}: $name',
    };
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = <String, Object?>{
        'installed': [for (final f in _installed.values) f.toJson()],
        'collections': _realCollections,
        'hiddenBuiltins': _hiddenBuiltins.toList(),
        'changeLog': [for (final c in _changeLog) c.toJson()],
        'extraModelExtractEnabled': learning.extraModelExtractEnabled,
        'proactiveSuggestionsEnabled': learning.proactiveSuggestionsEnabled,
        'imageCheckEnabled': imageChecker.enabled,
        'safeModeSkipExtensions': safeModeSkipExtensions,
      };
      await prefs.setString(_prefsKey, jsonEncode(payload));
    } catch (_) {}
  }
}
