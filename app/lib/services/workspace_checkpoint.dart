// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 工作区文件检查点（用于长按用户气泡「撤销到此消息」回滚 AI 改动）：
// · 存储在 `<workspace>/.heracles/checkpoints/`：
//   - `blobs/<hash>`：内容寻址去重文件块（同一文件多轮未改只存一份）；
//   - `<sessionId>.json`：按会话内用户消息序号（turnIndex）记录每轮发送前的文件清单；
// · 跳过 `.git` / `.heracles` / `node_modules` / `.dart_tool` / `build` / `.gradle` 等目录与超大文件；
// · 支持预览 diff 统计（将恢复/新增/删除几个文件）与执行真实回滚。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class CheckpointDiffPreview {
  const CheckpointDiffPreview({
    required this.willRestore,
    required this.willDelete,
    required this.unchanged,
  });

  /// 需要恢复（改回旧内容或重建已删文件）的文件数。
  final int willRestore;

  /// 需要删除（该消息之后 AI 新建的）文件数。
  final int willDelete;

  /// 未变化的文件数。
  final int unchanged;

  /// 是否存在需要恢复或删除的文件变更。
  bool get hasChanges => willRestore > 0 || willDelete > 0;
}

class WorkspaceCheckpointService {
  const WorkspaceCheckpointService();

  static const Set<String> _ignoredDirs = <String>{
    '.git',
    '.heracles',
    '.dshwork',
    'node_modules',
    '.dart_tool',
    'build',
    '.gradle',
    '__pycache__',
    '.venv',
    'venv',
  };

  /// 单文件快照上限（4 MB，跳过大二进制/APK 以保持发消息毫秒级响应）。
  static const int _maxFileBytes = 4 * 1024 * 1024;

  /// 单次快照最多扫描文件数。
  static const int _maxFiles = 500;

  /// 将会话 ID 规范化为可用于文件名的安全字符串。
  static String _safeSessionName(String sessionId) {
    final cleaned = sessionId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return cleaned.isEmpty ? 'default' : cleaned;
  }

  /// 返回工作区下的检查点根目录。
  static Directory _rootDir(String workspacePath) =>
      Directory('$workspacePath${Platform.pathSeparator}.heracles${Platform.pathSeparator}checkpoints');

  /// 返回内容寻址文件块存储目录。
  static Directory _blobsDir(String workspacePath) =>
      Directory('${_rootDir(workspacePath).path}${Platform.pathSeparator}blobs');

  /// 返回指定会话的检查点索引文件。
  static File _sessionIndexFile(String workspacePath, String sessionId) =>
      File('${_rootDir(workspacePath).path}${Platform.pathSeparator}${_safeSessionName(sessionId)}.json');

