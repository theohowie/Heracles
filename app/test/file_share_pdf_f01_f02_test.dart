import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/settings.dart';
import 'package:heracles/services/agent_bridge.dart';
import 'package:heracles/services/config_backup_service.dart';
import 'package:heracles/widgets/file_preview_body.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const commandChannel = MethodChannel('heracles/command');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(commandChannel, null);
  });

  group('S02-01: FileProvider 窄目录映射与更新目录保留', () {
    test('update_file_paths.xml 仅新增 shared_out/ 映射，保留 updates/ 且不开放整个缓存目录', () {
      final xmlFile = File(
        'android/app/src/main/res/xml/update_file_paths.xml',
      );
      expect(xmlFile.existsSync(), isTrue);
      final xml = xmlFile.readAsStringSync();

      expect(xml, contains('<cache-path name="updates" path="updates/" />'));
      expect(
        xml,
        contains('<files-path name="updates_files" path="updates/" />'),
      );
      expect(
        xml,
        contains('<cache-path name="shared_out" path="shared_out/" />'),
      );
      // 严禁开放整个缓存根目录
      expect(xml, isNot(contains('path="."')));
      expect(xml, isNot(contains('path=""')));
      expect(xml, isNot(contains('path="/"')));
    });
  });

  group('S02-02: 分享契约、状态语义与备份回归', () {
    test('shareFileWithResult 区分 chooserOpened / busy / permission_revoked / no_receiver', () async {
      final calls = <MethodCall>[];
      var step = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(commandChannel, (call) async {
            calls.add(call);
            if (call.method == 'shareFile') {
              step++;
              return switch (step) {
                1 => <String, Object?>{
                  'ok': true,
                  'status': 'chooserOpened',
                  'opId': 'op-1',
                  'fileName': '中文报告.txt',
                  'mime': 'text/plain',
                  'bytes': 128,
                  'sha256': 'abc123',
                },
                2 => <String, Object?>{
                  'ok': false,
                  'status': 'busy',
                  'code': 'already_in_progress',
                  'error': '正在准备分享，请稍候',
                },
                3 => <String, Object?>{
                  'ok': false,
                  'status': 'failed',
                  'code': 'permission_revoked',
                  'error': '文件访问授权已失效，请重新授权',
                },
                _ => <String, Object?>{
                  'ok': false,
                  'status': 'failed',
                  'code': 'no_receiver',
                  'error': '没有找到可接收该文件的应用',
                },
              };
            }
            return null;
          });

      final r1 = await AgentBridge.shareFileWithResult(
        sourceRef: '/storage/emulated/0/ws/中文报告.txt',
        displayName: '中文报告.txt',
        operationId: 'op-1',
      );
      expect(r1.ok, isTrue);
      expect(r1.isChooserOpened, isTrue);
      expect(r1.sha256, 'abc123');
      expect((calls.first.arguments as Map)['sourceRef'], '/storage/emulated/0/ws/中文报告.txt');

      final r2 = await AgentBridge.shareFileWithResult(sourceRef: '/a.txt');
      expect(r2.ok, isFalse);
      expect(r2.isBusy, isTrue);

      final r3 = await AgentBridge.shareFileWithResult(sourceRef: 'content://saf/1');
      expect(r3.ok, isFalse);
      expect(r3.code, 'permission_revoked');

      final r4 = await AgentBridge.shareFileWithResult(sourceRef: '/a.bin');
      expect(r4.ok, isFalse);
      expect(r4.code, 'no_receiver');
    });

    test('配置备份导出（仅用虚构假密钥）经旧 shareFile 兼容接口正常调用', () async {
      String? sharedPath;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(commandChannel, (call) async {
            if (call.method == 'shareFile') {
              sharedPath = (call.arguments as Map)['path']?.toString();
              return <String, Object?>{'ok': true, 'status': 'chooserOpened'};
            }
            return null;
          });

      const dummySettings = AppSettings(
        providers: <ModelProviderConfig>[
          ModelProviderConfig(
            id: 'test-p1',
            name: 'FakeProvider',
            baseUrl: 'https://example.invalid/v1',
            apiKey: 'sk-fake-test-key-0000',
            model: 'fake-model',
          ),
        ],
      );

      final res = await ConfigBackupService.exportAndShareFile(
        dummySettings,
        includeApiKeys: false,
      );
      expect(res.ok, isTrue);
      expect(sharedPath, isNotNull);
      expect(sharedPath!, contains('heracles-backup-'));
      // 确认脱敏导出不含假密钥原文
      final exported = File(sharedPath!).readAsStringSync();
      expect(exported, isNot(contains('sk-fake-test-key-0000')));
      try {
        File(sharedPath!).deleteSync();
      } catch (_) {}
    });
  });

  group('S02-03: 统一 PDF 按钮资格判定与完整流式导出契约', () {
    test('禁止仅因预览含占位文本就启用 Office/HTML/二进制 PDF 导出；PDF 与纯文本/Markdown 允许', () {
      // 1. 已有 PDF -> 原字节另存
      final pdfElig = evaluatePdfExportEligibility(
        const FilePreviewData(
          path: '/ws/spec.pdf',
          name: 'spec.pdf',
          kind: PreviewFileKind.pdf,
        ),
        '/ws/spec.pdf',
      );
      expect(pdfElig.eligible, isTrue);
      expect(pdfElig.mode, PdfExportMode.rawPdfCopy);

      // 2. 纯文本 / Markdown -> 原文件流分页导出
      final mdElig = evaluatePdfExportEligibility(
        const FilePreviewData(
          path: '/ws/notes.md',
          name: 'notes.md',
          kind: PreviewFileKind.markdown,
          text: 'preview snippet only',
        ),
        '/ws/notes.md',
      );
      expect(mdElig.eligible, isTrue);
      expect(mdElig.mode, PdfExportMode.sourceTextRender);

      // 3. Office 文档即使预览有占位 text 也必须禁用按文本导出
      final docxElig = evaluatePdfExportEligibility(
        const FilePreviewData(
          path: '/ws/report.docx',
          name: 'report.docx',
          kind: PreviewFileKind.document,
          text: '无可提取文本',
        ),
        '/ws/report.docx',
      );
      expect(docxElig.eligible, isFalse);
      expect(docxElig.mode, PdfExportMode.unsupported);

      // 4. HTML / 表格 / 幻灯片 / 图片均不误启按文本导出
      for (final kind in const [
        PreviewFileKind.html,
        PreviewFileKind.spreadsheet,
        PreviewFileKind.slides,
        PreviewFileKind.image,
        PreviewFileKind.binary,
      ]) {
        final elig = evaluatePdfExportEligibility(
          FilePreviewData(
            path: '/ws/sample',
            name: 'sample',
            kind: kind,
            text: 'placeholder',
          ),
          '/ws/sample',
        );
        expect(elig.eligible, isFalse, reason: '$kind 不应启用按文本导出');
      }
    });

    test('runPreviewPdfExportAction 传原文件 sourceRef 而非 1500 行截断预览文本，支持 1501 行/81+ 页与原 PDF 复制', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(commandChannel, (call) async {
            calls.add(call);
            if (call.method == 'preparePdfExport') {
              final args = call.arguments as Map;
              // 绝不能把预览 text 塞给原生替代原文件流
              expect(args['sourceRef'], '/ws/long_1501.txt');
              expect(args.containsKey('text'), isFalse);
              return <String, Object?>{
                'ok': true,
                'status': 'prepared',
                'mode': 'text_rendered',
                'opId': 'op-1501',
                'tempPath': '/cache/shared_out/op_op-1501/long_1501.pdf',
                'fileName': 'long_1501.pdf',
                'pageCount': 85,
                'lineCount': 1501,
                'bytes': 240000,
                'sha256': 'hash1501',
              };
            }
            if (call.method == 'savePreparedFile') {
              return <String, Object?>{
                'ok': true,
                'status': 'saved',
                'opId': 'op-1501',
                'savedUri': 'content://com.android.externalstorage.documents/document/primary%3ADocuments%2Flong_1501%20(1).pdf',
                'savedName': 'long_1501 (1).pdf',
                'bytes': 240000,
                'sha256': 'hash1501',
              };
            }
            return null;
          });

      final toasts = <String>[];
      final res = await runPreviewPdfExportAction(
        data: const FilePreviewData(
          path: '/ws/long_1501.txt',
          name: 'long_1501.txt',
          kind: PreviewFileKind.text,
          text: 'ONLY_1500_LINES_PREVIEW',
        ),
        path: '/ws/long_1501.txt',
        name: 'long_1501.txt',
        onToast: toasts.add,
      );

      expect(res, isNotNull);
      expect(res!.isSaved, isTrue);
      expect(res.savedName, 'long_1501 (1).pdf');
      expect(toasts, ['已保存：long_1501 (1).pdf']);
      expect(calls.map((c) => c.method).toList(), [
        'preparePdfExport',
        'savePreparedFile',
      ]);
    });

    test('超页上限时明确失败并提示，绝不静默截断报成功', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(commandChannel, (call) async {
            if (call.method == 'preparePdfExport') {
              return <String, Object?>{
                'ok': false,
                'status': 'failed',
                'code': 'page_limit_exceeded',
                'pageLimit': 500,
                'error': '文档超过单次导出上限（500 页），请拆分后导出',
              };
            }
            return null;
          });

      final toasts = <String>[];
      final res = await runPreviewPdfExportAction(
        data: const FilePreviewData(
          path: '/ws/huge.txt',
          name: 'huge.txt',
          kind: PreviewFileKind.text,
        ),
        path: '/ws/huge.txt',
        name: 'huge.txt',
        onToast: toasts.add,
      );

      expect(res, isNull);
      expect(toasts.single, contains('500 页'));
    });
  });

  group('S02-04: 独立保存选择器取消、断流未知与重建恢复契约', () {
    test('取消保存不触发分享且不误报成功', () async {
      final methods = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(commandChannel, (call) async {
            methods.add(call.method);
            if (call.method == 'preparePdfExport') {
              return <String, Object?>{
                'ok': true,
                'status': 'prepared',
                'opId': 'op-cancel',
                'fileName': 'doc.pdf',
              };
            }
            if (call.method == 'savePreparedFile') {
              return <String, Object?>{
                'ok': false,
                'status': 'cancelled',
                'code': 'cancelled',
                'opId': 'op-cancel',
                'error': '已取消保存',
              };
            }
            return null;
          });

      final toasts = <String>[];
      final res = await runPreviewPdfExportAction(
        data: const FilePreviewData(
          path: '/ws/doc.md',
          name: 'doc.md',
          kind: PreviewFileKind.markdown,
        ),
        path: '/ws/doc.md',
        name: 'doc.md',
        onToast: toasts.add,
      );

      expect(res, isNotNull);
      expect(res!.isCancelled, isTrue);
      expect(methods, ['preparePdfExport', 'savePreparedFile']);
      expect(methods, isNot(contains('sharePreparedFile')));
      expect(methods, isNot(contains('shareFile')));
      expect(toasts, isEmpty);
    });

    test('云盘断流导致写入状态未知时保留原件并明确提示，且支持重建后 queryExportState 恢复', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(commandChannel, (call) async {
            if (call.method == 'preparePdfExport') {
              return <String, Object?>{
                'ok': true,
                'status': 'prepared',
                'opId': 'op-net',
                'fileName': 'cloud.pdf',
              };
            }
            if (call.method == 'savePreparedFile') {
              return <String, Object?>{
                'ok': false,
                'status': 'write_unknown',
                'code': 'stream_interrupted',
                'opId': 'op-net',
                'error': '保存过程被中断，无法确认目标文件是否完整，原文件已保留',
              };
            }
            if (call.method == 'queryExportState') {
              return <String, Object?>{
                'ok': false,
                'status': 'write_unknown',
                'opId': 'op-net',
                'code': 'stream_interrupted',
              };
            }
            return null;
          });

      final toasts = <String>[];
      final res = await runPreviewPdfExportAction(
        data: const FilePreviewData(
          path: '/ws/cloud.pdf',
          name: 'cloud.pdf',
          kind: PreviewFileKind.pdf,
        ),
        path: '/ws/cloud.pdf',
        name: 'cloud.pdf',
        onToast: toasts.add,
      );

      expect(res, isNotNull);
      expect(res!.isWriteUnknown, isTrue);
      expect(toasts.single, contains('原文件已保留'));

      final recovered = await AgentBridge.queryExportState(operationId: 'op-net');
      expect(recovered, isNotNull);
      expect(recovered!['status'], 'write_unknown');
      expect(recovered['opId'], 'op-net');
    });
  });
}
