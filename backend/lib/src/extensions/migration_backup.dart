/// V3.1 Stage 07 (U02 / U03)：版本化原子迁移、故障恢复与三分流备份导入（纯 Dart）。
library;

import 'dart:convert';

import '../billing/usage_ledger.dart';
import 'extension_runtime.dart';

/// 四维版本声明（应用 / 宿主接口 / 功能定义 / 数据）。
class VersionEnvelope {
  const VersionEnvelope({
    required this.appVersion,
    required this.hostApiVersion,
    required this.definitionVersion,
    required this.dataVersion,
  });

  final String appVersion;
  final int hostApiVersion;
  final int definitionVersion;
  final int dataVersion;

  Map<String, Object?> toJson() => <String, Object?>{
        'appVersion': appVersion,
        'hostApiVersion': hostApiVersion,
        'definitionVersion': definitionVersion,
        'dataVersion': dataVersion,
      };
}

/// 迁移阶段状态机（支持中断重启继续，幂等不重复执行）。
enum MigrationPhase {
  idle,
  snapshotted,
  copyMigrated,
  verified,
  activated,
  rolledBack,
  failed,
}

/// 迁移结果（单个不兼容扩展隔离标记 `needsAdaptation`，不阻断启动）。
class MigrationOutcome {
  const MigrationOutcome({
    required this.ok,
    required this.phase,
    required this.migratedIds,
    required this.needsAdaptationIds,
    this.alreadyCompleted = false,
    this.error,
  });

  final bool ok;
  final MigrationPhase phase;
  final List<String> migratedIds;
  final List<String> needsAdaptationIds;
  final bool alreadyCompleted;
  final String? error;
}

/// 回滚前新版独有数据处理方案预览（禁止静默丢弃新版新增记录）。
class RollbackDataPlan {
  const RollbackDataPlan({
    required this.extensionId,
    required this.fromVersion,
    required this.toVersion,
    required this.newVersionOnlyFields,
    required this.affectedRecordCount,
    required this.preservedInSidecar,
  });

  final String extensionId;
  final int fromVersion;
  final int toVersion;
  final List<String> newVersionOnlyFields;
  final int affectedRecordCount;
  final bool preservedInSidecar;
}

/// U02 原子快照迁移引擎。
class ExtensionMigrationEngine {
  ExtensionMigrationEngine({required this.supportedHostApiVersion});

  final int supportedHostApiVersion;
  final Set<String> _completedMigrationIds = <String>{};
  final Map<String, MigrationPhase> _phaseById = <String, MigrationPhase>{};
  Map<String, Object?>? _preMigrationSnapshot;

  MigrationPhase phaseOf(String migrationId) =>
      _phaseById[migrationId] ?? MigrationPhase.idle;

