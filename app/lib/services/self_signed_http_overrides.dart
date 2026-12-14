// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// #08：内网 / 局域网 / Tailscale 自建服务自签 HTTPS 证书开关。
// 默认严格校验证书；仅当用户在开发者模式显式开启时，才对私网/内网主机放行自签证书，
// 公网域名始终保持严格 TLS 校验，不降低公网安全性。

import 'dart:io';

/// 判断主机名或 IP 是否属于本机回环、局域网私网或 Tailscale 网段。
bool isPrivateOrTailscaleHost(String host) {
  final h = host.trim().toLowerCase();
  if (h.isEmpty) return false;
  if (h == 'localhost' ||
      h == '127.0.0.1' ||
      h == '::1' ||
      h.endsWith('.local') ||
      h.endsWith('.lan') ||
      h.endsWith('.home.arpa') ||
      h.endsWith('.ts.net')) {
    return true;
  }
  final parts = h.split('.');
  if (parts.length == 4) {
    final a = int.tryParse(parts[0]);
    final b = int.tryParse(parts[1]);
    final c = int.tryParse(parts[2]);
    final d = int.tryParse(parts[3]);
    if (a != null &&
        b != null &&
        c != null &&
        d != null &&
        a >= 0 &&
        a <= 255 &&
        b >= 0 &&
        b <= 255 &&
        c >= 0 &&
        c <= 255 &&
        d >= 0 &&
        d <= 255) {
      if (a == 127 || a == 10) return true;
      if (a == 192 && b == 168) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
      // Tailscale CGNAT 网段 100.64.0.0/10
      if (a == 100 && b >= 64 && b <= 127) return true;
    }
  }
  return false;
}

class PrivateSelfSignedHttpOverrides extends HttpOverrides {
  PrivateSelfSignedHttpOverrides({required this.allowSelfSigned});

  final bool allowSelfSigned;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    if (allowSelfSigned) {
      client.badCertificateCallback =
          (X509Certificate cert, String host, int port) =>
              isPrivateOrTailscaleHost(host);
    }
    return client;
  }
}

/// 同步应用全局的私网自签证书策略。
void applySelfSignedCertPolicy(bool allowSelfSigned) {
  HttpOverrides.global = allowSelfSigned
      ? PrivateSelfSignedHttpOverrides(allowSelfSigned: true)
      : null;
}
