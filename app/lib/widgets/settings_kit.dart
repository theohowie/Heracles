// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **设置语言组件包**（2026-11-26 用户裁定）。
//
// 用户原话：「引导界面的每一页都要和设置界面的相应界面大差不差好吗？
// 这样太割裂了。不符合我的设计语言！！」
//
// ⇒ 把「设置页的视觉语言」抽成公共件：分组标签 / 圆角卡 / 行 / 分段控件 / 主题卡。
// 引导页与设置页**共用同一套件**，杜绝两套长得不一样的界面。
//
// 几何规格全部取自 `settings_screen.dart` 的私有实现（2026-11-26 抄录）：
// · [_GroupCard]：surfaceAlt 底 + HRadius.xl 圆角 + 行内 18 缩进 1px 分隔线；
// · [_SettingsCard]：surfaceAlt 底 + xl 圆角 + padding 18/15 + 标题 16 w500；
// · [_HomeRow]：padding 18/15，标题 16 w500，副行 13；
// · [_SectionLabel]：w600 + letterSpacing 0.6。
//
// ⚠️ 字号遵守设计铁律（见 AGENTS.md）：**不写小字** ⇒ 这里统一
// 主题 16 / 正文 15（不用设置页历史遗留的 12/13）。

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/settings.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/elastic_switch.dart';
import 'h_ui/h_segmented.dart';

/// 分组标签（设置页 `_SectionLabel` 同款，字号提到正文级）。
class SettingsSectionLabel extends StatelessWidget {
  const SettingsSectionLabel(this.text, {super.key});

  final String text;

  /// 构建设置分组标题标签。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          HSpace.lg, HSpace.lg, HSpace.lg, HSpace.sm),
      child: Text(
        text,
        style: TextStyle(
          fontSize: kBodySize,
          fontWeight: FontWeight.w600,
          color: h.textFaint,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

/// 分组卡：一组的行装在一张圆角卡里，行间一条缩进细线（设置页同款）。
class SettingsGroupCard extends StatelessWidget {
  const SettingsGroupCard({super.key, required this.children});

  final List<Widget> children;

  /// 构建带行间缩进分隔线的圆角分组卡片容器。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.lg, 0, HSpace.lg, 10),
      child: Container(
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.xl),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Container(
                  height: 1,
                  margin: const EdgeInsets.only(left: 18),
                  color: h.border,
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// 内容卡（设置子页 `_SettingsCard` 同款）：标题 + 可选右上状态 + 卡内控件。
class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.child,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? child;

  /// 构建带标题、副标题、尾部状态与内容区的功能卡片。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.lg, 0, HSpace.lg, 10),
      child: Container(
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.xl),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                              color: h.text)),
                      if (subtitle != null) ...[
                        const SizedBox(height: 3),
                        Text(subtitle!,
                            style: TextStyle(
                                fontSize: kBodySize, color: h.textFaint)),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: HSpace.sm),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: trailing!,
                  ),
                ],
              ],
            ),
            if (child != null) ...[
              const SizedBox(height: 13),
              child!,
            ],
          ],
        ),
      ),
    );
  }
}

/// 组内一行：图标 + 标题（+可选副行）+ 右侧控件（开关/胶囊/箭头）。
///
/// 设置页权限总览的那一行同款几何（padding 18/13）。
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// 构建包含图标、标题、副标题与尾部交互控件的设置行。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        child: Row(
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: HSpace.md),
            ] else if (icon != null) ...[
              Icon(icon, size: 18, color: h.textDim),
              const SizedBox(width: HSpace.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title,
                      style: TextStyle(fontSize: kBodySize, color: h.text)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 3),
                    Text(subtitle!,
                        style: TextStyle(
                            fontSize: kBodySize,
                            height: 1.4,
                            color: h.textDim)),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: HSpace.sm),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

/// 弹性的分段控件（委托给统一父组件 [HSegmentedControl]）。
class SettingsSegControl<T> extends StatelessWidget {
  const SettingsSegControl({
    super.key,
    required this.value,
    required this.options,
    required this.labelOf,
    required this.onChanged,
  });

  final T value;
  final List<T> options;
  final String Function(T) labelOf;
  final void Function(T) onChanged;

  /// 构建适配设置页主题配色的分段选择控件。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return HSegmentedControl<T>(
      value: value,
      options: options,
      labelOf: labelOf,
      onChanged: onChanged,
      trackColor: h.surface,
      blockColor: h.text,
      selectedLabelColor: h.bg,
      labelColor: h.textDim,
    );
  }
}

/// 主题卡（设置页 `_ThemeCard` 同款）：三个色点 + 名字 + 可选一句话。
class SettingsThemeCard extends StatelessWidget {
  const SettingsThemeCard({
    super.key,
    required this.label,
    required this.preview,
    required this.selected,
    required this.onTap,
    this.description,
  });

  final String label;

  /// 该主题在当前深浅下的色板（调用方 `Hue.forTheme(style, dark)`）。
  final Hue preview;
  final bool selected;
  final VoidCallback onTap;

  /// 设置页里那句主题说明（如「默认：只用黑、白、灰」）。
  /// 引导页也照搬，保持两边一模一样。
  final String? description;

