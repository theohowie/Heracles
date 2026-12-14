// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **PPTX 生成（1.0 DOC-01，2026-11-17）** —— 把"标题 + 要点"变成可打开的演示文稿。
//
// ## 为什么要它
//
// 用户要的"处理文档"里，**做汇报**是高频诉求：把分析结论变成几页 PPT。
// 让模型直接写 XML 既不现实也容易写坏，所以这里由代码生成**最小但结构完整**的
// PPTX：presentation / slideMaster / slideLayout / 每页 slide 五个部件齐全，
// 文本一律走 `<a:t>`（与 `document_read.dart` 的 `_readPptx` 同一口径）。
//
// ## 边界（不假装）
//
// · 只做**纯文字页**（标题 + 项目符号）。图片、图表、主题模板、动画**不做**；
// · 版式固定（16:9 尺寸的默认值 9144000×6858000 EMU，即 10×7.5 英寸 4:3 画布，
//   与 PowerPoint 默认 "blank" 版式一致），不做自适应排版；
// · 生成后**必须能被自己的 reader 回读**（单测钉住），真实 PowerPoint/WPS 打开
//   仍属真机验证项（E3）。
library;

import 'dart:typed_data';

import 'document_write.dart' show zipStore;

/// 内置幻灯片配色主题（#11）。
enum PptxTheme {
  /// 极简白底黑字。
  minimalLight,

  /// 深蓝夜色科技风。
  midnightDark,

  /// 学术蓝白报告风。
  academicBlue,
}

class _PptxPalette {
  const _PptxPalette({
    required this.bgHex,
    required this.accentHex,
    required this.titleHex,
    required this.bodyHex,
    required this.mutedHex,
  });

  final String bgHex;
  final String accentHex;
  final String titleHex;
  final String bodyHex;
  final String mutedHex;
}

_PptxPalette _paletteOf(PptxTheme theme) => switch (theme) {
      PptxTheme.minimalLight => const _PptxPalette(
          bgHex: 'FFFFFF',
          accentHex: '111827',
          titleHex: '111827',
          bodyHex: '334155',
          mutedHex: '64748B',
        ),
      PptxTheme.midnightDark => const _PptxPalette(
          bgHex: '0F172A',
          accentHex: '38BDF8',
          titleHex: 'F8FAFC',
          bodyHex: 'E2E8F0',
          mutedHex: '94A3B8',
        ),
      PptxTheme.academicBlue => const _PptxPalette(
          bgHex: 'F8FAFC',
          accentHex: '1D4ED8',
          titleHex: '1E3A8A',
          bodyHex: '1E293B',
          mutedHex: '64748B',
        ),
    };

/// 一个要点列表项。
class SlideBullet {
  const SlideBullet(this.text, {this.level = 0});
  final String text;

  /// 缩进层级（0 = 一级要点）。只影响 `marL/indent`，不做多级编号。
  final int level;
}

/// 一页幻灯片。
class SlideSpec {
  const SlideSpec({required this.title, this.bullets = const [], this.notes});
  final String title;
  final List<SlideBullet> bullets;

  /// 演讲者备注（非空时写入 `ppt/notesSlides/notesSlideN.xml`）。
  final String? notes;
}

