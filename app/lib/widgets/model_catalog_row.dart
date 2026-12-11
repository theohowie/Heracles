// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// 模型目录行 + 展开面板（2026-11-05 用户要求）：
//   · 删除按钮**左边**加一个 chevron（向下展开）；
//   · 展开后填「上下文窗口」与「最大输出 token 数」。
//
// 单独放一个 widget 而不是往 settings_screen 里再塞 60 行：
// 那个文件已经 4900+ 行，再长就没人敢动了（AGENTS §"文件太长就是信号"）。
library;

import 'package:flutter/cupertino.dart';

import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import 'h_text_field.dart';

/// 目录里的一行模型：点行 = 选用；chevron = 展开限额面板；trash = 从目录移除。
class ModelCatalogRow extends StatelessWidget {
  const ModelCatalogRow({
    super.key,
    required this.id,
    required this.selected,
    required this.expanded,
    required this.contextLength,
    required this.maxOutput,
    required this.onSelect,
    required this.onToggleExpand,
    required this.onRemove,
    this.contextPlaceholder = '128K',
    this.maxOutputPlaceholder = '16K',
  });

  final String id;
  final bool selected;
  final bool expanded;
  final TextEditingController contextLength;
  final TextEditingController maxOutput;
  final VoidCallback onSelect;
  final VoidCallback onToggleExpand;
  final VoidCallback onRemove;

  /// 占位提示 = **默认/已获取的值**（用户要求：输入框自己展示填好的默认值）。
  final String contextPlaceholder;
  final String maxOutputPlaceholder;

  /// 构建模型目录行及其可展开的上下文窗口和最大输出配置面板。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Column(
      children: [
        CupertinoListTile(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          title: Text(
            id,
            style: TextStyle(
              fontSize: kBodySize,
              fontFamily: kMonoFontFamily,
              fontFamilyFallback: kMonoFallback,
              color: selected ? h.accent : h.text,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            // ★ 2026-11-27（用户报的）：「> 的展开箭头图标没有对齐。√ 的图标
            //   也没和上下的垃圾桶图标对齐」。
            //   根因：三个图标各自尺寸不同 —— chevron 装在 28px 的
            //   CupertinoButton 里（padding 6）、check 是裸 Icon(17)、
            //   trash 装在另一个按钮里（Icon 18）⇒ 视觉中心不在一条线上。
            //   修法：**统一 34×34 槽位 + 统一 18px 图标 + 居中**，
            //   并且整行纵向居中 ⇒ 逐行、跨行都对得齐。
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 展开/收起（在删除按钮左边，用户指定的位置）
              _iconSlot(
                onTap: onToggleExpand,
                child: Icon(
                  expanded
                      ? CupertinoIcons.chevron_down
                      : CupertinoIcons.chevron_right,
                  size: _iconSize,
                  color: h.textDim,
                ),
              ),
              _iconSlot(
                onTap: selected ? null : onRemove,
                child: selected
                    ? Icon(AppIcons.check, size: _iconSize, color: h.accent)
                    : Icon(AppIcons.trash,
                        size: _iconSize, color: h.textFaint),
              ),
            ],
          ),
          onTap: onSelect,
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '这个模型的上游额度（留空 = 用契约默认：窗口 128K / 输出 16384）',
                  style: TextStyle(fontSize: kBodySize, color: h.textFaint),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: _num(
                        h,
                        contextLength,
                        '上下文窗口，如 1M / 128K / 131072'
                            '（默认 $contextPlaceholder）',
                      ),
                    ),
                    const SizedBox(width: HSpace.sm),
                    Expanded(
                      child: _num(h, maxOutput,
                          '最大输出，如 32K / 32768（默认 $maxOutputPlaceholder）'),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// 构建用于输入模型 token 限额的数字输入框。
  Widget _num(Hue h, TextEditingController c, String placeholder) => HTextField(
        controller: c,
        keyboardType: TextInputType.number,
        hint: placeholder,
        radius: HRadius.sm,
      );

  /// 图标槽位：**固定 34×34 + 居中**，保证 chevron / check / trash 的
  /// 视觉中心在同一条竖线上（用户 2026-11-27 报的错位）。
  ///
  /// ⚠️ 可点击的槽位必须用 `CupertinoButton`（而不是裸 `GestureDetector`）：
  ///   放进 `CupertinoListTile.trailing` 后，裸 GestureDetector 的点击会被
  ///   ListTile 自身的 onTap 合并/吞掉 —— 实测点箭头会变成"选用该模型"，
  ///   展开面板打不开（2026-11-27 真机复验抓到）。
  static const double _iconSlotSize = 34;
  static const double _iconSize = 18;

  /// 将图标居中放入固定 34×34 槽位，并在可点击时包装为独立按钮。
  Widget _iconSlot({required Widget child, VoidCallback? onTap}) {
    final box = SizedBox(
      width: _iconSlotSize,
      height: _iconSlotSize,
      child: Center(child: child),
    );
    if (onTap == null) return box;
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(_iconSlotSize, _iconSlotSize),
      pressedOpacity: 0.4,
      onPressed: onTap,
      child: box,
    );
  }
}