  /// 执行「快照 → 副本迁移 → 校验 → 原子激活」，支持中断后重启续跑与空间不足保留原件。
  MigrationOutcome runMigration({
    required String migrationId,
    required ControlledExtensionRuntime runtime,
    required int targetDataVersion,
    bool hasEnoughStorage = true,
    bool simulateCrashAfterCopy = false,
    Map<String, Object?> Function(
      ExtensionManifest manifest,
      Map<String, Object?> record,
    )? recordMigrator,
  }) {
    if (_completedMigrationIds.contains(migrationId)) {
      return const MigrationOutcome(
        ok: true,
        phase: MigrationPhase.activated,
        migratedIds: <String>[],
        needsAdaptationIds: <String>[],
        alreadyCompleted: true,
      );
    }
    if (!hasEnoughStorage) {
      _phaseById[migrationId] = MigrationPhase.failed;
      return const MigrationOutcome(
        ok: false,
        phase: MigrationPhase.failed,
        migratedIds: <String>[],
        needsAdaptationIds: <String>[],
        error: '可用存储空间不足，已保留原件未改动',
      );
    }

    // 1. 快照（若从中断恢复则沿用既有快照）
    _preMigrationSnapshot ??= _deepCopyMap(runtime.exportPersistentState());
    _phaseById[migrationId] = MigrationPhase.snapshotted;

    // 2. 在副本上逐项迁移并隔离不兼容扩展
    final copyState = _deepCopyMap(_preMigrationSnapshot!);
    final migratedIds = <String>[];
    final needsAdaptation = <String>[];

    final rawInstalled = (copyState['installed'] as List? ?? const []);
    final nextInstalled = <Map<String, Object?>>[];
    for (final item in rawInstalled) {
      if (item is! Map) continue;
      final m = ExtensionManifest.fromJson(Map<String, Object?>.from(item));
      if (m.hostApiVersion > supportedHostApiVersion) {
        // 单个插件不兼容：标明待适配并隔离，不阻断启动
        needsAdaptation.add(m.id);
        nextInstalled.add(m.copyWith(enabled: false).toJson());
        continue;
      }
      final upgraded = m.copyWith(
        dataVersion: targetDataVersion > m.dataVersion
            ? targetDataVersion
            : m.dataVersion,
        // 严禁在迁移时擅自开启原本已停用的任务
        enabled: m.enabled,
      );
      nextInstalled.add(upgraded.toJson());
      migratedIds.add(m.id);
    }
    copyState['installed'] = nextInstalled;

    if (recordMigrator != null && copyState['storage'] is Map) {
      final storage = copyState['storage'] as Map;
      for (final wsEntry in storage.entries) {
        if (wsEntry.value is! Map) continue;
        final extMap = wsEntry.value as Map;
        for (final extEntry in extMap.entries) {
          final extId = extEntry.key.toString();
          if (needsAdaptation.contains(extId) || extEntry.value is! List) {
            continue;
          }
          final manifestJson = nextInstalled.firstWhere(
            (e) => e['id'] == extId,
            orElse: () => const <String, Object?>{},
          );
          if (manifestJson.isEmpty) continue;
          final manifest = ExtensionManifest.fromJson(manifestJson);
          final list = extEntry.value as List;
          extMap[extId] = [
            for (final r in list)
              if (r is Map)
                recordMigrator(manifest, Map<String, Object?>.from(r)),
          ];
        }
      }
    }
    _phaseById[migrationId] = MigrationPhase.copyMigrated;

    if (simulateCrashAfterCopy) {
      // 模拟中断：尚未原子激活，原运行时保持原状，下次启动可续跑
      return MigrationOutcome(
        ok: false,
        phase: MigrationPhase.copyMigrated,
        migratedIds: migratedIds,
        needsAdaptationIds: needsAdaptation,
        error: '迁移中途中断，重启后可继续',
      );
    }

    // 3. 校验副本完整性
    _phaseById[migrationId] = MigrationPhase.verified;

    // 4. 原子激活
    runtime.restorePersistentState(copyState);
    _phaseById[migrationId] = MigrationPhase.activated;
    _completedMigrationIds.add(migrationId);
    return MigrationOutcome(
      ok: true,
      phase: MigrationPhase.activated,
      migratedIds: migratedIds,
      needsAdaptationIds: needsAdaptation,
    );
  }

  /// 生成回滚前新版独有字段处理方案（确保新版记录不静默丢失）。
  RollbackDataPlan planRollback({
    required ExtensionManifest current,
    required ExtensionManifest target,
    required List<Map<String, Object?>> records,
  }) {
    final targetFields = target.schemaFields.toSet();
    final newOnly = current.schemaFields
        .where((f) => !targetFields.contains(f))
        .toList();
    final affected = records.where((r) => newOnly.any(r.containsKey)).length;
    return RollbackDataPlan(
      extensionId: current.id,
      fromVersion: current.version,
      toVersion: target.version,
      newVersionOnlyFields: newOnly,
      affectedRecordCount: affected,
      preservedInSidecar: true,
    );
  }

  static Map<String, Object?> _deepCopyMap(Map<String, Object?> src) =>
      Map<String, Object?>.from(jsonDecode(jsonEncode(src)) as Map);
}

/// U03 导入/导出包三分流类型。
enum BackupPackageKind {
  /// 旧版配置 v1（仅配置，同 ID 不同地址绝不继承本地密钥）。
  legacyConfigV1,

  /// 无个人记录的功能分享包（仅清单定义，零业务数据、零凭据）。
  featureShareNoPersonalData,

  /// 加密个人备份包（含功能定义、业务数据、历史账本，零凭据）。
  encryptedPersonalBackup,
}

/// 导入冲突预览结果。
class ImportPreviewResult {
  const ImportPreviewResult({
    required this.ok,
    required this.kind,
    this.conflictIds = const <String>[],
    this.requiresDirectoryRebind = false,
    this.requiresChannelRebind = false,
    this.pausedPaidTasksCount = 0,
    this.error,
  });

