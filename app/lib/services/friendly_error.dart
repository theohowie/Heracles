// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// P5：API 与运行时错误的人话翻译与补救建议（绝不泄露 API Key）。

/// 建议的一键补救动作类型。
enum ErrorRecoveryAction {
  retry,
  openModelSettings,
}

/// 翻译后的友好错误结构。
class FriendlyErrorInfo {
  const FriendlyErrorInfo({
    required this.message,
    required this.action,
  });

  final String message;
  final ErrorRecoveryAction action;
}

class FriendlyError {
  const FriendlyError._();

  static final RegExp _secretPattern =
      RegExp(r'(sk-[A-Za-z0-9_-]{8,}|Bearer\s+[A-Za-z0-9._-]{8,})');

  /// 将原始错误字符串翻译为普通用户可读的中文提示与建议动作。
  static FriendlyErrorInfo format(String rawError) {
    final firstLine = rawError
        .split('\n')
        .first
        .trim()
        .replaceAll(_secretPattern, '***');
    final lower = rawError.toLowerCase();

    if (RegExp(r'\b401\b').hasMatch(lower) ||
        lower.contains('invalid_api_key') ||
        lower.contains('incorrect api key') ||
        lower.contains('unauthorized') ||
        lower.contains('authentication')) {
      return const FriendlyErrorInfo(
        message: 'API Key 无效或已过期',
        action: ErrorRecoveryAction.openModelSettings,
      );
    }

    if (RegExp(r'\b402\b').hasMatch(lower) ||
        lower.contains('insufficient_quota') ||
        lower.contains('insufficient balance') ||
        lower.contains('out of credit') ||
        lower.contains('quota exceeded')) {
      return const FriendlyErrorInfo(
        message: '模型账户余额不足或额度已用完',
        action: ErrorRecoveryAction.openModelSettings,
      );
    }

    if (lower.contains('model_not_found') ||
        lower.contains('does not exist') ||
        (RegExp(r'\b404\b').hasMatch(lower) &&
            (lower.contains('model') ||
                lower.contains('http') ||
                lower.contains('api')))) {
      return const FriendlyErrorInfo(
        message: '模型名不存在或接口地址有误',
        action: ErrorRecoveryAction.openModelSettings,
      );
    }

    if (RegExp(r'\b403\b').hasMatch(lower) || lower.contains('forbidden')) {
      return const FriendlyErrorInfo(
        message: '无权访问当前模型或接口',
        action: ErrorRecoveryAction.openModelSettings,
      );
    }

    if (RegExp(r'\b429\b').hasMatch(lower) ||
        lower.contains('rate_limit') ||
        lower.contains('rate limit') ||
        lower.contains('too many requests')) {
      return const FriendlyErrorInfo(
        message: '请求过于频繁，请稍后重试',
        action: ErrorRecoveryAction.retry,
      );
    }

    if (lower.contains('context_length_exceeded') ||
        lower.contains('maximum context length') ||
        lower.contains('too many tokens')) {
      return const FriendlyErrorInfo(
        message: '当前对话过长，已超出模型上下文上限',
        action: ErrorRecoveryAction.retry,
      );
    }

    if (lower.contains('timed out') ||
        lower.contains('timeout') ||
        lower.contains('deadline exceeded')) {
      return const FriendlyErrorInfo(
        message: '连接超时，请检查网络或代理设置',
        action: ErrorRecoveryAction.retry,
      );
    }

    if (lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('network is unreachable')) {
      return const FriendlyErrorInfo(
        message: '网络连接失败，请检查网络或接口地址',
        action: ErrorRecoveryAction.retry,
      );
    }

    if (lower.contains('handshakeexception') ||
        lower.contains('certificate_verify_failed')) {
      return const FriendlyErrorInfo(
        message: '安全证书校验失败，请检查网络环境',
        action: ErrorRecoveryAction.retry,
      );
    }

    return FriendlyErrorInfo(
      message: firstLine.isEmpty ? '发生未知错误，请重试' : firstLine,
      action: ErrorRecoveryAction.retry,
    );
  }
}
