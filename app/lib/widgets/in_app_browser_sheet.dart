// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **App 内置浏览器**（2026-12-07，基于 Android 原生 Chromium WebView）。
//
// 能力：
// · 支持浏览任意在线网页（http/https）与工作区本地 HTML 文件；
// · 地址栏支持输入网址或直接搜索（默认走 Google 搜索）；
// · 工具栏支持后退 / 前进 / 刷新 / 停止 / 全屏展开与收起；
// · 统一走 `BwSheetShell`（`HSheet`），保留统一圆角、标题栏与关闭按钮。
library;

import 'dart:async';
import 'dart:convert' show jsonEncode;
import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:heracles_backend/heracles_backend.dart';

import '../i18n/l10n.dart';
import '../services/device_browser_capability.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import 'bw_approval.dart';

/// 默认浏览器首页。
const String kDefaultBrowserHomeUrl = 'https://www.google.com';

/// 将用户在地址栏输入的内容规范化为可加载的 URL（支持网址与关键词搜索）。
String normalizeBrowserInput(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return kDefaultBrowserHomeUrl;
  final lower = s.toLowerCase();
  if (lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('file://') ||
      lower.startsWith('about:')) {
    return s;
  }
  if (!s.contains(' ')) {
    if (lower.startsWith('localhost') ||
        lower.startsWith('127.0.0.1') ||
        lower.startsWith('10.') ||
        lower.startsWith('192.168.')) {
      return 'http://$s';
    }
    if (s.contains('.')) {
      return 'https://$s';
    }
  }
  return 'https://www.google.com/search?q=${Uri.encodeQueryComponent(s)}';
}

/// 打开内置浏览器上拉抽屉（支持在线 URL 或本地 HTML）。
Future<String?> showInAppBrowserSheet(
  BuildContext context, {
  String? initialUrl,
  String? initialHtml,
  String? baseUrl,
  String? title,
  bool initialFullscreen = false,
  bool showBack = false,
}) {
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: HSheet.defaultBarrierColor,
    isScrollControlled: true,
    enableDrag: false,
    sheetAnimationStyle: HSheet.routeAnimationStyle,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => InAppBrowserSheet(
      initialUrl: initialUrl,
      initialHtml: initialHtml,
      baseUrl: baseUrl,
      initialTitle: title,
      initialFullscreen: initialFullscreen,
      onClose: () => Navigator.of(sheetCtx).pop(),
      onBack: showBack ? () => Navigator.of(sheetCtx).pop('back') : null,
    ),
  );
}

class InAppBrowserSheet extends StatefulWidget {
  const InAppBrowserSheet({
    super.key,
    this.initialUrl,
    this.initialHtml,
    this.baseUrl,
    this.initialTitle,
    this.initialFullscreen = false,
    required this.onClose,
    this.onBack,
    this.embedded = false,
  });

  final String? initialUrl;
  final String? initialHtml;
  final String? baseUrl;
  final String? initialTitle;
  final bool initialFullscreen;
  final VoidCallback onClose;
  final VoidCallback? onBack;
  final bool embedded;

  /// 创建内置浏览器抽屉的状态对象。
  @override
  State<InAppBrowserSheet> createState() => _InAppBrowserSheetState();
}

