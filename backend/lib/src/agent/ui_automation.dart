// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **手机界面观察与结构化操作（1.0 DEVICE-01 第一片，2026-11-17）**
//
// 用户要的是「AI 能看见我的手机界面、点得准、打得进去」，而不是盲点坐标。
// 本文件是**纯逻辑**（零 IO）：把 `uiautomator dump` 的 XML 解析成节点表，
// 按文字/描述/资源 id 找到目标，算出点击坐标，并生成 `input ...` 命令。
//
// ## 为什么以 uiautomator 为唯一来源
//
// 它是 Android 自带的、**不需要辅助服务授权**的控件树 dump；截图像素识别要 OCR 且对不齐，
// 盲点坐标（`input tap 500 800`）在分辨率/密度/窗口变化后立刻失准。
//
// ## 不猜的边界
//
// · `input text` **只吃 ASCII**（Android 限制）⇒ 非 ASCII 一律**明确报错**，不静默丢字；
// · 找不到目标 ⇒ 报错并**列出候选**（让模型换一个目标，而不是随机点）；
// · 节点 `clickable=false` 但父节点可点 ⇒ 报错说明（不在本层猜父节点，交给模型再观察）。
library;

/// 解析/定位错误（消息直接给模型看）。
class UiAutomationError implements Exception {
  const UiAutomationError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 控件树里的一个节点（只保留判断/点击要用的字段）。
class UiNode {
  const UiNode({
    required this.index,
    required this.cls,
    required this.text,
    required this.desc,
    required this.id,
    required this.pkg,
    required this.clickable,
    required this.enabled,
    required this.scrollable,
    required this.checkable,
    required this.checked,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  /// `index` 属性（同一棵树里的序号，便于模型引用）。
  final int index;
  final String cls;
  final String text;
  final String desc;
  final String id;
  final String pkg;
  final bool clickable;
  final bool enabled;
  final bool scrollable;
  final bool checkable;
  final bool checked;
  final int left;
  final int top;
  final int right;
  final int bottom;

  int get width => right - left;
  int get height => bottom - top;
  bool get visible => width > 0 && height > 0;
  int get centerX => left + width ~/ 2;
  int get centerY => top + height ~/ 2;

  /// 一句人话摘要（模型据此选目标）。
  String get label {
    final t = text.trim().isNotEmpty
        ? text.trim()
        : (desc.trim().isNotEmpty ? desc.trim() : '');
    return t;
  }
}

/// 一次 dump 的结果。
class UiDump {
  const UiDump({required this.nodes, required this.rotation});
  final List<UiNode> nodes;

  /// 屏幕旋转（dump 根节点上的 `rotation`）；取不到就是 0。
  final int rotation;

  /// 可点的节点（模型最关心的那批）。
  List<UiNode> get clickable =>
      [for (final n in nodes) if (n.clickable && n.enabled && n.visible) n];

  List<UiNode> get withText =>
      [for (final n in nodes) if (n.label.isNotEmpty) n];
}

final RegExp _nodeTag = RegExp(r'<node\b([^>]*?)/?>', dotAll: true);
final RegExp _attr = RegExp(r'([\w:-]+)="([^"]*)"');

/// 解析 `uiautomator dump` 的 XML。**容错**：缺属性按默认值，坏节点跳过。
UiDump parseUiDump(String xml) {
  final nodes = <UiNode>[];
  var rotation = 0;
  final rot = RegExp(r'rotation="(-?\d+)"').firstMatch(xml);
  if (rot != null) rotation = int.tryParse(rot.group(1) ?? '') ?? 0;

  for (final m in _nodeTag.allMatches(xml)) {
    final raw = m.group(1) ?? '';
    final attrs = <String, String>{};
    for (final a in _attr.allMatches(raw)) {
      attrs[a.group(1) ?? ''] = _unescape(a.group(2) ?? '');
    }
    final bounds = _parseBounds(attrs['bounds'] ?? '');
    if (bounds == null) continue;
    final idx = int.tryParse(attrs['index'] ?? '');
    nodes.add(UiNode(
      index: idx ?? nodes.length,
      cls: attrs['class'] ?? '',
      text: attrs['text'] ?? '',
      desc: attrs['content-desc'] ?? '',
      id: attrs['resource-id'] ?? '',
      pkg: attrs['package'] ?? '',
      clickable: attrs['clickable'] == 'true',
      enabled: attrs['enabled'] != 'false',
      scrollable: attrs['scrollable'] == 'true',
      checkable: attrs['checkable'] == 'true',
      checked: attrs['checked'] == 'true',
      left: bounds[0],
      top: bounds[1],
      right: bounds[2],
      bottom: bounds[3],
    ));
  }
  if (nodes.isEmpty) {
    throw const UiAutomationError(
      '界面 dump 里没有任何节点 —— 可能 dump 失败（权限/超时），或被系统界面遮挡。',
    );
  }
  return UiDump(nodes: nodes, rotation: rotation);
}

/// `[x1,y1][x2,y2]` → [x1,y1,x2,y2]；格式不对返回 null。
List<int>? _parseBounds(String raw) {
  final m = RegExp(r'\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]').firstMatch(raw);
  if (m == null) return null;
  return [
    for (var i = 1; i <= 4; i++) int.tryParse(m.group(i) ?? '') ?? 0,
  ];
}

String _unescape(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&amp;', '&');

/// 目标定位方式（互斥；`xy` 直接给坐标，不需要 dump）。
class UiSelector {
  const UiSelector({this.text, this.contains, this.id, this.index, this.xy});
  final String? text;
  final String? contains;
  final String? id;
  final int? index;
  final ({int x, int y})? xy;

  bool get isEmpty =>
      (text ?? '').trim().isEmpty &&
      (contains ?? '').trim().isEmpty &&
      (id ?? '').trim().isEmpty &&
      index == null &&
      xy == null;
}

/// 解析出一个可点击目标；找不到 ⇒ 抛错并**列出候选**（模型据此换目标）。
UiNode resolveUiTarget(UiDump dump, UiSelector sel) {
  final text = (sel.text ?? '').trim();
  final contains = (sel.contains ?? '').trim();
  final id = (sel.id ?? '').trim();

  bool match(UiNode n) {
    if (text.isNotEmpty) {
      if (n.text.trim() != text && n.desc.trim() != text) return false;
    }
    if (contains.isNotEmpty) {
      final hay = '${n.text} ${n.desc}'.toLowerCase();
      if (!hay.contains(contains.toLowerCase())) return false;
    }
    if (id.isNotEmpty) {
      // 允许只给后半段（`btn_save` 匹配 `com.x:id/btn_save`）
      if (n.id != id && !n.id.endsWith('/$id') && !n.id.endsWith(':id/$id')) {
        return false;
      }
    }
    if (sel.index != null) {
      if (n.index != sel.index) return false;
    }
    return true;
  }

  final hits = [for (final n in dump.nodes) if (match(n)) n];
  if (hits.isEmpty) {
    final cands = dump.withText.take(12).map((n) => '「${n.label}」').join(' ');
    throw UiAutomationError(
      '界面上找不到这个目标（${_describeSelector(sel)}）。'
      '当前可见文字：${cands.isEmpty ? '（无）' : cands}。'
      '请先用 action=observe 看一眼再点。',
    );
  }

  final clickable = [for (final n in hits) if (n.clickable && n.enabled && n.visible) n];
  if (clickable.isEmpty) {
    final n = hits.first;
    throw UiAutomationError(
      '匹配到「${n.label}」但它**不可点击**（clickable=false / 被禁用 / 尺寸为 0）。'
      '它的区域是 (${n.left},${n.top})-(${n.right},${n.bottom})；'
      '可以先观察父容器，或用 xy 指定坐标点。',
    );
  }
  if (clickable.length > 1) {
    // 多个可点命中：取**面积最小**的那个（最内层、最贴近文字的那个），并把候选写进错误里
    clickable.sort((a, b) => (a.width * a.height).compareTo(b.width * b.height));
    final best = clickable.first;
    if (clickable.length > 1 && best.width * best.height == clickable[1].width * clickable[1].height) {
      final cands = clickable.take(8).map((n) => '「${n.label}」@(${n.centerX},${n.centerY})').join(' ');
      throw UiAutomationError(
        '匹配到多个同尺寸可点目标（${_describeSelector(sel)}）：$cands。'
        '请加上 id 或 index 精确指定。',
      );
    }
    return best;
  }
  return clickable.single;
}

String _describeSelector(UiSelector s) {
  final parts = <String>[];
  if ((s.text ?? '').isNotEmpty) parts.add('text=${s.text}');
  if ((s.contains ?? '').isNotEmpty) parts.add('contains=${s.contains}');
  if ((s.id ?? '').isNotEmpty) parts.add('id=${s.id}');
  if (s.index != null) parts.add('index=${s.index}');
  if (s.xy != null) parts.add('xy=(${s.xy!.x},${s.xy!.y})');
  return parts.isEmpty ? '未给条件' : parts.join(', ');
}

/// 生成 `input tap x y`。
String tapCommand(int x, int y) => 'input tap $x $y';

/// 生成 `input swipe x1 y1 x2 y2 [ms]`（默认 300ms）。
String swipeCommand(int x1, int y1, int x2, int y2, {int durationMs = 300}) {
  final d = durationMs <= 0 ? 300 : durationMs;
  return 'input swipe $x1 $y1 $x2 $y2 $d';
}

/// 生成 `input text ...`。**只吃 ASCII**：非 ASCII ⇒ 明确报错（Android 的 input 限制）。
String typeCommand(String text) {
  if (text.isEmpty) throw const UiAutomationError('要输入的文字为空。');
  for (final r in text.runes) {
    if (r > 0x7e || r < 0x20) {
      throw const UiAutomationError(
        '`input text` 只能输入 ASCII 可见字符（Android 限制）：中文/emoji/换行都打不进去。'
        '请改用英文/数字，或请用户自己在手机上输入。',
      );
    }
  }
  // shell 引号：整体加单引号；内部的单引号按 POSIX 写成 '\'' （闭合→转义→重开）。
  // 空格不用 %s：被引号包住的文本本身就是单个参数。
  final body = text.replaceAll("'", "'\\''");
  return "input text '$body'";
}

/// 常用按键名 → keycode。
const Map<String, int> kKeyCodes = {
  'back': 4,
  'home': 3,
  'recents': 187,
  'enter': 66,
  'delete': 67,
  'tab': 61,
  'escape': 111,
  'power': 26,
  'volume_up': 24,
  'volume_down': 25,
  'menu': 82,
  'search': 84,
};

/// 生成 `input keyevent <code>`；名字不认识就当作数字 keycode 解析。
String keyCommand(String key) {
  final k = key.trim().toLowerCase();
  if (k.isEmpty) throw const UiAutomationError('key 不能为空。');
  final named = kKeyCodes[k];
  if (named != null) return 'input keyevent $named';
  final n = int.tryParse(k);
  if (n == null || n <= 0) {
    throw UiAutomationError(
      '不认识的按键 `$key`。可用：${kKeyCodes.keys.join(' / ')}，或直接给数字 keycode。',
    );
  }
  return 'input keyevent $n';
}

/// 观察界面的命令：dump 到临时文件再 cat（一次 shell 往返，避免两次超时叠加）。
const String kUiDumpPath = '/sdcard/.heracles_ui.xml';

String observeCommand({String path = kUiDumpPath}) =>
    'uiautomator dump $path >/dev/null 2>&1; cat $path';

/// 把 dump 渲染成给模型看的紧凑文本（只列有文字或可点的节点）。
String renderUiDump(UiDump dump, {int maxNodes = 60}) {
  final buf = StringBuffer();
  final clickables = dump.clickable.length;
  buf.writeln('界面节点 ${dump.nodes.length} 个（可点 $clickables 个）');
  var shown = 0;
  for (final n in dump.nodes) {
    if (!n.visible) continue;
    if (n.label.isEmpty && !n.clickable && !n.scrollable) continue;
    if (shown >= maxNodes) {
      buf.writeln('…（还有更多节点未列出）');
      break;
    }
    shown++;
    final kind = n.cls.split('.').last;
    final flag = n.clickable ? '可点' : (n.scrollable ? '可滚动' : '文字');
    final name = n.label.isEmpty ? '' : '「${n.label}」';
    final idPart = n.id.isEmpty ? '' : ' id=${n.id.split('/').last}';
    buf.writeln(
      '#${n.index} $kind$name$idPart @(${n.centerX},${n.centerY}) $flag',
    );
  }
  return buf.toString();
}
