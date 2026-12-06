// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **机器人接入页**（2026-11-27 整理）。
//
// 上一版是「表单骨架 + 大量解释」：4 个永远禁用的假输入框、内部通道编号
// （§N19）、四态词表、每张卡一段说明 —— 全是不必要的说明
// （AGENTS.md 设计铁律：界面不许写说明书）。
//
// 现在按真实能力显示：三张卡 = 三条通道，只有状态胶囊，没有假表单。
// 唯一保留的文字是**决策必需的两条事实**（手机离线时消息排队 / Bot 不能绕过
// 审批），它们影响用户要不要开这个功能。

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../widgets/settings_kit.dart';

import 'package:heracles/i18n/l10n.dart';

class RobotAccessScreen extends StatelessWidget {
  const RobotAccessScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Hue.of(context).bg,
      appBar: AppBar(
        title: Text(tr('机器人接入')),
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 21),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: ListView(
        children: [
          const SettingsSectionLabel('通道'),
          SettingsGroupCard(
            children: [
              _channelRow(
                icon: AppIcons.terminal,
                title: 'QQ（OneBot）',
                status: '未接通',
                pillKey: const Key('robot-onbot-status'),
              ),
              _channelRow(
                icon: AppIcons.info,
                title: '飞书',
                status: '下一批',
              ),
              _channelRow(
                icon: AppIcons.info,
                title: '微信官方',
                status: '下一批',
              ),
            ],
          ),
          // 两条决策必需的事实（用户此前明示保留）。
          Padding(
            padding: const EdgeInsets.fromLTRB(
                HSpace.lg, HSpace.md, HSpace.lg, HSpace.xl),
            child: Text(
              tr('· 手机离线时消息排队：Bot 收到的消息不会丢，回到 App 后按序处理。\n'
                  '· Bot 不能绕过审批：危险操作仍需手机确认。'),
              key: const Key('robot-caveats'),
              style: TextStyle(
                  fontSize: kBodySize, height: 1.6, color: Hue.of(context).textDim),
            ),
          ),
        ],
      ),
    );
  }

  Widget _channelRow({
    required IconData icon,
    required String title,
    required String status,
    Key? pillKey,
  }) =>
      Builder(
        builder: (context) {
          final ready = status == '已连接';
          return SettingsRow(
            icon: icon,
            title: title,
            trailing: SettingsPill(
              status,
              filled: ready,
              key: pillKey,
            ),
            onTap: null,
          );
        },
      );
}
