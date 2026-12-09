// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 纯 Dart OOXML PPTX 视觉解析器：
// 从 .pptx (ZIP) 中提取真实幻灯片画布尺寸、背景色/渐变/背景图、
// 形状几何与填充描边、文字排版（字号/粗细/斜体/颜色/对齐）、
// 嵌入图片（ppt/media/*）与表格，供预览组件按真实 16:9 / 4:3 画布逐页渲染。

import 'dart:convert' show utf8;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:xml/xml.dart';

/// 一份解析完成的 PPTX 视觉演示文稿。
class PptxVisualDeck {
  const PptxVisualDeck({
    required this.slideWidthEmu,
    required this.slideHeightEmu,
    required this.slides,
  });

  final double slideWidthEmu;
  final double slideHeightEmu;
  final List<PptxVisualSlide> slides;

  double get aspectRatio {
    if (slideWidthEmu <= 0 || slideHeightEmu <= 0) return 16 / 9;
    return (slideWidthEmu / slideHeightEmu).clamp(0.5, 3.0);
  }
}

/// 单页幻灯片的视觉描述。
class PptxVisualSlide {
  const PptxVisualSlide({
    required this.index,
    required this.backgroundColor,
    this.backgroundGradient,
    this.backgroundImage,
    required this.elements,
  });

  final int index;
  final Color backgroundColor;
  final LinearGradient? backgroundGradient;
  final Uint8List? backgroundImage;
  final List<PptxVisualElement> elements;
}

/// 幻灯片上的单个定位元素（归一化坐标 0.0..1.0）。
sealed class PptxVisualElement {
  const PptxVisualElement({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    this.rotationDeg = 0,
  });

  final double left;
  final double top;
  final double width;
  final double height;
  final double rotationDeg;
}

/// 形状 / 文本框元素。
class PptxShapeElement extends PptxVisualElement {
  const PptxShapeElement({
    required super.left,
    required super.top,
    required super.width,
    required super.height,
    super.rotationDeg,
    this.presetGeometry = 'rect',
    this.fillColor,
    this.fillGradient,
    this.strokeColor,
    this.strokeWidthPt = 0,
    this.verticalAlign = Alignment.topLeft,
    this.paragraphs = const [],
  });

  final String presetGeometry;
  final Color? fillColor;
  final LinearGradient? fillGradient;
  final Color? strokeColor;
  final double strokeWidthPt;
  final Alignment verticalAlign;
  final List<PptxParagraph> paragraphs;
}

/// 段落。
class PptxParagraph {
  const PptxParagraph({
    required this.runs,
    this.textAlign = TextAlign.left,
    this.bullet,
    this.spaceAfterPt = 4,
  });

  final List<PptxTextRun> runs;
  final TextAlign textAlign;
  final String? bullet;
  final double spaceAfterPt;

  bool get isEmpty => runs.every((r) => r.text.isEmpty);
}

/// 富文本片段。
class PptxTextRun {
  const PptxTextRun({
    required this.text,
    required this.fontSizePt,
    required this.color,
    this.bold = false,
    this.italic = false,
    this.underline = false,
  });

  final String text;
  final double fontSizePt;
  final Color color;
  final bool bold;
  final bool italic;
  final bool underline;
}

/// 嵌入图片元素。
class PptxImageElement extends PptxVisualElement {
  const PptxImageElement({
    required super.left,
    required super.top,
    required super.width,
    required super.height,
    super.rotationDeg,
    required this.bytes,
  });

  final Uint8List bytes;
}

/// 表格元素。
class PptxTableElement extends PptxVisualElement {
  const PptxTableElement({
    required super.left,
    required super.top,
    required super.width,
    required super.height,
    super.rotationDeg,
    required this.rows,
  });

  final List<List<PptxTableCell>> rows;
}

class PptxTableCell {
  const PptxTableCell({
    required this.text,
    this.fillColor,
    this.textColor = const Color(0xFF1F2329),
    this.bold = false,
    this.fontSizePt = 13,
  });

  final String text;
  final Color? fillColor;
  final Color textColor;
  final bool bold;
  final double fontSizePt;
}