/// 生成 16:9 宽屏 .pptx 字节，支持主题配色与演讲者备注。
///
/// [slides] 为空或第一页没有标题 ⇒ 抛 [PptxWriteError]（不生成空壳文件）。
Uint8List buildPptx(
  List<SlideSpec> slides, {
  PptxTheme theme = PptxTheme.minimalLight,
}) {
  if (slides.isEmpty) {
    throw const PptxWriteError('至少需要一页幻灯片。');
  }
  for (var i = 0; i < slides.length; i++) {
    if (slides[i].title.trim().isEmpty) {
      throw PptxWriteError('第 ${i + 1} 页没有标题。');
    }
  }

  final palette = _paletteOf(theme);
  final notesIndices = <int>[
    for (var i = 0; i < slides.length; i++)
      if (slides[i].notes != null && slides[i].notes!.trim().isNotEmpty) i + 1,
  ];

  final files = <String, String>{
    '[Content_Types].xml': _contentTypes(slides.length, notesIndices),
    '_rels/.rels': _rootRels(),
    'ppt/presentation.xml': _presentation(slides.length),
    'ppt/_rels/presentation.xml.rels': _presentationRels(slides.length),
    'ppt/slideMasters/slideMaster1.xml': _slideMaster(),
    'ppt/slideMasters/_rels/slideMaster1.xml.rels': _slideMasterRels(),
    'ppt/slideLayouts/slideLayout1.xml': _slideLayout(),
    'ppt/slideLayouts/_rels/slideLayout1.xml.rels': _slideLayoutRels(),
  };
  for (var i = 0; i < slides.length; i++) {
    final n = i + 1;
    final notesText = slides[i].notes?.trim();
    final hasNotes = notesText != null && notesText.isNotEmpty;
    files['ppt/slides/slide$n.xml'] = _slide(slides[i], palette);
    files['ppt/slides/_rels/slide$n.xml.rels'] =
        _slideRels(notesSlideIndex: hasNotes ? n : null);
    if (hasNotes) {
      files['ppt/notesSlides/notesSlide$n.xml'] = _notesSlide(notesText);
      files['ppt/notesSlides/_rels/notesSlide$n.xml.rels'] = _notesSlideRels(n);
    }
  }
  return zipStore(files);
}

class PptxWriteError implements Exception {
  const PptxWriteError(this.message);
  final String message;
  /// 返回写入异常的可读错误消息。
  @override
  String toString() => message;
}

// 16:9 宽屏画布（EMU）：12192000 × 6858000 = 13.333in × 7.5in
const _cx = 12192000;
const _cy = 6858000;
const _margin = 914400; // 1.0in
const _accentBarH = 114300; // 0.125in
const _titleTop = 457200;
const _titleH = 1143000;
const _bodyTop = 1752600;
const _bodyH = 4450000;

/// 生成 `[Content_Types].xml`，声明公共部件、各页幻灯片及演讲者备注的 MIME 类型。
String _contentTypes(int slideCount, List<int> notesIndices) {
  final overrides = StringBuffer();
  for (var i = 1; i <= slideCount; i++) {
    overrides.write('<Override PartName="/ppt/slides/slide$i.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.'
        'presentationml.slide+xml"/>');
  }
  for (final n in notesIndices) {
    overrides.write('<Override PartName="/ppt/notesSlides/notesSlide$n.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.'
        'presentationml.notesSlide+xml"/>');
  }
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/'
      'content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-'
      'package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.'
      'openxmlformats-officedocument.presentationml.presentation.main+xml"/>'
      '<Override PartName="/ppt/slideMasters/slideMaster1.xml" '
      'ContentType="application/vnd.openxmlformats-officedocument.'
      'presentationml.slideMaster+xml"/>'
      '<Override PartName="/ppt/slideLayouts/slideLayout1.xml" '
      'ContentType="application/vnd.openxmlformats-officedocument.'
      'presentationml.slideLayout+xml"/>'
      '$overrides'
      '</Types>';
}

/// 生成包级关系文件 `_rels/.rels`，指向 `ppt/presentation.xml`。
String _rootRels() => '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/'
    'relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
    'officeDocument/2006/relationships/officeDocument" '
    'Target="ppt/presentation.xml"/>'
    '</Relationships>';

/// 生成主演示文稿 `ppt/presentation.xml`，注册母版与全部幻灯片尺寸及 ID。
String _presentation(int slideCount) {
  final ids = StringBuffer();
  for (var i = 0; i < slideCount; i++) {
    // 256 起递增是 PowerPoint 的惯例；rId2 起是 slides 的关系编号
    ids.write('<p:sldId id="${256 + i}" r:id="rId${2 + i}"/>');
  }
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<p:presentation '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/'
      'relationships" '
      'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">'
      '<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/>'
      '</p:sldMasterIdLst>'
      '<p:sldIdLst>$ids</p:sldIdLst>'
      '<p:sldSz cx="$_cx" cy="$_cy"/>'
      '<p:notesSz cx="6858000" cy="9144000"/>'
      '</p:presentation>';
}

