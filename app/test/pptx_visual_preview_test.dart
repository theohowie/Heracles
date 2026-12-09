import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heracles/theme/app_theme.dart';
import 'package:heracles/widgets/file_preview_body.dart';
import 'package:heracles/widgets/pptx_slide_parser.dart';

// 1x1 蓝色 PNG
final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

Uint8List _buildSamplePptxBytes() {
  final archive = Archive();

  void addUtf8(String name, String content) {
    final data = utf8.encode(content);
    archive.addFile(ArchiveFile(name, data.length, data));
  }

  addUtf8(
    'ppt/presentation.xml',
    '''<?xml version="1.0" encoding="UTF-8"?>
<p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"
                xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <p:sldIdLst>
    <p:sldId id="256" r:id="rId1"/>
  </p:sldIdLst>
  <p:sldSz cx="12192000" cy="6858000"/>
</p:presentation>''',
  );

  addUtf8(
    'ppt/_rels/presentation.xml.rels',
    '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/>
</Relationships>''',
  );

  addUtf8(
    'ppt/slides/_rels/slide1.xml.rels',
    '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rIdImg1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image1.png"/>
</Relationships>''',
  );

  archive.addFile(ArchiveFile('ppt/media/image1.png', _tinyPng.length, _tinyPng));

  addUtf8(
    'ppt/slides/slide1.xml',
    '''<?xml version="1.0" encoding="UTF-8"?>
<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"
       xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"
       xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <p:cSld>
    <p:bg>
      <p:bgPr>
        <a:solidFill><a:srgbClr val="F8FAFC"/></a:solidFill>
      </p:bgPr>
    </p:bg>
    <p:spTree>
      <p:sp>
        <p:nvSpPr><p:cNvPr id="2" name="Title"/><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>
        <p:spPr>
          <a:xfrm><a:off x="609600" y="457200"/><a:ext cx="10972800" cy="1143000"/></a:xfrm>
          <a:prstGeom prst="roundRect"/>
          <a:solidFill><a:srgbClr val="111827"/></a:solidFill>
        </p:spPr>
        <p:txBody>
          <a:bodyPr anchor="ctr"/>
          <a:p>
            <a:pPr algn="ctr"/>
            <a:r>
              <a:rPr sz="3200" b="1"><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill></a:rPr>
              <a:t>Heracles 架构汇报</a:t>
            </a:r>
          </a:p>
        </p:txBody>
      </p:sp>
      <p:pic>
        <p:spPr>
          <a:xfrm><a:off x="609600" y="2000000"/><a:ext cx="3000000" cy="2000000"/></a:xfrm>
        </p:spPr>
        <p:blipFill><a:blip r:embed="rIdImg1"/></p:blipFill>
      </p:pic>
      <p:graphicFrame>
        <p:xfrm><a:off x="4000000" y="2000000"/><a:ext cx="7000000" cy="2200000"/></p:xfrm>
        <a:graphic><a:graphicData>
          <a:tbl>
            <a:tr><a:tc><a:txBody><a:p><a:r><a:t>模块</a:t></a:r></a:p></a:txBody></a:tc>
                  <a:tc><a:txBody><a:p><a:r><a:t>状态</a:t></a:r></a:p></a:txBody></a:tc></a:tr>
            <a:tr><a:tc><a:txBody><a:p><a:r><a:t>内核</a:t></a:r></a:p></a:txBody></a:tc>
                  <a:tc><a:txBody><a:p><a:r><a:t>已验证</a:t></a:r></a:p></a:txBody></a:tc></a:tr>
          </a:tbl>
        </a:graphicData></a:graphic>
      </p:graphicFrame>
    </p:spTree>
  </p:cSld>
</p:sld>''',
  );

  final encoded = ZipEncoder().encode(archive)!;
  return Uint8List.fromList(encoded);
}

