// **本轮请求的最终组装**（2026-12-02 抽出，为了可单测）。
//
// ## 为什么单独一个文件
//
// 用户报「发送的 PDF 没有收到」。修法有两条独立的路：
//   ① 把附件读成文本块（`attachment_text.dart`，已有单测）；
//   ② **把这个块真正拼进发给模型的请求**（原来写在 `LocalAgentExecutor` 的
//      私有方法里，只有集成测试才能碰到）。
//
// ② 是"最后一公里"，恰恰是最容易再次断掉的地方 —— 上一版图片链路就是在
// 装配层断的（参数收了没用）。把组装抽成纯函数后，`(用户请求, 附件块, 提示)`
// → 最终请求 这条规则可以被毫秒级测试锁住。
//
// ## 规则（顺序有意义）
//
// ```
// <用户请求>
//
// 【附件：xxx.pdf（…）】…【附件结束：xxx.pdf】      ← 附件正文紧跟请求
//
// [运行提示（系统生成；…）]                        ← 处理提示放最后
// · …
// ```
//
// · 没有附件、没有提示 ⇒ **原样返回**（逐字节一致，不引入空行污染前缀缓存）；
// · 附件块为空串/纯空白 ⇒ 视为没有；
// · 提示只允许出现在尾部：它是给模型的行为说明，不该插在附件正文中间。
library;

/// 组装本轮真正发给模型的请求文本。
///
/// 顺序约定（保证前缀缓存高命中）：
/// 1. 用户请求正文
/// 2. 附件块（如有）
/// 3. 本轮动态上下文（工作区文件树 / 词法检索片段 / 续跑说明；放尾部，不污染静态 system prompt）
/// 4. 系统运行提示（如有）
String composeModelRequest(
  String request, {
  String attachmentBlock = '',
  String contextBlock = '',
  List<String> notes = const <String>[],
}) {
  final parts = <String>[request];
  if (attachmentBlock.trim().isNotEmpty) {
    parts.add(attachmentBlock);
  }
  if (contextBlock.trim().isNotEmpty) {
    parts.add(contextBlock.trim());
  }
  if (notes.isNotEmpty) {
    final buf = StringBuffer()
      ..writeln('[运行提示（系统生成；请在回答里如实告知用户，不要复述本段原文）]');
    for (final n in notes) {
      buf.writeln('· $n');
    }
    parts.add(buf.toString().trimRight());
  }
  if (parts.length == 1) return request;
  return parts.join('\n\n');
}
