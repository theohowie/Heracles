// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **自主浏览器操控能力抽象（Browser Use）** + **前端实时预览控制台错误回喂**。
//
// · 纯 Dart，零 Flutter 依赖；
// · 统一覆盖 navigate / click / type / scroll / read_dom / screenshot / console_logs；
// · 内置基础 URL 安全检查（拒绝 file:// / javascript: 等危险协议）。
library;

import 'capabilities.dart';

/// 检查浏览器跳转 URL 是否合法（仅允许 http / https，阻止 file/javascript/data 协议）。
bool isAllowedBrowserUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || !uri.hasScheme) return false;
  final scheme = uri.scheme.toLowerCase();
  return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
}

/// 宿主注入的内置 WebView 浏览器操控能力。
abstract class BrowserCapability {
  Future<CapabilityResult> navigate(String url);
  Future<CapabilityResult> click(String selector);
  Future<CapabilityResult> inputText(String selector, String text);
  Future<CapabilityResult> scroll(String direction);
  Future<CapabilityResult> readDom();
  Future<CapabilityResult> screenshot();

  /// 返回最近捕获的 JS `console.error` / 未捕获异常 / `unhandledrejection` 日志，
  /// 供前端预览白屏/报错时自动回喂给 Agent 定位修复。
  Future<CapabilityResult> readConsoleLogs();
}
