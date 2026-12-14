import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../i18n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../widgets/h_ui/h_button.dart';
import '../widgets/tool_call_card.dart' show MarkdownLite;

/// 外部浏览器打开回调（兜底及单测注入）。
typedef UpdateUrlOpener = Future<bool> Function(Uri url, LaunchMode mode);

/// 应用内 APK 下载回调（返回本地 APK 路径；单测可注入）。
typedef UpdateApkDownloader = Future<String> Function(
  String url,
  String tagName,
  void Function(int received, int total) onProgress,
  CancelToken cancelToken,
);

/// 调起系统 APK 安装器回调（单测可注入）。
typedef UpdateApkInstaller = Future<({bool ok, bool needsPermission, String? error})>
    Function(String apkPath);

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
  static const MethodChannel _commandCh = MethodChannel('heracles/command');

  /// 应用内下载安装包到本地更新缓存目录（返回本地文件绝对路径）。
  ///
  /// P4 加固：
  /// 1. 透传重定向链里的 Set-Cookie + 浏览器 User-Agent（兼容 Gitee BDWAF）；
  /// 2. 校验 APK 文件头（ZIP 魔数 `PK`），防下到 HTML 错误/登录页；
  /// 3. 主线路失败时自动切备用线路（Gitee ↔ GitHub）。
  static Future<String> downloadApkInApp(
    String url,
    String tagName,
    void Function(int received, int total) onProgress,
    CancelToken cancelToken, {
    Dio? dioOverride,
  }) async {
    String dirPath = '';
    try {
      final raw = await _commandCh.invokeMethod<dynamic>('getUpdateCacheDir');
      if (raw is Map && raw['ok'] == true && raw['path'] is String) {
        dirPath = (raw['path'] as String).trim();
      }
    } catch (_) {}
    if (dirPath.isEmpty) {
      final tmp = Directory('${Directory.systemTemp.path}/heracles_updates');
      if (!tmp.existsSync()) tmp.createSync(recursive: true);
      dirPath = tmp.path;
    }
    final safeTag = tagName.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    final targetPath = '$dirPath/Heracles-$safeTag-arm64.apk';
    final tmpPath = '$targetPath.part';

    final candidates = buildCandidateDownloadUrls(url, tagName);
    final dio = dioOverride ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 20),
            receiveTimeout: const Duration(minutes: 5),
            followRedirects: true,
            maxRedirects: 8,
            headers: const <String, Object?>{
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
              'Accept': '*/*',
            },
          ),
        );

    Object? lastError;
    for (final candidateUrl in candidates) {
      if (cancelToken.isCancelled) {
        throw DioException(
          requestOptions: RequestOptions(path: candidateUrl),
          type: DioExceptionType.cancel,
        );
      }
      try {
        final resolved = dioOverride != null
            ? (url: candidateUrl, cookieHeader: '')
            : await _resolveRedirectWithCookies(
                dio,
                candidateUrl,
                cancelToken,
              );
        await dio.download(
          resolved.url,
          tmpPath,
          cancelToken: cancelToken,
          onReceiveProgress: onProgress,
          deleteOnError: true,
          options: resolved.cookieHeader.isEmpty
              ? null
              : Options(headers: <String, Object?>{
                  'Cookie': resolved.cookieHeader,
                }),
        );
        final partFile = File(tmpPath);
        if (!partFile.existsSync() || !_isValidApkFile(partFile)) {
          if (partFile.existsSync()) partFile.deleteSync();
          throw const FileSystemException('安装包校验失败（可能返回了网页而非 APK）');
        }
        final targetFile = File(targetPath);
        if (targetFile.existsSync()) targetFile.deleteSync();
        partFile.renameSync(targetPath);
        return targetPath;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
        lastError = e;
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? const FileSystemException('安装包下载失败');
  }

  /// 生成「主线路 + 自动备用线路」候选列表（Gitee ↔ GitHub 互为兜底）。
  static List<String> buildCandidateDownloadUrls(String primaryUrl, String tag) {
    final list = <String>[primaryUrl];
    final cleanTag = tag.trim();
    if (cleanTag.isEmpty) return list;
    final apkFile = 'Heracles-$cleanTag-arm64.apk';
    final giteeMirror =
        'https://gitee.com/theohowie/heracles/releases/download/$cleanTag/$apkFile';
    final githubMirror =
        'https://github.com/theohowie/Heracles/releases/download/$cleanTag/$apkFile';
    if (primaryUrl.contains('gitee.com') && !list.contains(githubMirror)) {
      list.add(githubMirror);
    } else if (primaryUrl.contains('github.com') &&
        !list.contains(giteeMirror)) {
      list.add(giteeMirror);
    }
    return list;
  }

  /// 逐跳跟踪 301/302/303/307/308 重定向并透传 Cookie（避免 Gitee BDWAF 拦截无 Cookie 二次跳转）。
  static Future<({String url, String cookieHeader})>
      _resolveRedirectWithCookies(
    Dio dio,
    String startUrl,
    CancelToken cancelToken,
  ) async {
    var currentUrl = startUrl;
    final cookies = <String, String>{};
    for (var hop = 0; hop < 6; hop++) {
      final cookieStr = cookies.entries
          .map((e) => '${e.key}=${e.value}')
          .join('; ');
      final resp = await dio.head<void>(
        currentUrl,
        cancelToken: cancelToken,
        options: Options(
          followRedirects: false,
          validateStatus: (code) => code != null && code < 500,
          headers: cookieStr.isEmpty
              ? null
              : <String, Object?>{'Cookie': cookieStr},
        ),
      );
      final setCookies = resp.headers.map['set-cookie'] ?? const <String>[];
      for (final raw in setCookies) {
        final pair = raw.split(';').first.trim();
        final eq = pair.indexOf('=');
        if (eq > 0) {
          cookies[pair.substring(0, eq).trim()] = pair.substring(eq + 1).trim();
        }
      }
      final code = resp.statusCode ?? 0;
      if (code >= 300 && code < 400) {
        final loc = resp.headers.value('location')?.trim() ?? '';
        if (loc.isEmpty) break;
        currentUrl = Uri.parse(currentUrl).resolve(loc).toString();
        continue;
      }
      break;
    }
    final finalCookie = cookies.entries
        .map((e) => '${e.key}=${e.value}')
        .join('; ');
    return (url: currentUrl, cookieHeader: finalCookie);
  }

  /// 校验已下载文件是否具备 APK（ZIP）文件头 `PK`（0x50 0x4B），防止把 HTML 错当 APK。
  static bool _isValidApkFile(File file) {
    final len = file.lengthSync();
    if (len < 1024) return false;
    final raf = file.openSync(mode: FileMode.read);
    try {
      final header = raf.readSync(2);
      return header.length == 2 && header[0] == 0x50 && header[1] == 0x4B;
    } finally {
      raf.closeSync();
    }
  }

  /// 将下载异常转为可读的中文原因，避免吞错。
  static String describeDownloadError(Object error) {
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return tr('下载超时（网络较慢或节点拥堵）');
        case DioExceptionType.connectionError:
          return tr('网络连接中断，请检查网络');
        case DioExceptionType.badResponse:
          final code = error.response?.statusCode;
          return code != null ? '${tr('服务器返回异常')} ($code)' : tr('服务器响应异常');
        case DioExceptionType.cancel:
          return tr('已取消下载');
        default:
          return tr('下载失败，请检查网络或改用浏览器下载');
      }
    }
    if (error is FileSystemException) {
      return error.message;
    }
    return tr('下载失败，请改用浏览器下载');
  }

  /// 调用 Android 原生 FileProvider 调起系统 APK 安装器。
  static Future<({bool ok, bool needsPermission, String? error})> installApk(
    String apkPath,
  ) async {
    try {
      final raw = await _commandCh.invokeMethod<dynamic>(
        'installApk',
        <String, Object?>{'path': apkPath},
      );
      if (raw is Map) {
        return (
          ok: raw['ok'] == true,
          needsPermission: raw['needsPermission'] == true,
          error: raw['error']?.toString(),
        );
      }
      return (ok: false, needsPermission: false, error: '安装通道无响应');
    } catch (e) {
      return (ok: false, needsPermission: false, error: '$e');
    }
  }
}

