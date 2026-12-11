// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 纯 Dart OOXML PPTX 高保真视觉解析器：
// 支持：
// · slideMaster / slideLayout / slide 三层背景与非占位装饰图层（遵循 showMasterSp）
// · 主题配色（theme1.xml）+ clrMap / clrMapOvr 深浅主题映射 + tint / shade / lumMod / alpha
// · 占位符（p:ph）坐标与默认文字样式从 layout / master 继承
// · 形状样式引用（p:style 的 fillRef / lnRef / fontRef）、图片填充形状（blipFill）与连接线（cxnSp）
// · 嵌入图片（p:pic）、表格（a:tbl）与组合形状（p:grpSp）坐标变换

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

  /// 返回限制在合理范围内的幻灯片宽高比，缺省时回退为 16:9。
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

/// 形状 / 文本框元素（支持纯色填充、渐变填充、图片填充、描边与富文本）。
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
    this.fillImage,
    this.strokeColor,
    this.strokeWidthPt = 0,
    this.verticalAlign = Alignment.topLeft,
    this.paragraphs = const [],
    this.isLine = false,
  });

  final String presetGeometry;
  final Color? fillColor;
  final LinearGradient? fillGradient;
  final Uint8List? fillImage;
  final Color? strokeColor;
  final double strokeWidthPt;
  final Alignment verticalAlign;
  final List<PptxParagraph> paragraphs;
  final bool isLine;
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

  /// 判断该段落的所有文本片段是否均为空。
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