/// 解析 .pptx 原始字节为可视觉渲染的 [PptxVisualDeck]；解析失败返回 null。
PptxVisualDeck? parsePptxVisualDeck(Uint8List bytes) {
  Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes, verify: false);
  } catch (_) {
    return null;
  }

  final files = <String, Uint8List>{};
  for (final f in archive) {
    if (!f.isFile) continue;
    final content = f.content;
    final norm = _normPath(f.name);
    if (content is Uint8List) {
      files[norm] = content;
    } else if (content is List<int>) {
      files[norm] = Uint8List.fromList(content);
    }
  }

  if (files.isEmpty) return null;

  // 1. 解析主题配色（ppt/theme/theme1.xml）
  final themeColors = _parseThemeColors(files);

  // 2. 解析幻灯片尺寸与播放顺序（ppt/presentation.xml）
  double slideW = 12192000; // 默认 16:9 widescreen (13.333 in)
  double slideH = 6858000; // (7.5 in)
  final orderedSlidePaths = <String>[];

  final presXml = _parseXml(files['ppt/presentation.xml']);
  if (presXml != null) {
    final sldSz = _firstDescendant(presXml, 'sldSz');
    if (sldSz != null) {
      final cx = double.tryParse(sldSz.getAttribute('cx') ?? '');
      final cy = double.tryParse(sldSz.getAttribute('cy') ?? '');
      if (cx != null && cx > 0 && cy != null && cy > 0) {
        slideW = cx;
        slideH = cy;
      }
    }
    final presRels = _parseRels(files['ppt/_rels/presentation.xml.rels']);
    final sldIdLst = _firstDescendant(presXml, 'sldIdLst');
    if (sldIdLst != null) {
      for (final sldId in _childrenByLocalName(sldIdLst, 'sldId')) {
        final rId = _attrByLocalName(sldId, 'id');
        final target = rId != null ? presRels[rId] : null;
        if (target != null) {
          final resolved = _resolveRelative('ppt/presentation.xml', target);
          if (files.containsKey(resolved)) {
            orderedSlidePaths.add(resolved);
          }
        }
      }
    }
  }

  if (orderedSlidePaths.isEmpty) {
    final slideRe = RegExp(r'^ppt/slides/slide(\d+)\.xml$');
    final matched = <(int, String)>[];
    for (final path in files.keys) {
      final m = slideRe.firstMatch(path);
      if (m != null) {
        matched.add((int.parse(m.group(1)!), path));
      }
    }
    matched.sort((a, b) => a.$1.compareTo(b.$1));
    orderedSlidePaths.addAll(matched.map((e) => e.$2));
  }

  if (orderedSlidePaths.isEmpty) return null;

  // 3. 解析母版默认背景（作为单页无显式背景时的兜底）
  final masterBg = _extractBgFromPath(
    'ppt/slideMasters/slideMaster1.xml',
    files,
    themeColors,
  );

  // 4. 逐页解析幻灯片
  final slides = <PptxVisualSlide>[];
  for (var i = 0; i < orderedSlidePaths.length; i++) {
    final slidePath = orderedSlidePaths[i];
    final slideXml = _parseXml(files[slidePath]);
    if (slideXml == null) continue;
    final relsPath = _relsPathFor(slidePath);
    final rels = _parseRels(files[relsPath]);

    // 背景：本页 -> layout -> master -> 纯白
    var bg = _extractBgFromDoc(slideXml, slidePath, rels, files, themeColors);
    if (bg == null) {
      for (final target in rels.values) {
        if (target.contains('slideLayout')) {
          final layoutPath = _resolveRelative(slidePath, target);
          bg = _extractBgFromPath(layoutPath, files, themeColors);
          if (bg != null) break;
        }
      }
    }
    bg ??= masterBg;

    final elements = <PptxVisualElement>[];
    final spTree = _firstDescendant(slideXml, 'spTree');
    if (spTree != null) {
      _parseSpTree(
        spTree: spTree,
        slidePath: slidePath,
        rels: rels,
        files: files,
        themeColors: themeColors,
        slideW: slideW,
        slideH: slideH,
        out: elements,
      );
    }

    slides.add(
      PptxVisualSlide(
        index: i + 1,
        backgroundColor: bg?.color ?? Colors.white,
        backgroundGradient: bg?.gradient,
        backgroundImage: bg?.image,
        elements: elements,
      ),
    );
  }

  if (slides.isEmpty) return null;
  return PptxVisualDeck(
    slideWidthEmu: slideW,
    slideHeightEmu: slideH,
    slides: slides,
  );
}

