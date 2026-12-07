import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/in_app_browser_sheet.dart';

void main() {
  test('normalizeBrowserInput 正确规范化网址、本地端口与关键词搜索', () {
    expect(normalizeBrowserInput(''), kDefaultBrowserHomeUrl);
    expect(normalizeBrowserInput('https://flutter.dev'), 'https://flutter.dev');
    expect(normalizeBrowserInput('google.com'), 'https://google.com');
    expect(normalizeBrowserInput('localhost:3000'), 'http://localhost:3000');
    expect(
      normalizeBrowserInput('Flutter WebView'),
      'https://www.google.com/search?q=Flutter+WebView',
    );
  });

  testWidgets('InAppBrowserSheet 渲染标题、地址栏、导航与全屏按钮', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        builder: (context, inner) => HueScope(
          hue: Hue.lightHue,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: InAppBrowserSheet(
            initialUrl: 'https://www.google.com',
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('内置浏览器'), findsOneWidget);
    expect(find.byKey(const Key('browser-address-input')), findsOneWidget);
    expect(find.byKey(const Key('browser-back')), findsOneWidget);
    expect(find.byKey(const Key('browser-forward')), findsOneWidget);
    expect(find.byKey(const Key('browser-reload')), findsOneWidget);
    expect(find.byKey(const Key('browser-expand')), findsOneWidget);
    expect(find.byKey(const Key('h-sheet-close')), findsOneWidget);

    // 点击全屏展开
    await tester.tap(find.byKey(const Key('browser-expand')));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close_fullscreen_rounded), findsOneWidget);
  });
}
