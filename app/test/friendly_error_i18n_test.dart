import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/i18n/l10n.dart';
import 'package:heracles/services/friendly_error.dart';

void main() {
  tearDown(() {
    setAppLocale('zh');
    resetTranslationCache();
  });

  group('FriendlyError 5xx / HTML / secret redaction / i18n', () {
    test('translates 5xx gateway errors in zh and en', () {
      setAppLocale('zh');
      final zh = FriendlyError.format('HTTP 502 Bad Gateway');
      expect(zh.action, ErrorRecoveryAction.retry);
      expect(zh.message, '模型服务暂时不可用，请稍后重试');

      setAppLocale('en');
      final en = FriendlyError.format('HTTP 503 Service Unavailable');
      expect(en.action, ErrorRecoveryAction.retry);
      expect(en.message, 'Model service temporarily unavailable; please retry');
    });

    test('detects HTML error pages and points to model settings', () {
      setAppLocale('zh');
      final zh = FriendlyError.format('<!DOCTYPE html><html>502</html>');
      expect(zh.action, ErrorRecoveryAction.openModelSettings);
      expect(zh.message, contains('Base URL'));

      setAppLocale('en');
      final en = FriendlyError.format('<html><body>Error</body></html>');
      expect(en.action, ErrorRecoveryAction.openModelSettings);
      expect(en.message, 'Endpoint returned HTML instead of JSON; check Base URL or proxy');
    });

    test('translates 401 and redacts secrets in fallback messages', () {
      setAppLocale('en');
      final unauthorized = FriendlyError.format('401 Unauthorized');
      expect(unauthorized.action, ErrorRecoveryAction.openModelSettings);
      expect(unauthorized.message, 'Invalid or expired API key');

      final fallback = FriendlyError.format('boom sk-1234567890abcdef');
      expect(fallback.message, isNot(contains('sk-1234567890abcdef')));
      expect(fallback.message, contains('***'));
    });

    test('enWidgets dictionary is populated for custom_mode and sub_agent_bar', () {
      setAppLocale('en');
      expect(tr('无法读取任务详情，请重新打开会话。'),
          'Unable to load task details; please reopen the chat.');
      expect(tr('卸载「{name}」', args: {'name': 'Demo'}), 'Uninstall "Demo"');
      expect(tr('操作失败 {err}', args: {'err': 'timeout'}),
          'Action failed: timeout');
    });
  });
}
