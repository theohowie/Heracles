import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/screens/settings_screen.dart';
import 'package:heracles/services/app_update_service.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/h_ui/h_button.dart';
import 'package:heracles/widgets/tool_call_card.dart' show MarkdownLite;
import 'package:url_launcher/url_launcher.dart';

void main() {
  group('AppUpdateService', () {
    test('isNewerVersion compares semver numerically', () {
      expect(AppUpdateService.isNewerVersion('v1.0.10', '1.0.9'), isTrue);
      expect(AppUpdateService.isNewerVersion('1.0.11', '1.0.10+50'), isTrue);
      expect(AppUpdateService.isNewerVersion('v2.0.0', '1.9.9'), isTrue);
      expect(AppUpdateService.isNewerVersion('v1.0.10', '1.0.10'), isFalse);
      expect(AppUpdateService.isNewerVersion('v1.0.9', '1.0.10'), isFalse);
    });

    test('parseReleaseJson prefers APK asset URL from Gitee payload', () {
      final info = AppUpdateService.parseReleaseJson(
        {
          'tag_name': 'v1.0.11',
          'name': 'Heracles v1.0.11',
          'body': '新增自动更新弹窗与官网直链',
          'assets': [
            {
              'name': 'Heracles-v1.0.11-arm64.apk',
              'browser_download_url':
                  'https://gitee.com/theohowie/heracles/releases/download/v1.0.11/Heracles-v1.0.11-arm64.apk',
            },
          ],
        },
        source: 'Gitee',
        fallbackPageUrl: AppUpdateService.kGiteeReleasesPage,
      );

      expect(info, isNotNull);
      expect(info!.version, '1.0.11');
      expect(info.tagName, 'v1.0.11');
      expect(info.notes, contains('自动更新弹窗'));
      expect(info.downloadUrl, endsWith('Heracles-v1.0.11-arm64.apk'));
      expect(info.source, 'Gitee');
    });
  });

  group('AboutPage website link & update check', () {
    testWidgets('tapping 项目官网 opens official website URL', (tester) async {
      Uri? openedUri;
      LaunchMode? openedMode;

      await tester.pumpWidget(
        MaterialApp(
          home: HueScope(
            hue: Hue.forTheme(AppThemeStyle.bw, false),
            child: AboutPage(
              urlOpener: (uri, mode) async {
                openedUri = uri;
                openedMode = mode;
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('项目官网'), 200);
      await tester.tap(find.text('项目官网'));
      await tester.pumpAndSettle();

      expect(openedUri, Uri.parse(AppUpdateService.kWebsiteUrl));
      expect(openedMode, LaunchMode.externalApplication);
    });

    testWidgets('showAppUpdateDialog renders Markdown, bouncy 现在更新 button, and installs APK in-app', (
      tester,
    ) async {
      String? downloadedUrl;
      String? installedPath;

      await tester.pumpWidget(
        MaterialApp(
          home: HueScope(
            hue: Hue.forTheme(AppThemeStyle.bw, false),
            child: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showAppUpdateDialog(
                      ctx,
                      const AppUpdateInfo(
                        version: '1.0.12',
                        tagName: 'v1.0.12',
                        title: 'Heracles v1.0.12',
                        notes: '## 更新亮点\n- **PPTX 视觉预览**\n- 微信主动关怀',
                        downloadUrl:
                            'https://gitee.com/theohowie/heracles/releases/download/v1.0.12/Heracles-v1.0.12-arm64.apk',
                        source: 'Gitee',
                      ),
                      apkDownloader: (url, tag, onProgress, cancelToken) async {
                        downloadedUrl = url;
                        onProgress(50, 100);
                        onProgress(100, 100);
                        return '/cache/updates/Heracles-$tag-arm64.apk';
                      },
                      apkInstaller: (path) async {
                        installedPath = path;
                        return (ok: true, needsPermission: false, error: null);
                      },
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('发现新版本 v1.0.12'), findsOneWidget);
      expect(find.byType(MarkdownLite), findsOneWidget);
      expect(find.byType(HButton), findsNWidgets(2));
      expect(find.text('现在更新'), findsOneWidget);

      await tester.tap(find.text('现在更新'));
      await tester.pumpAndSettle();

      expect(
        downloadedUrl,
        'https://gitee.com/theohowie/heracles/releases/download/v1.0.12/Heracles-v1.0.12-arm64.apk',
      );
      expect(installedPath, '/cache/updates/Heracles-v1.0.12-arm64.apk');
    });
  });
}
