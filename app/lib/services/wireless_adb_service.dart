// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **无线 ADB（开发者选项 → 无线调试）Dart 桥**（2026-12-04 用户要求）。
//
// 通道：`heracles/wireless_adb`（Kotlin 侧 `WirelessAdbBridge`）。
// 只做"把 Kotlin 的真实返回翻译成结构化结果"，不在这里猜任何状态：
// 配对/连接是否成功由 adb 原始输出决定，失败原样带回来给 UI 显示。
//
// 实现细节见 `app/android/app/src/main/kotlin/.../WirelessAdbBridge.kt`。

import 'package:flutter/services.dart';

/// 一次无线 ADB 操作的结果（成功/失败都带真实输出）。
class WirelessAdbResult {
  const WirelessAdbResult({
    required this.ok,
    this.output = '',
    this.error = '',
    this.host = '',
    this.port = 0,
    this.exitCode,
    this.timedOut = false,
  });

  final bool ok;
  final String output;
  final String error;
  final String host;
  final int port;
  final int? exitCode;
  final bool timedOut;

  /// 从原生通道返回的 Map 解析生成操作结果对象。
  factory WirelessAdbResult.fromMap(Map<String, Object?> m) =>
      WirelessAdbResult(
        ok: m['ok'] == true,
        output: (m['output'] as String?) ?? '',
        error: (m['error'] as String?) ?? '',
        host: (m['host'] as String?) ?? '',
        port: (m['port'] as int?) ?? 0,
        exitCode: m['exitCode'] as int?,
        timedOut: m['timedOut'] == true,
      );
}

/// 无线 ADB 当前状态（全部来自真实进程/持久化标记）。
class WirelessAdbStatus {
  const WirelessAdbStatus({
    required this.binaryReady,
    required this.paired,
    required this.host,
    required this.port,
    required this.reachable,
    required this.serverPort,
  });

  final bool binaryReady;
  final bool paired;
  final String host;
  final int port;
  final bool reachable;
  final String serverPort;

  static const empty = WirelessAdbStatus(
    binaryReady: false,
    paired: false,
    host: '',
    port: 0,
    reachable: false,
    serverPort: '',
  );

  /// 从原生通道返回的 Map 解析生成无线 ADB 当前状态。
  factory WirelessAdbStatus.fromMap(Map<String, Object?> m) =>
      WirelessAdbStatus(
        binaryReady: m['binaryReady'] == true,
        paired: m['paired'] == true,
        host: (m['host'] as String?) ?? '',
        port: (m['port'] as int?) ?? 0,
        reachable: m['reachable'] == true,
        serverPort: (m['serverPort'] as String?) ?? '',
      );
}

/// `heracles/wireless_adb` 的 Dart 封装。
class WirelessAdbService {
  const WirelessAdbService({MethodChannel? channel})
    : _ch = channel ?? const MethodChannel('heracles/wireless_adb');

  final MethodChannel _ch;

  /// 查询原生侧当前的无线 ADB 状态（二进制就绪、配对与可达性）。
  Future<WirelessAdbStatus> status() async {
    try {
      final raw = await _ch.invokeMethod<Map<Object?, Object?>>('status');
      if (raw == null) return WirelessAdbStatus.empty;
      return WirelessAdbStatus.fromMap(raw.cast<String, Object?>());
    } on MissingPluginException {
      return WirelessAdbStatus.empty;
    } catch (_) {
      return WirelessAdbStatus.empty;
    }
  }

  /// 对内置无线 ADB 环境执行自检并返回原始检查输出。
  Future<WirelessAdbResult> selfTest() => _call('selfTest');

  /// 使用主机、配对端口与 6 位配对码执行无线调试配对。
  Future<WirelessAdbResult> pair({
    required String host,
    required int pairPort,
    required String pairingCode,
  }) => _call('pair', {
    'host': host,
    'pairPort': pairPort,
    'pairingCode': pairingCode,
  });

  /// 连接到指定主机与端口的无线 ADB 调试服务。
  Future<WirelessAdbResult> connect({
    required String host,
    required int port,
  }) => _call('connect', {'host': host, 'port': port});

  /// 断开当前已连接的无线 ADB 会话。
  Future<WirelessAdbResult> disconnect() => _call('disconnect');

  /// 打开系统「关于手机」—— 开发者模式的入口（连点「版本号」7 次）。
  Future<WirelessAdbResult> openAboutPhone() => _call('openAboutPhone');

  /// 打开系统「开发者选项」。
  Future<WirelessAdbResult> openDeveloperOptions() =>
      _call('openDeveloperOptions');

  /// 打开系统「无线调试」（不支持的 ROM 退到开发者选项）。
  Future<WirelessAdbResult> openWirelessDebugging() =>
      _call('openWirelessDebugging');

  /// 像 Shizuku 一样弹一条通知，让用户在通知里输入配对码。
  /// 配对/连接端口由原生侧 mDNS 自动发现。
  Future<WirelessAdbResult> startPairingNotification() =>
      _call('startPairingNotification');

  /// 收掉配对通知并停止发现。
  Future<WirelessAdbResult> cancelPairingNotification() =>
      _call('cancelPairingNotification');

  /// 通过无线 ADB 执行单条 shell 命令并等待超时内返回结果。
  Future<WirelessAdbResult> run(String command, {int timeoutMs = 120000}) =>
      _call('run', {'command': command, 'timeoutMs': timeoutMs});

  /// 统一调用原生 MethodChannel 方法并兜底捕获平台异常。
  Future<WirelessAdbResult> _call(
    String method, [
    Map<String, Object?>? args,
  ]) async {
    try {
      final raw = await _ch.invokeMethod<Map<Object?, Object?>>(method, args);
      if (raw == null) {
        return const WirelessAdbResult(ok: false, error: '通道没有返回结果');
      }
      return WirelessAdbResult.fromMap(raw.cast<String, Object?>());
    } on MissingPluginException {
      return const WirelessAdbResult(
        ok: false,
        error: '无线 ADB 通道不可用（旧安装包 / 非 Android 平台）',
      );
    } on PlatformException catch (e) {
      return WirelessAdbResult(
        ok: false,
        error: '无线 ADB 调用失败：${e.code} ${e.message ?? ''}'.trim(),
      );
    } catch (e) {
      return WirelessAdbResult(ok: false, error: '无线 ADB 调用失败：$e');
    }
  }
}