  /// 构建带三色预览点与选中边框的主题选择卡片。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    Widget dot(Color c) => Container(
          width: 15,
          height: 15,
          decoration: BoxDecoration(
            color: c,
            shape: BoxShape.circle,
            border: Border.all(color: preview.border),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.lg, 0, HSpace.lg, HSpace.sm),
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: HSpace.lg, vertical: HSpace.md),
          decoration: BoxDecoration(
            color: h.surface,
            borderRadius: BorderRadius.circular(HRadius.md),
            border: Border.all(
              color: selected ? h.text : h.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              dot(preview.bg),
              const SizedBox(width: 4),
              dot(preview.surface),
              const SizedBox(width: 4),
              dot(preview.accent),
              const SizedBox(width: HSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: kBodySize,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400,
                        color: h.text,
                      ),
                    ),
                    if (description != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        description!,
                        style: TextStyle(
                            fontSize: kBodySize, color: h.textDim),
                      ),
                    ],
                  ],
                ),
              ),
              if (selected)
                Icon(AppIcons.check, size: 19, color: h.text)
              else
                const SizedBox(width: 19),
            ],
          ),
        ),
      ),
    );
  }
}

/// **深浅三张预览卡**（设置页 `_AppearancePreviewRow` 同款，2026-11-26 抄录）。
///
/// 卡内是界面骨架缩略图（浅 / 深 / 一半一半）—— 用户明确要「图例」，
/// 光有文字不够。选中 = 加粗描边。
class SettingsDepthCards extends StatelessWidget {
  const SettingsDepthCards({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final AppAppearance value;

  /// 回传选中的档位与**该卡中心点全局坐标**（设置页用它做圆形揭幕扩散动画）。
  final void Function(AppAppearance value, Offset center) onChanged;

  /// 构建浅色、深色与跟随系统三张外观深浅选择卡片。
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(HSpace.lg, 0, HSpace.lg, HSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < AppAppearance.values.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(
              child: _DepthOption(
                option: AppAppearance.values[i],
                selected: AppAppearance.values[i] == value,
                onTap: (center) =>
                    onChanged(AppAppearance.values[i], center),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DepthOption extends StatelessWidget {
  const _DepthOption({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final AppAppearance option;
  final bool selected;
  final ValueChanged<Offset> onTap;

  /// 构建单个外观深浅选项卡片并回传点击时的全局中心坐标。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return GestureDetector(
      key: Key('appearance-${option.name}'),
      // 圆心 = 这张卡的中心（全局坐标），与设置页一致。
      onTap: () {
        final rb = context.findRenderObject() as RenderBox?;
        if (rb != null && rb.hasSize) {
          onTap(rb.localToGlobal(rb.size.center(Offset.zero)));
        } else {
          onTap(Offset.zero);
        }
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: h.surfaceAlt,
          borderRadius: BorderRadius.circular(HRadius.xl),
          border: Border.all(
            color: selected ? h.text : h.border,
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                height: 62,
                width: double.infinity,
                child: _previewBox(option),
              ),
            ),
            const SizedBox(height: 9),
            Text(
              option.label,
              style: TextStyle(
                fontSize: kBodySize,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: h.text,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 界面骨架缩略：两条文本线 + 一块主按钮，颜色随深浅选项；
  /// 「跟随系统」= 左右各半 + 中性骨架（设置页同款画法）。
  Widget _previewBox(AppAppearance v) {
    Widget skeleton(Color bar, Color pill) => Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 6,
                decoration: BoxDecoration(
                    color: bar, borderRadius: BorderRadius.circular(3)),
              ),
              const SizedBox(height: 5),
              Container(
                width: 48,
                height: 6,
                decoration: BoxDecoration(
                    color: bar, borderRadius: BorderRadius.circular(3)),
              ),
              const Spacer(),
              Container(
                height: 15,
                decoration: BoxDecoration(
                    color: pill, borderRadius: BorderRadius.circular(7.5)),
              ),
            ],
          ),
        );
    return switch (v) {
      AppAppearance.light => Container(
          color: const Color(0xFFF5F5F4),
          child: skeleton(const Color(0xFFD8D8D5), const Color(0xFF161616)),
        ),
      AppAppearance.dark => Container(
          color: const Color(0xFF161616),
          child: skeleton(const Color(0xFF4A4A4A), const Color(0xFFF5F5F4)),
        ),
      AppAppearance.system => Stack(
          children: [
            const Row(
              children: [
                Expanded(child: ColoredBox(color: Color(0xFFF5F5F4))),
                Expanded(child: ColoredBox(color: Color(0xFF161616))),
              ],
            ),
            skeleton(const Color(0xFFB9B9B6), const Color(0xFF8C8C8C)),
          ],
        ),
    };
  }
}

/// 状态胶囊（设置页那种「已开启 / 未开启」的小胶囊，正文级字号）。
class SettingsPill extends StatelessWidget {
  const SettingsPill(this.label, {super.key, this.filled = false});

  final String label;
  final bool filled;

  /// 构建圆角状态胶囊标签。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: filled ? h.text : h.surface,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: kBodySize,
          fontWeight: FontWeight.w600,
          color: filled ? h.bg : h.text,
        ),
      ),
    );
  }
}

/// 权限行的开关（复用 [ElasticSwitch]，统一 `optimistic: false`）。
///
/// **不预演**：视觉只跟真实查询值走 —— 权限页的老教训（拨开了其实是假的）。
class SettingsPermissionSwitch extends StatelessWidget {
  const SettingsPermissionSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// 构建不预演状态且受控于真实权限值的弹性开关。
  @override
  Widget build(BuildContext context) => ElasticSwitch(
        value: value,
        optimistic: false,
        onChanged: onChanged,
      );
}

/// 空的占位图标（设置页用 `CupertinoIcons` 体系，这里统一导出避免各处 import）。
const IconData kSettingsChevron = CupertinoIcons.chevron_forward;