import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/screens/chat_screen.dart';
import 'package:heracles/services/app_update_service.dart';
import 'package:heracles/services/friendly_error.dart';
import 'package:heracles/services/settings_controller.dart';

import 'support/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installSecureStorageMock();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(removeSecureStorageMock);

  test('P4：buildCandidateDownloadUrls 自动附带 Gitee/GitHub 备用源', () {
    final fromGitee = AppUpdateService.buildCandidateDownloadUrls(
      'https://gitee.com/theohowie/heracles/releases/download/v1.1.1/Heracles-v1.1.1-arm64.apk',
      'v1.1.1',
    );
    expect(fromGitee.length, 2);
    expect(fromGitee.last, contains('github.com'));

    final fromGithub = AppUpdateService.buildCandidateDownloadUrls(
      'https://github.com/theohowie/Heracles/releases/download/v1.1.1/Heracles-v1.1.1-arm64.apk',
      'v1.1.1',
    );
    expect(fromGithub.length, 2);
    expect(fromGithub.last, contains('gitee.com'));

    final timeoutMsg = AppUpdateService.describeDownloadError(
      DioException(
        requestOptions: RequestOptions(path: 'https://example.com'),
        type: DioExceptionType.connectionTimeout,
      ),
    );
    expect(timeoutMsg, contains('超时'));
  });

  test('P5：FriendlyError 正确翻译常见 API 报错并脱敏 Key', () {
    final e401 = FriendlyError.format('HTTP 401 Unauthorized: invalid_api_key');
    expect(e401.message, contains('API Key'));
    expect(e401.action, ErrorRecoveryAction.openModelSettings);

    final e402 = FriendlyError.format('402 insufficient_quota');
    expect(e402.message, contains('余额'));
    expect(e402.action, ErrorRecoveryAction.openModelSettings);

    final e429 = FriendlyError.format('HTTP 429 rate_limit_exceeded');
    expect(e429.message, contains('频繁'));
    expect(e429.action, ErrorRecoveryAction.retry);

    final leaked = FriendlyError.format('error with sk-1234567890abcdef');
    expect(leaked.message, isNot(contains('sk-1234567890abcdef')));
  });

  test('P8：普通模式与开发者模式拥有独立场景模板', () {
    expect(kOfficeWelcomeSuggestions, isNotEmpty);
    expect(kWelcomeSuggestions, isNotEmpty);
    expect(
      kOfficeWelcomeSuggestions.map((e) => e.$2),
      contains('帮我整理会议纪要'),
    );
  });

  test('P10：decisionEntryEnabled 默认关闭且可持久化切换', () async {
    final ctrl = await SettingsController.load();
    expect(ctrl.value.decisionEntryEnabled, isFalse);
    await ctrl.setDecisionEntryEnabled(true);
    expect(ctrl.value.decisionEntryEnabled, isTrue);

    final reloaded = await SettingsController.load();
    expect(reloaded.value.decisionEntryEnabled, isTrue);
  });
}
