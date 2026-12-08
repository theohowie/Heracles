// **「测试连接」按钮**（2026-10-12 起在设置页；2026-12-02 抽成公共组件）。
//
// 向 `<baseUrl>/chat/completions` 发一个 `max_tokens: 1` 的最小请求，把结果
// 翻译成人话：
//   · 200 + 有 choices → ✅ 连接成功（顺带显示模型回的第一段字）
//   · 401              → ❌ API Key 不对
//   · 404              → ❌ 路径不对（检查 Base URL 是否含 /v1）
//   · 其它状态码        → ❌ HTTP xxx + 响应片段
//   · 超时/异常         → ❌ 网络不通（检查手机与电脑是否同一 WiFi）
//
// ## 为什么抽出来（2026-12-02）
//
// 引导页新增「第 3 步 · 连接模型」，需要**同一套真实校验** —— 复制一份等于
// 制造第二种真相（设置页修好了、引导页还是旧行为）。所以提为公共组件，
// 设置页与引导页共用。
//
// ## 为什么不用主界面的 AgentBridge
//
// 那条链路会建会话、落盘、吃上下文预算 —— 测连通性不该有副作用。这里直接
// HTTP POST 最小请求，读状态码就够。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../theme/app_theme.dart';
import 'h_ui/h_ui.dart';

class ProviderTestButton extends StatefulWidget {
  const ProviderTestButton({
    super.key,
    required this.h,
    required this.getBaseUrl,
    required this.getApiKey,
    required this.getModel,
    this.onSuccess,
    this.pairedButton,
  });

  final Hue h;
  final String Function() getBaseUrl;
  final String Function() getApiKey;
  final String Function() getModel;

  /// 真实连通成功时回调（引导页用它点亮「下一步」）。
  final VoidCallback? onSuccess;

  /// 可选并排按钮（如引导页第 3 步的「保存」按钮），与「测试连接」等宽同行。
  final Widget? pairedButton;

  @override
  State<ProviderTestButton> createState() => _ProviderTestButtonState();
}

class _ProviderTestButtonState extends State<ProviderTestButton> {
  bool _testing = false;
  String? _result;
  bool _ok = false;

  Future<void> _test() async {
    // 输入抓快照 —— async gap 后界面可能变化
    final baseUrl = widget.getBaseUrl();
    final apiKey = widget.getApiKey();
    final model = widget.getModel();
    if (baseUrl.isEmpty || model.isEmpty) {
      setState(() {
        _ok = false;
        _result = '先填 Base URL 和模型名';
      });
      return;
    }
    setState(() {
      _testing = true;
      _result = null;
    });
    try {
      // 10 秒超时 —— 手机网络下足够判断通不通，不至于让用户干等 120s
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 10);
      final req = await client.postUrl(
          Uri.parse('${baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl}/chat/completions'));
      req.headers.set('Content-Type', 'application/json');
      if (apiKey.isNotEmpty) {
        req.headers.set('Authorization', 'Bearer $apiKey');
      }
      req.add(utf8.encode(
          '{"model":"$model","messages":[{"role":"user","content":"hi"}],"max_tokens":1}'));
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();
      client.close();
      if (!mounted) return;
      if (resp.statusCode == 200) {
        // 尽力从 choices[0].delta/message 里抠一段回显，证明真的通了
        String echo = '';
        try {
          final j = jsonDecode(body) as Map<String, dynamic>;
          final c = (j['choices'] as List?)?.firstOrNull;
          if (c != null) {
            final cc = c as Map;
            final msg = cc['message'] as Map<String, dynamic>?;
            final delta = cc['delta'] as Map<String, dynamic>?;
            echo = (msg?['content'] ?? delta?['content'] ?? '') as String;
            final r =
                (msg?['reasoning_content'] ?? delta?['reasoning_content'])
                    as String?;
            if (echo.isEmpty && r != null) echo = r;
          }
        } catch (_) {}
        setState(() {
          _ok = true;
          _result = echo.isEmpty
              ? tr('✅ 连接成功（HTTP 200）')
              : '✅ 连接成功，模型回：${echo.trim().substring(0, echo.trim().length.clamp(0, 60))}';
        });
        widget.onSuccess?.call();
      } else if (resp.statusCode == 401) {
        setState(() {
          _ok = false;
          _result = '❌ API Key 不对（401）';
        });
      } else if (resp.statusCode == 404) {
        setState(() {
          _ok = false;
          _result = '❌ 路径不对（404）—— Base URL 通常要以 /v1 结尾';
        });
      } else {
        setState(() {
          _ok = false;
          _result = '❌ HTTP ${resp.statusCode}：'
              '${body.length > 80 ? body.substring(0, 80) : body}';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ok = false;
        _result = '❌ 连不上：${e.toString().split('\n').first}';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.h;
    final testBtn = HButton(
      label: _testing ? tr('测试中…') : tr('测试连接'),
      variant: HButtonVariant.secondary,
      busy: _testing,
      onPressed: _testing ? null : _test,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.pairedButton != null)
          HButtonRow(children: [testBtn, widget.pairedButton!])
        else
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(width: 140, child: testBtn),
          ),
        if (_result != null) ...[
          const SizedBox(height: HSpace.sm),
          Text(
            _result!,
            style: TextStyle(
              fontSize: kBodySize,
              height: 1.45,
              color: _ok ? HColors.successOn(h.dark) : HColors.errorOn(h.dark),
            ),
          ),
        ],
      ],
    );
  }
}
