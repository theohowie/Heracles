import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../i18n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';

/// 外部浏览器打开回调（方便 widget 测试注入）。
typedef UpdateUrlOpener = Future<bool> Function(Uri url, LaunchMode mode);

/// 远端 Release 信息。
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.tagName,
    required this.title,
    required this.notes,
    required this.downloadUrl,
    required this.source,
  });

  final String version;
  final String tagName;
  final String title;
  final String notes;
  final String downloadUrl;
  final String source;
}

/// 检查更新结果。
class AppUpdateCheckResult {
  const AppUpdateCheckResult({
    required this.hasUpdate,
    required this.currentVersion,
    this.info,
    this.error,
  });

  final bool hasUpdate;
  final String currentVersion;
  final AppUpdateInfo? info;
  final String? error;
}

/// Heracles 应用内检查更新服务（默认走 Gitee Releases，失败回退 GitHub）。
class AppUpdateService {
  const AppUpdateService._();

  static const String kWebsiteUrl = 'https://theohowie.github.io/Heracles';
  static const String kGiteeLatestReleaseApi =
      'https://gitee.com/api/v5/repos/theohowie/heracles/releases/latest';
  static const String kGiteeReleasesPage =
      'https://gitee.com/theohowie/heracles/releases';
  static const String kGithubLatestReleaseApi =
      'https://api.github.com/repos/theohowie/Heracles/releases/latest';
  static const String kGithubReleasesPage =
      'https://github.com/theohowie/Heracles/releases';

  /// 清理版本号字符串（去掉前导 `v` / `V` 与 `+build` / `-beta` 后缀），提取三段数字。
  static List<int> parseSemverCore(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    final plusIdx = s.indexOf('+');
    if (plusIdx >= 0) s = s.substring(0, plusIdx);
    final dashIdx = s.indexOf('-');
    if (dashIdx >= 0) s = s.substring(0, dashIdx);

    final parts = s.split('.');
    final out = <int>[0, 0, 0];
    for (var i = 0; i < 3 && i < parts.length; i++) {
      out[i] = int.tryParse(parts[i].trim()) ?? 0;
    }
    return out;
  }

  /// 返回 `remoteTag` 是否严格高于 `currentVersion`。
  static bool isNewerVersion(String remoteTag, String currentVersion) {
    final r = parseSemverCore(remoteTag);
    final c = parseSemverCore(currentVersion);
    for (var i = 0; i < 3; i++) {
      if (r[i] != c[i]) return r[i] > c[i];
    }
    return false;
  }

  /// 解析 Gitee / GitHub Releases API 返回的 JSON。
  static AppUpdateInfo? parseReleaseJson(
    Map<String, dynamic> json, {
    required String source,
    required String fallbackPageUrl,
  }) {
    final tag = (json['tag_name'] ?? '').toString().trim();
    if (tag.isEmpty) return null;

    var cleanVersion = tag;
    if (cleanVersion.startsWith('v') || cleanVersion.startsWith('V')) {
      cleanVersion = cleanVersion.substring(1);
    }

    final name = (json['name'] ?? tag).toString().trim();
    final body = (json['body'] ?? '').toString().trim();

    String downloadUrl = '';
    final assets = json['assets'];
    if (assets is List) {
      for (final item in assets) {
        if (item is Map) {
          final url = (item['browser_download_url'] ?? '').toString().trim();
          final assetName = (item['name'] ?? '').toString().toLowerCase();
          if (url.isNotEmpty &&
              (assetName.endsWith('.apk') || url.toLowerCase().endsWith('.apk'))) {
            downloadUrl = url;
            break;
          }
        }
      }
    }
    if (downloadUrl.isEmpty) {
      final htmlUrl = (json['html_url'] ?? '').toString().trim();
      downloadUrl = htmlUrl.isNotEmpty ? htmlUrl : fallbackPageUrl;
    }

    return AppUpdateInfo(
      version: cleanVersion,
      tagName: tag,
      title: name.isEmpty ? tag : name,
      notes: body,
      downloadUrl: downloadUrl,
      source: source,
    );
  }

  /// 检查更新：默认先请求 Gitee，失败时自动回退 GitHub。
  static Future<AppUpdateCheckResult> checkForUpdate({
    String? currentVersionOverride,
    Dio? dioOverride,
  }) async {
    var currentVersion = currentVersionOverride ?? '';
    if (currentVersion.isEmpty) {
      try {
        final pkg = await PackageInfo.fromPlatform();
        currentVersion = pkg.version;
      } catch (_) {
        currentVersion = '0.0.0';
      }
    }

    final dio = dioOverride ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 8),
            receiveTimeout: const Duration(seconds: 8),
            headers: const {'Accept': 'application/json'},
          ),
        );

    final endpoints = <({String url, String source, String fallback})>[
      (
        url: kGiteeLatestReleaseApi,
        source: 'Gitee',
        fallback: kGiteeReleasesPage,
      ),
      (
        url: kGithubLatestReleaseApi,
        source: 'GitHub',
        fallback: kGithubReleasesPage,
      ),
    ];

    String? lastError;
    for (final ep in endpoints) {
      try {
        final resp = await dio.get<dynamic>(ep.url);
        if (resp.statusCode == 200 && resp.data is Map) {
          final map = Map<String, dynamic>.from(resp.data as Map);
          final info = parseReleaseJson(
            map,
            source: ep.source,
            fallbackPageUrl: ep.fallback,
          );
          if (info != null) {
            final hasNew = isNewerVersion(info.tagName, currentVersion);
            return AppUpdateCheckResult(
              hasUpdate: hasNew,
              currentVersion: currentVersion,
              info: info,
            );
          }
        }
      } catch (e) {
        lastError = e.runtimeType.toString();
      }
    }

    return AppUpdateCheckResult(
      hasUpdate: false,
      currentVersion: currentVersion,
      error: lastError ?? 'unreachable',
    );
  }
}

/// 展示发现新版本的极简弹窗（严格遵守两级字号：kTitleSize 21 / kBodySize 15）。
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateInfo info, {
  UpdateUrlOpener? urlOpener,
}) async {
  final h = Hue.of(context);
  final notesText = info.notes.isEmpty
      ? tr('包含功能更新与稳定性改进。')
      : info.notes;

  await showDialog<void>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      backgroundColor: h.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(HRadius.xl),
      ),
      title: Text(
        '${tr('发现新版本')} ${info.tagName}',
        style: TextStyle(
          fontSize: kTitleSize,
          fontWeight: FontWeight.w700,
          color: h.text,
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320, minWidth: 260),
        child: SingleChildScrollView(
          child: Text(
            notesText,
            style: TextStyle(
              fontSize: kBodySize,
              height: 1.5,
              color: h.textDim,
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogCtx).pop(),
          child: Text(
            tr('稍后'),
            style: TextStyle(fontSize: kBodySize, color: h.textFaint),
          ),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: h.text,
            foregroundColor: h.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(HRadius.md),
            ),
          ),
          onPressed: () async {
            Navigator.of(dialogCtx).pop();
            var opened = false;
            try {
              final opener =
                  urlOpener ?? (Uri u, LaunchMode m) => launchUrl(u, mode: m);
              opened = await opener(
                Uri.parse(info.downloadUrl),
                LaunchMode.externalApplication,
              );
            } catch (_) {
              opened = false;
            }
            if (!opened && context.mounted) {
              showIosToast(context, tr('无法打开浏览器'));
            }
          },
          child: Text(
            tr('前往下载'),
            style: const TextStyle(
              fontSize: kBodySize,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}
