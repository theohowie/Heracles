import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/models/settings.dart';
import 'package:heracles/screens/chat_screen.dart';
import 'package:heracles/services/settings_controller.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/theme/theme_reveal.dart';
import 'package:heracles/widgets/bw_model_sheet.dart';

import 'support/secure_storage_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(installSecureStorageMock);
  tearDown(removeSecureStorageMock);

  const commandChannel = MethodChannel('heracles/command');
  const deviceChannel = MethodChannel('heracles/device');

  testWidgets('picking a model from provider catalog does not crash on teardown',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsController.load();
    final provider = ModelProviderConfig(
      id: 'p1',
      name: 'Relay',
      baseUrl: 'https://example.com/v1',
      apiKey: 'sk-test-key',
      model: 'model-a',
      modelCatalog: const ['model-a', 'model-b', 'model-c'],
    );
    settings.value = settings.value.copyWith(
      providers: [provider],
      activeProviderId: 'p1',
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(commandChannel, (call) async {
      if (call.method == 'listWorkspaces') return <dynamic>[];
      return null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(deviceChannel, (call) async => null);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(commandChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(deviceChannel, null);
    });

    await tester.pumpWidget(
      ValueListenableBuilder<AppSettings>(
        valueListenable: settings,
        builder: (context, s, _) => MaterialApp(
          theme: buildHeraclesTheme(),
          builder: (context, child) => ThemeRevealHost(
            child: HueScope(
              hue: Hue.lightHue,
              child: MediaQuery(
                data: MediaQuery.of(context),
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
          home: ChatScreen(settings: settings),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Open model sheet by tapping model-a capsule
    await tester.tap(find.text('model-a').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Tap provider card to open catalog
    await tester.tap(find.text('Relay · 模型目录 · 3 个'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Pick model-b
    await tester.tap(find.text('model-b'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(settings.value.providers.first.model, 'model-b');
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('showProviderModelPickerSheet picking from catalog does not crash',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final provider = ModelProviderConfig(
      id: 'p1',
      name: 'Relay',
      baseUrl: 'https://example.com/v1',
      apiKey: 'sk-test-key',
      model: 'model-a',
      modelCatalog: const ['model-a', 'model-b'],
    );
    ProviderModelPick? picked;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildHeraclesTheme(),
        builder: (context, child) => HueScope(
          hue: Hue.lightHue,
          child: child ?? const SizedBox.shrink(),
        ),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  picked = await showProviderModelPickerSheet(
                    ctx,
                    providers: [provider],
                    selectedProviderId: 'p1',
                    selectedModelId: 'model-a',
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Relay · 模型目录 · 2 个'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('model-b'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(picked?.providerId, 'p1');
    expect(picked?.modelId, 'model-b');
    expect(tester.takeException(), isNull);
  });
}
