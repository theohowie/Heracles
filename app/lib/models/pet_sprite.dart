// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 像素风桌面宠物模型、4 套 Heracles 专属内置形象与无抗锯齿像素渲染器。

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 一只像素风桌面宠物（支持 8x8 ~ 24x24 任意正方形/矩形像素网格）。
class PetSprite {
  const PetSprite({
    required this.id,
    required this.name,
    required this.palette,
    required this.idle,
    required this.walk1,
    required this.walk2,
    required this.drag,
    this.tap = const <String>[],
    this.fall = const <String>[],
    this.celebrate = const <String>[],
    this.isCustom = false,
  });

  final String id;
  final String name;
  final Map<String, Color?> palette;
  final List<String> idle;
  final List<String> walk1;
  final List<String> walk2;
  final List<String> drag;
  final List<String> tap;
  final List<String> fall;
  final List<String> celebrate;
  final bool isCustom;

  /// 按动作名称获取对应帧像素网格，缺失时回退至待机或相近帧。
  List<String> frameOf(String frameName) => switch (frameName) {
        'walk1' => walk1.isNotEmpty ? walk1 : idle,
        'walk2' => walk2.isNotEmpty ? walk2 : idle,
        'drag' => drag.isNotEmpty ? drag : idle,
        'tap' => tap.isNotEmpty ? tap : idle,
        'fall' => fall.isNotEmpty ? fall : (drag.isNotEmpty ? drag : idle),
        'celebrate' =>
          celebrate.isNotEmpty ? celebrate : (tap.isNotEmpty ? tap : idle),
        _ => idle,
      };

