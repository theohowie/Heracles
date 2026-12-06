import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/screens/splash_screen.dart';
import 'package:heracles/screens/tutorial_screen.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// **启动页 + 首次教程页**（2026-11-26 用户要求）。
///
/// 钉住四件事：
/// 1. 启动页有品牌文案，且**不阻塞**（停留时长到就回调）；
/// 2. 首次启动回调 `firstRun == true`（由 `heracles.onboarding_done` 决定）；
/// 3. 教程页三页能翻到底，最后一页按钮是「开始使用」；
/// 4. 教程看完写标记，下次 `TutorialSeenStore.isDone()` 为 true（不再重复弹）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget wrap(Widget child) => MaterialApp(
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      );

  group('启动页', () {
    testWidgets('显示品牌与"手机上的开发智能体"', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await tester.pumpWidget(wrap(SplashScreen(
        onDone: ({required bool firstRun}) {},
        skipPermissionPrompt: true,
      )));
      await tester.pump(const Duration(milliseconds: 50));

expect(find.byKey(const Key('splash-title')), findsOneWidget);
      expect(find.text('Heracles'), findsOneWidget);
      // ★ 2026-11-27 用户指正：启动页必须是**App 真图标**，不是手写的「H」。
      expect(find.byKey(const Key('splash-logo')), findsOneWidget,
          reason: '启动页要显示品牌图标资源');
      expect(find.text('H'), findsNothing,
          reason: '不许再用文字「H」冒充图标');
      final logo = tester.widget<Image>(find.byKey(const Key('splash-logo')));
      expect((logo.image as AssetImage).assetName,
          'assets/branding/app_icon_source.png');
      expect(find.textContaining('开发智能体'), findsOneWidget);

      // 把最小停留定时器跑完（否则测试结束会报 pending timer）。
      await tester.pump(kSplashMinDuration + const Duration(milliseconds: 600));
      await tester.pump();
    });

    testWidgets('首次启动 ⇒ 显示「开始体验 Heracles」按钮，且**不自动跳走**', (tester) async {
      // 2026-11-26 用户追加要求：「获取完了不是跳过启动页，而是点击启动页的开始体验 Heracles」。
      SharedPreferences.setMockInitialValues(<String, Object>{});
      bool? got;
      await tester.pumpWidget(wrap(SplashScreen(
        onDone: ({required bool firstRun}) => got = firstRun,
        skipPermissionPrompt: true,
      )));
      await tester.pump(kSplashMinDuration + const Duration(milliseconds: 600));
      await tester.pump();

      expect(find.text('开始体验 Heracles'), findsOneWidget,
          reason: '首次启动必须由用户点这个按钮才进 App');
      expect(got, isNull, reason: '没点按钮就不许自己跳走');

      await tester.tap(find.byKey(const Key('splash-start')));
      await tester.pump();
      expect(got, isTrue, reason: '点了按钮 ⇒ 首次启动进教程');
    });

    testWidgets('已看过教程 ⇒ onDone(firstRun: false)（不再重复弹）', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        TutorialSeenStore.key: true,
      });
      bool? got;
      await tester.pumpWidget(wrap(SplashScreen(
        onDone: ({required bool firstRun}) => got = firstRun,
        skipPermissionPrompt: true,
      )));
      await tester.pump(kSplashMinDuration + const Duration(milliseconds: 600));
      await tester.pump();

      expect(got, isFalse, reason: '已看过 ⇒ 直接进主界面，不能每次启动都弹教程');
      expect(find.text('开始体验 Heracles'), findsNothing,
          reason: '非首次不该再要求点一次按钮（每次启动都点很烦）');
    });

    testWidgets('首次启动**真的申请通知权限**（不是只写注释）', (tester) async {
      // 用户原话：「在第一次打开启动页的时候需要获取通知权限弹窗」。
      // 真机上这台设备早已授予通知，系统不会再弹框 —— 所以必须用通道断言钉住
      // "代码确实发起了 notifications 申请"。
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('heracles/command'), (
        call,
      ) async {
        calls.add(call);
        return <String, Object?>{
          'ok': true,
          'action': 'requested',
          'granted': false,
        };
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
                const MethodChannel('heracles/command'), null);
      });

      await tester.pumpWidget(wrap(SplashScreen(
        onDone: ({required bool firstRun}) {},
      )));
      await tester.pump(kSplashMinDuration + const Duration(milliseconds: 600));
      await tester.pump();

      final req = calls.where((c) => c.method == 'requestPermission').toList();
      expect(req, isNotEmpty, reason: '首次启动必须拉起通知授权');
      expect((req.first.arguments as Map)['kind'], 'notifications');
    });

    testWidgets('非首次启动**不**再申请（不重复打扰）', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        TutorialSeenStore.key: true,
      });
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('heracles/command'), (
        call,
      ) async {
        calls.add(call);
        return <String, Object?>{'ok': true};
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
                const MethodChannel('heracles/command'), null);
      });

      await tester.pumpWidget(wrap(SplashScreen(
        onDone: ({required bool firstRun}) {},
      )));
      await tester.pump(kSplashMinDuration + const Duration(milliseconds: 600));
      await tester.pump();

      expect(
        calls.where((c) => c.method == 'requestPermission'),
        isEmpty,
        reason: '只有首次才申请；每次启动都弹权限框会让用户反感',
      );
    });
  });

  group('教程页', () {
    testWidgets('三页、可翻到底，最后按钮是「开始使用」', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      var done = false;
      await tester.pumpWidget(wrap(TutorialScreen(onDone: () => done = true)));
      await tester.pump();

      expect(kTutorialPages.length, 3);
      expect(find.textContaining('把任务交给它'), findsOneWidget);

      // 翻到最后一页
      await tester.tap(find.byKey(const Key('tutorial-next')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tutorial-next')));
      await tester.pumpAndSettle();

      expect(find.text('开始使用'), findsOneWidget,
          reason: '最后一页主按钮文案必须变成「开始使用」');

      await tester.tap(find.byKey(const Key('tutorial-next')));
      await tester.pumpAndSettle();
      expect(done, isTrue);
    });

    testWidgets('看完写标记 ⇒ 下次 isDone 为 true', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await tester.pumpWidget(wrap(TutorialScreen(onDone: () {})));
      await tester.pump();

      await tester.tap(find.byKey(const Key('tutorial-skip')));
      await tester.pumpAndSettle();

      expect(await TutorialSeenStore.isDone(), isTrue);
    });
  });
}