import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  group('S08-01: 长期定制意图识别与拒绝新权限不破坏旧版本', () {
    test('“比较这次报价”不自动安装；“给我做一个长期报价工具”进入定制；拒绝新权限保留旧版本', () {
      expect(
        CustomizationIntentClassifier.classify('比较这次报价'),
        CustomizationIntent.oneOffTask,
      );
      expect(
        CustomizationIntentClassifier.classify('给我做一个长期报价工具'),
        CustomizationIntent.longTermCustomization,
      );
      expect(
        CustomizationIntentClassifier.classify('帮我隐藏语音按钮'),
        CustomizationIntent.modifyExistingFeature,
      );

      final ids = WorkspaceIdentityStore(profileId: 'p1', deviceFingerprint: 'd1');
      final ws = ids.resolveOrRegister(path: '/ws/c1', name: 'c1');
      final rt = ControlledExtensionRuntime(
        identities: ids,
        services: HostServiceRegistry(),
      );
      final v1 = quoteComparisonSampleManifest(version: 1);
      final g1 = rt.issueHostGrant(
        manifest: v1,
        workspace: ws,
        approvedCapabilities: const {'local_storage'},
      );
      expect(
        rt.commitInstall(manifest: v1, workspace: ws, operationId: 'op-v1', grant: g1).ok,
        isTrue,
      );

      // 升级 v2 申请额外权限被用户拒绝 -> v1 完好不受破坏
      final v2 = v1.copyWith(
        version: 2,
        requiredCapabilities: const ['local_storage', 'workspace_read'],
      );
      final denied = rt.commitInstall(
        manifest: v2,
        workspace: ws,
        operationId: 'op-v2',
        grant: g1, // 旧授权不含新权限与新摘要
      );
      expect(denied.ok, isFalse);
      expect(rt.installed.single.version, 1);
    });
  });

  group('S08-02 & S08-03: 报价工具分组排序(2,2,10 双高亮)、增运费旧记录默认 0、入口保护与回退', () {
    test('同币种 10/2/2 排序为 2/2/10 且两最低价均高亮，外币独立分组；增运费后旧记录默认为 0；隐藏/停用/保护入口', () {
      const specV1 = DeclarativeToolSpec(
        fields: ['vendor', 'price', 'currency'],
        defaultValues: {'currency': 'CNY'},
        groupByField: 'currency',
        numericSortFields: ['price'],
        highlightLowest: true,
      );
      final store = <Map<String, Object?>>[];
      GenericDeclarativeExecutor.execute(
        spec: specV1,
        action: 'add_quote',
        args: const {'vendor': 'A', 'price': 10, 'currency': 'CNY'},
        store: store,
      );
      GenericDeclarativeExecutor.execute(
        spec: specV1,
        action: 'add_quote',
        args: const {'vendor': 'B', 'price': 2, 'currency': 'CNY'},
        store: store,
      );
      GenericDeclarativeExecutor.execute(
        spec: specV1,
        action: 'add_quote',
        args: const {'vendor': 'C', 'price': 2, 'currency': 'CNY'},
        store: store,
      );
      GenericDeclarativeExecutor.execute(
        spec: specV1,
        action: 'add_quote',
        args: const {'vendor': 'D', 'price': 5, 'currency': 'USD'},
        store: store,
      );

      final grouped = GenericDeclarativeExecutor.execute(
        spec: specV1,
        action: 'list_grouped_quotes',
        args: const {},
        store: store,
      ) as Map<String, List<Map<String, Object?>>>;

      expect(grouped.keys.toSet(), {'CNY', 'USD'});
      final cny = grouped['CNY']!;
      expect(cny.map((r) => r['price']).toList(), [2, 2, 10]);
      expect(cny.map((r) => r['isLowest']).toList(), [true, true, false]);
      expect(grouped['USD']!.single['isLowest'], isTrue);

      // 对话升级增加运费字段 -> 旧记录 shippingFee 默认为 0
      const specV2 = DeclarativeToolSpec(
        fields: ['vendor', 'price', 'shippingFee', 'currency'],
        defaultValues: {'currency': 'CNY', 'shippingFee': 0},
        groupByField: 'currency',
        numericSortFields: ['price', 'shippingFee'],
        highlightLowest: true,
      );
      final groupedV2 = GenericDeclarativeExecutor.execute(
        spec: specV2,
        action: 'list_grouped_quotes',
        args: const {},
        store: store,
      ) as Map<String, List<Map<String, Object?>>>;
      expect(groupedV2['CNY']!.first['shippingFee'], 0);

      // 入口隐藏、恢复与受保护入口防误隐藏
      final entries = CustomEntryRegistry();
      expect(entries.hideEntry('builtin.voice_input'), isTrue);
      expect(entries.isHidden('builtin.voice_input'), isTrue);
      entries.restoreEntry('builtin.voice_input');
      expect(entries.isHidden('builtin.voice_input'), isFalse);

      for (final protectedId in CustomEntryRegistry.protectedEntryIds) {
        expect(entries.hideEntry(protectedId), isFalse);
      }
      entries.moveEntry('ext.quote_compare', 'my_features');
      entries.moveEntry('ext.quote_compare', 'my_features');
      expect(entries.visibleEntriesInSlot('my_features'), ['ext.quote_compare']);
    });
  });

  group('S08-04: 同一通用宿主驱动报价对比 / 项目检查器 / 读书进度，缺能力保留草稿不标成功', () {
    test('三种完全不同的工具零业务硬编码复用同一执行器；缺失原生能力拒绝安装', () {
      const checkerSpec = DeclarativeToolSpec(
        fields: ['item', 'passed'],
        defaultValues: {'passed': false},
      );
      final checkerStore = <Map<String, Object?>>[];
      GenericDeclarativeExecutor.execute(
        spec: checkerSpec,
        action: 'add_record',
        args: const {'item': 'README 存在', 'passed': true},
        store: checkerStore,
      );
      expect(checkerStore, hasLength(1));

      const readingSpec = DeclarativeToolSpec(
        fields: ['book', 'page', 'totalPages'],
        numericSortFields: ['page'],
      );
      final readingStore = <Map<String, Object?>>[];
      GenericDeclarativeExecutor.execute(
        spec: readingSpec,
        action: 'add_record',
        args: const {'book': '算法导论', 'page': 120, 'totalPages': 800},
        store: readingStore,
      );
      expect(readingStore.single['book'], '算法导论');

      // 缺失不存在的原生能力 -> 校验拒绝，绝不标安装成功
      final rt = ControlledExtensionRuntime(
        identities: WorkspaceIdentityStore(profileId: 'p', deviceFingerprint: 'd'),
        services: HostServiceRegistry(),
      );
      final missingCapDraft = const ExtensionManifest(
        id: 'ext.bluetooth_magic',
        version: 1,
        title: '蓝牙直连',
        actions: ['scan'],
        requiredCapabilities: ['bluetooth_raw_hci'],
      );
      final check = rt.validateManifest(missingCapDraft);
      expect(check.ok, isFalse);
      expect(check.code, 'missing_capability');
    });
  });
}
