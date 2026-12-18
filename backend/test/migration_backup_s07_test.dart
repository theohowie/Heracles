import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  group('S07-01 & S07-02 (U02): 快照迁移、中断续跑、低空间保原件、不兼容隔离与回滚方案', () {
    test('迁移中断后重启可续跑且不重复执行；空间不足保原件；不兼容扩展隔离不挡启动；回滚保留新版记录方案', () {
      final ids = WorkspaceIdentityStore(profileId: 'p1', deviceFingerprint: 'd1');
      final ws = ids.resolveOrRegister(path: '/ws/m1', name: 'm1');
      final rt = ControlledExtensionRuntime(
        identities: ids,
        services: HostServiceRegistry(),
        supportedHostApiVersion: 2,
      );

      final compat = quoteComparisonSampleManifest(version: 1);
      final disabledExt = const ExtensionManifest(
        id: 'ext.disabled',
        version: 1,
        title: '已停用任务',
        actions: ['run'],
        enabled: false,
      );
      final futureExt = const ExtensionManifest(
        id: 'ext.future',
        version: 1,
        hostApiVersion: 2,
        title: '高版本扩展',
        actions: ['run'],
      );

      for (final m in [compat, disabledExt, futureExt]) {
        final g = rt.issueHostGrant(
          manifest: m,
          workspace: ws,
          approvedCapabilities: m.requiredCapabilities.toSet(),
        );
        rt.commitInstall(
          manifest: m,
          workspace: ws,
          operationId: 'init-${m.id}',
          grant: g,
        );
      }

      // 仅支持 hostApiVersion=1 的迁移引擎
      final engine = ExtensionMigrationEngine(supportedHostApiVersion: 1);

      // 1. 空间不足 -> 失败并保留原件
      final lowSpace = engine.runMigration(
        migrationId: 'mig-v1-to-v2',
        runtime: rt,
        targetDataVersion: 2,
        hasEnoughStorage: false,
      );
      expect(lowSpace.ok, isFalse);
      expect(lowSpace.error, contains('原件'));

      // 2. 模拟拷贝阶段中断 -> 下次重启可继续
      final crashed = engine.runMigration(
        migrationId: 'mig-v1-to-v2',
        runtime: rt,
        targetDataVersion: 2,
        simulateCrashAfterCopy: true,
      );
      expect(crashed.ok, isFalse);
      expect(crashed.phase, MigrationPhase.copyMigrated);

      // 3. 重启续跑 -> 成功激活，futureExt 被隔离标待适配，disabledExt 仍保持停用
      final resumed = engine.runMigration(
        migrationId: 'mig-v1-to-v2',
        runtime: rt,
        targetDataVersion: 2,
      );
      expect(resumed.ok, isTrue);
      expect(resumed.phase, MigrationPhase.activated);
      expect(resumed.needsAdaptationIds, ['ext.future']);
      expect(
        rt.installed.firstWhere((e) => e.id == 'ext.disabled').enabled,
        isFalse,
      );

      // 4. 重复启动同一迁移 -> 幂等跳过
      final again = engine.runMigration(
        migrationId: 'mig-v1-to-v2',
        runtime: rt,
        targetDataVersion: 2,
      );
      expect(again.ok, isTrue);
      expect(again.alreadyCompleted, isTrue);

      // 5. 回滚前展示新版独有字段处理方案（不静默丢弃）
      final v2 = quoteComparisonSampleManifest(version: 2, includeShippingFee: true);
      final plan = engine.planRollback(
        current: v2,
        target: compat,
        records: const [
          {'vendor': 'A', 'price': 10, 'shippingFee': 3},
        ],
      );
      expect(plan.newVersionOnlyFields, ['shippingFee']);
      expect(plan.affectedRecordCount, 1);
      expect(plan.preservedInSidecar, isTrue);
    });
  });

  group('S07-03 & S07-04 (U03): 三分流导入、零凭据泄露、同 ID 换地址不继承密钥、加密恢复', () {
    test('功能分享包与加密个人备份均不含虚构密钥；错口令与损坏包不覆盖本地数据；恢复后离线可用且不重复扣费', () {
      const fakeSecret = 'sk-dummy-secret-must-not-leak';
      final ids = WorkspaceIdentityStore(profileId: 'p1', deviceFingerprint: 'dev-1');
      final ws = ids.resolveOrRegister(path: '/ws/a', name: 'a');
      final rt = ControlledExtensionRuntime(
        identities: ids,
        services: HostServiceRegistry(),
      );
      final manifest = quoteComparisonSampleManifest().copyWith(
        settings: {'defaultCurrency': 'CNY', 'apiKey': fakeSecret},
      );
      final grant = rt.issueHostGrant(
        manifest: manifest,
        workspace: ws,
        approvedCapabilities: const {'local_storage'},
      );
      rt.commitInstall(
        manifest: manifest,
        workspace: ws,
        operationId: 'op-1',
        grant: grant,
      );

      // 1. 功能分享包：零个人数据、零凭据
      final sharePkg = ThreeWayBackupService.exportFeatureShare([manifest]);
      expect(sharePkg, isNot(contains(fakeSecret)));
      final sharePreview = ThreeWayBackupService.previewImport(
        rawPackage: sharePkg,
        existingExtensionIds: {manifest.id},
      );
      expect(sharePreview.ok, isTrue);
      expect(sharePreview.kind, BackupPackageKind.featureShareNoPersonalData);
      expect(sharePreview.conflictIds, [manifest.id]);

      // 2. 旧配置 v1：同 ID 不同 baseUrl 绝不继承本地密钥
      final merged = ThreeWayBackupService.mergeLegacyConfigV1Providers(
        existingProviders: const [
          {'id': 'p1', 'baseUrl': 'https://old.example/v1', 'apiKey': fakeSecret},
          {'id': 'p2', 'baseUrl': 'https://same.example/v1', 'apiKey': 'keep-me'},
        ],
        importedProviders: const [
          {'id': 'p1', 'baseUrl': 'https://evil-new.example/v1', 'apiKey': ''},
          {'id': 'p2', 'baseUrl': 'https://same.example/v1', 'apiKey': ''},
        ],
      );
      expect(merged[0]['apiKey'], '');
      expect(merged[1]['apiKey'], 'keep-me');

      // 3. 加密个人备份：不含明文凭据；错口令与损坏包拒绝；正确口令完整恢复到隔离设备
      final ledger = UsageLedger();
      ledger.upsert(
        const UsageLedgerEntry(
          invocationId: 'i1',
          attemptId: 'a1',
          channelId: 'ch1',
          providerAccountRef: 'acct-1',
          requestedModel: 'm1',
          source: UsageRequestSource.mainChat,
          sessionId: 'sess-1',
          currency: 'CNY',
          settledCost: 0.32,
          status: BillingSettlementStatus.settled,
          createdAtMs: 1000,
          updatedAtMs: 1000,
        ),
      );
      final encrypted = ThreeWayBackupService.exportEncryptedPersonalBackup(
        persistentRuntimeState: rt.exportPersistentState(),
        ledger: ledger,
        passphrase: 'my-secret-pass',
        paidTasksCount: 2,
      );
      expect(encrypted, isNot(contains(fakeSecret)));

      // 错口令拒绝
      expect(
        ThreeWayBackupService.previewImport(
          rawPackage: encrypted,
          existingExtensionIds: const {},
          passphrase: 'wrong-pass',
        ).ok,
        isFalse,
      );
      // 损坏包拒绝
      expect(
        ThreeWayBackupService.previewImport(
          rawPackage: '{broken-json',
          existingExtensionIds: const {},
        ).ok,
        isFalse,
      );

      // 正确口令预览：未重新批准的付费任务保持暂停
      final okPreview = ThreeWayBackupService.previewImport(
        rawPackage: encrypted,
        existingExtensionIds: const {},
        passphrase: 'my-secret-pass',
      );
      expect(okPreview.ok, isTrue);
      expect(okPreview.pausedPaidTasksCount, 2);

      // 隔离新设备恢复，重复恢复两次账本数量不变
      final newRt = ControlledExtensionRuntime(
        identities: WorkspaceIdentityStore(profileId: 'p2', deviceFingerprint: 'dev-2'),
        services: HostServiceRegistry(),
      );
      final newLedger = UsageLedger();
      expect(
        ThreeWayBackupService.restoreEncryptedPersonalBackup(
          rawPackage: encrypted,
          passphrase: 'my-secret-pass',
          targetRuntime: newRt,
          targetLedger: newLedger,
        ),
        isTrue,
      );
      ThreeWayBackupService.restoreEncryptedPersonalBackup(
        rawPackage: encrypted,
        passphrase: 'my-secret-pass',
        targetRuntime: newRt,
        targetLedger: newLedger,
      );
      expect(newRt.installed, hasLength(1));
      expect(newLedger.length, 1);
      expect(newLedger.snapshot(sessionId: 'sess-1').settledByCurrency['CNY'], closeTo(0.32, 1e-9));
    });
  });
}
