import 'capabilities.dart';

/// 通用手机界面自动化能力。
///
/// 后端只定义接口；实现由 App 的 Kotlin 无障碍桥提供。`null` 表示宿主
/// 未接入无障碍能力，工具应回落原来的 shell + uiautomator 路径。
abstract class PhoneAutomationCapability {
  Future<CapabilityResult> status();

  /// 返回与 `uiautomator dump` 兼容的 XML，供现有 UiDump 解析器复用。
  Future<CapabilityResult> observe();

  Future<CapabilityResult> act(String action, Map<String, dynamic> args);

  Future<CapabilityResult> launchApp(String target);
}
