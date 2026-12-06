// **后台执行开关（设置页）**（2026-12-02）
//
// `_BackgroundRunCard` 只是开关 + prefs 写入；真正决定行为的是
// `AgentBridge.backgroundChatRunEnabled`。这里钉住：
//  · 默认关（不改变现有行为 —— 上线前提）；
//  · 写入后**立刻生效**（用户不必重启 App）；
//  · 值真的落到 SharedPreferences（跨重启保留）。

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:heracles/services/agent_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    // 不把内存覆盖值泄漏给其它用例
    AgentBridge.backgroundChatRunOverride = null;
  });

  test('默认关（读不到 prefs 时必须是关，不能悄悄打开）', () async {
    SharedPreferences.setMockInitialValues({});
    AgentBridge.backgroundChatRunOverride = null;
    await AgentBridge.loadBackgroundRunPref();
    expect(AgentBridge.backgroundChatRunEnabled, isFalse);
  });

  test('打开 ⇒ 立刻生效 + 落进 prefs', () async {
    SharedPreferences.setMockInitialValues({'agent_bg_run': false});
    AgentBridge.backgroundChatRunOverride = null;
    await AgentBridge.loadBackgroundRunPref();
    expect(AgentBridge.backgroundChatRunEnabled, isFalse);

    await AgentBridge.writeBackgroundRunEnabled(true);

    expect(AgentBridge.backgroundChatRunEnabled, isTrue, reason: '不重启就生效');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('agent_bg_run'), isTrue);
  });

  test('关闭 ⇒ 回到本地执行', () async {
    SharedPreferences.setMockInitialValues({'agent_bg_run': true});
    AgentBridge.backgroundChatRunOverride = null;
    await AgentBridge.loadBackgroundRunPref();
    expect(AgentBridge.backgroundChatRunEnabled, isTrue);

    await AgentBridge.writeBackgroundRunEnabled(false);
    expect(AgentBridge.backgroundChatRunEnabled, isFalse);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('agent_bg_run'), isFalse);
  });
}
