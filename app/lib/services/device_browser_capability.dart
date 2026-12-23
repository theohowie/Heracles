// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **内置 WebView 浏览器操控与 JS 控制台报错环形缓冲宿主实现**。
//
// · 供 `browser_action` 工具调用；
// · 维护最多 50 条 JS `console.error` / `window.onerror` / `unhandledrejection` 日志，
//   前端预览白屏/报错时可由 Agent 自动读取并定位修复；
// · WebView 未挂载时 fail-closed 返回明确原因，绝不假装成功。
library;

import 'dart:collection';

import 'package:heracles_backend/heracles_backend.dart';

/// JS 控制台错误日志有界环形缓冲（单例，供预览页 WebView 与 Agent 共享）。
class WebConsoleLogBuffer {
  WebConsoleLogBuffer._();
  static final WebConsoleLogBuffer instance = WebConsoleLogBuffer._();

  static const int maxEntries = 50;
  final ListQueue<String> _entries = ListQueue<String>();

  void add(String level, String message) {
    final cleaned = message.trim();
    if (cleaned.isEmpty) return;
    if (_entries.length >= maxEntries) _entries.removeFirst();
    _entries.addLast('[$level] $cleaned');
  }

  List<String> snapshot() => _entries.toList(growable: false);
  void clear() => _entries.clear();
}

/// 宿主侧 WebView 动作执行回调契约（由内置浏览器页面挂载/卸载）。
abstract class BrowserHostDelegate {
  Future<CapabilityResult> navigate(String url);
  Future<CapabilityResult> click(String selector);
  Future<CapabilityResult> inputText(String selector, String text);
  Future<CapabilityResult> scroll(String direction);
  Future<CapabilityResult> readDom();
  Future<CapabilityResult> screenshot();
}

class DeviceBrowserCapability implements BrowserCapability {
  DeviceBrowserCapability({WebConsoleLogBuffer? logBuffer})
      : _logBuffer = logBuffer ?? WebConsoleLogBuffer.instance;

  final WebConsoleLogBuffer _logBuffer;

  /// 当前活跃内置浏览器挂载点（null = 尚未打开浏览器页面）。
  static BrowserHostDelegate? activeDelegate;

  @override
  Future<CapabilityResult> navigate(String url) {
    final d = activeDelegate;
    if (d == null) {
      return Future<CapabilityResult>.value(
        const CapabilityFailure('内置浏览器尚未打开，请先打开「内置浏览器」后重试'),
      );
    }
    return d.navigate(url);
  }

  @override
  Future<CapabilityResult> click(String selector) {
    final d = activeDelegate;
    if (d == null) {
      return Future<CapabilityResult>.value(
        const CapabilityFailure('内置浏览器尚未打开'),
      );
    }
    return d.click(selector);
  }

  @override
  Future<CapabilityResult> inputText(String selector, String text) {
    final d = activeDelegate;
    if (d == null) {
      return Future<CapabilityResult>.value(
        const CapabilityFailure('内置浏览器尚未打开'),
      );
    }
    return d.inputText(selector, text);
  }

  @override
  Future<CapabilityResult> scroll(String direction) {
    final d = activeDelegate;
    if (d == null) {
      return Future<CapabilityResult>.value(
        const CapabilityFailure('内置浏览器尚未打开'),
      );
    }
    return d.scroll(direction);
  }

  @override
  Future<CapabilityResult> readDom() {
    final d = activeDelegate;
    if (d == null) {
      return Future<CapabilityResult>.value(
        const CapabilityFailure('内置浏览器尚未打开'),
      );
    }
    return d.readDom();
  }

  @override
  Future<CapabilityResult> screenshot() {
    final d = activeDelegate;
    if (d == null) {
      return Future<CapabilityResult>.value(
        const CapabilityFailure('内置浏览器尚未打开'),
      );
    }
    return d.screenshot();
  }

  @override
  Future<CapabilityResult> readConsoleLogs() async {
    final logs = _logBuffer.snapshot();
    if (logs.isEmpty) {
      return const CapabilitySuccess('当前没有捕获到 JS 控制台错误日志');
    }
    return CapabilitySuccess(
      logs.join('\n'),
      metadata: <String, dynamic>{'count': logs.length},
    );
  }
}
