// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **启动页**（2026-11-26 用户要求）。
//
// 职责：
// 1. 首帧给用户一个"正在启动"的品牌画面（而不是白屏/直接弹对话）；
// 2. **首次启动时在这里申请通知权限** —— 用户原话：
//    「在第一次打开启动页的时候需要获取通知权限弹窗」。
//    为什么必须趁这个时机：通知是"非手机任务的审批提醒"的唯一通道（小岛不在时），
//    没有它任务会干等到超时；而系统只允许在 App 处于前台且用户在场时弹这个框。
// 3. 决定下一步：
//    · **首次**：权限申请完**不自动跳走** —— 停在启动页显示
//      「开始体验 Heracles」按钮，由用户点（2026-11-26 追加要求：
//      「获取完了不是跳过启动页，而是点击启动页的开始体验 Heracles」）；
//    · 非首次：短暂停留后自动进主界面（每次都要求点一下会很烦）。
//
// ⚠️ 权限申请**不阻塞启动**：用户拒绝也照常能点按钮进 App（拒绝有拒绝的后果，但不能卡死入口）。

import 'dart:async';

import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoButton;
import 'package:flutter/material.dart';

import '../services/agent_bridge.dart';
import '../theme/app_theme.dart';
import 'tutorial_screen.dart';

import 'package:heracles/i18n/l10n.dart';

/// 首次启动标记（SharedPreferences 键）。
const String kOnboardingDoneKey = 'heracles.onboarding_done';

/// 启动页停留时长（短：它只是"别白屏"，不是营销页）。
const Duration kSplashMinDuration = Duration(milliseconds: 900);

class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    required this.onDone,
    this.skipPermissionPrompt = false,
  });

  /// 启动流程结束（含权限申请、首次判断）后回调；参数 = 是否首次启动。
  final void Function({required bool firstRun}) onDone;

  /// 测试用：跳过真实权限申请（设备通道在单测里不可用）。
  final bool skipPermissionPrompt;

  /// 创建启动页状态对象。
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  )..forward();

  /// 首次启动时，权限申请完是否停在启动页等用户点「开始体验 Heracles」。
  /// 非首次永远不等（每次启动都要点一下太烦）。
  bool _awaitingStart = false;

  /// 初始化状态并启动异步引导流程。
  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  /// 释放淡入动画控制器资源。
  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  /// 执行启动引导：校验首次启动、按需申请通知权限并控制跳转时机。
  Future<void> _bootstrap() async {
    // 与动画并行：至少停留 kSplashMinDuration，避免"闪一下就没了"。
    final minWait = Future<void>.delayed(kSplashMinDuration);
    final firstRun = await _isFirstRun();
    if (firstRun && !widget.skipPermissionPrompt) {
      // 首次启动 ⇒ 申请通知权限（失败/拒绝都不阻塞）。
      await _askNotifications();
    }
    if (firstRun) {
      // ★ 2026-11-26（用户追加要求）：权限申请完**不自动跳走**，
      //   停在启动页显示「开始体验 Heracles」，等用户点。
      await minWait;
      if (!mounted) return;
      setState(() => _awaitingStart = true);
      return;
    }
    await minWait;
    if (!mounted) return;
    widget.onDone(firstRun: false);
  }

  /// 用户点了「开始体验 Heracles」。
  void _startExperience() {
    if (!mounted) return;
    widget.onDone(firstRun: true);
  }

  /// 判断当前是否为首次启动应用。
  Future<bool> _isFirstRun() async {
    try {
      final flag = await onboardingDone();
      return !flag;
    } catch (_) {
      // 读不到标记 ⇒ 当成"已完成"，宁可不重复弹教程（重复弹更烦）。
      return false;
    }
  }

  /// 向系统请求通知权限，失败或拒绝时不阻塞启动流程。
  Future<void> _askNotifications() async {
    try {
      await AgentBridge().requestPermissionDetailed('notifications');
      // 不在这里判断 granted：用户回到 App 后权限页会重查真值；
      // 启动流程不该因为一个权限结果而分叉。
    } catch (_) {
      // 通道不可用（测试/旧宿主）⇒ 静默跳过。
    }
  }

  /// 构建启动页品牌画面及首次启动操作入口。
  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      body: Center(
        child: FadeTransition(
          opacity: CurvedAnimation(parent: _fade, curve: Curves.easeOut),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ★ 2026-11-27（用户指正）：原来这里画的是一个粗体字母「H」，
              //   不是 App 真正的图标。改用品牌资源
              //   `assets/branding/app_icon_source.png`（与聊天页左上角、桌面图标
              //   同一个文件）⇒ 启动页显示的就是"我的图标"。
              ClipRRect(
                borderRadius: BorderRadius.circular(HRadius.xl),
                child: Image.asset(
                  'assets/branding/app_icon_source.png',
                  key: const Key('splash-logo'),
                  width: 96,
                  height: 96,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(height: HSpace.lg),
              Text(
                'Heracles',
                key: const Key('splash-title'),
                style: TextStyle(
                  fontSize: kTitleSize,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: h.text,
                ),
              ),
              const SizedBox(height: HSpace.xs),
              Text(
                tr('手机上的开发智能体'),
                style: TextStyle(fontSize: kBodySize, color: h.textFaint),
              ),
              const SizedBox(height: HSpace.xl),
              // ★ 首次：等用户点「开始体验 Heracles」；非首次：转一下就走。
              if (_awaitingStart)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: HSpace.xl),
                  child: SizedBox(
                    width: 240,
                    height: 50,
                    child: CupertinoButton(
                      key: const Key('splash-start'),
                      padding: EdgeInsets.zero,
                      color: h.text,
                      borderRadius: BorderRadius.circular(HRadius.md + 4),
                      onPressed: _startExperience,
                      child: Text(
                        tr('开始体验 Heracles'),
                        style: TextStyle(
                          fontSize: kBodySize,
                          fontWeight: FontWeight.w600,
                          color: h.bg,
                        ),
                      ),
                    ),
                  ),
                )
              else
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CupertinoActivityIndicator(radius: 8),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 首次启动标记读写（教程页完成后置 true）。
Future<bool> onboardingDone() => TutorialSeenStore.isDone();

/// 将首次引导完成标记持久化为已读。
Future<void> markOnboardingDone() => TutorialSeenStore.markDone();