class _InAppBrowserSheetState extends State<InAppBrowserSheet>
    implements BrowserHostDelegate {
  late final TextEditingController _urlCtrl;
  late final FocusNode _urlFocus;
  MethodChannel? _channel;

  late String _title =
      (widget.initialTitle?.trim().isNotEmpty ?? false)
          ? widget.initialTitle!.trim()
          : tr('内置浏览器');
  late String _currentUrl = _resolveInitialUrl();
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _loading = false;
  int _progress = 0;
  late bool _fullscreen = widget.initialFullscreen;

  /// 解析初始加载地址（内联 HTML 优先使用 baseUrl，否则规范化 initialUrl）。
  String _resolveInitialUrl() {
    if ((widget.initialHtml ?? '').isNotEmpty) {
      return widget.baseUrl ?? '';
    }
    return normalizeBrowserInput(widget.initialUrl ?? '');
  }

  /// 初始化地址栏文本控制器与焦点节点。
  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: _currentUrl);
    _urlFocus = FocusNode();
  }

  /// 注销原生通道回调并释放控制器与焦点资源。
  @override
  void dispose() {
    if (identical(DeviceBrowserCapability.activeDelegate, this)) {
      DeviceBrowserCapability.activeDelegate = null;
    }
    _channel?.setMethodCallHandler(null);
    _urlCtrl.dispose();
    _urlFocus.dispose();
    super.dispose();
  }

  /// 绑定原生 WebView 视图对应的 MethodChannel 并监听状态与控制台错误回传。
  void _onPlatformViewCreated(int viewId) {
    final ch = MethodChannel('heracles/in_app_browser/$viewId');
    ch.setMethodCallHandler(_onNativeCall);
    _channel = ch;
    DeviceBrowserCapability.activeDelegate = this;
  }

  Future<String> _evalJs(String script) async {
    final ch = _channel;
    if (ch == null) return '';
    final res = await ch.invokeMethod<dynamic>('evalJs', {'script': script});
    return res?.toString() ?? '';
  }

  @override
  Future<CapabilityResult> navigate(String url) async {
    if (!mounted) return const CapabilityFailure('内置浏览器已关闭');
    _navigate(url);
    return CapabilitySuccess('已加载 $url');
  }

  @override
  Future<CapabilityResult> click(String selector) async {
    final sel = jsonEncode(selector);
    final res = await _evalJs(
      '(function(){var el=document.querySelector($sel);if(!el)return "NOT_FOUND";el.click();return "OK";})()',
    );
    if (res.contains('NOT_FOUND')) {
      return CapabilityFailure('未找到元素：$selector');
    }
    return CapabilitySuccess('已点击 $selector');
  }

  @override
  Future<CapabilityResult> inputText(String selector, String text) async {
    final sel = jsonEncode(selector);
    final val = jsonEncode(text);
    final res = await _evalJs(
      '(function(){var el=document.querySelector($sel);if(!el)return "NOT_FOUND";el.focus();el.value=$val;el.dispatchEvent(new Event("input",{bubbles:true}));el.dispatchEvent(new Event("change",{bubbles:true}));return "OK";})()',
    );
    if (res.contains('NOT_FOUND')) {
      return CapabilityFailure('未找到输入框：$selector');
    }
    return CapabilitySuccess('已输入到 $selector');
  }

  @override
  Future<CapabilityResult> scroll(String direction) async {
    final dy = direction.toLowerCase() == 'up' ? -600 : 600;
    await _evalJs('window.scrollBy(0, $dy); "OK";');
    return CapabilitySuccess('已向$direction滚动');
  }

  @override
  Future<CapabilityResult> readDom() async {
    final html = await _evalJs('(document.body&&document.body.innerText||"").slice(0,4000)');
    return CapabilitySuccess(html.isEmpty ? '（页面无可见文本）' : html);
  }

  @override
  Future<CapabilityResult> screenshot() async =>
      const CapabilityFailure('当前内置浏览器暂不支持直接截图，可改用 read_dom 或 render_html_to_image');

  /// 处理原生 WebView 推送的页面状态更新与控制台错误日志。
  Future<dynamic> _onNativeCall(MethodCall call) async {
    if (!mounted) return null;
    if (call.method == 'console') {
      final raw = call.arguments;
      if (raw is Map) {
        WebConsoleLogBuffer.instance.add(
          (raw['level'] as String?) ?? 'error',
          (raw['message'] as String?) ?? '',
        );
      }
      return null;
    }
    if (call.method != 'state') return null;
    final raw = call.arguments;
    if (raw is! Map) return null;
    final url = (raw['url'] as String?)?.trim() ?? '';
    final title = (raw['title'] as String?)?.trim() ?? '';
    final canGoBack = raw['canGoBack'] == true;
    final canGoForward = raw['canGoForward'] == true;
    final loading = raw['loading'] == true;
    final progress = (raw['progress'] as num?)?.toInt() ?? _progress;

    setState(() {
      if (url.isNotEmpty) {
        _currentUrl = url;
        if (!_urlFocus.hasFocus && _urlCtrl.text != url) {
          _urlCtrl.text = url;
        }
      }
      if (title.isNotEmpty && title != 'about:blank') {
        _title = title;
      }
      _canGoBack = canGoBack;
      _canGoForward = canGoForward;
      _loading = loading;
      _progress = progress;
    });
    return null;
  }

  /// 规范化输入内容并通知原生 WebView 加载目标地址。
  void _navigate(String raw) {
    final target = normalizeBrowserInput(raw);
    _urlFocus.unfocus();
    setState(() {
      _currentUrl = target;
      _urlCtrl.text = target;
      _loading = true;
      _progress = 10;
    });
    unawaited(_channel?.invokeMethod<void>('loadUrl', {'url': target}));
  }

  /// 通知原生 WebView 返回上一页。
  void _goBack() => unawaited(_channel?.invokeMethod<void>('goBack'));

  /// 通知原生 WebView 前进下一页。
  void _goForward() => unawaited(_channel?.invokeMethod<void>('goForward'));

  /// 根据当前加载状态触发停止加载或重新刷新。
  void _reloadOrStop() {
    if (_loading) {
      unawaited(_channel?.invokeMethod<void>('stopLoading'));
    } else {
      unawaited(_channel?.invokeMethod<void>('reload'));
    }
  }

  /// 构建浏览器工具栏中的语义化图标按钮。
  Widget _navIconButton(
    Hue h, {
    required Key key,
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
    required String label,
  }) {
    return Semantics(
      label: label,
      button: true,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 34,
          height: 34,
          child: Center(
            child: Icon(
              icon,
              size: 18,
              color: enabled ? h.text : h.textFaint,
            ),
          ),
        ),
      ),
    );
  }

  /// 构建包含工具栏、加载进度条与原生 WebView 视口的浏览器抽屉界面。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    final screenH = MediaQuery.sizeOf(context).height;
    final viewH = _fullscreen
        ? (screenH - 170).clamp(320.0, screenH)
        : (screenH * 0.68).clamp(320.0, 620.0);

    final browserToolbar = Padding(
      padding: EdgeInsets.fromLTRB(
        widget.embedded ? 12 : 18,
        widget.embedded ? 8 : 0,
        widget.embedded ? 12 : 18,
        10,
      ),
      child: Row(
        children: [
          _navIconButton(
            h,
            key: const Key('browser-back'),
            icon: CupertinoIcons.chevron_left,
            enabled: _canGoBack,
            onTap: _goBack,
            label: '后退',
          ),
          _navIconButton(
            h,
            key: const Key('browser-forward'),
            icon: CupertinoIcons.chevron_right,
            enabled: _canGoForward,
            onTap: _goForward,
            label: '前进',
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: h.surface,
                borderRadius: BorderRadius.circular(HRadius.pill),
                border: Border.all(color: h.border, width: 0.75),
              ),
              alignment: Alignment.center,
              child: TextField(
                key: const Key('browser-address-input'),
                controller: _urlCtrl,
                focusNode: _urlFocus,
                textInputAction: TextInputAction.go,
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                style: TextStyle(fontSize: kBodySize, color: h.text),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: tr('输入网址或搜索'),
                  hintStyle:
                      TextStyle(fontSize: kBodySize, color: h.textFaint),
                  contentPadding: EdgeInsets.zero,
                ),
                onSubmitted: _navigate,
              ),
            ),
          ),
          const SizedBox(width: 4),
          _navIconButton(
            h,
            key: const Key('browser-reload'),
            icon: _loading ? AppIcons.close : AppIcons.refresh,
            enabled: true,
            onTap: _reloadOrStop,
            label: _loading ? '停止加载' : '刷新',
          ),
        ],
      ),
    );

    final progressBar = (_loading && _progress > 0 && _progress < 100)
        ? LinearProgressIndicator(
            value: _progress / 100.0,
            minHeight: 2,
            backgroundColor: Colors.transparent,
            valueColor: AlwaysStoppedAnimation<Color>(h.text),
          )
        : Divider(height: 1, thickness: 0.5, color: h.border);

    final webViewport = (!kIsWeb && Platform.isAndroid)
        ? AndroidView(
            key: const Key('in-app-browser-webview'),
            viewType: 'heracles/in_app_browser',
            onPlatformViewCreated: _onPlatformViewCreated,
            creationParams: <String, Object?>{
              'url': (widget.initialHtml ?? '').isEmpty ? _currentUrl : '',
              'html': widget.initialHtml ?? '',
              'baseUrl': widget.baseUrl,
              'dark': h.dark,
            },
            creationParamsCodec: const StandardMessageCodec(),
          )
        : Center(
            key: const Key('in-app-browser-fallback'),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _currentUrl.isNotEmpty ? _currentUrl : _title,
                style: TextStyle(fontSize: kBodySize, color: h.textDim),
              ),
            ),
          );

    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          browserToolbar,
          progressBar,
          Expanded(child: webViewport),
        ],
      );
    }

    return BwSheetShell(
      title: _title,
      onBack: widget.onBack,
      fullscreen: _fullscreen,
      maxHeightFactor: 0.92,
      trailing: Semantics(
        label: _fullscreen ? '退出全屏' : '展开全屏',
        button: true,
        child: GestureDetector(
          key: const Key('browser-expand'),
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _fullscreen = !_fullscreen),
          child: Container(
            width: HSheet.closeButtonSize,
            height: HSheet.closeButtonSize,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: h.surface,
              shape: BoxShape.circle,
              border: Border.all(color: h.border, width: 0.75),
            ),
            child: Icon(
              _fullscreen
                  ? Icons.close_fullscreen_rounded
                  : Icons.open_in_full_rounded,
              size: 16,
              color: h.textDim,
            ),
          ),
        ),
      ),
      onDismissRequest: widget.onClose,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            browserToolbar,
            progressBar,
            SizedBox(
              height: viewH,
              child: webViewport,
            ),
          ],
        ),
      ),
    );
  }
}