void main() {
  test('parsePptxVisualDeck extracts slide ratio, background, shapes, images, and tables', () {
    final deck = parsePptxVisualDeck(_buildSamplePptxBytes());
    expect(deck, isNotNull);
    expect(deck!.aspectRatio, closeTo(16 / 9, 0.01));
    expect(deck.slides.length, 1);

    final slide = deck.slides.first;
    expect(slide.backgroundColor, const Color(0xFFF8FAFC));
    expect(slide.elements.length, 3);

    final shape = slide.elements[0] as PptxShapeElement;
    expect(shape.presetGeometry, 'roundRect');
    expect(shape.fillColor, const Color(0xFF111827));
    expect(shape.paragraphs.single.runs.single.text, 'Heracles 架构汇报');
    expect(shape.paragraphs.single.runs.single.fontSizePt, 32.0);
    expect(shape.paragraphs.single.runs.single.bold, isTrue);

    final img = slide.elements[1] as PptxImageElement;
    expect(img.bytes, _tinyPng);

    final table = slide.elements[2] as PptxTableElement;
    expect(table.rows.length, 2);
    expect(table.rows[0][0].text, '模块');
    expect(table.rows[1][1].text, '已验证');
  });

  testWidgets('FilePreviewBody renders PPTX as visual PDF-style slide page with 1 / 1 footer', (tester) async {
    final deck = parsePptxVisualDeck(_buildSamplePptxBytes())!;
    final data = FilePreviewData(
      path: '/ws/demo.pptx',
      name: 'demo.pptx',
      kind: PreviewFileKind.slides,
      pptxDeck: deck,
    );

    await tester.pumpWidget(
      HueScope(
        hue: Hue.lightHue,
        child: MaterialApp(
          theme: buildHeraclesTheme(dark: false),
          home: Scaffold(
            body: SingleChildScrollView(
              child: FilePreviewBody(
                data: data,
                showCode: false,
                fullscreen: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey<String>('pptx-visual-slide-1')), findsOneWidget);
    expect(find.byType(AspectRatio), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    expect(find.text('1 / 1'), findsOneWidget);
    expect(find.textContaining('Heracles 架构汇报'), findsOneWidget);
  });

  test('parsePptxVisualDeck inherits slideMaster dark clrMap, decorative banner, and style fillRef', () {
    final archive = Archive();
    void addUtf8(String name, String content) {
      final data = utf8.encode(content);
      archive.addFile(ArchiveFile(name, data.length, data));
    }

    addUtf8(
      'ppt/theme/theme1.xml',
      '''<?xml version="1.0" encoding="UTF-8"?>
<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
  <a:themeElements><a:clrScheme name="Dark">
    <a:dk1><a:srgbClr val="0F172A"/></a:dk1>
    <a:lt1><a:srgbClr val="FFFFFF"/></a:lt1>
    <a:accent1><a:srgbClr val="38BDF8"/></a:accent1>
  </a:clrScheme></a:themeElements>
</a:theme>''',
    );
    addUtf8(
      'ppt/slideMasters/slideMaster1.xml',
      '''<?xml version="1.0" encoding="UTF-8"?>
<p:sldMaster xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"
             xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
  <p:cSld>
    <p:spTree>
      <p:sp>
        <p:nvSpPr><p:cNvPr id="9" name="TopBanner"/><p:nvPr/></p:nvSpPr>
        <p:spPr>
          <a:xfrm><a:off x="0" y="0"/><a:ext cx="12192000" cy="400000"/></a:xfrm>
          <a:solidFill><a:schemeClr val="accent1"/></a:solidFill>
        </p:spPr>
      </p:sp>
    </p:spTree>
  </p:cSld>
  <p:clrMap bg1="dk1" tx1="lt1" bg2="dk2" tx2="lt2" accent1="accent1"/>
</p:sldMaster>''',
    );
    addUtf8(
      'ppt/slides/slide1.xml',
      '''<?xml version="1.0" encoding="UTF-8"?>
<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"
       xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
  <p:cSld><p:spTree>
    <p:sp>
      <p:nvSpPr><p:cNvPr id="2" name="Card"/><p:nvPr/></p:nvSpPr>
      <p:spPr><a:xfrm><a:off x="1000000" y="1500000"/><a:ext cx="5000000" cy="2000000"/></a:xfrm></p:spPr>
      <p:style>
        <a:fillRef idx="1"><a:schemeClr val="accent1"/></a:fillRef>
        <a:fontRef idx="minor"><a:schemeClr val="lt1"/></a:fontRef>
      </p:style>
      <p:txBody><a:p><a:r><a:t>深色主题卡片</a:t></a:r></a:p></p:txBody>
    </p:sp>
  </p:spTree></p:cSld>
</p:sld>''',
    );

    final deck = parsePptxVisualDeck(Uint8List.fromList(ZipEncoder().encode(archive)!));
    expect(deck, isNotNull);
    final slide = deck!.slides.single;
    // 深色主题 clrMap bg1="dk1" 生效，不再是纯白底
    expect(slide.backgroundColor, const Color(0xFF0F172A));
    // 包含母版装饰条 + 本页 style.fillRef 卡片
    expect(slide.elements.length, 2);
    final banner = slide.elements[0] as PptxShapeElement;
    expect(banner.fillColor, const Color(0xFF38BDF8));
    final card = slide.elements[1] as PptxShapeElement;
    expect(card.fillColor, const Color(0xFF38BDF8));
    expect(card.paragraphs.single.runs.single.color, Colors.white);
  });
}
