// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **首次教程页**（2026-11-26 用户要求）。
//
// 三页把"这玩意儿是干什么的、要什么权限、怎么开始"讲清楚，然后进主界面。
// 只弹一次（`heracles.onboarding_done`）；想再看可以从设置重新进入（入口后续加）。
//
// 设计取舍：
// · **不在这里申请权限** —— 通知权限在启动页申请过了（用户明确要求那个时机），
//   其它权限（电池/悬浮窗/无障碍）各自在「设置 › 设备权限」里按需开，
//   不在教程页堆一堆系统弹窗（用户会直接拒绝掉全部）。
// · 每页一句主标题 + 两句说明，**不用大段文字**。

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoButton, CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';

import 'package:heracles/i18n/l10n.dart';

/// 教程页"看过了"标记的存取。
///
/// 单独抽出来是为了可单测：这个标记决定"用户会不会被重复教程骚扰"，
/// 读错一次就会每次启动都弹。
abstract final class TutorialSeenStore {
  static const String key = 'heracles.onboarding_done';

  /// 读取首次教程是否已看过的持久化标记。
  static Future<bool> isDone() async {
    try {
      final p = await SharedPreferences.getInstance();
      return p.getBool(key) ?? false;
    } catch (_) {
      // 读不到 ⇒ 当成"看过"（宁可少弹，不要每次启动都拦一次）。
      return true;
    }
  }

  /// 记录首次教程已看完的持久化标记。
  static Future<void> markDone() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(key, true);
    } catch (_) {
      // 存不进去就算了（下次可能再弹一次，不影响可用性）。
    }
  }
}

/// 教程的一页内容。
class TutorialPage {
  const TutorialPage({
    required this.title,
    required this.body,
    required this.icon,
  });

  final String title;
  final String body;
  final IconData icon;
}

const List<TutorialPage> kTutorialPages = <TutorialPage>[
  TutorialPage(
    title: '把任务交给它',
    body: '说一句话就行：整理文件、读文档、分析表格、写代码、查资料。\n'
        '它会在你的工作区里干活，边做边把步骤写进对话。',
    icon: CupertinoIcons.chat_bubble_text,
  ),
  TutorialPage(
    title: '也能直接操作手机',
    body: '让它「打开计算器按 7 加 8」「给某人发消息」这类事，它会真的去点屏幕。\n'
        '操作时桌面上会有一个小岛显示进度，随时能打断。',
    icon: CupertinoIcons.device_phone_portrait,
  ),
  TutorialPage(
    title: '两件事最好早点开',
    body: '· 通知：任务需要你审批时，即使你在别的 App 里也能收到提醒；\n'
        '· 电池「无限制」：长任务和这条提醒才不会被系统杀掉。\n'
        '都在「设置 › 设备权限」里，随时可以改。',
    icon: CupertinoIcons.bell,
  ),
];

class TutorialScreen extends StatefulWidget {
  const TutorialScreen({super.key, required this.onDone});

  /// 用户看完（点「开始使用」或跳过）后回调。
  final VoidCallback onDone;

  /// 创建首次教程页状态对象。
  @override
  State<TutorialScreen> createState() => _TutorialScreenState();
}

class _TutorialScreenState extends State<TutorialScreen> {
  final PageController _pager = PageController();
  int _index = 0;

  /// 释放分页控制器资源。
  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  /// 当前是否处于教程最后一页。
  bool get _isLast => _index >= kTutorialPages.length - 1;

  /// 标记教程已完成并触发完成回调退出教程页。
  Future<void> _finish() async {
    await TutorialSeenStore.markDone();
    if (mounted) widget.onDone();
  }

  /// 翻到下一页教程，若已到末页则结束教程。
  void _next() {
    if (_isLast) {
      unawaited(_finish());
      return;
    }
    unawaited(_pager.nextPage(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
    ));
  }

  /// 构建分页引导教程界面、页码指示器与操作按钮。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      body: SafeArea(
        child: Column(
          children: [
            // 跳过：放在右上角，不抢主流程。
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const Key('tutorial-skip'),
                onPressed: () => unawaited(_finish()),
                child: Text(
                  tr('跳过'),
                  style: TextStyle(fontSize: kBodySize, color: h.textDim),
                ),
              ),
            ),
            Expanded(
              child: PageView.builder(
                key: const Key('tutorial-pager'),
                controller: _pager,
                itemCount: kTutorialPages.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (context, i) {
                  final page = kTutorialPages[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: HSpace.xl),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 76,
                          height: 76,
                          decoration: BoxDecoration(
                            color: h.surface,
                            borderRadius: BorderRadius.circular(HRadius.xl),
                            border: Border.all(color: h.border),
                          ),
                          child: Icon(page.icon, size: 32, color: h.text),
                        ),
                        const SizedBox(height: HSpace.xl),
                        Text(
                          tr(page.title),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            height: 1.4,
                            color: h.text,
                          ),
                        ),
                        const SizedBox(height: HSpace.md),
                        Text(
                          tr(page.body),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: kBodySize,
                            height: 1.7,
                            color: h.textDim,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            // 指示点
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < kTutorialPages.length; i++)
                  Container(
                    width: i == _index ? 18 : 6,
                    height: 6,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      color: i == _index ? h.text : h.border,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  HSpace.xl, HSpace.lg, HSpace.xl, HSpace.xl),
              child: SizedBox(
                width: double.infinity,
                height: 50,
                child: CupertinoButton(
                  key: const Key('tutorial-next'),
                  padding: EdgeInsets.zero,
                  color: h.text,
                  borderRadius: BorderRadius.circular(HRadius.md + 4),
                  onPressed: _next,
                  child: Text(
                    _isLast ? tr('开始使用') : tr('下一步'),
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: h.bg,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}