// ---------------------------------------------------------------------------
// 内部解析辅助
// ---------------------------------------------------------------------------

class _SlideBg {
  const _SlideBg({this.color, this.gradient, this.image});
  final Color? color;
  final LinearGradient? gradient;
  final Uint8List? image;
}

class _XfrmBox {
  const _XfrmBox({
    required this.x,
    required this.y,
    required this.cx,
    required this.cy,
    this.rotDeg = 0,
  });
  final double x;
  final double y;
  final double cx;
  final double cy;
  final double rotDeg;
}

void _parseSpTree({
  required XmlElement spTree,
  required String slidePath,
  required Map<String, String> rels,
  required Map<String, Uint8List> files,
  required Map<String, Color> themeColors,
  required double slideW,
  required double slideH,
  required List<PptxVisualElement> out,
  _XfrmBox? groupOuter,
  _XfrmBox? groupChildSpace,
}) {
  _XfrmBox mapBox(_XfrmBox raw) {
    if (groupOuter == null || groupChildSpace == null) return raw;
    if (groupChildSpace.cx <= 0 || groupChildSpace.cy <= 0) return raw;
    final sx = groupOuter.cx / groupChildSpace.cx;
    final sy = groupOuter.cy / groupChildSpace.cy;
    return _XfrmBox(
      x: groupOuter.x + (raw.x - groupChildSpace.x) * sx,
      y: groupOuter.y + (raw.y - groupChildSpace.y) * sy,
      cx: raw.cx * sx,
      cy: raw.cy * sy,
      rotDeg: raw.rotDeg + groupOuter.rotDeg,
    );
  }

  for (final node in spTree.childElements) {
    final name = node.name.local;
    if (name == 'sp') {
      final el = _parseShape(
        sp: node,
        themeColors: themeColors,
        slideW: slideW,
        slideH: slideH,
        mapBox: mapBox,
      );
      if (el != null) out.add(el);
    } else if (name == 'pic') {
      final el = _parsePic(
        pic: node,
        slidePath: slidePath,
        rels: rels,
        files: files,
        slideW: slideW,
        slideH: slideH,
        mapBox: mapBox,
      );
      if (el != null) out.add(el);
    } else if (name == 'graphicFrame') {
      final el = _parseTable(
        frame: node,
        themeColors: themeColors,
        slideW: slideW,
        slideH: slideH,
        mapBox: mapBox,
      );
      if (el != null) out.add(el);
    } else if (name == 'grpSp') {
      final grpSpPr = _firstChild(node, 'grpSpPr');
      final xfrm = grpSpPr != null ? _firstChild(grpSpPr, 'xfrm') : null;
      final outerRaw = xfrm != null ? _readXfrm(xfrm) : null;
      final chBox = xfrm != null ? _readChildXfrm(xfrm) : null;
      final mappedOuter = outerRaw != null ? mapBox(outerRaw) : groupOuter;
      _parseSpTree(
        spTree: node,
        slidePath: slidePath,
        rels: rels,
        files: files,
        themeColors: themeColors,
        slideW: slideW,
        slideH: slideH,
        out: out,
        groupOuter: mappedOuter,
        groupChildSpace: chBox ?? outerRaw ?? groupChildSpace,
      );
    }
  }
}

