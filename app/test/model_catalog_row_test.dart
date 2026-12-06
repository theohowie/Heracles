import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/theme/cupertino_kit.dart';
import 'package:heracles/widgets/model_catalog_row.dart';

/// **模型目录行**（2026-11-27 用户报的两件事）：
/// 1. 「模型设置里的模型的上下文设置是**每一个模型**都可以单独设置上下文和输出长度」
///    —— 旧实现三个模型共用一个 controller；这里钉住"每个模型一份"。
/// 2. 「> 的展开箭头图标没有对齐。√ 的图标也没和上下的垃圾桶图标对齐」
///    —— 三个图标必须有相同的槽位与视觉中心。
void main() {
  Widget wrap(Widget child) => MaterialApp(
        theme: buildHeraclesTheme(dark: false),
        home: Scaffold(
          backgroundColor: Hue.lightHue.bg,
          body: Builder(
            builder: (context) => HueScope(
              hue: Hue.lightHue,
              child: child,
            ),
          ),
        ),
      );

  testWidgets('三个图标对齐：chevron / check / trash 视觉中心同一竖线', (tester) async {
    await tester.pumpWidget(wrap(Column(
      children: [
        ModelCatalogRow(
          id: 'a-selected',
          selected: true,
          expanded: false,
          contextLength: TextEditingController(text: '128K'),
          maxOutput: TextEditingController(text: '32K'),
          onSelect: () {},
          onToggleExpand: () {},
          onRemove: () {},
        ),
        ModelCatalogRow(
          id: 'b-unselected',
          selected: false,
          expanded: false,
          contextLength: TextEditingController(text: '1M'),
          maxOutput: TextEditingController(text: '64K'),
          onSelect: () {},
          onToggleExpand: () {},
          onRemove: () {},
        ),
      ],
    )));
    await tester.pumpAndSettle();

    // 每行两个槽位：左 chevron、右（check 或 trash）
    const chevron = CupertinoIcons.chevron_right;
    final chevrons = find.byIcon(chevron);
    expect(chevrons, findsNWidgets(2));
    expect(find.byIcon(AppIcons.check), findsOneWidget);
    expect(find.byIcon(AppIcons.trash), findsOneWidget);

    final c0 = tester.getCenter(chevrons.at(0));
    final c1 = tester.getCenter(chevrons.at(1));
    final chk = tester.getCenter(find.byIcon(AppIcons.check));
    final tr = tester.getCenter(find.byIcon(AppIcons.trash));

    // ① 同一行内：chevron 与右侧图标的纵向中心必须一致（±0.5px）
    expect((c0.dy - chk.dy).abs(), lessThan(0.5),
        reason: '第 1 行 chevron 与 √ 必须纵向对齐');
    expect((c1.dy - tr.dy).abs(), lessThan(0.5),
        reason: '第 2 行 chevron 与垃圾桶必须纵向对齐');

    // ② 跨行：两个 chevron 的横向位置必须完全一致（槽位定宽）
    expect((c0.dx - c1.dx).abs(), lessThan(0.5),
        reason: '不同行的展开箭头必须落在同一竖线上');

    // ③ √ 与垃圾桶（上下两行的同一槽位）也必须同一条竖线
    expect((chk.dx - tr.dx).abs(), lessThan(0.5),
        reason: '√ 与垃圾桶必须落在同一竖线上（用户点名的错位）');
  });

  testWidgets('每个模型一份 controller：改一个不影响另一个', (tester) async {
    final ctxA = TextEditingController(text: '128K');
    final ctxB = TextEditingController(text: '1M');
    await tester.pumpWidget(wrap(Column(
      children: [
        ModelCatalogRow(
          id: 'model-a',
          selected: true,
          expanded: true,
          contextLength: ctxA,
          maxOutput: TextEditingController(text: '32K'),
          onSelect: () {},
          onToggleExpand: () {},
          onRemove: () {},
        ),
        ModelCatalogRow(
          id: 'model-b',
          selected: false,
          expanded: true,
          contextLength: ctxB,
          maxOutput: TextEditingController(text: '64K'),
          onSelect: () {},
          onToggleExpand: () {},
          onRemove: () {},
        ),
      ],
    )));
    await tester.pumpAndSettle();

    // 两行展开后各有 2 个输入框 ⇒ 共 4 个
    expect(find.byType(TextField), findsNWidgets(4));

    // 改第一个模型的窗口 ⇒ 第二个模型的值不变
    await tester.enterText(find.byType(TextField).at(0), '200K');
    await tester.pumpAndSettle();
    expect(ctxA.text, '200K');
    expect(ctxB.text, '1M', reason: '每个模型必须各存一份，不能共享');
  });

  testWidgets('点展开箭头**真的触发 onToggleExpand**（不许被 ListTile 吞掉）',
      (tester) async {
    // 2026-11-27 真机复验抓到：把 chevron 换成裸 GestureDetector 后，
    // 点击被 CupertinoListTile 的 onTap 吞掉 —— 点箭头变成"选用模型"，
    // 面板打不开。这条防回归。
    var toggled = 0;
    var selected = 0;
    await tester.pumpWidget(wrap(Column(
      children: [
        ModelCatalogRow(
          id: 'row-1',
          selected: false,
          expanded: false,
          contextLength: TextEditingController(text: ''),
          maxOutput: TextEditingController(text: ''),
          onSelect: () => selected++,
          onToggleExpand: () => toggled++,
          onRemove: () {},
        ),
      ],
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(CupertinoIcons.chevron_right));
    await tester.pumpAndSettle();
    expect(toggled, 1, reason: '点箭头必须触发展开/收起');
    expect(selected, 0, reason: '点箭头**不该**变成"选用模型"');
  });
  group('模型层：逐模型限额（数据面）', () {
    test('effectiveContextWindowOf / effectiveMaxOutputTokensOf 逐模型优先', () {
      const p = ModelProviderConfig(
        id: 'p1',
        name: 'P',
        baseUrl: 'https://x',
        model: 'm-current',
        contextLength: 131072, // provider 级兜底
        maxOutputTokens: 16384,
        modelCapabilities: {
          'm-a': ModelCapability(contextWindow: 1000000, maxOutputTokens: 65536),
          'm-b': ModelCapability(contextWindow: 262144),
        },
      );

      // 逐模型值优先
      expect(p.effectiveContextWindowOf('m-a'), 1000000);
      expect(p.effectiveMaxOutputTokensOf('m-a'), 65536);
      expect(p.effectiveContextWindowOf('m-b'), 262144);
      // 该模型没设输出 ⇒ 回落 provider 级
      expect(p.effectiveMaxOutputTokensOf('m-b'), 16384);
      // 目录外/未设过的模型 ⇒ 回落 provider 级
      expect(p.effectiveContextWindowOf('unknown'), 131072);
      expect(p.effectiveMaxOutputTokensOf('unknown'), 16384);
    });

    test('近似真实场景：3 个模型各自不同的窗口，互不串台', () {
      const p = ModelProviderConfig(
        id: 'p1',
        name: 'P',
        baseUrl: 'https://x',
        model: 'deepseek-v4.1-flash-1017',
        modelCapabilities: {
          'deepseek-v4.1-flash': ModelCapability(contextWindow: 1000000),
          'deepseek-v4.1-flash-1017': ModelCapability(contextWindow: 131072),
          'glm-5.3-flash': ModelCapability(contextWindow: 200000),
        },
      );
      expect(p.effectiveContextWindowOf('deepseek-v4.1-flash'), 1000000);
      expect(p.effectiveContextWindowOf('deepseek-v4.1-flash-1017'), 131072);
      expect(p.effectiveContextWindowOf('glm-5.3-flash'), 200000);
      // 当前模型（provider.model）走老口径时也用自己那份
      expect(p.effectiveContextWindow, 131072);
    });
  });

  // ★★ 2026-11-27 用户实测 bug：「我设置了 deepseek-v4.1-flash-1017 的模型配置，
  //    然后查看 deepseek-v4.1-flash 和 glm-5.3-flash，都变成和 1017 一样的配置了，
  //    说明还是不独立！！」
  //    根因：没单独设过的模型会**回落到 provider 级**，而 provider 级又被当前
  //    模型覆盖 ⇒ 三个看起来一样。以下三条钉死"互不影响"。
  group('逐模型独立（用户实测场景）', () {
    const catalog = [
      'deepseek-v4.1-flash',
      'deepseek-v4.1-flash-1017',
      'glm-5.3-flash',
    ];

    test('只改 1017 ⇒ 另外两个保持各自原值', () {
      // 初始：三个模型各有自己的值
      final p0 = const ModelProviderConfig(
        id: 'p1',
        name: 'P',
        baseUrl: 'https://x',
        model: 'deepseek-v4.1-flash-1017',
        modelCatalog: catalog,
        modelCapabilities: {
          'deepseek-v4.1-flash': ModelCapability(
              contextWindow: 1000000, maxOutputTokens: 65536),
          'deepseek-v4.1-flash-1017': ModelCapability(
              contextWindow: 131072, maxOutputTokens: 16384),
          'glm-5.3-flash':
              ModelCapability(contextWindow: 200000, maxOutputTokens: 32768),
        },
      );

      // 用户只改 1017（窗口 → 262144，输出 → 8192）
      final p1 = p0.withModelLimits({
        'deepseek-v4.1-flash': (context: 1000000, maxOutput: 65536),
        'deepseek-v4.1-flash-1017': (context: 262144, maxOutput: 8192),
        'glm-5.3-flash': (context: 200000, maxOutput: 32768),
      });

      expect(p1.effectiveContextWindowOf('deepseek-v4.1-flash-1017'), 262144);
      expect(p1.effectiveMaxOutputTokensOf('deepseek-v4.1-flash-1017'), 8192);
      // ★ 另外两个必须**还是原值**（用户报的就是这里变成了 1017 的配置）
      expect(p1.effectiveContextWindowOf('deepseek-v4.1-flash'), 1000000,
          reason: '改 1017 不许影响 deepseek-v4.1-flash 的窗口');
      expect(p1.effectiveMaxOutputTokensOf('deepseek-v4.1-flash'), 65536,
          reason: '改 1017 不许影响 deepseek-v4.1-flash 的输出');
      expect(p1.effectiveContextWindowOf('glm-5.3-flash'), 200000,
          reason: '改 1017 不许影响 glm-5.3-flash 的窗口');
      expect(p1.effectiveMaxOutputTokensOf('glm-5.3-flash'), 32768,
          reason: '改 1017 不许影响 glm-5.3-flash 的输出');
      // provider 级（目录外模型兜底）保持原样，不被当前模型改写
      expect(p1.contextLength, p0.contextLength);
      expect(p1.maxOutputTokens, p0.maxOutputTokens);
    });

    test('原本「没设过」的两个模型：保存 1017 后也不会跟着变', () {
      // 初始只有 provider 级兜底 128K/16K，三个模型都没有自己的条目
      final p0 = const ModelProviderConfig(
        id: 'p1',
        name: 'P',
        baseUrl: 'https://x',
        model: 'deepseek-v4.1-flash-1017',
        modelCatalog: catalog,
        contextLength: 131072,
        maxOutputTokens: 16384,
      );

      // 用户只给 1017 填了值（页面上另外两行是空的 = 用兜底）
      final p1 = p0.withModelLimits({
        'deepseek-v4.1-flash': (context: 0, maxOutput: 0),
        'deepseek-v4.1-flash-1017': (context: 262144, maxOutput: 8192),
        'glm-5.3-flash': (context: 0, maxOutput: 0),
      });

      expect(p1.effectiveContextWindowOf('deepseek-v4.1-flash-1017'), 262144);
      // 空着的两个 = 用兜底值（131072 / 16384），**不是** 262144 / 8192
      expect(p1.effectiveContextWindowOf('deepseek-v4.1-flash'), 131072);
      expect(p1.effectiveContextWindowOf('glm-5.3-flash'), 131072);
      expect(p1.effectiveMaxOutputTokensOf('deepseek-v4.1-flash'), 16384);
      expect(p1.effectiveMaxOutputTokensOf('glm-5.3-flash'), 16384);
    });

    test('保存后能力表里每个模型都有自己的条目（物化）', () {
      const p0 = ModelProviderConfig(
        id: 'p1',
        name: 'P',
        baseUrl: 'https://x',
        model: 'glm-5.3-flash',
        modelCatalog: catalog,
        contextLength: 131072,
      );
      final p1 = p0.withModelLimits({
        'glm-5.3-flash': (context: 200000, maxOutput: 0),
      });
      for (final id in catalog) {
        expect(p1.modelCapabilities.containsKey(id), isTrue,
            reason: '$id 必须有自己的一条能力记录（否则会回落串台）');
      }
      expect(p1.effectiveContextWindowOf('glm-5.3-flash'), 200000);
      // 未编辑的模型写的是它们原本生效的兜底值
      expect(p1.modelCapabilities['deepseek-v4.1-flash']!.contextWindow,
          131072);
    });
  });
}
