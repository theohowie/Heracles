import 'dart:convert';
import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  group('#17 BatchReviewEngine', () {
    test('Rubric 命中与缺失准确计分并截断摘要', () {
      const rubric = [
        RubricCriterion(name: '实验原理', keywords: ['原理', '公式'], maxScore: 30),
        RubricCriterion(name: '数据记录', keywords: ['数据', '表格'], maxScore: 40),
        RubricCriterion(name: '误差分析', keywords: ['误差', '结论'], maxScore: 30),
      ];
      final rec = BatchReviewEngine.evaluateDocument(
        fileName: '张三_实验1.md',
        relativePath: 'hw/张三_实验1.md',
        text: '本次实验原理如下，附完整数据表格记录。',
        rubric: rubric,
      );
      expect(rec.autoScore, 70);
      expect(rec.maxScore, 100);
      expect(rec.matchedCriteria, ['实验原理', '数据记录']);
      expect(rec.missingCriteria, ['误差分析']);
      expect(rec.status, 'ok');
    });

    test('支持导出 XLSX 与 CSV 汇总表', () {
      final records = [
        BatchReviewEngine.evaluateDocument(
          fileName: 'a.md',
          relativePath: 'hw/a.md',
          text: '包含结论',
          rubric: const [
            RubricCriterion(name: '结论', keywords: ['结论'], maxScore: 10),
          ],
        ),
      ];
      final xlsx = BatchReviewEngine.exportSummaryBytes(
        records,
        outputPath: 'out/summary.xlsx',
      );
      expect(xlsx.length, greaterThan(100));
      // PK zip header
      expect(xlsx[0], 0x50);
      expect(xlsx[1], 0x4B);

      final csvBytes = BatchReviewEngine.exportSummaryBytes(
        records,
        outputPath: 'out/summary.csv',
      );
      final csv = utf8.decode(csvBytes);
      expect(csv, contains('文件名'));
      expect(csv, contains('a.md'));
    });

    test('batch_review_folder 工具已装配进 Agent', () {
      final agent = HeraclesAgent(
        config: const BackendConfig(
          apiKey: 'test-not-used',
          modelName: 'test-model',
          baseUrl: 'http://127.0.0.1:1',
        ),
        capabilities: const Capabilities(),
      );
      final names = [for (final t in agent.toolsForTest()) t.name];
      expect(names, contains('batch_review_folder'));
    });
  });
}
