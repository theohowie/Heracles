// **附件 → 文本块** 的回归测试（2026-12-02）。
//
// 用户报「发送的 PDF 没有收到」：修之前只有图片附件被接进请求，
// PDF / 文本 / 二进制附件**静默丢弃** ⇒ 模型那边什么都没有。
//
// 这里锁住四件事：
//   ① PDF 走文本层提取，内容真的进了 block；
//   ② 纯文本附件直接内联；
//   ③ 读不出/二进制 ⇒ 至少给 note，不许静默；
//   ④ 体积硬闸：超限截断并写明"已截断"。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/models/attachment.dart';
import 'package:heracles/services/attachment_text.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('attach_ctx_');
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Future<HAttachment> write(String name, List<int> bytes) async {
    final f = File('${tmp.path}/$name');
    await f.writeAsBytes(bytes);
    return HAttachment(
      id: 'a-$name',
      name: name,
      path: f.path,
      kind: HAttachment.kindOf(name),
      sizeBytes: bytes.length,
    );
  }

  test('① PDF：文本层被提取进请求块（用户报的"PDF 没收到"）', () async {
    final pdf = '%PDF-1.4\n'
        '1 0 obj /Type /Page\n'
        '(Quote: 2 servers, total 38000 CNY) Tj\n'
        'trailer';
    final a = await write('报价单.pdf', latin1.encode(pdf));

    final ctx = await prepareAttachmentContext([a]);

    expect(ctx.block, contains('【附件：报价单.pdf'));
    expect(ctx.block, contains('Quote: 2 servers, total 38000 CNY'));
    expect(ctx.block, contains('【附件结束：报价单.pdf】'));
    expect(ctx.notes, isEmpty, reason: '正常 PDF 不该有警告');
  });

  test('② 纯文本附件：内容原样内联', () async {
    final a = await write('note.md', utf8.encode('# 标题\n正文 123'));

    final ctx = await prepareAttachmentContext([a]);

    expect(ctx.block, contains('# 标题\n正文 123'));
    expect(ctx.notes, isEmpty);
  });

  test('③ 无法解析的二进制 ⇒ 明确 note，不许静默丢弃', () async {
    final a = await write('archive.zip', [0x50, 0x4b, 0x03, 0x04, 0, 0, 0]);

    final ctx = await prepareAttachmentContext([a]);

    expect(ctx.block, isEmpty);
    expect(ctx.notes, isNotEmpty);
    expect(ctx.notes.first, contains('archive.zip'));
  });

  test('④ 超长文本被截断，并如实标注', () async {
    final long = 'x' * (kMaxInlineAttachmentChars + 500);
    final a = await write('big.txt', utf8.encode(long));

    final ctx = await prepareAttachmentContext([a]);

    expect(ctx.block, contains('已截断'));
    expect(ctx.block.length, lessThan(long.length));
    expect(ctx.notes, isNotEmpty);
  });

  test('⑤ 图片附件不在这里处理（另走多模态）', () async {
    final a = await write('shot.png', [1, 2, 3, 4]); // 假图片字节
    final ctx = await prepareAttachmentContext([a]);
    expect(ctx.block, isEmpty);
    expect(ctx.notes, isEmpty);
  });

  test('⑥ 多个附件：文本 + PDF 同时进块，顺序稳定', () async {
    final t = await write('a.txt', utf8.encode('第一段'));
    final pdf = '%PDF-1.4\n1 0 obj /Type /Page\n(PDF body text) Tj\ntrailer';
    final p = await write('b.pdf', latin1.encode(pdf));

    final ctx = await prepareAttachmentContext([t, p]);

    expect(ctx.block.indexOf('a.txt'), lessThan(ctx.block.indexOf('b.pdf')));
    expect(ctx.block, contains('第一段'));
    expect(ctx.block, contains('PDF body text'));
  });

  test('⑦ 常见编程代码与表格/标记文件直接可读（html/py/c++/java/c/go/php/dart/csv/md）', () async {
    final samples = <String, String>{
      'index.html': '<h1>Hello</h1>',
      'app.py': 'print("hello")',
      'main.cpp': 'int main() { return 0; }',
      'Main.java': 'class Main {}',
      'lib.c': 'void f(void) {}',
      'main.go': 'package main',
      'index.php': '<?php echo 1;',
      'main.dart': 'void main() {}',
      'data.csv': 'a,b\n1,2',
      'README.md': '# Doc',
      'Dockerfile': 'FROM alpine:3.20',
      'custom.myext': 'plain utf8 text',
    };

    final atts = [
      for (final e in samples.entries) await write(e.key, utf8.encode(e.value)),
    ];
    final ctx = await prepareAttachmentContext(atts);

    expect(ctx.notes, isEmpty);
    for (final e in samples.entries) {
      expect(ctx.block, contains('【附件：${e.key}'));
      expect(ctx.block, contains(e.value));
    }
  });

  test('⑧ 未知扩展名但含 NUL 字节的真实二进制仍被识别为不可读并给 note', () async {
    final a = await write('blob.dat', [0x01, 0x02, 0x00, 0xFF, 0xFE]);
    final ctx = await prepareAttachmentContext([a]);

    expect(ctx.block, isEmpty);
    expect(ctx.notes, hasLength(1));
    expect(ctx.notes.first, contains('blob.dat'));
  });
}