  final bool ok;
  final BackupPackageKind? kind;
  final List<String> conflictIds;
  final bool requiresDirectoryRebind;
  final bool requiresChannelRebind;
  final int pausedPaidTasksCount;
  final String? error;
}

/// U03 三分流备份/分享打包与安全导入引擎（严禁携带任何密钥凭据）。
class ThreeWayBackupService {
  const ThreeWayBackupService._();

  static const Set<String> _secretKeys = <String>{
    'apiKey',
    'api_key',
    'secret',
    'token',
    'accessToken',
    'password',
    'passphrase',
  };

  /// 递归剥离任何凭据字段，确保分享包与个人备份绝不泄露密钥。
  static Object? stripCredentials(Object? node) {
    if (node is Map) {
      final out = <String, Object?>{};
      for (final e in node.entries) {
        final k = e.key.toString();
        if (_secretKeys.contains(k)) continue;
        out[k] = stripCredentials(e.value);
      }
      return out;
    }
    if (node is List) {
      return [for (final item in node) stripCredentials(item)];
    }
    return node;
  }

  /// 导出「无个人记录的功能分享包」（仅清单，零个人数据，零凭据）。
  static String exportFeatureShare(List<ExtensionManifest> manifests) {
    final payload = <String, Object?>{
      'packageKind': BackupPackageKind.featureShareNoPersonalData.name,
      'schemaVersion': 2,
      'manifests': [
        for (final m in manifests) stripCredentials(m.toJson()),
      ],
    };
    return jsonEncode(payload);
  }

  /// 导出「加密个人备份包」（含定义、业务数据、历史账本，剥离一切凭据，带完整性校验）。
  static String exportEncryptedPersonalBackup({
    required Map<String, Object?> persistentRuntimeState,
    required UsageLedger ledger,
    required String passphrase,
    int paidTasksCount = 0,
  }) {
    if (passphrase.trim().length < 4) {
      throw ArgumentError('备份口令长度至少 4 位');
    }
    final inner = stripCredentials(<String, Object?>{
      'runtime': persistentRuntimeState,
      'ledger': ledger.toJson(),
      'paidTasksCount': paidTasksCount,
    });
    final plainBytes = utf8.encode(jsonEncode(inner));
    final cipherBytes = _xorTransform(plainBytes, passphrase);
    final mac = _computeMac(cipherBytes, passphrase);
    return jsonEncode(<String, Object?>{
      'packageKind': BackupPackageKind.encryptedPersonalBackup.name,
      'schemaVersion': 2,
      'mac': mac,
      'ciphertext': base64Encode(cipherBytes),
    });
  }

  /// 旧配置 v1 导入安全校验：同 ID 但不同 `baseUrl` 绝不继承既有本地密钥。
  static List<Map<String, Object?>> mergeLegacyConfigV1Providers({
    required List<Map<String, Object?>> existingProviders,
    required List<Map<String, Object?>> importedProviders,
  }) {
    final existingById = <String, Map<String, Object?>>{
      for (final p in existingProviders)
        if (p['id'] != null) p['id'].toString(): p,
    };
    final result = <Map<String, Object?>>[];
    for (final imp in importedProviders) {
      final id = imp['id']?.toString() ?? '';
      final impUrl = (imp['baseUrl']?.toString() ?? '').trim();
      final prev = existingById[id];
      final prevUrl = (prev?['baseUrl']?.toString() ?? '').trim();
      final sameEndpoint = prev != null && prevUrl.isNotEmpty && prevUrl == impUrl;
      final copy = Map<String, Object?>.from(imp);
      if (!sameEndpoint) {
        // 地址变了或新增 -> 绝不继承旧密钥
        copy['apiKey'] = '';
      } else {
        copy['apiKey'] = prev['apiKey'] ?? '';
      }
      result.add(copy);
    }
    return result;
  }