PptxShapeElement? _parseShape({
  required XmlElement sp,
  required Map<String, Color> themeColors,
  required double slideW,
  required double slideH,
  required _XfrmBox Function(_XfrmBox) mapBox,
}) {
  final spPr = _firstChild(sp, 'spPr');
  final xfrmEl = spPr != null ? _firstChild(spPr, 'xfrm') : null;
  final rawBox = xfrmEl != null ? _readXfrm(xfrmEl) : null;

  // 检测占位符类型（用于无显式 xfrm 或无显式字号时的合理默认值）
  final ph = _firstDescendant(sp, 'ph');
  final phType = ph?.getAttribute('type') ?? '';

  _XfrmBox? box = rawBox != null ? mapBox(rawBox) : null;
  if (box == null) {
    // 无坐标的占位符（继承自母版）：根据占位符类型给标准位置，避免丢失标题/正文
    if (phType == 'title' || phType == 'ctrTitle') {
      box = _XfrmBox(
        x: slideW * 0.07,
        y: slideH * (phType == 'ctrTitle' ? 0.30 : 0.06),
        cx: slideW * 0.86,
        cy: slideH * 0.16,
      );
    } else if (phType == 'subTitle') {
      box = _XfrmBox(
        x: slideW * 0.12,
        y: slideH * 0.50,
        cx: slideW * 0.76,
        cy: slideH * 0.14,
      );
    } else if (phType == 'body' || phType.isEmpty) {
      box = _XfrmBox(
        x: slideW * 0.07,
        y: slideH * 0.25,
        cx: slideW * 0.86,
        cy: slideH * 0.65,
      );
    } else {
      return null;
    }
  }

  // 预设几何形状
  final prstGeom = spPr != null ? _firstChild(spPr, 'prstGeom') : null;
  final preset = prstGeom?.getAttribute('prst') ?? 'rect';

  // 填充色 / 渐变
  Color? fillColor;
  LinearGradient? fillGradient;
  if (spPr != null) {
    final noFill = _firstChild(spPr, 'noFill');
    if (noFill == null) {
      final solid = _firstChild(spPr, 'solidFill');
      if (solid != null) {
        fillColor = _extractColor(solid, themeColors);
      } else {
        final grad = _firstChild(spPr, 'gradFill');
        if (grad != null) {
          fillGradient = _extractGradient(grad, themeColors);
        }
      }
    }
  }

  // 边框描边
  Color? strokeColor;
  double strokeWidthPt = 0;
  final ln = spPr != null ? _firstChild(spPr, 'ln') : null;
  if (ln != null && _firstChild(ln, 'noFill') == null) {
    final lnSolid = _firstChild(ln, 'solidFill');
    if (lnSolid != null) {
      strokeColor = _extractColor(lnSolid, themeColors);
      final wEmu = double.tryParse(ln.getAttribute('w') ?? '') ?? 12700;
      strokeWidthPt = (wEmu / 12700.0).clamp(0.5, 8.0);
    }
  }

  // 文本内容
  final txBody = _firstChild(sp, 'txBody');
  var verticalAlign = Alignment.topLeft;
  final paragraphs = <PptxParagraph>[];
  if (txBody != null) {
    final bodyPr = _firstChild(txBody, 'bodyPr');
    final anchor = bodyPr?.getAttribute('anchor');
    if (anchor == 'ctr') {
      verticalAlign = Alignment.centerLeft;
    } else if (anchor == 'b') {
      verticalAlign = Alignment.bottomLeft;
    }

    final defaultPt = switch (phType) {
      'title' || 'ctrTitle' => 34.0,
      'subTitle' => 20.0,
      _ => 16.0,
    };
    final defaultBold = phType == 'title' || phType == 'ctrTitle';
    final defaultColor = _defaultTextColorForBg(fillColor);

    var autoNumIdx = 1;
    for (final p in _childrenByLocalName(txBody, 'p')) {
      final pPr = _firstChild(p, 'pPr');
      final algn = pPr?.getAttribute('algn');
      final textAlign = switch (algn) {
        'ctr' => TextAlign.center,
        'r' => TextAlign.right,
        'just' => TextAlign.justify,
        _ => (phType == 'ctrTitle' || phType == 'subTitle')
            ? TextAlign.center
            : TextAlign.left,
      };

      String? bullet;
      if (pPr != null && _firstChild(pPr, 'buNone') == null) {
        final buChar = _firstChild(pPr, 'buChar');
        if (buChar != null) {
          bullet = buChar.getAttribute('char') ?? '•';
        } else if (_firstChild(pPr, 'buAutoNum') != null) {
          bullet = '${autoNumIdx++}.';
        }
      }

      final runs = <PptxTextRun>[];
      for (final child in p.childElements) {
        final cn = child.name.local;
        if (cn == 'r') {
          final tEl = _firstChild(child, 't');
          final txt = tEl?.innerText ?? '';
          if (txt.isEmpty) continue;
          final rPr = _firstChild(child, 'rPr');
          final szHundredths = double.tryParse(rPr?.getAttribute('sz') ?? '');
          final fontSizePt = szHundredths != null
              ? (szHundredths / 100.0).clamp(8.0, 96.0)
              : defaultPt;
          final bAttr = rPr?.getAttribute('b');
          final bold = bAttr != null ? (bAttr == '1' || bAttr == 'true') : defaultBold;
          final iAttr = rPr?.getAttribute('i');
          final italic = iAttr == '1' || iAttr == 'true';
          final uAttr = rPr?.getAttribute('u');
          final underline = uAttr != null && uAttr != 'none';
          Color color = defaultColor;
          final rSolid = rPr != null ? _firstChild(rPr, 'solidFill') : null;
          if (rSolid != null) {
            color = _extractColor(rSolid, themeColors) ?? defaultColor;
          }
          runs.add(
            PptxTextRun(
              text: txt,
              fontSizePt: fontSizePt,
              color: color,
              bold: bold,
              italic: italic,
              underline: underline,
            ),
          );
        } else if (cn == 'br') {
          runs.add(
            PptxTextRun(
              text: '\n',
              fontSizePt: defaultPt,
              color: defaultColor,
            ),
          );
        } else if (cn == 'fld') {
          final tEl = _firstChild(child, 't');
          final txt = tEl?.innerText ?? '';
          if (txt.isNotEmpty) {
            runs.add(
              PptxTextRun(
                text: txt,
                fontSizePt: defaultPt,
                color: defaultColor,
              ),
            );
          }
        }
      }
      if (runs.isNotEmpty) {
        paragraphs.add(
          PptxParagraph(
            runs: runs,
            textAlign: textAlign,
            bullet: bullet,
          ),
        );
      }
    }
  }

  // 跳过完全不可见的空形状
  if (fillColor == null &&
      fillGradient == null &&
      strokeColor == null &&
      paragraphs.isEmpty) {
    return null;
  }

  return PptxShapeElement(
    left: box.x / slideW,
    top: box.y / slideH,
    width: box.cx / slideW,
    height: box.cy / slideH,
    rotationDeg: box.rotDeg,
    presetGeometry: preset,
    fillColor: fillColor,
    fillGradient: fillGradient,
    strokeColor: strokeColor,
    strokeWidthPt: strokeWidthPt,
    verticalAlign: verticalAlign,
    paragraphs: paragraphs,
  );
}

