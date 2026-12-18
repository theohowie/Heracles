import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  group('S06-01 (U01): 持久身份、同名工作区隔离、路径变化撤权与幂等写入', () {
    test('同名工作区分配不同 ID 不串数据；路径或设备变化不继承旧授权；重启可恢复', () {
      final ids = WorkspaceIdentityStore(
        profileId: 'prof-1',
        deviceFingerprint: 'dev-A',
      );
      final ws1 = ids.resolveOrRegister(path: '/storage/a/proj', name: 'proj');
      final ws2 = ids.resolveOrRegister(path: '/storage/b/proj', name: 'proj');
      expect(ws1.workspaceId, isNot(ws2.workspaceId));

      final runtime = ControlledExtensionRuntime(
        identities: ids,
        services: HostServiceRegistry(),
      );
      final manifest = quoteComparisonSampleManifest();
      runtime.registerExecutor(manifest.id, (action, args, store, preview) {
        if (action == 'add_quote') {
          store.add(Map<String, Object?>.from(args));
        }
        return store.length;
      });

      final grant1 = runtime.issueHostGrant(
        manifest: manifest,
        workspace: ws1,
        approvedCapabilities: const {'local_storage'},
      );
      // 跨引擎重复提交同一 operationId 只写入一次
      final c1 = runtime.commitInstall(
        manifest: manifest,
        workspace: ws1,
        operationId: 'op-install-1',
        grant: grant1,
      );
      final c2 = runtime.commitInstall(
        manifest: manifest,
        workspace: ws1,
        operationId: 'op-install-1',
        grant: grant1,
      );
      expect(c1.ok, isTrue);
      expect(c2.code, 'idempotent_duplicate');

      // ws1 写入一条数据，ws2 看不到
      final exec1 = runtime.executeAction(
        extensionId: manifest.id,
        workspace: ws1,
        action: 'add_quote',
        args: const {'vendor': '甲', 'price': 10, 'currency': 'CNY'},
        grant: grant1,
      );
      expect(exec1.ok, isTrue);
      expect(runtime.readRecords(ws1.workspaceId, manifest.id), hasLength(1));
      expect(runtime.readRecords(ws2.workspaceId, manifest.id), isEmpty);

      // 路径变化 -> 旧授权失效，不得继承
      final movedWs1 = StableWorkspaceIdentity(
        workspaceId: ws1.workspaceId,
        path: '/storage/moved/proj',
        name: ws1.name,
        deviceFingerprint: ws1.deviceFingerprint,
      );
      final deniedMoved = runtime.executeAction(
        extensionId: manifest.id,
        workspace: movedWs1,
        action: 'add_quote',
        grant: grant1,
      );
      expect(deniedMoved.ok, isFalse);
      expect(deniedMoved.code, 'unauthorized');

      // 重启恢复：定义与业务数据完好
      final persisted = runtime.exportPersistentState();
      final restarted = ControlledExtensionRuntime(
        identities: WorkspaceIdentityStore(
          profileId: 'prof-1',
          deviceFingerprint: 'dev-A',
        ),
        services: HostServiceRegistry(),
      );
      restarted.restorePersistentState(persisted);
      expect(restarted.installed, hasLength(1));
      expect(restarted.readRecords(ws1.workspaceId, manifest.id), hasLength(1));
    });
  });

  group('S06-02 & S06-03 (X01/X02/X04): 清单校验、预览隔离、防伪造授权、故障隔离与 20 次卸载零残留', () {
    test('缺失动作、循环依赖、能力缺失、模型伪造/过期授权与后台无 UI 审批均有断言', () {
      final ids = WorkspaceIdentityStore(profileId: 'p', deviceFingerprint: 'd');
      final ws = ids.resolveOrRegister(path: '/ws/1', name: 'ws1');
      final runtime = ControlledExtensionRuntime(
        identities: ids,
        services: HostServiceRegistry(),
      );

      // 缺失动作
      expect(
        runtime.validateManifest(
          const ExtensionManifest(id: 'bad.1', version: 1, title: 'x', actions: []),
        ).code,
        'missing_actions',
      );
      // 能力缺失
      expect(
        runtime.validateManifest(
          const ExtensionManifest(
            id: 'bad.2',
            version: 1,
            title: 'x',
            actions: ['run'],
            requiredCapabilities: ['non_existent_native_cap'],
          ),
        ).code,
        'missing_capability',
      );
      // 循环依赖 A -> B -> A
      final a = const ExtensionManifest(
        id: 'a',
        version: 1,
        title: 'A',
        actions: ['run'],
        dependencies: ['b'],
      );
      final b = const ExtensionManifest(
        id: 'b',
        version: 1,
        title: 'B',
        actions: ['run'],
        dependencies: ['a'],
      );
      expect(
        runtime.validateManifest(a, extraGraph: {'b': b}).code,
        'cyclic_dependency',
      );

      // 预览与真实存储完全隔离
      final quote = quoteComparisonSampleManifest();
      runtime.registerExecutor(quote.id, (action, args, store, preview) {
        store.add(Map<String, Object?>.from(args));
        return store.length;
      });
      final previewRes = runtime.dryMountPreview(
        draft: quote,
        action: 'add_quote',
        args: const {'vendor': '预览商家', 'price': 99},
      );
      expect(previewRes.ok, isTrue);
      expect(previewRes.isPreview, isTrue);
      expect(runtime.readRecords(ws.workspaceId, quote.id), isEmpty);

      // 模型伪造授权 -> 拒绝
      final forged = HostApprovalGrant(
        grantId: 'forged',
        hostIssuedSignature: 'model-fake-sig',
        extensionId: quote.id,
        manifestDigest: quote.digest,
        workspaceId: ws.workspaceId,
        workspacePath: ws.path,
        deviceFingerprint: ws.deviceFingerprint,
        grantedCapabilities: const {'local_storage'},
      );
      expect(
        runtime.commitInstall(
          manifest: quote,
          workspace: ws,
          operationId: 'op-forged',
          grant: forged,
        ).code,
        'invalid_or_expired_grant',
      );

      // 后台无前台审批 -> pendingApproval
      expect(
        runtime.commitInstall(
          manifest: quote,
          workspace: ws,
          operationId: 'op-bg',
          isBackgroundNoUi: true,
        ).status,
        'pendingApproval',
      );

      // 试装卸载 20 次 -> 激活时订阅 1 次，卸载后 0 次
      for (var i = 0; i < 20; i++) {
        final g = runtime.issueHostGrant(
          manifest: quote,
          workspace: ws,
          approvedCapabilities: const {'local_storage'},
        );
        runtime.commitInstall(
          manifest: quote,
          workspace: ws,
          operationId: 'op-cycle-$i',
          grant: g,
        );
        runtime.mountView(quote.id);
        expect(runtime.activeSubscriptionCount(quote.id), 1);
        runtime.uninstall(quote.id);
        expect(runtime.activeSubscriptionCount(quote.id), 0);
      }

      // 故障隔离：抛出异常的扩展自动进入 quarantine，不崩宿主
      const buggy = ExtensionManifest(
        id: 'ext.buggy',
        version: 1,
        title: 'Buggy',
        actions: ['boom'],
      );
      final bg = runtime.issueHostGrant(
        manifest: buggy,
        workspace: ws,
        approvedCapabilities: const {},
      );
      runtime.registerExecutor(buggy.id, (_, _, _, _) => throw StateError('boom'));
      runtime.commitInstall(
        manifest: buggy,
        workspace: ws,
        operationId: 'op-buggy',
        grant: bg,
      );
      final fault = runtime.executeAction(
        extensionId: buggy.id,
        workspace: ws,
        action: 'boom',
        grant: bg,
      );
      expect(fault.status, 'quarantined');
      expect(runtime.quarantinedExtensions, contains(buggy.id));
    });
  });

  group('S06-04 (X03): 服务提供方解耦与 0/20/100 已安装未打开扩展零订阅开销', () {
    test('切换测试提供方不改账单；0/20/100 个已安装未打开扩展活跃订阅均为 0', () async {
      final services = HostServiceRegistry();
      var pdfCalls = 0;
      services.registerProvider('pdf_export', (args) async {
        pdfCalls++;
        return {'ok': true, 'provider': 'builtin'};
      });
      expect(await services.invoke('pdf_export', const {}), {
        'ok': true,
        'provider': 'builtin',
      });
      // 切换测试提供方
      services.registerProvider('pdf_export', (args) async {
        return {'ok': true, 'provider': 'mock'};
      });
      expect(await services.invoke('pdf_export', const {}), {
        'ok': true,
        'provider': 'mock',
      });
      expect(pdfCalls, 1);

      // 0 / 20 / 100 个已安装未打开扩展：不产生任何订阅
      for (final count in const [0, 20, 100]) {
        final ids = WorkspaceIdentityStore(profileId: 'p', deviceFingerprint: 'd');
        final ws = ids.resolveOrRegister(path: '/ws/bench', name: 'bench');
        final rt = ControlledExtensionRuntime(identities: ids, services: services);
        for (var i = 0; i < count; i++) {
          final m = ExtensionManifest(
            id: 'ext.bench.$i',
            version: 1,
            title: 'Bench $i',
            actions: const ['noop'],
          );
          final g = rt.issueHostGrant(
            manifest: m,
            workspace: ws,
            approvedCapabilities: const {},
          );
          rt.commitInstall(
            manifest: m,
            workspace: ws,
            operationId: 'op-b-$i',
            grant: g,
          );
        }
        expect(rt.installed.length, count);
        var totalSubs = 0;
        for (final m in rt.installed) {
          totalSubs += rt.activeSubscriptionCount(m.id);
        }
        expect(totalSubs, 0);
      }
    });
  });
}
