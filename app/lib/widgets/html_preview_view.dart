import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// 判断文件名或路径是否为 HTML 文件（`.html` / `.htm`）。
bool isHtmlFilePath(String pathOrName) {
  final lower = pathOrName.trim().toLowerCase();
  return lower.endsWith('.html') || lower.endsWith('.htm');
}

/// HTML 预览组件：Android 真机走原生 `WebView` PlatformView，
/// 桌面/单测环境回退为轻量文本预览，确保全平台可运行可测试。
class HtmlPreviewView extends StatelessWidget {
  const HtmlPreviewView({
    super.key,
    required this.html,
    this.dark = false,
  });

  final String html;
  final bool dark;

  /// 根据运行平台构建原生 WebView 或文本回退预览视图。
  @override
  Widget build(BuildContext context) {
    if (!kIsWeb && Platform.isAndroid) {
      return AndroidView(
        key: const Key('html-preview-webview'),
        viewType: 'heracles/html_preview',
        creationParams: <String, Object?>{
          'html': html,
          'dark': dark,
        },
        creationParamsCodec: const StandardMessageCodec(),
      );
    }
    final h = Hue.of(context);
    final stripped = _stripHtmlForFallback(html);
    return Container(
      key: const Key('html-preview-fallback'),
      width: double.infinity,
      color: h.surfaceAlt,
      padding: const EdgeInsets.all(HSpace.md),
      child: SingleChildScrollView(
        child: SelectableText(
          stripped.isEmpty ? '（空 HTML 页面）' : stripped,
          style: TextStyle(fontSize: kBodySize, color: h.text, height: 1.5),
        ),
      ),
    );
  }

  /// 剥离脚本、样式与 HTML 标签，生成回退模式下的纯文本内容。
  static String _stripHtmlForFallback(String raw) {
    return raw
        .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
