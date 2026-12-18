/// V3.1 Stage 06 (U01 / X01–X04)：持久身份、稳定工作区 ID 与受控扩展运行时（纯 Dart）。
library;

/// U01 稳定工作区身份记录（兼容旧 path / name / treeUri，同名不串数据）。
class StableWorkspaceIdentity {
  const StableWorkspaceIdentity({
    required this.workspaceId,
    required this.path,
    required this.name,
    required this.deviceFingerprint,
    this.treeUri = '',
  });

  final String workspaceId;
  final String path;
  final String name;
  final String treeUri;
  final String deviceFingerprint;

  Map<String, Object?> toJson() => <String, Object?>{
        'workspaceId': workspaceId,
        'path': path,
        'name': name,
        'treeUri': treeUri,
        'deviceFingerprint': deviceFingerprint,
      };

  factory StableWorkspaceIdentity.fromJson(Map<String, Object?> json) =>
      StableWorkspaceIdentity(
        workspaceId: json['workspaceId']?.toString() ?? '',
        path: json['path']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        treeUri: json['treeUri']?.toString() ?? '',
        deviceFingerprint: json['deviceFingerprint']?.toString() ?? '',
      );
}

/// U01 本机档案与工作区身份注册表。
class WorkspaceIdentityStore {
  WorkspaceIdentityStore({
    required this.profileId,
    required this.deviceFingerprint,
  });

  final String profileId;
  final String deviceFingerprint;
  final Map<String, StableWorkspaceIdentity> _byId =
      <String, StableWorkspaceIdentity>{};
  int _seq = 0;

  List<StableWorkspaceIdentity> get all =>
      List<StableWorkspaceIdentity>.unmodifiable(_byId.values);

  StableWorkspaceIdentity? byId(String workspaceId) => _byId[workspaceId];

  /// 按 `(path, treeUri)` 识别或分配稳定 ID；同名但不同路径/treeUri 分配独立 ID。
  StableWorkspaceIdentity resolveOrRegister({
    required String path,
    required String name,
    String treeUri = '',
  }) {
    final normPath = path.trim();
    final normTree = treeUri.trim();
    for (final existing in _byId.values) {
      if (normTree.isNotEmpty && existing.treeUri == normTree) return existing;
      if (existing.path == normPath && existing.treeUri == normTree) {
        return existing;
      }
    }
    final id = 'ws_${++_seq}_${normPath.hashCode.abs()}';
    final rec = StableWorkspaceIdentity(
      workspaceId: id,
      path: normPath,
      name: name.trim(),
      treeUri: normTree,
      deviceFingerprint: deviceFingerprint,
    );
    _byId[id] = rec;
    return rec;
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'profileId': profileId,
        'deviceFingerprint': deviceFingerprint,
        'workspaces': [for (final w in _byId.values) w.toJson()],
      };

  void restoreFromJson(Map<String, Object?> json) {
    final list = json['workspaces'];
    if (list is! List) return;
    for (final item in list) {
      if (item is Map) {
        final w = StableWorkspaceIdentity.fromJson(
          Map<String, Object?>.from(item),
        );
        if (w.workspaceId.isNotEmpty) _byId[w.workspaceId] = w;
      }
    }
  }
}

/// 扩展清单（X01 / X04）：声明版本、宿主接口版本、数据版本、动作、依赖与权限。
class ExtensionManifest {
  const ExtensionManifest({
    required this.id,
    required this.version,
    required this.title,
    required this.actions,
    this.hostApiVersion = 1,
    this.dataVersion = 1,
    this.requiredCapabilities = const <String>[],
    this.dependencies = const <String>[],
    this.entrySlots = const <String>['my_features'],
    this.schemaFields = const <String>[],
    this.settings = const <String, Object?>{},
    this.enabled = true,
    this.hidden = false,
  });

  final String id;
  final int version;
  final int hostApiVersion;
  final int dataVersion;
  final String title;
  final List<String> actions;
  final List<String> requiredCapabilities;
  final List<String> dependencies;
  final List<String> entrySlots;
  final List<String> schemaFields;
  final Map<String, Object?> settings;
  final bool enabled;
  final bool hidden;

