import 'dart:convert';

import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  const appendixAJson = '''
{
  "schemaVersion": 1,
  "id": "local.quote-compare",
  "version": "1.0.0",
  "title": "报价对比",
  "entryPoints": [
    {"slot": "sidebar", "label": "报价对比"},
    {"slot": "settings.myFeatures", "label": "报价对比设置"}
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
        {"type": "form", "fields": ["vendor", "amount", "currency", "note"], "submit": "saveQuote"},
        {"type": "table", "source": "quotes", "groupBy": "currency", "orderBy": "amount", "order": "asc", "highlight": "minPerGroup"}
      ]
    },
    {
      "id": "preferences",
      "components": [
        {"type": "setting", "key": "defaultCurrency", "default": "CNY", "choices": ["CNY", "USD"]}
      ]
    }
  ],
  "actions": {
    "saveQuote": [
      {"op": "validate", "required": ["vendor", "amount", "currency"], "decimalMin": {"amount": "0"}, "allowed": {"currency": ["CNY", "USD"]}},
      {"op": "store.insert", "collection": "quotes", "fields": ["vendor", "amount", "currency", "note"]},
      {"op": "view.refresh", "target": "main"}
    ]
  },
  "dataSchemaVersion": 1
}
''';

  test('附录 A 标准 JSON 清单校验、十进制排序(10/2/2 双高亮)、外币分组及全部反例断言', () {
    final spec = DeclarativeFeatureSpec.fromJson(
      Map<String, Object?>.from(jsonDecode(appendixAJson) as Map),
    );
    expect(DeclarativeFeatureValidator.validate(spec), isEmpty);

    final collections = <String, List<Map<String, Object?>>>{};
    const granted = <String>{'store.own'};

    // 插入 10, 2, 2 (CNY) 与 5 (USD)
    for (final row in const [
      {'vendor': '甲', 'amount': '10', 'currency': 'CNY', 'note': ''},
      {'vendor': '乙', 'amount': '2', 'currency': 'CNY', 'note': ''},
      {'vendor': '丙', 'amount': '2', 'currency': 'CNY', 'note': ''},
      {'vendor': '丁', 'amount': '5', 'currency': 'USD', 'note': ''},
    ]) {
      final res = DeclarativeFeatureEngine.runAction(
        spec: spec,
        actionName: 'saveQuote',
        input: row,
        collections: collections,
        grantedPermissions: granted,
      );
      expect(res.ok, isTrue);
    }

    // 反例 1：负值金额被校验拒绝，原记录数不变
    final negRes = DeclarativeFeatureEngine.runAction(
      spec: spec,
      actionName: 'saveQuote',
      input: const {'vendor': '坏', 'amount': '-1', 'currency': 'CNY'},
      collections: collections,
      grantedPermissions: granted,
    );
    expect(negRes.ok, isFalse);
    expect(negRes.field, 'amount');
    expect(collections['quotes']!.length, 4);

    // 反例 2：撤销 store.own 后不写入新数据
    final noPermRes = DeclarativeFeatureEngine.runAction(
      spec: spec,
      actionName: 'saveQuote',
      input: const {'vendor': '戊', 'amount': '1', 'currency': 'CNY'},
      collections: collections,
      grantedPermissions: const <String>{},
    );
    expect(noPermRes.ok, isFalse);
    expect(noPermRes.code, 'PERMISSION_DENIED');
    expect(collections['quotes']!.length, 4);

    // 表格查询：CNY 为 2, 2, 10 且两个 2 均标 _isMin=true；USD 独立分组
    final tableComp =
        (spec.viewById('main')!['components'] as List)[1] as Map<String, Object?>;
    final grouped = DeclarativeFeatureEngine.queryTable(
      spec: spec,
      tableComponent: tableComp,
      collections: collections,
    );
    expect(grouped.keys.toSet(), {'CNY', 'USD'});
    expect(grouped['CNY']!.map((r) => r['amount']).toList(), ['2', '2', '10']);
    expect(grouped['CNY']!.map((r) => r['_isMin']).toList(), [true, true, false]);
    expect(grouped['USD']!.single['_isMin'], isTrue);

    // 反例 3：删除 saveQuote 定义，校验器精确指向引用该动作的表单
    final broken = spec.copyWith(actions: const <String, List<Map<String, Object?>>>{});
    final issues = DeclarativeFeatureValidator.validate(broken);
    expect(issues, isNotEmpty);
    expect(issues.first.code, 'INVALID_SPEC');
    expect(issues.first.field, 'views[main].components[0].submit');
  });
}