/// 生成 `ppt/_rels/presentation.xml.rels`，关联母版与各页幻灯片部件。
String _presentationRels(int slideCount) {
  final rels = StringBuffer()
    ..write('<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
        'officeDocument/2006/relationships/slideMaster" '
        'Target="slideMasters/slideMaster1.xml"/>');
  for (var i = 0; i < slideCount; i++) {
    rels.write('<Relationship Id="rId${2 + i}" Type="http://schemas.'
        'openxmlformats.org/officeDocument/2006/relationships/slide" '
        'Target="slides/slide${i + 1}.xml"/>');
  }
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/'
      'relationships">$rels</Relationships>';
}

/// 生成母版与版式共用的空白形状树 `<p:spTree>` 骨架。
String _emptyTree() => '<p:spTree>'
    '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/>'
    '</p:nvGrpSpPr><p:grpSpPr/>'
    '</p:spTree>';

/// 生成最小幻灯片母版 `ppt/slideMasters/slideMaster1.xml`。
String _slideMaster() =>
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<p:sldMaster '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/'
    'relationships" '
    'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">'
    '<p:cSld>${_emptyTree()}</p:cSld>'
    '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" '
    'accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" '
    'accent6="accent6" hlink="hlink" folHlink="folHlink"/>'
    '<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/>'
    '</p:sldLayoutIdLst>'
    '</p:sldMaster>';

/// 生成母版关系文件，指向 `slideLayout1.xml`。
String _slideMasterRels() =>
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/'
    'relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
    'officeDocument/2006/relationships/slideLayout" '
    'Target="../slideLayouts/slideLayout1.xml"/>'
    '</Relationships>';

/// 生成空白幻灯片版式 `ppt/slideLayouts/slideLayout1.xml`。
String _slideLayout() =>
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<p:sldLayout '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/'
    'relationships" '
    'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
    'type="blank" preserve="1">'
    '<p:cSld name="Blank">${_emptyTree()}</p:cSld>'
    '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>'
    '</p:sldLayout>';

/// 生成版式关系文件，回指 `slideMaster1.xml`。
String _slideLayoutRels() =>
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/'
    'relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
    'officeDocument/2006/relationships/slideMaster" '
    'Target="../slideMasters/slideMaster1.xml"/>'
    '</Relationships>';

/// 生成单页幻灯片的关系文件，关联空白版式与可选演讲者备注。
String _slideRels({int? notesSlideIndex}) {
  final notesRel = notesSlideIndex == null
      ? ''
      : '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/'
          'officeDocument/2006/relationships/notesSlide" '
          'Target="../notesSlides/notesSlide$notesSlideIndex.xml"/>';
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/'
      'relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
      'officeDocument/2006/relationships/slideLayout" '
      'Target="../slideLayouts/slideLayout1.xml"/>'
      '$notesRel'
      '</Relationships>';
}

/// 生成单页演讲者备注 `ppt/notesSlides/notesSlideN.xml`。
String _notesSlide(String notesText) {
  final lines = notesText.split(RegExp(r'\r?\n'));
  final paras = StringBuffer();
  for (final line in lines) {
    paras.write('<a:p><a:r><a:rPr lang="zh-CN" altLang="en-US" sz="1200"/>'
        '<a:t>${_esc(line)}</a:t></a:r></a:p>');
  }
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<p:notes '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/'
      'relationships" '
      'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">'
      '<p:cSld><p:spTree>'
      '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/>'
      '</p:nvGrpSpPr><p:grpSpPr/>'
      '<p:sp><p:nvSpPr><p:cNvPr id="2" name="Notes Placeholder 1"/>'
      '<p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr>'
      '<p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr>'
      '<p:spPr/>'
      '<p:txBody><a:bodyPr/><a:lstStyle/>$paras</p:txBody></p:sp>'
      '</p:spTree></p:cSld>'
      '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>'
      '</p:notes>';
}

/// 生成演讲者备注关系文件，回指对应幻灯片。
String _notesSlideRels(int slideIndex) =>
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/'
    'relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/'
    'officeDocument/2006/relationships/slide" '
    'Target="../slides/slide$slideIndex.xml"/>'
    '</Relationships>';

