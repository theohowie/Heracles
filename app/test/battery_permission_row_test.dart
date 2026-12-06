import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/screens/settings_screen.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/theme/elastic_switch.dart';

/// **设备权限页的「电池优化」行**（2026-11-26 用户裁定）。
///
/// 用户原话：「为了保证不被杀后台且不依靠手机厂商云推送通知，就需要允许耗电无限制。
/// 这也是用户刚进去就要开始的授权操作」。
///
/// 真机上这台机器的手势导航反复干扰自动化点击，所以用 widget 测试钉住：
/// 1. 权限页必须出现「电池优化」这一行；
/// 2. 开关状态跟系统真值走（denied ⇒ 关；granted ⇒ 开），不乐观预演。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpPage(
    WidgetTester tester, {
    required Map<String, Object?> perms,
  }) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('heracles/command'), (
      call,
    ) async {
      switch (call.method) {
        case 'devicePermissions':
          return perms;
        case 'devicePermission':
          return <String, Object?>{
            'writeSecureSettings': false,
            'guidance': '',
          };
        default:
          return null;
      }
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('heracles/command'), null);
    });

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: const DevicePermissionPage(),
      ),
    );
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('权限页出现「电池优化」行，说明写清"无限制"', (tester) async {
    await pumpPage(tester, perms: const {
      'notifications': 'granted',
      'battery': 'denied',
    });

    expect(find.text('电池优化'), findsOneWidget,
        reason: '用户要求把「允许耗电无限制」做成授权项，必须在权限页看得到');
    expect(find.textContaining('无限制'), findsWidgets,
        reason: '说明要写清具体动作：设为「无限制」');
  });

  testWidgets('电池优化未豁免 ⇒ 存在处于关闭状态的开关', (tester) async {
    await pumpPage(tester, perms: const {'battery': 'denied'});

    final switches =
        tester.widgetList<ElasticSwitch>(find.byType(ElasticSwitch)).toList();
    expect(switches, isNotEmpty);
    expect(switches.any((s) => s.value == false), isTrue,
        reason: '系统真值 denied 时开关必须是关的（不乐观预演）');
  });

  testWidgets('电池优化已豁免 ⇒ 存在处于开启状态的开关', (tester) async {
    await pumpPage(tester, perms: const {'battery': 'granted'});

    final switches =
        tester.widgetList<ElasticSwitch>(find.byType(ElasticSwitch)).toList();
    expect(switches.any((s) => s.value == true), isTrue,
        reason: '系统真值 granted 时开关必须显示开');
  });
}