PptxImageElement? _parsePic({
  required XmlElement pic,
  required String slidePath,
  required Map<String, String> rels,
  required Map<String, Uint8List> files,
  required double slideW,
  required double slideH,
  required _XfrmBox Function(_XfrmBox) mapBox,
}) {
  final spPr = _firstChild(pic, 'spPr');
  final xfrmEl = spPr != null ? _firstChild(spPr, 'xfrm') : null;
  final rawBox = xfrmEl != null ? _readXfrm(xfrmEl) : null;
  if (rawBox == null) return null;
  final box = mapBox(rawBox);

  final blip = _firstDescendant(pic, 'blip');
  final rId = blip != null ? _attrByLocalName(blip, 'embed') : null;
  if (rId == null) return null;
  final target = rels[rId];
  if (target == null) return null;
  final resolved = _resolveRelative(slidePath, target);
  final imgBytes = files[resolved];
  if (imgBytes == null || imgBytes.isEmpty) return null;

  return PptxImageElement(
    left: box.x / slideW,
    top: box.y / slideH,
    width: box.cx / slideW,
    height: box.cy / slideH,
    rotationDeg: box.rotDeg,
    bytes: imgBytes,
  );
}

PptxTableElement? _parseTable({
  required XmlElement frame,
  required Map<String, Color> themeColors,
  required double slideW,
  required double slideH,
  required _XfrmBox Function(_XfrmBox) mapBox,
}) {
  final tbl = _firstDescendant(frame, 'tbl');
  if (tbl == null) return null;
  final xfrmEl = _firstChild(frame, 'xfrm');
  final rawBox = xfrmEl != null ? _readXfrm(xfrmEl) : null;
  final box = rawBox != null
      ? mapBox(rawBox)
      : _XfrmBox(
          x: slideW * 0.06,
          y: slideH * 0.22,
          cx: slideW * 0.88,
          cy: slideH * 0.65,
        );

  final rows = <List<PptxTableCell>>[];
  final trList = _childrenByLocalName(tbl, 'tr');
  for (var rIdx = 0; rIdx < trList.length; rIdx++) {
    final tr = trList[rIdx];
    final cells = <PptxTableCell>[];
    for (final tc in _childrenByLocalName(tr, 'tc')) {
      final tcPr = _firstChild(tc, 'tcPr');
      Color? fill;
      if (tcPr != null) {
        final solid = _firstChild(tcPr, 'solidFill');
        if (solid != null) fill = _extractColor(solid, themeColors);
      }
      final buf = StringBuffer();
      Color? textColor;
      bool bold = rIdx == 0;
      double fontSizePt = 13;
      for (final p in _descendantsByLocalName(tc, 'p')) {
        if (buf.isNotEmpty) buf.write('\n');
        for (final r in _childrenByLocalName(p, 'r')) {
          final rPr = _firstChild(r, 'rPr');
          if (rPr != null) {
            final sz = double.tryParse(rPr.getAttribute('sz') ?? '');
            if (sz != null) fontSizePt = (sz / 100.0).clamp(9.0, 28.0);
            if (rPr.getAttribute('b') == '1') bold = true;
            final rSolid = _firstChild(rPr, 'solidFill');
            if (rSolid != null) {
              textColor ??= _extractColor(rSolid, themeColors);
            }
          }
          final t = _firstChild(r, 't');
          if (t != null) buf.write(t.innerText);
        }
      }
      cells.add(
        PptxTableCell(
          text: buf.toString().trim(),
          fillColor: fill,
          textColor: textColor ?? _defaultTextColorForBg(fill),
          bold: bold,
          fontSizePt: fontSizePt,
        ),
      );
    }
    if (cells.isNotEmpty) rows.add(cells);
  }

  if (rows.isEmpty) return null;
  return PptxTableElement(
    left: box.x / slideW,
    top: box.y / slideH,
    width: box.cx / slideW,
    height: box.cy / slideH,
    rotationDeg: box.rotDeg,
    rows: rows,
  );
}