/// 解析 .pptx 原始字节为高保真视觉 [PptxVisualDeck]；解析失败返回 null。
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
  final baseThemeColors = _parseThemeColors(files);

  // 2. 解析幻灯片尺寸与播放顺序（ppt/presentation.xml）
  double slideW = 12192000; // 默认 16:9 widescreen
  double slideH = 6858000;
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

  // 3. 逐页解析（含 slideMaster -> slideLayout -> slide 三层背景、装饰元素、配色映射与占位符继承）
  final slides = <PptxVisualSlide>[];
  for (var i = 0; i < orderedSlidePaths.length; i++) {
    final slidePath = orderedSlidePaths[i];
    final slideXml = _parseXml(files[slidePath]);
    if (slideXml == null) continue;
    final slideRels = _parseRels(files[_relsPathFor(slidePath)]);

    // 找到关联的 slideLayout 和 slideMaster
    String? layoutPath;
    for (final target in slideRels.values) {
      if (target.contains('slideLayout')) {
        layoutPath = _resolveRelative(slidePath, target);
        break;
      }
    }
    final layoutXml = layoutPath != null ? _parseXml(files[layoutPath]) : null;
    final layoutRels = layoutPath != null
        ? _parseRels(files[_relsPathFor(layoutPath)])
        : const <String, String>{};

    String? masterPath;
    for (final target in layoutRels.values) {
      if (target.contains('slideMaster')) {
        masterPath = _resolveRelative(layoutPath!, target);
        break;
      }
    }
    masterPath ??= files.containsKey('ppt/slideMasters/slideMaster1.xml')
        ? 'ppt/slideMasters/slideMaster1.xml'
        : null;
    final masterXml = masterPath != null ? _parseXml(files[masterPath]) : null;
    final masterRels = masterPath != null
        ? _parseRels(files[_relsPathFor(masterPath)])
        : const <String, String>{};

    // 应用 clrMap（master -> layout override -> slide override）
    final themeColors = Map<String, Color>.from(baseThemeColors);
    if (masterXml != null) {
      _applyClrMap(masterXml, themeColors);
    }
    if (layoutXml != null) {
      _applyClrMapOvr(layoutXml, themeColors);
    }
    _applyClrMapOvr(slideXml, themeColors);

    // 解析背景：slide -> layout -> master -> theme bg1 -> white
    var bg = _extractBgFromDoc(slideXml, slidePath, slideRels, files, themeColors);
    if (bg == null && layoutXml != null && layoutPath != null) {
      bg = _extractBgFromDoc(layoutXml, layoutPath, layoutRels, files, themeColors);
    }
    if (bg == null && masterXml != null && masterPath != null) {
      bg = _extractBgFromDoc(masterXml, masterPath, masterRels, files, themeColors);
    }
    final slideBgColor = bg?.color ?? themeColors['bg1'] ?? Colors.white;

    // 收集占位符模板（master -> layout 覆盖）供本页占位符继承 xfrm / 字体颜色 / 字号
    final phTemplates = <String, _PlaceholderTemplate>{};
    if (masterXml != null) {
      _collectPlaceholders(masterXml, themeColors, slideBgColor, phTemplates);
    }
    if (layoutXml != null) {
      _collectPlaceholders(layoutXml, themeColors, slideBgColor, phTemplates);
    }

    final slideShowMaster = _showMasterSp(slideXml);
    final layoutShowMaster = layoutXml != null ? _showMasterSp(layoutXml) : true;

    final elements = <PptxVisualElement>[];

    // Layer 1: slideMaster 非占位装饰形状与图片
    if (slideShowMaster && layoutShowMaster && masterXml != null && masterPath != null) {
      final masterTree = _firstDescendant(masterXml, 'spTree');
      if (masterTree != null) {
        _parseSpTree(
          spTree: masterTree,
          docPath: masterPath,
          rels: masterRels,
          files: files,
          themeColors: themeColors,
          slideBgColor: slideBgColor,
          slideW: slideW,
          slideH: slideH,
          out: elements,
          skipPlaceholders: true,
        );
      }
    }

    // Layer 2: slideLayout 非占位装饰形状与图片
    if (slideShowMaster && layoutXml != null && layoutPath != null) {
      final layoutTree = _firstDescendant(layoutXml, 'spTree');
      if (layoutTree != null) {
        _parseSpTree(
          spTree: layoutTree,
          docPath: layoutPath,
          rels: layoutRels,
          files: files,
          themeColors: themeColors,
          slideBgColor: slideBgColor,
          slideW: slideW,
          slideH: slideH,
          out: elements,
          skipPlaceholders: true,
        );
      }
    }

    // Layer 3: 本页真实元素
    final spTree = _firstDescendant(slideXml, 'spTree');
    if (spTree != null) {
      _parseSpTree(
        spTree: spTree,
        docPath: slidePath,
        rels: slideRels,
        files: files,
        themeColors: themeColors,
        slideBgColor: slideBgColor,
        slideW: slideW,
        slideH: slideH,
        out: elements,
        phTemplates: phTemplates,
      );
    }

    slides.add(
      PptxVisualSlide(
        index: i + 1,
        backgroundColor: slideBgColor,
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

class _PlaceholderTemplate {
  const _PlaceholderTemplate({
    this.box,
    this.fillColor,
    this.textColor,
    this.fontSizePt,
    this.bold,
    this.textAlign,
  });

  final _XfrmBox? box;
  final Color? fillColor;
  final Color? textColor;
  final double? fontSizePt;
  final bool? bold;
  final TextAlign? textAlign;
}

/// 判断文档根节点是否允许显示母版非占位装饰元素。
bool _showMasterSp(XmlDocument doc) {
  final root = doc.rootElement;
  final attr = root.getAttribute('showMasterSp');
  return attr != '0' && attr != 'false';
}

/// 读取母版中的颜色映射表并更新主题配色映射。
void _applyClrMap(XmlDocument masterDoc, Map<String, Color> colors) {
  final clrMap = _firstDescendant(masterDoc, 'clrMap');
  if (clrMap == null) return;
  _applyClrMapElement(clrMap, colors);
}

/// 应用布局或幻灯片节点上的颜色映射覆盖配置。
void _applyClrMapOvr(XmlDocument doc, Map<String, Color> colors) {
  final ovr = _firstDescendant(doc, 'clrMapOvr');
  if (ovr == null) return;
  final mapping = _firstChild(ovr, 'overrideClrMapping');
  if (mapping != null) {
    _applyClrMapElement(mapping, colors);
  }
}

/// 根据 XML 映射节点将主题色键重定向到目标配色槽位。
void _applyClrMapElement(XmlElement mapEl, Map<String, Color> colors) {
  final snapshot = Map<String, Color>.from(colors);
  for (final key in const [
    'bg1',
    'tx1',
    'bg2',
    'tx2',
    'accent1',
    'accent2',
    'accent3',
    'accent4',
    'accent5',
    'accent6',
  ]) {
    final target = mapEl.getAttribute(key);
    if (target != null && snapshot.containsKey(target)) {
      colors[key] = snapshot[target]!;
    }
  }
}

/// 从母版或版式收集占位符的几何位置与默认文字样式模板。
void _collectPlaceholders(
  XmlDocument doc,
  Map<String, Color> themeColors,
  Color slideBgColor,
  Map<String, _PlaceholderTemplate> out,
) {
  final spTree = _firstDescendant(doc, 'spTree');
  if (spTree == null) return;
  for (final sp in _descendantsByLocalName(spTree, 'sp')) {
    final ph = _firstDescendant(sp, 'ph');
    if (ph == null) continue;
    final type = ph.getAttribute('type') ?? '';
    final idx = ph.getAttribute('idx') ?? '';
    final spPr = _firstChild(sp, 'spPr');
    final xfrmEl = spPr != null ? _firstChild(spPr, 'xfrm') : null;
    final box = xfrmEl != null ? _readXfrm(xfrmEl) : null;

    Color? fill;
    if (spPr != null && _firstChild(spPr, 'noFill') == null) {
      final solid = _firstChild(spPr, 'solidFill');
      if (solid != null) fill = _extractColor(solid, themeColors);
    }

    Color? textColor;
    double? fontSizePt;
    bool? bold;
    TextAlign? textAlign;
    final txBody = _firstChild(sp, 'txBody');
    if (txBody != null) {
      final lstStyle = _firstChild(txBody, 'lstStyle');
      final lvl1 = lstStyle != null ? _firstChild(lstStyle, 'lvl1pPr') : null;
      final defRPr = lvl1 != null ? _firstChild(lvl1, 'defRPr') : null;
      if (lvl1 != null) {
        textAlign = _parseAlgn(lvl1.getAttribute('algn'));
      }
      if (defRPr != null) {
        final sz = double.tryParse(defRPr.getAttribute('sz') ?? '');
        if (sz != null) fontSizePt = (sz / 100.0).clamp(8.0, 96.0);
        final b = defRPr.getAttribute('b');
        if (b != null) bold = b == '1' || b == 'true';
        final solid = _firstChild(defRPr, 'solidFill');
        if (solid != null) textColor = _extractColor(solid, themeColors);
      }
    }

    final tpl = _PlaceholderTemplate(
      box: box,
      fillColor: fill,
      textColor: textColor,
      fontSizePt: fontSizePt,
      bold: bold,
      textAlign: textAlign,
    );
    if (idx.isNotEmpty) {
      out['idx:$idx'] = _mergePlaceholder(out['idx:$idx'], tpl);
    }
    if (type.isNotEmpty) {
      out['type:$type'] = _mergePlaceholder(out['type:$type'], tpl);
    }
  }
}

/// 用覆盖模板的非空属性合并基础占位符模板。
_PlaceholderTemplate _mergePlaceholder(
  _PlaceholderTemplate? base,
  _PlaceholderTemplate over,
) {
  if (base == null) return over;
  return _PlaceholderTemplate(
    box: over.box ?? base.box,
    fillColor: over.fillColor ?? base.fillColor,
    textColor: over.textColor ?? base.textColor,
    fontSizePt: over.fontSizePt ?? base.fontSizePt,
    bold: over.bold ?? base.bold,
    textAlign: over.textAlign ?? base.textAlign,
  );
}

/// 递归遍历形状树（含组合形状），解析其中的形状、连接线、图片与表格元素。
void _parseSpTree({
  required XmlElement spTree,
  required String docPath,
  required Map<String, String> rels,
  required Map<String, Uint8List> files,
  required Map<String, Color> themeColors,
  required Color slideBgColor,
  required double slideW,
  required double slideH,
  required List<PptxVisualElement> out,
  Map<String, _PlaceholderTemplate>? phTemplates,
  bool skipPlaceholders = false,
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
      if (skipPlaceholders && _firstDescendant(node, 'ph') != null) {
        continue;
      }
      final el = _parseShape(
        sp: node,
        docPath: docPath,
        rels: rels,
        files: files,
        themeColors: themeColors,
        slideBgColor: slideBgColor,
        slideW: slideW,
        slideH: slideH,
        mapBox: mapBox,
        phTemplates: phTemplates,
        isDecorativeLayer: skipPlaceholders,
      );
      if (el != null) out.add(el);
    } else if (name == 'cxnSp') {
      final el = _parseConnector(
        cxn: node,
        themeColors: themeColors,
        slideW: slideW,
        slideH: slideH,
        mapBox: mapBox,
      );
      if (el != null) out.add(el);
    } else if (name == 'pic') {
      final el = _parsePic(
        pic: node,
        docPath: docPath,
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
        docPath: docPath,
        rels: rels,
        files: files,
        themeColors: themeColors,
        slideBgColor: slideBgColor,
        slideW: slideW,
        slideH: slideH,
        out: out,
        phTemplates: phTemplates,
        skipPlaceholders: skipPlaceholders,
        groupOuter: mappedOuter,
        groupChildSpace: chBox ?? outerRaw ?? groupChildSpace,
      );
    }
  }
}

/// 解析连接线形状（cxnSp）的位置、旋转角度与描边样式。
PptxShapeElement? _parseConnector({
  required XmlElement cxn,
  required Map<String, Color> themeColors,
  required double slideW,
  required double slideH,
  required _XfrmBox Function(_XfrmBox) mapBox,
}) {
  final spPr = _firstChild(cxn, 'spPr');
  final xfrmEl = spPr != null ? _firstChild(spPr, 'xfrm') : null;
  final rawBox = xfrmEl != null ? _readXfrm(xfrmEl) : null;
  if (rawBox == null) return null;
  final box = mapBox(rawBox);

  Color? strokeColor;
  double strokeWidthPt = 1.0;
  final ln = spPr != null ? _firstChild(spPr, 'ln') : null;
  if (ln != null && _firstChild(ln, 'noFill') == null) {
    final lnSolid = _firstChild(ln, 'solidFill');
    if (lnSolid != null) {
      strokeColor = _extractColor(lnSolid, themeColors);
    }
    final wEmu = double.tryParse(ln.getAttribute('w') ?? '') ?? 12700;
    strokeWidthPt = (wEmu / 12700.0).clamp(0.75, 8.0);
  }
  if (strokeColor == null) {
    final style = _firstChild(cxn, 'style');
    final lnRef = style != null ? _firstChild(style, 'lnRef') : null;
    if (lnRef != null && (int.tryParse(lnRef.getAttribute('idx') ?? '0') ?? 0) > 0) {
      strokeColor = _extractColor(lnRef, themeColors);
    }
  }
  if (strokeColor == null) return null;

  return PptxShapeElement(
    left: box.x / slideW,
    top: box.y / slideH,
    width: (box.cx / slideW).clamp(0.002, 2.0),
    height: (box.cy / slideH).clamp(0.002, 2.0),
    rotationDeg: box.rotDeg,
    strokeColor: strokeColor,
    strokeWidthPt: strokeWidthPt,
    isLine: true,
  );
}

/// 解析单个形状（sp），结合占位符模板继承生成填充、描边与富文本段落。
PptxShapeElement? _parseShape({
  required XmlElement sp,
  required String docPath,
  required Map<String, String> rels,
  required Map<String, Uint8List> files,
  required Map<String, Color> themeColors,
  required Color slideBgColor,
  required double slideW,
  required double slideH,
  required _XfrmBox Function(_XfrmBox) mapBox,
  Map<String, _PlaceholderTemplate>? phTemplates,
  bool isDecorativeLayer = false,
}) {
  final spPr = _firstChild(sp, 'spPr');
  final xfrmEl = spPr != null ? _firstChild(spPr, 'xfrm') : null;
  final rawBox = xfrmEl != null ? _readXfrm(xfrmEl) : null;

  final ph = _firstDescendant(sp, 'ph');
  final phType = ph?.getAttribute('type') ?? '';
  final phIdx = ph?.getAttribute('idx') ?? '';
  final tpl = (phIdx.isNotEmpty && phTemplates != null
          ? phTemplates['idx:$phIdx']
          : null) ??
      (phType.isNotEmpty && phTemplates != null
          ? phTemplates['type:$phType']
          : null);

  _XfrmBox? box = rawBox != null ? mapBox(rawBox) : tpl?.box;
  if (box == null) {
    if (isDecorativeLayer) return null;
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

  final prstGeom = spPr != null ? _firstChild(spPr, 'prstGeom') : null;
  final preset = prstGeom?.getAttribute('prst') ?? 'rect';

  // 填充：显式 solidFill / gradFill / blipFill -> style.fillRef -> placeholder fill
  final styleEl = _firstChild(sp, 'style');
  Color? fillColor;
  LinearGradient? fillGradient;
  Uint8List? fillImage;
  final explicitNoFill = spPr != null && _firstChild(spPr, 'noFill') != null;

  if (spPr != null && !explicitNoFill) {
    final solid = _firstChild(spPr, 'solidFill');
    if (solid != null) {
      fillColor = _extractColor(solid, themeColors);
    } else {
      final grad = _firstChild(spPr, 'gradFill');
      if (grad != null) {
        fillGradient = _extractGradient(grad, themeColors);
      } else {
        final blipFill = _firstChild(spPr, 'blipFill');
        if (blipFill != null) {
          final blip = _firstDescendant(blipFill, 'blip');
          final rId = blip != null ? _attrByLocalName(blip, 'embed') : null;
          final target = rId != null ? rels[rId] : null;
          if (target != null) {
            fillImage = files[_resolveRelative(docPath, target)];
          }
        }
      }
    }
  }
  if (!explicitNoFill &&
      fillColor == null &&
      fillGradient == null &&
      fillImage == null) {
    final fillRef = styleEl != null ? _firstChild(styleEl, 'fillRef') : null;
    final fillIdx = int.tryParse(fillRef?.getAttribute('idx') ?? '0') ?? 0;
    if (fillRef != null && fillIdx > 0) {
      fillColor = _extractColor(fillRef, themeColors);
    }
    fillColor ??= tpl?.fillColor;
  }

  // 边框描边：显式 ln -> style.lnRef
  Color? strokeColor;
  double strokeWidthPt = 0;
  final ln = spPr != null ? _firstChild(spPr, 'ln') : null;
  final explicitNoLn = ln != null && _firstChild(ln, 'noFill') != null;
  if (ln != null && !explicitNoLn) {
    final lnSolid = _firstChild(ln, 'solidFill');
    if (lnSolid != null) {
      strokeColor = _extractColor(lnSolid, themeColors);
      final wEmu = double.tryParse(ln.getAttribute('w') ?? '') ?? 12700;
      strokeWidthPt = (wEmu / 12700.0).clamp(0.5, 8.0);
    }
  }
  if (!explicitNoLn && strokeColor == null) {
    final lnRef = styleEl != null ? _firstChild(styleEl, 'lnRef') : null;
    final lnIdx = int.tryParse(lnRef?.getAttribute('idx') ?? '0') ?? 0;
    if (lnRef != null && lnIdx > 0) {
      strokeColor = _extractColor(lnRef, themeColors);
      if (strokeColor != null) strokeWidthPt = 1.0;
    }
  }

  // 文本内容（装饰母版层若有文字也保留，例如页眉/Logo文字，但忽略空占位提示文字）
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

    final defaultPt = tpl?.fontSizePt ??
        switch (phType) {
          'title' || 'ctrTitle' => 34.0,
          'subTitle' => 20.0,
          _ => 16.0,
        };
    final defaultBold =
        tpl?.bold ?? (phType == 'title' || phType == 'ctrTitle');

    // 默认字色优先级：style.fontRef -> placeholder.textColor -> 根据形状填充色/幻灯片底色自动反差
    Color? styleFontColor;
    final fontRef = styleEl != null ? _firstChild(styleEl, 'fontRef') : null;
    if (fontRef != null) {
      styleFontColor = _extractColor(fontRef, themeColors);
    }
    final effectiveBg = fillColor ?? fillGradient?.colors.first ?? slideBgColor;
    final defaultColor = styleFontColor ??
        tpl?.textColor ??
        _defaultTextColorForBg(effectiveBg);

    var autoNumIdx = 1;
    for (final p in _childrenByLocalName(txBody, 'p')) {
      final pPr = _firstChild(p, 'pPr');
      final textAlign = _parseAlgn(pPr?.getAttribute('algn')) ??
          tpl?.textAlign ??
          ((phType == 'ctrTitle' || phType == 'subTitle')
              ? TextAlign.center
              : TextAlign.left);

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
          final bold =
              bAttr != null ? (bAttr == '1' || bAttr == 'true') : defaultBold;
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

  if (fillColor == null &&
      fillGradient == null &&
      fillImage == null &&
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
    fillImage: fillImage,
    strokeColor: strokeColor,
    strokeWidthPt: strokeWidthPt,
    verticalAlign: verticalAlign,
    paragraphs: paragraphs,
  );
}

/// 将 OOXML 段落对齐属性值转换为 Flutter 的 [TextAlign]。
TextAlign? _parseAlgn(String? algn) => switch (algn) {
      'ctr' => TextAlign.center,
      'r' => TextAlign.right,
      'l' => TextAlign.left,
      'just' => TextAlign.justify,
      _ => null,
    };

/// 解析嵌入图片元素（pic）的坐标盒并提取关联媒体字节。
PptxImageElement? _parsePic({
  required XmlElement pic,
  required String docPath,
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
  final resolved = _resolveRelative(docPath, target);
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

/// 解析图形框内的表格（a:tbl）及其单元格文本、字号与填充色。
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

/// 根据背景色亮度自动选择高对比度的默认文字颜色。
Color _defaultTextColorForBg(Color? bg) {
  if (bg == null) return const Color(0xFF1F2329);
  return bg.computeLuminance() < 0.35
      ? Colors.white
      : const Color(0xFF1F2329);
}

/// 读取 xfrm 节点中的偏移坐标、尺寸（EMU）与旋转角度。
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

/// 读取组合形状内部的子坐标系原点与宽高（chOff / chExt）。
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

/// 从文档背景节点提取纯色、渐变或图片背景。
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

/// 解析主题配色方案（theme1.xml）并生成带默认回退的主题色表。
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

/// 从颜色容器节点提取 sRGB、主题色或系统色并应用色彩修饰。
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
    final base = _parseHexColor(sys.getAttribute('lastClr'));
    return base != null ? _applyColorMods(base, sys) : null;
  }
  return null;
}

/// 按 tint、shade、alpha 与亮度修饰子节点调整基础颜色。
Color _applyColorMods(Color color, XmlElement clrEl) {
  var result = color;
  final tint = _firstChild(clrEl, 'tint');
  if (tint != null) {
    final v = double.tryParse(tint.getAttribute('val') ?? '');
    if (v != null) {
      final f = (v / 100000.0).clamp(0.0, 1.0);
      result = Color.fromARGB(
        (result.a * 255).round(),
        ((result.r * 255) * f + 255 * (1 - f)).round().clamp(0, 255),
        ((result.g * 255) * f + 255 * (1 - f)).round().clamp(0, 255),
        ((result.b * 255) * f + 255 * (1 - f)).round().clamp(0, 255),
      );
    }
  }
  final shade = _firstChild(clrEl, 'shade');
  if (shade != null) {
    final v = double.tryParse(shade.getAttribute('val') ?? '');
    if (v != null) {
      final f = (v / 100000.0).clamp(0.0, 1.0);
      result = Color.fromARGB(
        (result.a * 255).round(),
        ((result.r * 255) * f).round().clamp(0, 255),
        ((result.g * 255) * f).round().clamp(0, 255),
        ((result.b * 255) * f).round().clamp(0, 255),
      );
    }
  }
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

/// 解析渐变填充（gradFill）中的色标列表并构造线性渐变对象。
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

/// 将 6 位或 8 位十六进制颜色字符串解析为 [Color]。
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

/// 将 UTF-8 字节数组安全解码并解析为 XML 文档。
XmlDocument? _parseXml(Uint8List? bytes) {
  if (bytes == null || bytes.isEmpty) return null;
  try {
    return XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
  } catch (_) {
    return null;
  }
}

/// 解析 `.rels` 关系表 XML，返回关系 ID 到目标路径的映射。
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

/// 根据部件 XML 路径推算其对应的 `_rels` 关系文件路径。
String _relsPathFor(String xmlPath) {
  final idx = xmlPath.lastIndexOf('/');
  if (idx < 0) return '_rels/$xmlPath.rels';
  final dir = xmlPath.substring(0, idx);
  final file = xmlPath.substring(idx + 1);
  return '$dir/_rels/$file.rels';
}

/// 基于基准文件路径解析相对或根路径目标为规范化压缩包路径。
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

/// 统一路径分隔符为正斜杠并移除前导斜杠。
String _normPath(String path) =>
    path.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');

/// 查找父元素下第一个匹配局部名称的直接子元素。
XmlElement? _firstChild(XmlElement parent, String localName) {
  for (final c in parent.childElements) {
    if (c.name.local == localName) return c;
  }
  return null;
}

/// 返回父元素下所有匹配局部名称的直接子元素列表。
List<XmlElement> _childrenByLocalName(XmlElement parent, String localName) =>
    parent.childElements.where((c) => c.name.local == localName).toList();

/// 在节点子树中查找第一个匹配局部名称的后代元素。
XmlElement? _firstDescendant(XmlNode root, String localName) {
  for (final d in root.descendants.whereType<XmlElement>()) {
    if (d.name.local == localName) return d;
  }
  return null;
}

/// 遍历节点子树中所有匹配局部名称的后代元素。
Iterable<XmlElement> _descendantsByLocalName(XmlNode root, String localName) =>
    root.descendants.whereType<XmlElement>().where((e) => e.name.local == localName);

/// 按局部名称读取元素上的属性值，忽略命名空间前缀。
String? _attrByLocalName(XmlElement el, String localName) {
  for (final a in el.attributes) {
    if (a.name.local == localName) return a.value;
  }
  return null;
}