  /// 将宠物模型序列化为 JSON 映射。
  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'name': name,
        'isCustom': isCustom,
        'palette': <String, String?>{
          for (final e in palette.entries)
            e.key: e.value == null ? null : _colorToHex(e.value!),
        },
        'idle': idle,
        'walk1': walk1,
        'walk2': walk2,
        'drag': drag,
        if (tap.isNotEmpty) 'tap': tap,
        if (fall.isNotEmpty) 'fall': fall,
        if (celebrate.isNotEmpty) 'celebrate': celebrate,
      };

  /// 将 [Color] 转为 `#RRGGBB` 十六进制颜色串。
  static String _colorToHex(Color c) {
    final argb = c.toARGB32();
    final rgb = argb & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  /// 解析十六进制颜色串或透明标识为 [Color]。
  static Color? _parseHexColor(Object? raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    if (s.isEmpty || s.toLowerCase() == 'transparent') return null;
    final cleaned = s.startsWith('#') ? s.substring(1) : s;
    if (cleaned.length == 6) {
      final v = int.tryParse('FF$cleaned', radix: 16);
      return v == null ? null : Color(v);
    }
    if (cleaned.length == 8) {
      final v = int.tryParse(cleaned, radix: 16);
      return v == null ? null : Color(v);
    }
    return null;
  }

  /// 解析并过滤非空像素行字符串列表。
  static List<String> _parseRows(Object? raw) {
    if (raw is! List) return const <String>[];
    return raw.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
  }

  /// 从 JSON 映射解析宠物模型，字段缺失或无效时返回 null。
  static PetSprite? fromJson(Map<String, dynamic> m, {bool? forceCustom}) {
    final id = (m['id'] ?? '').toString().trim();
    final name = (m['name'] ?? '').toString().trim();
    final idle = _parseRows(m['idle']);
    if (id.isEmpty || name.isEmpty || idle.isEmpty) return null;
    final rawPal = m['palette'];
    if (rawPal is! Map) return null;
    final palette = <String, Color?>{'.': null};
    for (final entry in rawPal.entries) {
      final k = entry.key.toString();
      if (k.length != 1) continue;
      palette[k] = k == '.' ? null : _parseHexColor(entry.value);
    }
    final walk1 = _parseRows(m['walk1']);
    final walk2 = _parseRows(m['walk2']);
    final drag = _parseRows(m['drag']);
    final tap = _parseRows(m['tap']);
    final fall = _parseRows(m['fall']);
    final celebrate = _parseRows(m['celebrate']);
    return PetSprite(
      id: id,
      name: name,
      palette: palette,
      idle: idle,
      walk1: walk1.isNotEmpty ? walk1 : idle,
      walk2: walk2.isNotEmpty ? walk2 : idle,
      drag: drag.isNotEmpty ? drag : idle,
      tap: tap,
      fall: fall,
      celebrate: celebrate,
      isCustom: forceCustom ?? (m['isCustom'] == true),
    );
  }

  /// 从 `create_pet_sprite` 工具返回的 JSON 字符串解析出新创建的自定义宠物。
  static PetSprite? tryParseFromToolResult(String? rawResult) {
    if (rawResult == null || rawResult.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(rawResult);
      if (decoded is! Map) return null;
      if (decoded['ok'] != true) return null;
      if (decoded['action'] != 'pet_sprite_created') return null;
      final spriteMap = decoded['sprite'];
      if (spriteMap is! Map) return null;
      return fromJson(
        Map<String, dynamic>.from(spriteMap),
        forceCustom: true,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 4 套 Heracles 专属内置像素风宠物（默认：大力神赫拉克勒斯）。
const List<PetSprite> kBuiltinPetSprites = <PetSprite>[
  // 1. 大力神赫拉克勒斯（20x20：尼米亚雄狮头盔 + 肌肉胸甲 + 扛肩巨型橄榄木大棒）
  PetSprite(
    id: 'heracles',
    name: '大力神赫拉克勒斯',
    palette: <String, Color?>{
      '.': null,
      'k': Color(0xFF111827),
      'm': Color(0xFF92400E),
      'g': Color(0xFFD97706),
      'y': Color(0xFFFBBF24),
      's': Color(0xFFF59E6C),
      'd': Color(0xFFC2714F),
      'b': Color(0xFF3F2316),
      'c': Color(0xFF78350F),
      'l': Color(0xFFA16207),
      'w': Color(0xFFF9FAFB),
      'p': Color(0xFF374151),
    },
    idle: <String>[
      '.....kk..kk....kk...',
      '....kggkkggk..kcck..',
      '...kggmggmggkkclck..',
      '..kggmggggmggkclck..',
      '..kmmgssssgmmkcck...',
      '..kmgbskksbgmkcck...',
      '..kmgssssssgmkck....',
      '..kmmgbbbbgmmkck....',
      '.kkmmksssskmmkck....',
      'kggkssdsdssdskck....',
      'kgkksddddddsskyk....',
      'kpkksdssssdssksk....',
      '.kkkyyyyyyyyykkk....',
      '..kkwwwwwwwwwwk.....',
      '..kpwwkwwwwkwwk.....',
      '...ksskk..kkssk.....',
      '...kssk....kssk.....',
      '...kyyk....kyyk.....',
      '..kgggk....kgggk....',
      '..kkkkk....kkkkk....',
    ],
    walk1: <String>[
      '.....kk..kk.....kk..',
      '....kggkkggk...kcck.',
      '...kggmggmggk.kclck.',
      '..kggmggggmggkkclck.',
      '..kmmgssssgmmkkcck..',
      '..kmgbskksbgmkcck...',
      '..kmgssssssgmkck....',
      '..kmmgbbbbgmmkck....',
      '.kkmmksssskmmkck....',
      'kggkssdsdssdskck....',
      'kgkksddddddsskyk....',
      'kpkksdssssdssksk....',
      '.kkkyyyyyyyyykkk....',
      '..kkwwwwwwwwwwk.....',
      '.kppwwkwwwwkwwk.....',
      '..ksskk....kkssk....',
      '..kssk......kssk....',
      '..kyyk......kyyk....',
      '.kgggk......kgggk...',
      '.kkkkk......kkkkk...',
    ],
    walk2: <String>[
      '.....kk..kk....kk...',
      '....kggkkggk..kcck..',
      '...kggmggmggkkclck..',
      '..kggmggggmggkclck..',
      '..kmmgssssgmmkcck...',
      '..kmgbskksbgmkcck...',
      '..kmgssssssgmkck....',
      '..kmmgbbbbgmmkck....',
      '..kmmksssskmmkck....',
      '.kggkssdsdssdskk....',
      '.kgkksddddddssyk....',
      '..kkksdssssdsssk....',
      '..kkyyyyyyyyykkk....',
      '...kwwwwwwwwwwk.....',
      '...kwwkwwwwkwwk.....',
      '....ksskkkkssk......',
      '....kssk..kssk......',
      '....kyyk..kyyk......',
      '...kgggk..kgggk.....',
      '...kkkkk..kkkkk.....',
    ],
    drag: <String>[
      '.....kk..kk......kk.',
      '....kggkkggk....kcck',
      '...kggmggmggk..kclck',
      '..kggmggggmggkkclck.',
      '..kmmgssssgmmkkcck..',
      '..kmgbskksbgmkcck...',
      '..kmgssssssgmkck....',
      '..kmmgbbbbgmmkck....',
      'kk.mmksssskmmkyk....',
      'ksgkssdsdssdsksk....',
      'kykksddddddsskkk....',
      '.kkksdssssdssk......',
      '..kkyyyyyyyyyk......',
      '..kkwwwwwwwwwwk.....',
      '...kwwkwwwwkwwk.....',
      '...kssk....kssk.....',
      '..kssk......kssk....',
      '..kyyk......kyyk....',
      '..kggk......kggk....',
      '....................',
    ],
    tap: <String>[
      '.....kk..kk....kk...',
      '....kggkkggk..kcck..',
      '...kggmggmggkkclck..',
      '..kggmggggmggkclck..',
      '..kmmgssssgmmkcck...',
      '..kmgbskksbgmkcck...',
      '..kmgsswwssgmkck....',
      '..kmmgbbbbgmmkck....',
      'kk.mmksssskmmkck....',
      'ksgkssdsdssdskck....',
      'kykksddddddsskyk....',
      '.kkksdssssdssksk....',
      '..kkyyyyyyyyykkk....',
      '..kkwwwwwwwwwwk.....',
      '..kpwwkwwwwkwwk.....',
      '...ksskk..kkssk.....',
      '...kssk....kssk.....',
      '...kyyk....kyyk.....',
      '..kgggk....kgggk....',
      '..kkkkk....kkkkk....',
    ],
    fall: <String>[
      '.....kk..kk....kk...',
      '....kggkkggk..kcck..',
      '...kggmggmggkkclck..',
      '..kggmggggmggkclck..',
      '..kmmgssssgmmkcck...',
      '.kkmgbskksbgmkcck...',
      'kskmgssssssgmkck....',
      'kykmmgbbbbgmmkck....',
      '.kkmmksssskmmkyk....',
      '..kkssdsdssdsksk....',
      '...ksddddddsskkk....',
      '...ksdssssdssk......',
      '...kyyyyyyyyyk......',
      '..kkwwwwwwwwwwk.....',
      '..kwwkwwwwkwwk......',
      '..kssk....kssk......',
      '.kssk......kssk.....',
      '.kyyk......kyyk.....',
      '.kggk......kggk.....',
      '....................',
    ],
    celebrate: <String>[
      '..............kk....',
      '.....kk..kk..kcck...',
      '....kggkkggkkclck...',
      '...kggmggmggkclck...',
      '..kggmggggmggkcck...',
      '..kmmgssssgmmkck....',
      'kkkmgbskksbgmkck....',
      'ksgmgsswwssgmkyk....',
      'kykmmgbbbbgmmksk....',
      '.kkmmksssskmmkkk....',
      '..kkssdsdssdsk......',
      '...ksddddddssk......',
      '...ksdssssdssk......',
      '...kyyyyyyyyyk......',
      '...kwwwwwwwwwwk.....',
      '...kwwkwwwwkwwk.....',
      '...kssk....kssk.....',
      '...kyyk....kyyk.....',
      '..kgggk....kgggk....',
      '....................',
    ],
  ),

  // 2. 尼米亚雄狮（16x16：赫拉克勒斯第一功绩伙伴）
  PetSprite(
    id: 'lion',
    name: '尼米亚雄狮',
    palette: <String, Color?>{
      '.': null,
      'k': Color(0xFF18181B),
      'm': Color(0xFF3F3F46),
      'g': Color(0xFFD97706),
      'y': Color(0xFFFBBF24),
      'w': Color(0xFFFEF3C7),
      'e': Color(0xFF111827),
    },
    idle: <String>[
      '....kk....kk....',
      '..kkggkkkkggkk..',
      '.kggmmmmmmmmggk.',
      '.kgmmyyyyyymmgk.',
      '.kmmyeyyyyeymmk.',
      '.kmmyyywwyyymmk.',
      '.kgmmywkkwymmgk.',
      '..kggmwwwwmggk..',
      '...kkggggggkk...',
      '...kyywwwwyyk.k.',
      '...kyywwwwyyk.gk',
      '...kyyyyyyyyk.k.',
      '....kkkkkkkkkk..',
      '....yy....yy....',
      '....ww....ww....',
      '................',
    ],
    walk1: <String>[
      '....kk....kk....',
      '..kkggkkkkggkk..',
      '.kggmmmmmmmmggk.',
      '.kgmmyyyyyymmgk.',
      '.kmmyeyyyyeymmk.',
      '.kmmyyywwyyymmk.',
      '.kgmmywkkwymmgk.',
      '..kggmwwwwmggk..',
      '...kkggggggkk.k.',
      '...kyywwwwyyk.gk',
      '...kyywwwwyykk..',
      '...kyyyyyyyyk...',
      '....kkkkkkkk....',
      '...yy......yy...',
      '...ww......ww...',
      '................',
    ],
    walk2: <String>[
      '....kk....kk....',
      '..kkggkkkkggkk..',
      '.kggmmmmmmmmggk.',
      '.kgmmyyyyyymmgk.',
      '.kmmyeyyyyeymmk.',
      '.kmmyyywwyyymmk.',
      '.kgmmywkkwymmgk.',
      '..kggmwwwwmggk..',
      '...kkggggggkk...',
      '...kyywwwwyyk.k.',
      '...kyywwwwyykk..',
      '...kyyyyyyyyk...',
      '....kkkkkkkk....',
      '.....yy..yy.....',
      '.....ww..ww.....',
      '................',
    ],
    drag: <String>[
      '....kk....kk....',
      '..kkggkkkkggkk..',
      '.kggmmmmmmmmggk.',
      '.kgmmyyyyyymmgk.',
      '.kmmyeyyyyeymmk.',
      '.kmmyyywwyyymmk.',
      '.kgmmywkkwymmgk.',
      '..kggmwwwwmggk..',
      '...kkggggggkk...',
      '..y.kywwwwyk.y..',
      '....kywwwwyk....',
      '....kyyyyyyk....',
      '....yy....yy....',
      '....yy....yy....',
      '....ww....ww....',
      '................',
    ],
    tap: <String>[
      '....kk....kk....',
      '..kkggkkkkggkk..',
      '.kggmmmmmmmmggk.',
      '.kgmmyyyyyymmgk.',
      '.kmmyeyyyyeymmk.',
      '.kmmyyywwyyymmk.',
      '.kgmmywkkwymmgk.',
      '..kggmwwwwmggk..',
      '.y.kkggggggkk.y.',
      'y..kyywwwwyyk..y',
      '...kyywwwwyyk...',
      '...kyyyyyyyyk...',
      '....kkkkkkkk....',
      '....yy....yy....',
      '....ww....ww....',
      '................',
    ],
    fall: <String>[
      '....kk....kk....',
      '..kkggkkkkggkk..',
      '.kggmmmmmmmmggk.',
      '.kgmmyyyyyymmgk.',
      '.kmmyeyyyyeymmk.',
      '.kmmyyywwyyymmk.',
      '.kgmmywkkwymmgk.',
      '..kggmwwwwmggk..',
      'y..kkggggggkk..y',
      '.y.kyywwwwyyk.y.',
      '...kyywwwwyyk...',
      '...kyyyyyyyyk...',
      '...yy......yy...',
      '..ww........ww..',
      '................',
      '................',
    ],
    celebrate: <String>[
      '....kk....kk....',
      '..kkggkkkkggkk..',
      '.kggmmmmmmmmggk.',
      '.kgmmyyyyyymmgk.',
      '.kmmyeyyyyeymmk.',
      '.kmmyyywwyyymmk.',
      '.kgmmywkkwymmgk.',
      'y.kggmwwwwmggk.y',
      'y..kkggggggkk..y',
      '...kyywwwwyyk...',
      '...kyywwwwyyk...',
      '...kyyyyyyyyk...',
      '....kkkkkkkk....',
      '...yy......yy...',
      '...ww......ww...',
      '................',
    ],
  ),

  // 3. 极简墨猫（16x16：纯黑白墨水风格 + Heracles 状态绿瞳）
  PetSprite(
    id: 'ink_cat',
    name: '极简墨猫',
    palette: <String, Color?>{
      '.': null,
      'k': Color(0xFF111827),
      'd': Color(0xFF374151),
      'w': Color(0xFFF9FAFB),
      'g': Color(0xFF22C55E),
    },
    idle: <String>[
      '................',
      '...kk......kk...',
      '..kwk......kwk..',
      '..kwwkkkkkkwwk..',
      '..kkkkkkkkkkkk..',
      '..kkdkkkkkkdkk..',
      '..kkgwkkkkwgkk..',
      '..kkwwkkkkwwkk..',
      '...kkwwwwwwkk...',
      '....kkwwwwkk....',
      '...kkwwwwwwkk..k',
      '...kkwwwwwwkk.kk',
      '...kkkkkkkkkk.k.',
      '....kkkkkkkkkk..',
      '....kk....kk....',
      '....ww....ww....',
    ],
    walk1: <String>[
      '................',
      '...kk......kk...',
      '..kwk......kwk..',
      '..kwwkkkkkkwwk..',
      '..kkkkkkkkkkkk..',
      '..kkdkkkkkkdkk..',
      '..kkgwkkkkwgkk..',
      '..kkwwkkkkwwkk..',
      '...kkwwwwwwkk...',
      '....kkwwwwkk..k.',
      '...kkwwwwwwkk.kk',
      '...kkwwwwwwkkk..',
      '...kkkkkkkkkk...',
      '....kkkkkkkk....',
      '...kk......kk...',
      '...ww......ww...',
    ],
    walk2: <String>[
      '................',
      '...kk......kk...',
      '..kwk......kwk..',
      '..kwwkkkkkkwwk..',
      '..kkkkkkkkkkkk..',
      '..kkdkkkkkkdkk..',
      '..kkgwkkkkwgkk..',
      '..kkwwkkkkwwkk..',
      '...kkwwwwwwkk...',
      '....kkwwwwkk....',
      '...kkwwwwwwkk.k.',
      '...kkwwwwwwkkk..',
      '...kkkkkkkkkk...',
      '....kkkkkkkk....',
      '.....kk..kk.....',
      '.....ww..ww.....',
    ],
    drag: <String>[
      '...kk......kk...',
      '..kwk......kwk..',
      '..kwwkkkkkkwwk..',
      '..kkkkkkkkkkkk..',
      '..kkwwkkkkwwkk..',
      '..kgwkwwwwkwgk..',
      '..kkwwkkkkwwkk..',
      '...kkwwwwwwkk...',
      '....kkwwwwkk....',
      '...kkwwwwwwkk...',
      '..k.kwwwwwwk.k..',
      '....kkkkkkkk....',
      '....kk....kk....',
      '....kk....kk....',
      '....ww....ww....',
      '................',
    ],
    tap: <String>[
      '...kk......kk...',
      '..kwk......kwk..',
      '..kwwkkkkkkwwk..',
      '..kkkkkkkkkkkk..',
      '..kkdkkkkkkdkk..',
      '..kkgwkkkkwgkk..',
      '..kkwwkkkkwwkk..',
      '...kkwwwwwwkk...',
      '.k..kkwwwwkk..k.',
      '..k.kwwwwwwk.k..',
      '...kkwwwwwwkk...',
      '...kkkkkkkkkk...',
      '....kkkkkkkk....',
      '....kk....kk....',
      '....ww....ww....',
      '................',
    ],
    fall: <String>[
      '...kk......kk...',
      '..kwk......kwk..',
      '..kwwkkkkkkwwk..',
      '..kkkkkkkkkkkk..',
      '..kkwwkkkkwwkk..',
      '..kgwkwwwwkwgk..',
      '..kkwwkkkkwwkk..',
      '.k.kkwwwwwwkk.k.',
      'k...kkwwwwkk...k',
      '...kkwwwwwwkk...',
      '...kkkkkkkkkk...',
      '...kk......kk...',
      '..ww........ww..',
      '................',
      '................',
      '................',
    ],
    celebrate: <String>[
      '...kk......kk...',
      '..kwk......kwk..',
      '..kwwkkkkkkwwk..',
      '..kkkkkkkkkkkk..',
      '..kkdkkkkkkdkk..',
      '..kkgwkkkkwgkk..',
      'k.kkwwkkkkwwkk.k',
      'k..kkwwwwwwkk..k',
      '.k..kkwwwwkk..k.',
      '...kkwwwwwwkk...',
      '...kkkkkkkkkk...',
      '....kkkkkkkk....',
      '...kk......kk...',
      '...ww......ww...',
      '................',
      '................',
    ],
  ),

  // 4. H-内核机甲（16x16：胸口像素 H 徽章 + 绿灯天线）
  PetSprite(
    id: 'h_bot',
    name: 'H-内核机甲',
    palette: <String, Color?>{
      '.': null,
      'k': Color(0xFF111827),
      'w': Color(0xFFF9FAFB),
      's': Color(0xFFD1D5DB),
      'd': Color(0xFF4B5563),
      'g': Color(0xFF22C55E),
    },
    idle: <String>[
      '.......gg.......',
      '.......kk.......',
      '...kkkkkkkkkk...',
      '..kwwwwwwwwwwk..',
      '..kwddddddddwk..',
      '..kwdggddggdwk..',
      '..kwddddddddwk..',
      '..kssssssssssk..',
      '...kkkkkkkkkk...',
      '..kwwkwwwwkwwk..',
      '..kwwkkkkkkwwk..',
      '..kwwkwwwwkwwk..',
      '...kssssssssk...',
      '....kkkkkkkk....',
      '....kk....kk....',
      '...kkk....kkk...',
    ],
    walk1: <String>[
      '.......gg.......',
      '.......kk.......',
      '...kkkkkkkkkk...',
      '..kwwwwwwwwwwk..',
      '..kwddddddddwk..',
      '..kwdggddggdwk..',
      '..kwddddddddwk..',
      '..kssssssssssk..',
      '...kkkkkkkkkk...',
      '..kwwkwwwwkwwk..',
      '..kwwkkkkkkwwk..',
      '..kwwkwwwwkwwk..',
      '...kssssssssk...',
      '....kkkkkkkk....',
      '...kk......kk...',
      '..kkk......kkk..',
    ],
    walk2: <String>[
      '.......gg.......',
      '.......kk.......',
      '...kkkkkkkkkk...',
      '..kwwwwwwwwwwk..',
      '..kwddddddddwk..',
      '..kwdggddggdwk..',
      '..kwddddddddwk..',
      '..kssssssssssk..',
      '...kkkkkkkkkk...',
      '..kwwkwwwwkwwk..',
      '..kwwkkkkkkwwk..',
      '..kwwkwwwwkwwk..',
      '...kssssssssk...',
      '....kkkkkkkk....',
      '.....kk..kk.....',
      '....kkk..kkk....',
    ],
    drag: <String>[
      '.......gg.......',
      '.......kk.......',
      '...kkkkkkkkkk...',
      '..kwwwwwwwwwwk..',
      '..kwddddddddwk..',
      '..kwdggddggdwk..',
      '..kwddddddddwk..',
      '..kssssssssssk..',
      '.k.kkkkkkkkkk.k.',
      '...kwkwwwwkwk...',
      '...kwkkkkkkwk...',
      '...kwkwwwwkwk...',
      '....kkkkkkkk....',
      '....kk....kk....',
      '...kkk....kkk...',
      '................',
    ],
    tap: <String>[
      '......gggg......',
      '.......kk.......',
      '...kkkkkkkkkk...',
      '..kwwwwwwwwwwk..',
      '..kwddddddddwk..',
      '..kwdggddgddwk..',
      '..kwddddddddwk..',
      '..kssssssssssk..',
      '...kkkkkkkkkk...',
      '.k.kwkwwwwkwk.k.',
      '...kwkkkkkkwk...',
      '...kwkwwwwkwk...',
      '...kssssssssk...',
      '....kkkkkkkk....',
      '....kk....kk....',
      '...kkk....kkk...',
    ],
    fall: <String>[
      '.......gg.......',
      '.......kk.......',
      '...kkkkkkkkkk...',
      '..kwwwwwwwwwwk..',
      '..kwddddddddwk..',
      '..kwdggddggdwk..',
      '..kwddddddddwk..',
      'k.kssssssssssk.k',
      'k..kkkkkkkkkk..k',
      '...kwkwwwwkwk...',
      '...kwkkkkkkwk...',
      '...kwkwwwwkwk...',
      '....kkkkkkkk....',
      '...kk......kk...',
      '..kkk......kkk..',
      '................',
    ],
    celebrate: <String>[
      '......gggg......',
      '.......kk.......',
      '...kkkkkkkkkk...',
      '..kwwwwwwwwwwk..',
      '..kwddddddddwk..',
      '..kwdggddggdwk..',
      'k.kwddddddddwk.k',
      'k.kssssssssssk.k',
      '.k.kkkkkkkkkk.k.',
      '...kwkwwwwkwk...',
      '...kwkkkkkkwk...',
      '...kwkwwwwkwk...',
      '....kkkkkkkk....',
      '...kk......kk...',
      '..kkk......kkk..',
      '................',
    ],
  ),
];

/// 无抗锯齿像素精灵绘制器（任意 8~24 网格自动等比缩放到 [size]）。
class PetSpritePainter extends CustomPainter {
  const PetSpritePainter({
    required this.sprite,
    this.frame = 'idle',
    this.flipX = false,
  });

  final PetSprite sprite;
  final String frame;
  final bool flipX;

  /// 按无抗锯齿像素网格等比绘制当前动画帧。
  @override
  void paint(Canvas canvas, Size size) {
    final grid = sprite.frameOf(frame);
    if (grid.isEmpty) return;
    final rows = grid.length;
    final cols = grid.fold<int>(0, (m, r) => math.max(m, r.length));
    if (cols == 0) return;

    final dim = math.max(rows, cols);
    final px = math.min(size.width, size.height) / dim;
    final drawW = cols * px;
    final drawH = rows * px;
    final offsetX = (size.width - drawW) / 2;
    final offsetY = size.height - drawH;

    canvas.save();
    if (flipX) {
      canvas.translate(offsetX + drawW, offsetY);
      canvas.scale(-1, 1);
    } else {
      canvas.translate(offsetX, offsetY);
    }

    final paint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;

    for (var r = 0; r < rows; r++) {
      final row = grid[r];
      for (var c = 0; c < row.length; c++) {
        final col = sprite.palette[row[c]];
        if (col == null) continue;
        paint.color = col;
        final left = (c * px).floorToDouble();
        final top = (r * px).floorToDouble();
        final right = ((c + 1) * px).ceilToDouble();
        final bottom = ((r + 1) * px).ceilToDouble();
        canvas.drawRect(Rect.fromLTRB(left, top, right, bottom), paint);
      }
    }
    canvas.restore();
  }

  /// 当精灵图、帧名或水平翻转状态变化时触发重绘。
  @override
  bool shouldRepaint(covariant PetSpritePainter oldDelegate) =>
      oldDelegate.sprite.id != sprite.id ||
      oldDelegate.frame != frame ||
      oldDelegate.flipX != flipX ||
      oldDelegate.sprite != sprite;
}

/// 静态/预览用像素精灵组件。
class PetSpriteView extends StatelessWidget {
  const PetSpriteView({
    super.key,
    required this.sprite,
    this.frame = 'idle',
    this.size = 48,
    this.flipX = false,
  });

  final PetSprite sprite;
  final String frame;
  final double size;
  final bool flipX;

  /// 构建用于展示宠物静态帧的 [CustomPaint] 视图。
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: PetSpritePainter(
          sprite: sprite,
          frame: frame,
          flipX: flipX,
        ),
      ),
    );
  }
}