  /// 双 64-bit 混合内容哈希（零外部依赖，长度+双种子防碰撞）。
  static String contentHash(Uint8List bytes) {
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      h1 ^= b;
      h1 = (h1 * 0x01000193) & 0xFFFFFFFF;
      h2 ^= (b + (i & 0xFF));
      h2 = (h2 * 0x85ebca6b) & 0xFFFFFFFF;
    }
    return '${bytes.length.toRadixString(16)}_${h1.toRadixString(16).padLeft(8, '0')}_${h2.toRadixString(16).padLeft(8, '0')}';
  }

  /// 扫描工作区文件，过滤忽略目录与超限文件并按上限截断。
  static Map<String, File> _scanWorkspaceFiles(String workspacePath) {
    final root = Directory(workspacePath);
    if (!root.existsSync()) return const <String, File>{};
    final out = <String, File>{};
    final rootNorm = root.path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');

    void walk(Directory dir) {
      if (out.length >= _maxFiles) return;
      List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      for (final entity in entries) {
        if (out.length >= _maxFiles) return;
        final norm = entity.path.replaceAll('\\', '/');
        if (!norm.startsWith('$rootNorm/')) continue;
        final rel = norm.substring(rootNorm.length + 1);
        final firstSeg = rel.split('/').first;
        if (_ignoredDirs.contains(firstSeg)) continue;
        final segs = rel.split('/');
        if (segs.any((s) => _ignoredDirs.contains(s))) continue;

        if (entity is Directory) {
          walk(entity);
        } else if (entity is File) {
          try {
            final stat = entity.statSync();
            if (stat.size <= _maxFileBytes) {
              out[rel] = entity;
            }
          } catch (_) {}
        }
      }
    }

    walk(root);
    return out;
  }

  /// 在用户发送第 [turnIndex] 条消息前拍摄一次工作区快照。
  Future<bool> captureBeforeTurn({
    required String workspacePath,
    required String sessionId,
    required int turnIndex,
    String userText = '',
  }) async {
    if (workspacePath.trim().isEmpty || sessionId.trim().isEmpty) return false;
    try {
      final blobs = _blobsDir(workspacePath);
      if (!blobs.existsSync()) {
        blobs.createSync(recursive: true);
      }
      final files = _scanWorkspaceFiles(workspacePath);
      final manifest = <String, String>{};
      for (final entry in files.entries) {
        try {
          final bytes = await entry.value.readAsBytes();
          final hash = contentHash(bytes);
          manifest[entry.key] = hash;
          final blobFile = File('${blobs.path}${Platform.pathSeparator}$hash');
          if (!blobFile.existsSync()) {
            await blobFile.writeAsBytes(bytes, flush: false);
          }
        } catch (_) {}
      }

      final idxFile = _sessionIndexFile(workspacePath, sessionId);
      final data = _loadSessionIndex(idxFile);
      data['$turnIndex'] = <String, Object?>{
        'turnIndex': turnIndex,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'preview': userText.length > 80 ? userText.substring(0, 80) : userText,
        'files': manifest,
      };
      await idxFile.writeAsString(jsonEncode(data), flush: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 从索引文件读取并解析会话检查点映射，失败时返回空映射。
  static Map<String, dynamic> _loadSessionIndex(File idxFile) {
    if (!idxFile.existsSync()) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(idxFile.readAsStringSync());
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{};
  }

  /// 读取指定会话在 [turnIndex] 轮次记录的文件哈希清单。
  Map<String, String>? _loadManifest(
    String workspacePath,
    String sessionId,
    int turnIndex,
  ) {
    final idxFile = _sessionIndexFile(workspacePath, sessionId);
    final data = _loadSessionIndex(idxFile);
    final raw = data['$turnIndex'];
    if (raw is! Map) return null;
    final rawFiles = raw['files'];
    if (rawFiles is! Map) return null;
    return <String, String>{
      for (final e in rawFiles.entries) e.key.toString(): e.value.toString(),
    };
  }

  /// 检查指定会话在 [turnIndex] 轮次是否存在可用检查点。
  bool hasCheckpoint({
    required String workspacePath,
    required String sessionId,
    required int turnIndex,
  }) =>
      _loadManifest(workspacePath, sessionId, turnIndex) != null;

  /// 预览回滚到 [turnIndex] 会恢复/删除多少个文件（不改动磁盘）。
  Future<CheckpointDiffPreview?> previewRestore({
    required String workspacePath,
    required String sessionId,
    required int turnIndex,
  }) async {
    final manifest = _loadManifest(workspacePath, sessionId, turnIndex);
    if (manifest == null) return null;

    final current = _scanWorkspaceFiles(workspacePath);
    var willRestore = 0;
    var unchanged = 0;
    for (final entry in manifest.entries) {
      final curFile = current[entry.key];
      if (curFile == null) {
        willRestore++;
      } else {
        try {
          final bytes = await curFile.readAsBytes();
          if (contentHash(bytes) != entry.value) {
            willRestore++;
          } else {
            unchanged++;
          }
        } catch (_) {
          willRestore++;
        }
      }
    }
    var willDelete = 0;
    for (final rel in current.keys) {
      if (!manifest.containsKey(rel)) {
        willDelete++;
      }
    }
    return CheckpointDiffPreview(
      willRestore: willRestore,
      willDelete: willDelete,
      unchanged: unchanged,
    );
  }

  /// 执行真实工作区回滚：恢复修改/删除的文件，并清理该轮之后新建的文件。
  Future<CheckpointDiffPreview?> restoreToTurn({
    required String workspacePath,
    required String sessionId,
    required int turnIndex,
  }) async {
    final manifest = _loadManifest(workspacePath, sessionId, turnIndex);
    if (manifest == null) return null;
    final blobs = _blobsDir(workspacePath);
    final current = _scanWorkspaceFiles(workspacePath);

    var restored = 0;
    var unchanged = 0;
    for (final entry in manifest.entries) {
      final rel = entry.key;
      final expectedHash = entry.value;
      final targetPath =
          '$workspacePath${Platform.pathSeparator}${rel.replaceAll('/', Platform.pathSeparator)}';
      final targetFile = File(targetPath);

      var same = false;
      if (targetFile.existsSync()) {
        try {
          final curBytes = await targetFile.readAsBytes();
          if (contentHash(curBytes) == expectedHash) {
            same = true;
          }
        } catch (_) {}
      }
      if (same) {
        unchanged++;
        continue;
      }

      final blobFile = File('${blobs.path}${Platform.pathSeparator}$expectedHash');
      if (!blobFile.existsSync()) continue;
      try {
        if (!targetFile.parent.existsSync()) {
          targetFile.parent.createSync(recursive: true);
        }
        await targetFile.writeAsBytes(await blobFile.readAsBytes(), flush: true);
        restored++;
      } catch (_) {}
    }

    var deleted = 0;
    for (final entry in current.entries) {
      if (!manifest.containsKey(entry.key)) {
        try {
          if (entry.value.existsSync()) {
            await entry.value.delete();
            deleted++;
          }
        } catch (_) {}
      }
    }

    return CheckpointDiffPreview(
      willRestore: restored,
      willDelete: deleted,
      unchanged: unchanged,
    );
  }

  /// 分支/回滚建新会话后，把目标轮次之前的快照索引复制到新会话，方便用户继续向前撤销。
  Future<void> copyPrefixCheckpoints({
    required String workspacePath,
    required String fromSessionId,
    required String toSessionId,
    required int beforeTurnIndex,
  }) async {
    try {
      final srcFile = _sessionIndexFile(workspacePath, fromSessionId);
      final src = _loadSessionIndex(srcFile);
      if (src.isEmpty) return;
      final dst = <String, dynamic>{};
      for (final entry in src.entries) {
        final idx = int.tryParse(entry.key);
        if (idx != null && idx < beforeTurnIndex) {
          dst[entry.key] = entry.value;
        }
      }
      if (dst.isEmpty) return;
      final dstFile = _sessionIndexFile(workspacePath, toSessionId);
      if (!dstFile.parent.existsSync()) {
        dstFile.parent.createSync(recursive: true);
      }
      await dstFile.writeAsString(jsonEncode(dst), flush: true);
    } catch (_) {}
  }
}
