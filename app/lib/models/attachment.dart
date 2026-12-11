/// 附件模型 —— 用户上传给 LLM 的文件/照片。
///
/// ## 为什么只存路径不存内容
///
/// 手机上的照片动辄几 MB，base64 塞进消息流会：
/// 1. 撑爆内存（Flutter 侧 + Kotlin 侧各一份）
/// 2. 拖慢每次重建
/// 3. 让 `HMessage` 变得很重
///
/// **只传路径**，真正读取由 Kotlin 侧在做上下文组装时按需进行。
library;

/// 附件类型
enum AttachmentKind {
  /// 图片（照片、截图）—— 将来走多模态
  image,

  /// 文本/代码文件 —— 内容直接进上下文
  text,

  /// 其它二进制 —— 只能提供文件名与大小
  binary,
}

/// 一个附件
class HAttachment {
  const HAttachment({
    required this.id,
    required this.name,
    required this.path,
    required this.kind,
    this.sizeBytes = 0,
  });

  final String id;

  /// 显示名（文件名）
  final String name;

  /// 手机上的绝对路径 —— **内容不在这里**
  final String path;

  final AttachmentKind kind;
  final int sizeBytes;

  /// 该附件是否为图片类型。
  bool get isImage => kind == AttachmentKind.image;

  /// 人类可读的大小
  String get sizeLabel {
    if (sizeBytes < 1024) return '${sizeBytes}B';
    if (sizeBytes < 1024 * 1024) return '${(sizeBytes / 1024).toStringAsFixed(0)}KB';
    return '${(sizeBytes / 1024 / 1024).toStringAsFixed(1)}MB';
  }

  /// 从扩展名（或常见无扩展名文本文件名）推断类型。
  ///
  /// **不做内容嗅探** —— 那需要读文件，而我们刻意不读。
  /// 扩展名判断对"这个文件该怎么处理"足够；未知扩展名但在读取阶段
  /// 可按纯文本解码的文件，由 `attachment_text.dart` 兜底识别。
  static AttachmentKind kindOf(String fileName) {
    final base = fileName.split('/').last.split('\\').last.toLowerCase();
    final dot = base.lastIndexOf('.');
    final ext = (dot >= 0 && dot < base.length - 1) ? base.substring(dot + 1) : '';
    const images = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic'};
    const texts = {
      // 文档 / 标记 / 数据
      'txt', 'md', 'markdown', 'mdx', 'rst', 'adoc', 'tex', 'bib',
      'json', 'jsonl', 'ndjson', 'json5', 'jsonc', 'yaml', 'yml', 'toml',
      'ini', 'cfg', 'conf', 'properties', 'env', 'log', 'csv', 'tsv',
      'xml', 'xsl', 'xslt', 'html', 'htm', 'xhtml', 'css', 'scss', 'sass',
      'less', 'svg', 'vue', 'svelte', 'astro', 'diff', 'patch', 'srt', 'vtt',
      'arb', 'plist', 'xcconfig',
      // 编程语言 / 脚本 / 配置
      'py', 'pyw', 'pyi', 'c', 'cc', 'cpp', 'cxx', 'h', 'hh', 'hpp', 'hxx',
      'java', 'kt', 'kts', 'go', 'php', 'phtml', 'dart', 'js', 'mjs', 'cjs',
      'ts', 'mts', 'cts', 'tsx', 'jsx', 'rs', 'rb', 'erb', 'cs', 'fs', 'fsx',
      'swift', 'm', 'mm', 'scala', 'sc', 'groovy', 'gradle', 'lua', 'r',
      'pl', 'pm', 'sh', 'bash', 'zsh', 'fish', 'ps1', 'psm1', 'psd1', 'bat',
      'cmd', 'sql', 'proto', 'graphql', 'gql', 'prisma', 'tf', 'tfvars', 'hcl',
      'nix', 'zig', 'v', 'nim', 'ex', 'exs', 'erl', 'hrl', 'hs', 'ml', 'mli',
      'clj', 'cljs', 'cljc', 'el', 'lisp', 'asm', 's', 'cmake', 'dockerfile',
      'makefile', 'gitignore', 'gitattributes', 'editorconfig', 'dockerignore',
      'npmrc', 'prettierrc', 'eslintrc', 'babelrc', 'lock',
    };
    const exactTextNames = {
      'makefile', 'dockerfile', 'readme', 'license', 'licence', 'changelog',
      'cmakelists.txt', 'gemfile', 'podfile', 'procfile', 'vagrantfile',
      'rakefile', 'brewfile', 'justfile',
    };
    if (images.contains(ext)) return AttachmentKind.image;
    if (texts.contains(ext) || exactTextNames.contains(base)) {
      return AttachmentKind.text;
    }
    return AttachmentKind.binary;
  }
}
