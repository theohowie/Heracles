// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// #13：本地隐私脱敏与还原引擎（纯 Dart，不依赖 Flutter）。
// 将手机号、18 位身份证号、电子邮箱、学号/工号与结构化姓名在发往云端前替换为
// 确定性占位符（如 [PHONE_1] / [ID_1] / [EMAIL_1] / [SID_1] / [NAME_1]），
// 模型返回后在本地按同一映射表无损还原，隐私数据绝不离开设备。

class PrivacyRedactor {
  final Map<String, String> _realToToken = <String, String>{};
  final Map<String, String> _tokenToReal = <String, String>{};
  final Map<String, int> _counters = <String, int>{};

  static final RegExp _idCardRe = RegExp(
    r'(?<![0-9A-Za-z])[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx](?![0-9A-Za-z])',
  );
  static final RegExp _phoneRe = RegExp(r'(?<!\d)1[3-9]\d{9}(?!\d)');
  static final RegExp _emailRe = RegExp(
    r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}',
  );
  static final RegExp _studentIdRe = RegExp(
    r'((?:学号|工号|考号|准考证号|学生编号)\s*[:：]\s*)([A-Za-z0-9_-]{6,18})',
  );
  static final RegExp _nameFieldRe = RegExp(
    r'((?:姓名|学生|联系人|收件人|家长)\s*[:：]\s*)([\u4e00-\u9fa5]{2,4})',
  );

  /// 清空当前会话映射表（切换会话时调用，避免跨会话串值）。
  void clear() {
    _realToToken.clear();
    _tokenToReal.clear();
    _counters.clear();
  }

  /// 当前已脱敏的不同敏感实体数。
  int get redactedCount => _realToToken.length;

  String _tokenFor(String prefix, String realValue) {
    final existing = _realToToken[realValue];
    if (existing != null) return existing;
    final next = (_counters[prefix] ?? 0) + 1;
    _counters[prefix] = next;
    final token = '[${prefix}_$next]';
    _realToToken[realValue] = token;
    _tokenToReal[token] = realValue;
    return token;
  }

  /// 发往云端前脱敏。
  String redact(String text) {
    if (text.isEmpty) return text;
    var s = text;
    s = s.replaceAllMapped(_idCardRe, (m) => _tokenFor('ID', m.group(0)!));
    s = s.replaceAllMapped(_phoneRe, (m) => _tokenFor('PHONE', m.group(0)!));
    s = s.replaceAllMapped(_emailRe, (m) => _tokenFor('EMAIL', m.group(0)!));
    s = s.replaceAllMapped(
      _studentIdRe,
      (m) => '${m.group(1)}${_tokenFor('SID', m.group(2)!)}',
    );
    s = s.replaceAllMapped(
      _nameFieldRe,
      (m) => '${m.group(1)}${_tokenFor('NAME', m.group(2)!)}',
    );
    return s;
  }

  /// 收到模型回复后在本地无损还原。
  String restore(String text) {
    if (text.isEmpty || _tokenToReal.isEmpty) return text;
    var s = text;
    for (final entry in _tokenToReal.entries) {
      if (s.contains(entry.key)) {
        s = s.replaceAll(entry.key, entry.value);
      }
    }
    return s;
  }
}