  /// 内容摘要（用于绑定宿主审批，防止过期或篡改后的清单复用旧批准）。
  String get digest =>
      '$id@v$version:h$hostApiVersion:d$dataVersion:${actions.join(",")}:${requiredCapabilities.join(",")}';

  ExtensionManifest copyWith({
    int? version,
    int? hostApiVersion,
    int? dataVersion,
    String? title,
    List<String>? actions,
    List<String>? requiredCapabilities,
    List<String>? dependencies,
    List<String>? entrySlots,
    List<String>? schemaFields,
    Map<String, Object?>? settings,
    bool? enabled,
    bool? hidden,
  }) =>
      ExtensionManifest(
        id: id,
        version: version ?? this.version,
        hostApiVersion: hostApiVersion ?? this.hostApiVersion,
        dataVersion: dataVersion ?? this.dataVersion,
        title: title ?? this.title,
        actions: actions ?? this.actions,
        requiredCapabilities: requiredCapabilities ?? this.requiredCapabilities,
        dependencies: dependencies ?? this.dependencies,
        entrySlots: entrySlots ?? this.entrySlots,
        schemaFields: schemaFields ?? this.schemaFields,
        settings: settings ?? this.settings,
        enabled: enabled ?? this.enabled,
        hidden: hidden ?? this.hidden,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'version': version,
        'hostApiVersion': hostApiVersion,
        'dataVersion': dataVersion,
        'title': title,
        'actions': actions,
        'requiredCapabilities': requiredCapabilities,
        'dependencies': dependencies,
        'entrySlots': entrySlots,
        'schemaFields': schemaFields,
        'settings': settings,
        'enabled': enabled,
        'hidden': hidden,
      };

