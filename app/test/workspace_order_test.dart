// **工作区展示顺序**（2026-12-02）
//
// 用户报：「默认工作区不是在最上面」。
//
// 列表顺序原本完全由宿主登记表的顺序决定（创建/删除/迁移都会让它漂移），
// 内置「默认工作区」被新登记的外部目录挤到中间甚至底部 ⇒ 找不到。
// 现在：默认工作区永远第一，其余按名称。

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/workspace.dart';

HWorkspace _ws(String name, {bool app = false}) => HWorkspace(
      id: app ? '/data/app-workspace' : '/sdcard/$name',
      name: name,
      path: app ? '/data/user/0/com.theohowie.heracles/files/app-workspace' : '/sdcard/$name',
    );

void main() {
  test('默认工作区置顶（即使它在登记表末尾）', () {
    final input = [
      _ws('b-project'),
      _ws('a-project'),
      _ws('默认工作区', app: true),
    ];

    final out = sortWorkspacesForDisplay(input);

    expect(out.first.isDefault, isTrue);
    expect(out.first.name, '默认工作区');
    expect(out.map((w) => w.name), ['默认工作区', 'a-project', 'b-project']);
  });

  test('没有默认工作区时：仅按名称稳定排序（不丢项、不改内容）', () {
    final input = [_ws('zeta'), _ws('alpha'), _ws('mike')];
    final out = sortWorkspacesForDisplay(input);
    expect(out.map((w) => w.name), ['alpha', 'mike', 'zeta']);
    expect(out.length, input.length);
  });

  test('默认工作区即便名字不叫「默认工作区」也能被认出（按路径）', () {
    final w = HWorkspace(
      id: '/x',
      name: '工作区',
      path: '/storage/emulated/0/Android/data/com.theohowie.heracles/files/app-workspace',
    );
    expect(w.isDefault, isTrue);
  });

  test('普通外部目录不会被误判成默认工作区', () {
    final w = _ws('app-workspace-backup');
    expect(w.isDefault, isFalse);
  });

  test('排序不改动入参列表（纯函数）', () {
    final input = [_ws('b'), _ws('a')];
    final snapshot = input.map((w) => w.name).toList();
    sortWorkspacesForDisplay(input);
    expect(input.map((w) => w.name), snapshot);
  });
}
