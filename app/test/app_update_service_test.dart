import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/screens/settings_screen.dart';
import 'package:heracles/services/app_update_service.dart';
import 'package:heracles/theme/app_theme.dart';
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

    testWidgets('tapping 检查更新 displays changelog dialog and downloads APK', (
      tester,
    ) async {
      Uri? downloadedUri;

      await tester.pumpWidget(
        MaterialApp(
          home: HueScope(
            hue: Hue.forTheme(AppThemeStyle.bw, false),
            child: AboutPage(
              urlOpener: (uri, mode) async {
                downloadedUri = uri;
                return true;
              },
              updateChecker: () async => const AppUpdateCheckResult(
                hasUpdate: true,
                currentVersion: '1.0.10',
                info: AppUpdateInfo(
                  version: '1.0.11',
                  tagName: 'v1.0.11',
                  title: 'Heracles v1.0.11',
                  notes: '- 修复若干问题\n- 新增更新日志弹窗',
                  downloadUrl:
                      'https://gitee.com/theohowie/heracles/releases/download/v1.0.11/Heracles-v1.0.11-arm64.apk',
                  source: 'Gitee',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('检查更新'), 200);
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();

      expect(find.text('发现新版本 v1.0.11'), findsOneWidget);
      expect(find.textContaining('新增更新日志弹窗'), findsOneWidget);

      await tester.tap(find.text('前往下载'));
      await tester.pumpAndSettle();

      expect(
        downloadedUri,
        Uri.parse(
          'https://gitee.com/theohowie/heracles/releases/download/v1.0.11/Heracles-v1.0.11-arm64.apk',
        ),
      );
    });
  });
}
