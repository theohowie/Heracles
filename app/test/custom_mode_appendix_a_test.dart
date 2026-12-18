import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/view_options.dart';
import 'package:heracles/services/custom_mode_store.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/declarative_feature_view.dart';
import 'package:heracles/widgets/input_bar.dart';
import 'package:heracles/widgets/workspace_drawer.dart';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kAppendixAJson = '''
{
  "schemaVersion": 1,
  "id": "feature.quote_compare",
  "version": "1.0.0",
  "title": "报价对比",
  "entryPoints": [
    { "slot": "sidebar", "label": "报价对比" },
    { "slot": "settings.myFeatures", "label": "报价对比设置" }
  ],
  "permissions": ["store.own"],
  "data": {
    "quotes": {
      "fields": {
        "vendor": "string",
        "amount": "decimal",
        "currency": "string",
        "note": "string"
      }
    }
  },
  "views": [
    {
      "id": "main",
      "components": [
        {
          "type": "form",
          "fields": [
            { "name": "vendor", "label": "商家", "input": "text", "required": true },
            { "name": "amount", "label": "价格", "input": "decimal", "required": true },
            { "name": "currency", "label": "币种", "input": "select", "options": ["CNY", "USD"] },
            { "name": "note", "label": "备注", "input": "text" }
          ],
          "submit": "saveQuote"
        },
        {
          "type": "table",
          "source": "quotes",
          "groupBy": "currency",
          "orderBy": "amount",
          "order": "asc",
          "highlight": "minPerGroup",
          "columns": ["vendor", "amount", "currency", "note"]
        }
      ]
    }
  ],
  "actions": {
    "saveQuote": [
      { "op": "validate", "required": ["vendor", "amount"], "decimalMin": { "amount": 0 } },
      { "op": "store.insert", "collection": "quotes", "fields": ["vendor", "amount", "currency", "note"] },
      { "op": "view.refresh", "target": "main" }
    ]
  }
}
''';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    CustomModeStore.instance.resetForTest();
  });

  Widget wrapTest(Widget child) => HueScope(
        hue: Hue.lightHue,
        child: MaterialApp(
          theme: buildHeraclesTheme(),
          home: Scaffold(body: child),
        ),
      );

  testWidgets('试用卡片隔离预览、拒绝负数、十进制双最低高亮并动态挂载侧边栏', (tester) async {
    final spec = DeclarativeFeatureSpec.fromJson(
      Map<String, Object?>.from(jsonDecode(_kAppendixAJson) as Map),
    );

    await tester.pumpWidget(
      wrapTest(
        SingleChildScrollView(
          child: CustomFeatureTrialCard(spec: spec),
        ),
      ),
    );

    expect(find.text('报价对比 · v1.0.0'), findsOneWidget);
    expect(find.text('保存并启用'), findsOneWidget);

    // 预览态输入负价格 → 拒绝
    await tester.enterText(find.byType(TextField).at(0), '坏商家');
    await tester.enterText(find.byType(TextField).at(1), '-5');
    await tester.tap(find.text('添加'));
    await tester.pump();
    expect(find.textContaining('不能小于 0'), findsOneWidget);

    // 预览态输入 10 / 2 / 2 → 两条并列最低高亮，且未污染真实存储
    for (final item in [('A', '10'), ('B', '2'), ('C', '2')]) {
      await tester.enterText(find.byType(TextField).at(0), item.$1);
      await tester.enterText(find.byType(TextField).at(1), item.$2);
      await tester.tap(find.text('添加'));
      await tester.pump();
    }
    expect(find.text('最低'), findsNWidgets(2));
    expect(CustomModeStore.instance.installedFeatures, isEmpty);

    // 点击「保存并启用」
    await tester.ensureVisible(find.text('保存并启用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存并启用'));
    await tester.pump();
    expect(find.text('已保存并启用'), findsOneWidget);
    expect(CustomModeStore.instance.sidebarFeatures.length, 1);

    // 验证侧边栏动态挂载「报价对比」
    await tester.pumpWidget(
      wrapTest(
        WorkspaceDrawer(
          embedded: true,
          workspaces: const [],
          onSelectSession: (_, _) {},
          onNewSession: (_) {},
          onOpenSettings: () {},
          onOpenCustomMode: () {},
          onOpenCustomFeature: (_) {},
          viewOptions: const ViewOptions(),
          onViewOptionsChanged: (_) {},
          searchQuery: '',
          onSearchChanged: (_) {},
        ),
      ),
    );
    expect(find.byKey(const Key('drawer-custom-feature-feature.quote_compare')),
        findsOneWidget);
    expect(find.text('报价对比'), findsOneWidget);
  });

  testWidgets('隐藏 builtin.voice_input 真正隐藏麦克风按钮，恢复后重现，且受保护入口不可隐藏',
      (tester) async {
    final store = CustomModeStore.instance;

    // 受保护入口不可隐藏
    final protectedRes = store.hideBuiltinEntry('system.recovery');
    expect(protectedRes.ok, isFalse);

    await tester.pumpWidget(
      wrapTest(
        Align(
          alignment: Alignment.bottomCenter,
          child: InputBar(onSend: (_) {}),
        ),
      ),
    );
    expect(find.byTooltip('语音输入'), findsOneWidget);

    // 隐藏语音输入
    final hideRes = store.hideBuiltinEntry('builtin.voice_input');
    expect(hideRes.ok, isTrue);
    await tester.pump();
    expect(find.byTooltip('语音输入'), findsNothing);

    // 恢复语音输入
    store.restoreBuiltinEntry('builtin.voice_input');
    await tester.pump();
    expect(find.byTooltip('语音输入'), findsOneWidget);
  });

  test('变更记录撤销、版本回退保留数据与安全模式生效', () {
    final store = CustomModeStore.instance;
    final specV1 = DeclarativeFeatureSpec.fromJson(
      Map<String, Object?>.from(jsonDecode(_kAppendixAJson) as Map),
    );
    final d1 = store.ensureDraftForSpec(specV1);
    expect(store.commitDraft(d1.draftId, d1.digest).ok, isTrue);

    // 写入一条真实数据
    final ins = store.runAction(
      spec: specV1,
      actionName: 'saveQuote',
      input: {'vendor': '商家A', 'amount': '12.5', 'currency': 'CNY'},
    );
    expect(ins.ok, isTrue);

    // 升级到 v1.1.0
    final specV2 = specV1.copyWith(version: '1.1.0');
    final d2 = store.ensureDraftForSpec(specV2);
    expect(store.commitDraft(d2.draftId, d2.digest).ok, isTrue);
    expect(store.featureById(specV1.id)!.spec.version, '1.1.0');

    // 回退到 v1.0.0，真实数据保留
    expect(store.rollbackFeature(specV1.id).ok, isTrue);
    expect(store.featureById(specV1.id)!.spec.version, '1.0.0');
    final table = store.queryTable(
      spec: specV1,
      tableComponent:
          (specV1.viewById('main')!['components'] as List)[1]
              as Map<String, Object?>,
    );
    expect(table['CNY']?.length, 1);

    // 安全模式开启后侧边栏不挂载自定义功能
    store.setSafeMode(true);
    expect(store.sidebarFeatures, isEmpty);
    store.setSafeMode(false);
    expect(store.sidebarFeatures.length, 1);
  });
}
