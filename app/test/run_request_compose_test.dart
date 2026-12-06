// **本轮请求组装：附件正文必须真的进请求**（2026-12-02）
//
// 用户报「发送的 PDF 没有收到」。这条链路有两段：
//   ① 附件 → 文本块（`attachment_text.dart`，已测）；
//   ② 文本块 → **发给模型的请求**（本文件）。
//
// ② 是最容易再次断掉的一段 —— 上一版图片链路就是在装配层断的（参数收了没用）。
// 这里锁住：有附件块时它一定在请求里；没有附加内容时请求**逐字节不变**
// （空行也会污染前缀缓存，所以"不变"必须是严格相等）。

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/services/run_request_compose.dart';

void main() {
  test('① 有附件块 ⇒ 附件正文真的进了请求（PDF 场景）', () {
    const block = '【附件：报价单.pdf（1.2 MB，共 8 页）】\n'
        'Quote: 2 servers, total 38000 CNY\n'
        '【附件结束：报价单.pdf】';

    final out = composeModelRequest('帮我看下这份报价', attachmentBlock: block);

    expect(out, contains('帮我看下这份报价'));
    expect(out, contains('Quote: 2 servers, total 38000 CNY'),
        reason: 'PDF 提取出来的正文必须在请求里');
    expect(out, contains('【附件结束：报价单.pdf】'));
    // 顺序：用户请求在前，附件紧跟
    expect(out.indexOf('帮我看下这份报价'), lessThan(out.indexOf('附件：报价单.pdf')));
  });

  test('② 没有附件、没有提示 ⇒ **逐字节原样**返回（不引入空行）', () {
    const req = '就这么一句话';
    expect(composeModelRequest(req), req);
    expect(composeModelRequest(req, attachmentBlock: '   '), req);
    expect(composeModelRequest(req, notes: const []), req);
  });

  test('③ 提示放尾部（不能插进附件正文中间）', () {
    final out = composeModelRequest(
      '看附件',
      attachmentBlock: '【附件：a.txt（1B）】\nhello\n【附件结束：a.txt】',
      notes: const ['图片处理失败：1 张被跳过'],
    );

    expect(out.indexOf('hello'), lessThan(out.indexOf('运行提示')));
    expect(out, contains('运行提示（系统生成'));
    expect(out, contains('图片处理失败：1 张被跳过'));
  });

  test('④ 只有提示、没有附件 ⇒ 请求 + 提示（提示仍可读）', () {
    final out = composeModelRequest('继续', notes: const ['历史读取超时']);
    expect(out, startsWith('继续'));
    expect(out, contains('历史读取超时'));
  });

  test('⑤ 多附件块（已被 attachment_text 拼成一整块）原样进入', () {
    const block = '【附件：a.txt（1B）】\nA\n【附件结束：a.txt】\n\n'
        '【附件：b.pdf（1B）】\nB\n【附件结束：b.pdf】';
    final out = composeModelRequest('两个都看', attachmentBlock: block);
    expect(out, contains('【附件：a.txt'));
    expect(out, contains('【附件：b.pdf'));
  });

  test('⑥ 动态上下文块放在附件之后、运行提示之前（空时逐字节不变）', () {
    expect(composeModelRequest('hello', contextBlock: '   '), 'hello');
    final out = composeModelRequest(
      '修一下 bug',
      attachmentBlock: '【附件：a.txt（1B）】\nA\n【附件结束：a.txt】',
      contextBlock: '## 工作区文件树\nlib/main.dart',
      notes: const ['仅作提示'],
    );
    expect(out.indexOf('【附件结束：a.txt】'),
        lessThan(out.indexOf('## 工作区文件树')));
    expect(out.indexOf('## 工作区文件树'), lessThan(out.indexOf('运行提示')));
  });
}