/// 根据 [spec] 与 [palette] 生成包含主题背景、顶部强调条、标题框与项目符号正文框的单页幻灯片 XML。
String _slide(SlideSpec spec, _PptxPalette palette) {
  final body = StringBuffer();
  if (spec.bullets.isEmpty) {
    body.write(
      _bulletParagraph('（本页无要点）', 0, colorHex: palette.mutedHex, dim: true),
    );
  } else {
    for (final b in spec.bullets) {
      body.write(
        _bulletParagraph(
          b.text,
          b.level.clamp(0, 4),
          colorHex: palette.bodyHex,
        ),
      );
    }
  }

  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<p:sld '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/'
      'relationships" '
      'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">'
      '<p:cSld>'
      '<p:bg><p:bgPr><a:solidFill><a:srgbClr val="${palette.bgHex}"/>'
      '</a:solidFill><a:effectLst/></p:bgPr></p:bg>'
      '<p:spTree>'
      '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/>'
      '</p:nvGrpSpPr><p:grpSpPr/>'
      // ---- 顶部强调条 ----
      '<p:sp><p:nvSpPr><p:cNvPr id="4" name="Accent Bar"/>'
      '<p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr/></p:nvSpPr>'
      '<p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$_cx" cy="$_accentBarH"/>'
      '</a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom>'
      '<a:solidFill><a:srgbClr val="${palette.accentHex}"/></a:solidFill>'
      '<a:ln><a:noFill/></a:ln></p:spPr></p:sp>'
      // ---- 标题 ----
      '<p:sp><p:nvSpPr><p:cNvPr id="2" name="Title 1"/>'
      '<p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr/></p:nvSpPr>'
      '<p:spPr><a:xfrm>'
      '<a:off x="$_margin" y="$_titleTop"/>'
      '<a:ext cx="${_cx - _margin * 2}" cy="$_titleH"/>'
      '</a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>'
      '<p:txBody><a:bodyPr wrap="square" lIns="91440" tIns="45720" '
      'rIns="91440" bIns="45720"><a:normAutofit/></a:bodyPr><a:lstStyle/>'
      '<a:p><a:pPr algn="l"/><a:r><a:rPr lang="zh-CN" altLang="en-US" '
      'sz="3400" b="1"><a:solidFill><a:srgbClr val="${palette.titleHex}"/>'
      '</a:solidFill></a:rPr><a:t>${_esc(spec.title.trim())}</a:t></a:r></a:p>'
      '</p:txBody></p:sp>'
      // ---- 正文 ----
      '<p:sp><p:nvSpPr><p:cNvPr id="3" name="Content 1"/>'
      '<p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr/></p:nvSpPr>'
      '<p:spPr><a:xfrm>'
      '<a:off x="$_margin" y="$_bodyTop"/>'
      '<a:ext cx="${_cx - _margin * 2}" cy="$_bodyH"/>'
      '</a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>'
      '<p:txBody><a:bodyPr wrap="square" lIns="91440" tIns="45720" '
      'rIns="91440" bIns="45720"><a:normAutofit/></a:bodyPr><a:lstStyle/>'
      '$body</p:txBody></p:sp>'
      '</p:spTree></p:cSld>'
      '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>'
      '</p:sld>';
}

/// 生成带缩进层级与项目符号的单段 `<a:p>` XML。
String _bulletParagraph(
  String text,
  int level, {
  required String colorHex,
  bool dim = false,
}) {
  final marL = 342900 * (level + 1);
  final indent = -342900;
  final sz = 2000 - level * 200;
  return '<a:p><a:pPr marL="$marL" indent="$indent">'
      '<a:buFont typeface="Arial"/><a:buChar char="•"/></a:pPr>'
      '<a:r><a:rPr lang="zh-CN" altLang="en-US" sz="$sz"${dim ? ' i="1"' : ''}>'
      '<a:solidFill><a:srgbClr val="$colorHex"/></a:solidFill></a:rPr>'
      '<a:t>${_esc(text)}</a:t></a:r></a:p>';
}

/// 转义 XML 文本和属性值中的特殊字符（`&`、`<`、`>`、`"`）。
String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