/// 展示发现新版本的极简弹窗：
/// · 使用 [MarkdownLite] 渲染更新日志；
/// · 使用回弹按钮 [HButton]（「稍后」/「现在更新」）；
/// · 点击「现在更新」直接在应用内下载 APK 并调起系统安装器。
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateInfo info, {
  UpdateUrlOpener? urlOpener,
  UpdateApkDownloader? apkDownloader,
  UpdateApkInstaller? apkInstaller,
}) async {
  final h = Hue.of(context);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogCtx) => HueScope(
      hue: h,
      child: _AppUpdateDialog(
        info: info,
        parentContext: context,
        urlOpener: urlOpener,
        apkDownloader: apkDownloader,
        apkInstaller: apkInstaller,
      ),
    ),
  );
}

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({
    required this.info,
    required this.parentContext,
    this.urlOpener,
    this.apkDownloader,
    this.apkInstaller,
  });

  final AppUpdateInfo info;
  final BuildContext parentContext;
  final UpdateUrlOpener? urlOpener;
  final UpdateApkDownloader? apkDownloader;
  final UpdateApkInstaller? apkInstaller;

  /// 创建更新弹窗状态对象。
  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  bool _downloading = false;
  double? _progress;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _downloadedPath;
  String? _statusError;
  CancelToken? _cancelToken;

  /// 关闭弹窗时取消进行中的下载请求并释放状态。
  @override
  void dispose() {
    _cancelToken?.cancel('dialog_closed');
    super.dispose();
  }

  /// 判断下载链接是否为 APK 直链或已注入应用内下载器。
  bool get _isDirectApkUrl =>
      widget.info.downloadUrl.toLowerCase().contains('.apk') ||
      widget.apkDownloader != null;

  /// 启动应用内 APK 下载，或回退到系统浏览器与安装流程。
  Future<void> _startUpdate() async {
    if (_downloading) return;

    // 已下载完成（例如刚授完「安装未知应用」权限）：直接再次调起安装器
    if (_downloadedPath != null) {
      await _triggerInstall(_downloadedPath!);
      return;
    }

    if (!_isDirectApkUrl) {
      await _openFallbackBrowser();
      return;
    }

    final cancelToken = CancelToken();
    setState(() {
      _downloading = true;
      _progress = 0;
      _receivedBytes = 0;
      _totalBytes = 0;
      _statusError = null;
      _cancelToken = cancelToken;
    });

    try {
      final downloader = widget.apkDownloader ?? AppUpdateService.downloadApkInApp;
      final path = await downloader(
        widget.info.downloadUrl,
        widget.info.tagName,
        (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            _totalBytes = total;
            _progress = total > 0 ? (received / total).clamp(0.0, 1.0) : null;
          });
        },
        cancelToken,
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _progress = 1.0;
        _downloadedPath = path;
      });
      await _triggerInstall(path);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _statusError = AppUpdateService.describeDownloadError(e);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _statusError = AppUpdateService.describeDownloadError(e);
      });
    }
  }

  /// 调起系统安装器安装已下载的 APK，并在界面更新错误状态。
  Future<void> _triggerInstall(String apkPath) async {
    final installer = widget.apkInstaller ?? AppUpdateService.installApk;
    final res = await installer(apkPath);
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _statusError = res.error ?? tr('调起安装器失败');
    });
  }

  /// 关闭弹窗并改用外部浏览器打开 Release 下载页面。
  Future<void> _openFallbackBrowser() async {
    Navigator.of(context).pop();
    var opened = false;
    try {
      final opener =
          widget.urlOpener ?? (Uri u, LaunchMode m) => launchUrl(u, mode: m);
      opened = await opener(
        Uri.parse(widget.info.downloadUrl),
        LaunchMode.externalApplication,
      );
    } catch (_) {
      opened = false;
    }
    if (!opened && widget.parentContext.mounted) {
      showIosToast(widget.parentContext, tr('无法打开浏览器'));
    }
  }

  /// 格式化当前下载进度与已接收字节数为展示文案。
  String _formatProgressText() {
    if (_totalBytes > 0) {
      final pct = ((_receivedBytes / _totalBytes) * 100).clamp(0, 100).round();
      final recMb = (_receivedBytes / (1024 * 1024)).toStringAsFixed(1);
      final totMb = (_totalBytes / (1024 * 1024)).toStringAsFixed(1);
      return '${tr('正在下载')} $pct%（$recMb / $totMb MB）';
    }
    final recMb = (_receivedBytes / (1024 * 1024)).toStringAsFixed(1);
    return '${tr('正在下载')} $recMb MB…';
  }

  /// 构建更新提示、下载进度与操作按钮弹窗。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final notesText = widget.info.notes.isEmpty
        ? tr('包含功能更新与稳定性改进。')
        : widget.info.notes;
    final primaryLabel = _downloading
        ? tr('下载中')
        : (_downloadedPath != null ? tr('立即安装') : tr('现在更新'));

    return AlertDialog(
      backgroundColor: h.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(HRadius.xl),
      ),
      title: Text(
        '${tr('发现新版本')} ${widget.info.tagName}',
        style: TextStyle(
          fontSize: kTitleSize,
          fontWeight: FontWeight.w700,
          color: h.text,
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 360, minWidth: 270),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: MarkdownLite(
                  text: notesText,
                  fontSize: kBodySize,
                  color: h.textDim,
                ),
              ),
            ),
            if (_downloading) ...[
              const SizedBox(height: HSpace.md),
              ClipRRect(
                borderRadius: BorderRadius.circular(HRadius.pill),
                child: LinearProgressIndicator(
                  value: _progress,
                  minHeight: 6,
                  backgroundColor: h.surfaceAlt,
                  valueColor: AlwaysStoppedAnimation<Color>(h.text),
                ),
              ),
              const SizedBox(height: HSpace.sm),
              Text(
                _formatProgressText(),
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
            ],
            if (_statusError != null) ...[
              const SizedBox(height: HSpace.sm),
              Text(
                _statusError!,
                style: TextStyle(fontSize: kBodySize, color: h.accent),
              ),
              const SizedBox(height: HSpace.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: HButton(
                  key: const Key('update-dialog-browser-fallback'),
                  label: tr('用浏览器下载'),
                  variant: HButtonVariant.secondary,
                  compact: true,
                  onPressed: _openFallbackBrowser,
                ),
              ),
            ],
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
        HSpace.lg,
        0,
        HSpace.lg,
        HSpace.lg,
      ),
      actions: [
        HButtonRow(
          children: [
            HButton(
              key: const Key('update-dialog-later'),
              label: _downloading ? tr('取消') : tr('稍后'),
              variant: HButtonVariant.secondary,
              compact: true,
              onPressed: () {
                _cancelToken?.cancel('user_cancelled');
                Navigator.of(context).pop();
              },
            ),
            HButton(
              key: const Key('update-dialog-now'),
              label: primaryLabel,
              variant: HButtonVariant.primary,
              compact: true,
              busy: _downloading,
              onPressed: _downloading ? null : () => _startUpdate(),
            ),
          ],
        ),
      ],
    );
  }
}