Color _defaultTextColorForBg(Color? bg) {
  if (bg == null) return const Color(0xFF1F2329);
  return bg.computeLuminance() < 0.35
      ? Colors.white
      : const Color(0xFF1F2329);
}

_XfrmBox? _readXfrm(XmlElement xfrm) {
  final off = _firstChild(xfrm, 'off');
  final ext = _firstChild(xfrm, 'ext');
  if (off == null || ext == null) return null;
  final x = double.tryParse(off.getAttribute('x') ?? '');
  final y = double.tryParse(off.getAttribute('y') ?? '');
  final cx = double.tryParse(ext.getAttribute('cx') ?? '');
  final cy = double.tryParse(ext.getAttribute('cy') ?? '');
  if (x == null || y == null || cx == null || cy == null) return null;
  final rotRaw = double.tryParse(xfrm.getAttribute('rot') ?? '') ?? 0;
  return _XfrmBox(x: x, y: y, cx: cx, cy: cy, rotDeg: rotRaw / 60000.0);
}

_XfrmBox? _readChildXfrm(XmlElement xfrm) {
  final off = _firstChild(xfrm, 'chOff');
  final ext = _firstChild(xfrm, 'chExt');
  if (off == null || ext == null) return null;
  final x = double.tryParse(off.getAttribute('x') ?? '');
  final y = double.tryParse(off.getAttribute('y') ?? '');
  final cx = double.tryParse(ext.getAttribute('cx') ?? '');
  final cy = double.tryParse(ext.getAttribute('cy') ?? '');
  if (x == null || y == null || cx == null || cy == null) return null;
  return _XfrmBox(x: x, y: y, cx: cx, cy: cy);
}

_SlideBg? _extractBgFromPath(
  String path,
  Map<String, Uint8List> files,
  Map<String, Color> themeColors,
) {
  final doc = _parseXml(files[path]);
  if (doc == null) return null;
  final rels = _parseRels(files[_relsPathFor(path)]);
  return _extractBgFromDoc(doc, path, rels, files, themeColors);
}