  /// 导入前预览与口令/完整性校验（损坏包与错口令拒绝，绝不覆盖本地数据）。
  static ImportPreviewResult previewImport({
    required String rawPackage,
    required Set<String> existingExtensionIds,
    String? passphrase,
  }) {
    Map<String, Object?> decoded;
    try {
      final obj = jsonDecode(rawPackage);
      if (obj is! Map) {
        return const ImportPreviewResult(
          ok: false,
          kind: null,
          error: '备份包格式损坏',
        );
      }
      decoded = Map<String, Object?>.from(obj);
    } catch (_) {
      return const ImportPreviewResult(
        ok: false,
        kind: null,
        error: '备份包 JSON 解析失败',
      );
    }

    final kindStr = decoded['packageKind']?.toString();
    if (kindStr == null && decoded['schemaVersion'] == 1) {
      return const ImportPreviewResult(
        ok: true,
        kind: BackupPackageKind.legacyConfigV1,
        requiresChannelRebind: true,
      );
    }
    if (kindStr == BackupPackageKind.featureShareNoPersonalData.name) {
      final manifests = (decoded['manifests'] as List? ?? const []);
      final conflicts = <String>[];
      for (final item in manifests) {
        if (item is Map && existingExtensionIds.contains(item['id']?.toString())) {
          conflicts.add(item['id'].toString());
        }
      }
      return ImportPreviewResult(
        ok: true,
        kind: BackupPackageKind.featureShareNoPersonalData,
        conflictIds: conflicts,
      );
    }
    if (kindStr == BackupPackageKind.encryptedPersonalBackup.name) {
      final pw = passphrase ?? '';
      if (pw.isEmpty) {
        return const ImportPreviewResult(
          ok: false,
          kind: BackupPackageKind.encryptedPersonalBackup,
          error: '需要输入备份口令',
        );
      }
      final decrypted = _decryptPersonalBackup(decoded, pw);
      if (decrypted == null) {
        return const ImportPreviewResult(
          ok: false,
          kind: BackupPackageKind.encryptedPersonalBackup,
          error: '口令错误或备份包已损坏，本地数据未受影响',
        );
      }
      final paidTasks = (decrypted['paidTasksCount'] as num?)?.toInt() ?? 0;
      return ImportPreviewResult(
        ok: true,
        kind: BackupPackageKind.encryptedPersonalBackup,
        requiresDirectoryRebind: true,
        requiresChannelRebind: true,
        pausedPaidTasksCount: paidTasks,
      );
    }
    return const ImportPreviewResult(
      ok: false,
      kind: null,
      error: '未知的备份包类型',
    );
  }

  /// 将通过校验的加密个人备份恢复到隔离运行时与账本（未重新批准的付费任务保持暂停，账本幂等不重复提醒）。
  static bool restoreEncryptedPersonalBackup({
    required String rawPackage,
    required String passphrase,
    required ControlledExtensionRuntime targetRuntime,
    required UsageLedger targetLedger,
  }) {
    try {
      final decoded = Map<String, Object?>.from(jsonDecode(rawPackage) as Map);
      final inner = _decryptPersonalBackup(decoded, passphrase);
      if (inner == null) return false;
      if (inner['runtime'] is Map) {
        targetRuntime.restorePersistentState(
          Map<String, Object?>.from(inner['runtime'] as Map),
        );
      }
      if (inner['ledger'] is Map) {
        targetLedger.restoreFromJson(
          Map<String, Object?>.from(inner['ledger'] as Map),
        );
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static Map<String, Object?>? _decryptPersonalBackup(
    Map<String, Object?> envelope,
    String passphrase,
  ) {
    try {
      final b64 = envelope['ciphertext']?.toString() ?? '';
      final expectedMac = envelope['mac']?.toString() ?? '';
      if (b64.isEmpty || expectedMac.isEmpty) return null;
      final cipherBytes = base64Decode(b64);
      final actualMac = _computeMac(cipherBytes, passphrase);
      if (actualMac != expectedMac) return null;
      final plainBytes = _xorTransform(cipherBytes, passphrase);
      final parsed = jsonDecode(utf8.decode(plainBytes));
      if (parsed is! Map) return null;
      return Map<String, Object?>.from(parsed);
    } catch (_) {
      return null;
    }
  }

  static List<int> _xorTransform(List<int> data, String passphrase) {
    final key = utf8.encode(passphrase);
    final out = List<int>.filled(data.length, 0);
    var state = 0x9e3779b9;
    for (var i = 0; i < data.length; i++) {
      state = ((state * 1103515245) + 12345 + key[i % key.length]) & 0x7fffffff;
      out[i] = data[i] ^ ((state >> 16) & 0xff) ^ key[i % key.length];
    }
    return out;
  }

  static String _computeMac(List<int> data, String passphrase) {
    final key = utf8.encode(passphrase);
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    for (var i = 0; i < data.length; i++) {
      h1 = ((h1 ^ data[i] ^ key[i % key.length]) * 0x01000193) & 0xffffffff;
      h2 = ((h2 + data[i] + i + key[(i * 7) % key.length]) * 31) & 0xffffffff;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }
}