  factory ExtensionManifest.fromJson(Map<String, Object?> json) =>
      ExtensionManifest(
        id: json['id']?.toString() ?? '',
        version: (json['version'] as num?)?.toInt() ?? 1,
        hostApiVersion: (json['hostApiVersion'] as num?)?.toInt() ?? 1,
        dataVersion: (json['dataVersion'] as num?)?.toInt() ?? 1,
        title: json['title']?.toString() ?? '',
        actions: (json['actions'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        requiredCapabilities: (json['requiredCapabilities'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        dependencies: (json['dependencies'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        entrySlots: (json['entrySlots'] as List? ?? const ['my_features'])
            .map((e) => e.toString())
            .toList(),
        schemaFields: (json['schemaFields'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        settings: json['settings'] is Map
            ? Map<String, Object?>.from(json['settings'] as Map)
            : const <String, Object?>{},
        enabled: json['enabled'] != false,
        hidden: json['hidden'] == true,
      );
}

/// 附录 A：报价对比标准样例清单（无硬编码业务，复用通用扩展宿主）。
ExtensionManifest quoteComparisonSampleManifest({
  int version = 1,
  bool includeShippingFee = false,
  String defaultCurrency = 'CNY',
}) =>
    ExtensionManifest(
      id: 'ext.quote_compare',
      version: version,
      hostApiVersion: 1,
      dataVersion: includeShippingFee ? 2 : 1,
      title: '报价对比',
      actions: const <String>['add_quote', 'list_grouped_quotes', 'set_default_currency'],
      requiredCapabilities: const <String>['local_storage'],
      schemaFields: <String>[
        'vendor',
        'price',
        'currency',
        if (includeShippingFee) 'shippingFee',
      ],
      settings: <String, Object?>{'defaultCurrency': defaultCurrency},
    );

/// 清单校验结果（缺失动作、循环依赖、能力缺失、宿主版本不兼容）。
class ManifestValidationResult {
  const ManifestValidationResult({
    required this.ok,
    this.code,
    this.message,
  });

  final bool ok;
  final String? code;
  final String? message;
}

/// X02 宿主绑定授权凭证（不可由模型伪造；路径或设备变化自动失效）。
class HostApprovalGrant {
  const HostApprovalGrant({
    required this.grantId,
    required this.hostIssuedSignature,
    required this.extensionId,
    required this.manifestDigest,
    required this.workspaceId,
    required this.workspacePath,
    required this.deviceFingerprint,
    required this.grantedCapabilities,
  });

  final String grantId;
  final String hostIssuedSignature;
  final String extensionId;
  final String manifestDigest;
  final String workspaceId;
  final String workspacePath;
  final String deviceFingerprint;
  final Set<String> grantedCapabilities;
}

/// 扩展执行结果。
class ExtensionExecResult {
  const ExtensionExecResult({
    required this.ok,
    required this.status,
    this.code,
    this.data,
    this.error,
    this.isPreview = false,
  });

  final bool ok;
  final String status; // executed | previewed | pendingApproval | failed | quarantined
  final String? code;
  final Object? data;
  final String? error;
  final bool isPreview;
}

/// X03 服务注册表：定义、提供方与调用方分离（内置 PDF/计价服务与测试提供方可切换）。
class HostServiceRegistry {
  final Map<String, Future<Object?> Function(Map<String, Object?> args)>
      _providers =
      <String, Future<Object?> Function(Map<String, Object?> args)>{};

  void registerProvider(
    String serviceName,
    Future<Object?> Function(Map<String, Object?> args) handler,
  ) {
    _providers[serviceName] = handler;
  }

  bool hasProvider(String serviceName) => _providers.containsKey(serviceName);

  Future<Object?> invoke(String serviceName, Map<String, Object?> args) async {
    final fn = _providers[serviceName];
    if (fn == null) {
      throw StateError('service_unavailable:$serviceName');
    }
    return fn(args);
  }
}

/// X01–X04 受控扩展运行时。
class ControlledExtensionRuntime {
  ControlledExtensionRuntime({
    required this.identities,
    required this.services,
    this.supportedHostApiVersion = 1,
    this.availableCapabilities = const <String>{
      'local_storage',
      'pdf_export',
      'pricing_read',
      'workspace_read',
    },
    this.safeModeSkipExtensions = false,
  });

  final WorkspaceIdentityStore identities;
  final HostServiceRegistry services;
  final int supportedHostApiVersion;
  final Set<String> availableCapabilities;
  bool safeModeSkipExtensions;

  /// 宿主私密签发盐（外部模型不可见、不可伪造）。
  final String _hostSecret = 'host-sig-${DateTime.now().microsecondsSinceEpoch}';

  /// 已安装的扩展清单（按需加载，不主动激活）。
  final Map<String, ExtensionManifest> _installed = <String, ExtensionManifest>{};

  /// 版本历史栈（支持回滚）。
  final Map<String, List<ExtensionManifest>> _versionHistory =
      <String, List<ExtensionManifest>>{};

  /// 隔离的业务数据存储：`workspaceId -> extensionId -> records`（独立于聊天与缓存）。
  final Map<String, Map<String, List<Map<String, Object?>>>> _realStorage =
      <String, Map<String, List<Map<String, Object?>>>>{};

  /// 预览隔离存储（绝不触碰真实存储、外发或扣费）。
  final Map<String, List<Map<String, Object?>>> _previewStorage =
      <String, List<Map<String, Object?>>>{};

  /// 宿主签发的授权记录。
  final Map<String, HostApprovalGrant> _grants = <String, HostApprovalGrant>{};

  /// 已提交的操作 ID（跨引擎幂等去重）。
  final Set<String> _committedOperations = <String>{};

  /// 故障隔离名单（单插件崩溃不阻断启动）。
  final Set<String> quarantinedExtensions = <String>{};

  /// 活跃页面/事件订阅计数（验证按需加载与卸载零残留）。
  final Map<String, int> _activeSubscriptions = <String, int>{};

  /// 扩展执行器注册（按需懒绑定）。
  final Map<String, Object? Function(String action, Map<String, Object?> args, List<Map<String, Object?>> store, bool preview)>
      _executors = {};

  List<ExtensionManifest> get installed =>
      List<ExtensionManifest>.unmodifiable(_installed.values);

  int activeSubscriptionCount(String extensionId) =>
      _activeSubscriptions[extensionId] ?? 0;

  /// 清单校验：检查缺失动作、循环依赖、能力缺失与宿主接口版本。
  ManifestValidationResult validateManifest(
    ExtensionManifest manifest, {
    Map<String, ExtensionManifest>? extraGraph,
  }) {
    if (manifest.id.trim().isEmpty) {
      return const ManifestValidationResult(
        ok: false,
        code: 'invalid_id',
        message: '扩展 ID 不能为空',
      );
    }
    if (manifest.actions.isEmpty) {
      return const ManifestValidationResult(
        ok: false,
        code: 'missing_actions',
        message: '扩展清单缺少可执行动作',
      );
    }
    if (manifest.hostApiVersion > supportedHostApiVersion) {
      return ManifestValidationResult(
        ok: false,
        code: 'incompatible_host_api',
        message: '需要更高宿主接口版本 v${manifest.hostApiVersion}',
      );
    }
    for (final cap in manifest.requiredCapabilities) {
      if (!availableCapabilities.contains(cap)) {
        return ManifestValidationResult(
          ok: false,
          code: 'missing_capability',
          message: '缺少必需能力：$cap',
        );
      }
    }
    // DFS 循环依赖检测
    final graph = <String, ExtensionManifest>{
      ..._installed,
      ...?extraGraph,
      manifest.id: manifest,
    };
    final visiting = <String>{};
    final visited = <String>{};
    bool hasCycle(String nodeId) {
      if (visiting.contains(nodeId)) return true;
      if (visited.contains(nodeId)) return false;
      visiting.add(nodeId);
      final node = graph[nodeId];
      if (node != null) {
        for (final dep in node.dependencies) {
          if (hasCycle(dep)) return true;
        }
      }
      visiting.remove(nodeId);
      visited.add(nodeId);
      return false;
    }

    if (hasCycle(manifest.id)) {
      return const ManifestValidationResult(
        ok: false,
        code: 'cyclic_dependency',
        message: '检测到扩展循环依赖',
      );
    }
    return const ManifestValidationResult(ok: true);
  }

  /// 宿主签发不可伪造授权（仅由真实宿主 UI 确认调用）。
  HostApprovalGrant issueHostGrant({
    required ExtensionManifest manifest,
    required StableWorkspaceIdentity workspace,
    required Set<String> approvedCapabilities,
  }) {
    final grantId = 'grant_${manifest.id}_${workspace.workspaceId}_${manifest.version}';
    final sig = '$_hostSecret|$grantId|${manifest.digest}|${workspace.path}|${workspace.deviceFingerprint}';
    final grant = HostApprovalGrant(
      grantId: grantId,
      hostIssuedSignature: sig,
      extensionId: manifest.id,
      manifestDigest: manifest.digest,
      workspaceId: workspace.workspaceId,
      workspacePath: workspace.path,
      deviceFingerprint: workspace.deviceFingerprint,
      grantedCapabilities: Set<String>.unmodifiable(approvedCapabilities),
    );
    _grants[grantId] = grant;
    return grant;
  }

  bool verifyGrant({
    required HostApprovalGrant? grant,
    required ExtensionManifest manifest,
    required StableWorkspaceIdentity workspace,
  }) {
    if (grant == null) return false;
    final expectedSig =
        '$_hostSecret|${grant.grantId}|${manifest.digest}|${workspace.path}|${workspace.deviceFingerprint}';
    if (grant.hostIssuedSignature != expectedSig) return false;
    if (grant.extensionId != manifest.id) return false;
    if (grant.manifestDigest != manifest.digest) return false;
    if (grant.workspaceId != workspace.workspaceId) return false;
    if (grant.workspacePath != workspace.path) return false;
    if (grant.deviceFingerprint != workspace.deviceFingerprint) return false;
    return manifest.requiredCapabilities.every(grant.grantedCapabilities.contains);
  }

  void registerExecutor(
    String extensionId,
    Object? Function(
      String action,
      Map<String, Object?> args,
      List<Map<String, Object?>> store,
      bool preview,
    ) executor,
  ) {
    _executors[extensionId] = executor;
  }

  /// 试挂载预览：仅操作隔离的 `_previewStorage`，零真实写入/外发/扣费。
  ExtensionExecResult dryMountPreview({
    required ExtensionManifest draft,
    required String action,
    Map<String, Object?> args = const <String, Object?>{},
  }) {
    final check = validateManifest(draft);
    if (!check.ok) {
      return ExtensionExecResult(
        ok: false,
        status: 'failed',
        code: check.code,
        error: check.message,
        isPreview: true,
      );
    }
    if (!draft.actions.contains(action)) {
      return const ExtensionExecResult(
        ok: false,
        status: 'failed',
        code: 'unknown_action',
        error: '预览动作未在清单中声明',
        isPreview: true,
      );
    }
    final exec = _executors[draft.id];
    final previewStore = _previewStorage.putIfAbsent(
      draft.id,
      () => <Map<String, Object?>>[],
    );
    final result = exec != null
        ? exec(action, args, previewStore, true)
        : <String, Object?>{'previewed': action, 'records': previewStore.length};
    return ExtensionExecResult(
      ok: true,
      status: 'previewed',
      data: result,
      isPreview: true,
    );
  }

  /// 提交安装或升级（强制校验清单 + 宿主授权 + 操作 ID 幂等）。
  ExtensionExecResult commitInstall({
    required ExtensionManifest manifest,
    required StableWorkspaceIdentity workspace,
    required String operationId,
    HostApprovalGrant? grant,
    bool isBackgroundNoUi = false,
  }) {
    if (_committedOperations.contains(operationId)) {
      return ExtensionExecResult(
        ok: true,
        status: 'executed',
        code: 'idempotent_duplicate',
        data: _installed[manifest.id]?.toJson(),
      );
    }
    final check = validateManifest(manifest);
    if (!check.ok) {
      return ExtensionExecResult(
        ok: false,
        status: 'failed',
        code: check.code,
        error: check.message,
      );
    }
    if (!verifyGrant(grant: grant, manifest: manifest, workspace: workspace)) {
      if (isBackgroundNoUi) {
        return const ExtensionExecResult(
          ok: false,
          status: 'pendingApproval',
          code: 'background_requires_foreground_approval',
          error: '后台无前台审批界面，变更已保留为待确认状态',
        );
      }
      return const ExtensionExecResult(
        ok: false,
        status: 'failed',
        code: 'invalid_or_expired_grant',
        error: '授权无效、已过期或与当前工作区/摘要不匹配',
      );
    }

    final prev = _installed[manifest.id];
    if (prev != null) {
      (_versionHistory[manifest.id] ??= <ExtensionManifest>[]).add(prev);
    }
    _installed[manifest.id] = manifest;
    _committedOperations.add(operationId);
    _previewStorage.remove(manifest.id);
    return ExtensionExecResult(
      ok: true,
      status: 'executed',
      data: manifest.toJson(),
    );
  }

  /// 按需挂载页面/订阅（反复试装卸载后激活时仅 1 次订阅）。
  void mountView(String extensionId) {
    if (!_installed.containsKey(extensionId)) return;
    _activeSubscriptions[extensionId] = 1;
  }

  /// 关闭页面释放订阅。
  void unmountView(String extensionId) {
    _activeSubscriptions.remove(extensionId);
  }

  /// 执行已安装扩展动作（隔离故障，单扩展抛错自动隔离不崩溃宿主）。
  ExtensionExecResult executeAction({
    required String extensionId,
    required StableWorkspaceIdentity workspace,
    required String action,
    Map<String, Object?> args = const <String, Object?>{},
    HostApprovalGrant? grant,
  }) {
    if (safeModeSkipExtensions) {
      return const ExtensionExecResult(
        ok: false,
        status: 'failed',
        code: 'safe_mode_active',
        error: '安全模式已启用，跳过所有扩展执行',
      );
    }
    if (quarantinedExtensions.contains(extensionId)) {
      return const ExtensionExecResult(
        ok: false,
        status: 'quarantined',
        code: 'extension_quarantined',
        error: '该扩展已被故障隔离',
      );
    }
    final manifest = _installed[extensionId];
    if (manifest == null || !manifest.enabled) {
      return const ExtensionExecResult(
        ok: false,
        status: 'failed',
        code: 'extension_disabled_or_missing',
        error: '扩展未安装或已停用',
      );
    }
    if (!verifyGrant(grant: grant, manifest: manifest, workspace: workspace)) {
      return const ExtensionExecResult(
        ok: false,
        status: 'failed',
        code: 'unauthorized',
        error: '授权校验未通过（可能工作区路径或设备已变更）',
      );
    }
    if (!manifest.actions.contains(action)) {
      return ExtensionExecResult(
        ok: false,
        status: 'failed',
        code: 'unknown_action',
        error: '未声明的扩展动作：$action',
      );
    }

    final wsMap = _realStorage.putIfAbsent(
      workspace.workspaceId,
      () => <String, List<Map<String, Object?>>>{},
    );
    final store = wsMap.putIfAbsent(
      extensionId,
      () => <Map<String, Object?>>[],
    );
    final exec = _executors[extensionId];
    try {
      final out = exec != null
          ? exec(action, args, store, false)
          : <String, Object?>{'ok': true};
      return ExtensionExecResult(ok: true, status: 'executed', data: out);
    } catch (e) {
      quarantinedExtensions.add(extensionId);
      unmountView(extensionId);
      return ExtensionExecResult(
        ok: false,
        status: 'quarantined',
        code: 'runtime_fault_isolated',
        error: '扩展执行异常已隔离：$e',
      );
    }
  }

  /// 读取指定工作区下某扩展的持久业务数据（与聊天/缓存隔离）。
  List<Map<String, Object?>> readRecords(String workspaceId, String extensionId) =>
      List<Map<String, Object?>>.unmodifiable(
        _realStorage[workspaceId]?[extensionId] ?? const <Map<String, Object?>>[],
      );

  /// 版本回退（不丢失新版独有业务数据）。
  ExtensionManifest? rollbackVersion(String extensionId) {
    final hist = _versionHistory[extensionId];
    if (hist == null || hist.isEmpty) return null;
    final prev = hist.removeLast();
    _installed[extensionId] = prev;
    return prev;
  }

  /// 停用/隐藏/卸载（卸载释放全部订阅，清除用户数据需显式 `clearUserData: true`）。
  void setHidden(String extensionId, bool hidden) {
    final m = _installed[extensionId];
    if (m != null) _installed[extensionId] = m.copyWith(hidden: hidden);
  }

  void setEnabled(String extensionId, bool enabled) {
    final m = _installed[extensionId];
    if (m != null) _installed[extensionId] = m.copyWith(enabled: enabled);
  }

  void uninstall(String extensionId, {bool clearUserData = false}) {
    unmountView(extensionId);
    _installed.remove(extensionId);
    _previewStorage.remove(extensionId);
    _grants.removeWhere((_, g) => g.extensionId == extensionId);
    quarantinedExtensions.remove(extensionId);
    if (clearUserData) {
      for (final ws in _realStorage.values) {
        ws.remove(extensionId);
      }
    }
  }

  /// 持久化快照（重启/清缓存/删聊天后完整恢复）。
  Map<String, Object?> exportPersistentState() => <String, Object?>{
        'identities': identities.toJson(),
        'installed': [for (final m in _installed.values) m.toJson()],
        'storage': {
          for (final wsEntry in _realStorage.entries)
            wsEntry.key: {
              for (final extEntry in wsEntry.value.entries)
                extEntry.key: extEntry.value,
            },
        },
      };

  void restorePersistentState(Map<String, Object?> state) {
    if (state['identities'] is Map) {
      identities.restoreFromJson(
        Map<String, Object?>.from(state['identities'] as Map),
      );
    }
    if (state['installed'] is List) {
      for (final item in state['installed'] as List) {
        if (item is Map) {
          final m = ExtensionManifest.fromJson(
            Map<String, Object?>.from(item),
          );
          if (m.id.isNotEmpty) _installed[m.id] = m;
        }
      }
    }
    if (state['storage'] is Map) {
      final rawStorage = state['storage'] as Map;
      for (final wsEntry in rawStorage.entries) {
        final wsId = wsEntry.key.toString();
        if (wsEntry.value is Map) {
          final extMap = <String, List<Map<String, Object?>>>{};
          for (final extEntry in (wsEntry.value as Map).entries) {
            final extId = extEntry.key.toString();
            if (extEntry.value is List) {
              extMap[extId] = [
                for (final row in extEntry.value as List)
                  if (row is Map) Map<String, Object?>.from(row),
              ];
            }
          }
          _realStorage[wsId] = extMap;
        }
      }
    }
  }
}