_SlideBg? _extractBgFromDoc(
  XmlDocument doc,
  String docPath,
  Map<String, String> rels,
  Map<String, Uint8List> files,
  Map<String, Color> themeColors,
) {
  final bg = _firstDescendant(doc, 'bg');
  if (bg == null) return null;
  final bgPr = _firstChild(bg, 'bgPr');
  if (bgPr != null) {
    final solid = _firstChild(bgPr, 'solidFill');
    if (solid != null) {
      final c = _extractColor(solid, themeColors);
      if (c != null) return _SlideBg(color: c);
    }
    final grad = _firstChild(bgPr, 'gradFill');
    if (grad != null) {
      final g = _extractGradient(grad, themeColors);
      if (g != null) return _SlideBg(color: g.colors.first, gradient: g);
    }
    final blipFill = _firstChild(bgPr, 'blipFill');
    if (blipFill != null) {
      final blip = _firstDescendant(blipFill, 'blip');
      final rId = blip != null ? _attrByLocalName(blip, 'embed') : null;
      final target = rId != null ? rels[rId] : null;
      if (target != null) {
        final bytes = files[_resolveRelative(docPath, target)];
        if (bytes != null && bytes.isNotEmpty) {
          return _SlideBg(color: Colors.white, image: bytes);
        }
      }
    }
  }
  final bgRef = _firstChild(bg, 'bgRef');
  if (bgRef != null) {
    final c = _extractColor(bgRef, themeColors);
    if (c != null) return _SlideBg(color: c);
  }
  return null;
}

Map<String, Color> _parseThemeColors(Map<String, Uint8List> files) {
  final out = <String, Color>{
    'dk1': const Color(0xFF1F2329),
    'lt1': Colors.white,
    'dk2': const Color(0xFF334155),
    'lt2': const Color(0xFFF1F5F9),
    'tx1': const Color(0xFF1F2329),
    'tx2': const Color(0xFF475569),
    'bg1': Colors.white,
    'bg2': const Color(0xFFF8FAFC),
    'accent1': const Color(0xFF2563EB),
    'accent2': const Color(0xFFEA580C),
    'accent3': const Color(0xFF16A34A),
    'accent4': const Color(0xFF9333EA),
    'accent5': const Color(0xFF0891B2),
    'accent6': const Color(0xFFCA8A04),
  };
  final doc = _parseXml(files['ppt/theme/theme1.xml']);
  if (doc == null) return out;
  final clrScheme = _firstDescendant(doc, 'clrScheme');
  if (clrScheme == null) return out;
  for (final child in clrScheme.childElements) {
    final key = child.name.local;
    final srgb = _firstChild(child, 'srgbClr');
    final sys = _firstChild(child, 'sysClr');
    final hex = srgb?.getAttribute('val') ?? sys?.getAttribute('lastClr');
    final c = _parseHexColor(hex);
    if (c != null) {
      out[key] = c;
      if (key == 'dk1') out['tx1'] = c;
      if (key == 'lt1') out['bg1'] = c;
      if (key == 'dk2') out['tx2'] = c;
      if (key == 'lt2') out['bg2'] = c;
    }
  }
  return out;
}

Color? _extractColor(XmlElement container, Map<String, Color> themeColors) {
  final srgb = _firstChild(container, 'srgbClr');
  if (srgb != null) {
    final base = _parseHexColor(srgb.getAttribute('val'));
    return base != null ? _applyColorMods(base, srgb) : null;
  }
  final scheme = _firstChild(container, 'schemeClr');
  if (scheme != null) {
    final val = scheme.getAttribute('val');
    final base = val != null ? themeColors[val] : null;
    return base != null ? _applyColorMods(base, scheme) : null;
  }
  final sys = _firstChild(container, 'sysClr');
  if (sys != null) {
    return _parseHexColor(sys.getAttribute('lastClr'));
  }
  return null;
}

Color _applyColorMods(Color color, XmlElement clrEl) {
  var result = color;
  final alpha = _firstChild(clrEl, 'alpha');
  if (alpha != null) {
    final v = double.tryParse(alpha.getAttribute('val') ?? '');
    if (v != null) {
      result = result.withValues(alpha: (v / 100000.0).clamp(0.0, 1.0));
    }
  }
  final lumMod = _firstChild(clrEl, 'lumMod');
  final lumOff = _firstChild(clrEl, 'lumOff');
  if (lumMod != null || lumOff != null) {
    final hsl = HSLColor.fromColor(result);
    var l = hsl.lightness;
    if (lumMod != null) {
      final m = double.tryParse(lumMod.getAttribute('val') ?? '');
      if (m != null) l *= (m / 100000.0);
    }
    if (lumOff != null) {
      final o = double.tryParse(lumOff.getAttribute('val') ?? '');
      if (o != null) l += (o / 100000.0);
    }
    result = hsl.withLightness(l.clamp(0.0, 1.0)).toColor();
  }
  return result;
}

LinearGradient? _extractGradient(
  XmlElement gradFill,
  Map<String, Color> themeColors,
) {
  final gsLst = _firstChild(gradFill, 'gsLst');
  if (gsLst == null) return null;
  final stops = <(double, Color)>[];
  for (final gs in _childrenByLocalName(gsLst, 'gs')) {
    final pos = (double.tryParse(gs.getAttribute('pos') ?? '') ?? 0) / 100000.0;
    final c = _extractColor(gs, themeColors);
    if (c != null) stops.add((pos.clamp(0.0, 1.0), c));
  }
  if (stops.length < 2) return null;
  stops.sort((a, b) => a.$1.compareTo(b.$1));
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: stops.map((s) => s.$2).toList(),
    stops: stops.map((s) => s.$1).toList(),
  );
}

Color? _parseHexColor(String? raw) {
  if (raw == null) return null;
  final s = raw.trim().replaceAll('#', '');
  if (s.length == 6) {
    final v = int.tryParse('FF$s', radix: 16);
    return v != null ? Color(v) : null;
  }
  if (s.length == 8) {
    final v = int.tryParse(s, radix: 16);
    return v != null ? Color(v) : null;
  }
  return null;
}

XmlDocument? _parseXml(Uint8List? bytes) {
  if (bytes == null || bytes.isEmpty) return null;
  try {
    return XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
  } catch (_) {
    return null;
  }
}

Map<String, String> _parseRels(Uint8List? bytes) {
  final doc = _parseXml(bytes);
  if (doc == null) return const {};
  final map = <String, String>{};
  for (final rel in _descendantsByLocalName(doc, 'Relationship')) {
    final id = rel.getAttribute('Id');
    final target = rel.getAttribute('Target');
    if (id != null && target != null) {
      map[id] = target;
    }
  }
  return map;
}

String _relsPathFor(String xmlPath) {
  final idx = xmlPath.lastIndexOf('/');
  if (idx < 0) return '_rels/$xmlPath.rels';
  final dir = xmlPath.substring(0, idx);
  final file = xmlPath.substring(idx + 1);
  return '$dir/_rels/$file.rels';
}

String _resolveRelative(String baseFile, String target) {
  if (target.startsWith('/')) return _normPath(target.substring(1));
  final idx = baseFile.lastIndexOf('/');
  final parts = idx < 0
      ? <String>[]
      : baseFile.substring(0, idx).split('/').where((s) => s.isNotEmpty).toList();
  for (final seg in target.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(seg);
    }
  }
  return parts.join('/');
}

String _normPath(String path) =>
    path.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');

XmlElement? _firstChild(XmlElement parent, String localName) {
  for (final c in parent.childElements) {
    if (c.name.local == localName) return c;
  }
  return null;
}

List<XmlElement> _childrenByLocalName(XmlElement parent, String localName) =>
    parent.childElements.where((c) => c.name.local == localName).toList();

XmlElement? _firstDescendant(XmlNode root, String localName) {
  for (final d in root.descendants.whereType<XmlElement>()) {
    if (d.name.local == localName) return d;
  }
  return null;
}

Iterable<XmlElement> _descendantsByLocalName(XmlNode root, String localName) =>
    root.descendants.whereType<XmlElement>().where((e) => e.name.local == localName);

String? _attrByLocalName(XmlElement el, String localName) {
  for (final a in el.attributes) {
    if (a.name.local == localName) return a.value;
  }
  return null;
}
