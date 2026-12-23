// Copyright (C) 2026 The Heracles Authors
// SPDX-License-Identifier: GPL-3.0
//
// **打电话模式页（方案一：Android 系统 TTS + 现有离线/流式语音识别）**。
//
// 严格遵循 Heracles 黑白简约设计语言与两级字号（kTitleSize 21 / kBodySize 15），
// 无说明书式辅助文案。
library;

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../i18n/l10n.dart';
import '../services/agent_bridge.dart';
import '../services/voice_tts.dart';
import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';
import '../theme/pressable.dart';

enum VoiceCallPhase {
  listening,
  thinking,
  speaking,
  muted,
}

class VoiceCallScreen extends StatefulWidget {
  const VoiceCallScreen({
    super.key,
    this.initialPhase = VoiceCallPhase.listening,
    this.caption = '',
    this.phaseListenable,
    this.captionListenable,
    this.onUtterance,
    this.onInterrupt,
    this.onHangUp,
    this.tts,
  });

  final VoiceCallPhase initialPhase;
  final String caption;
  final ValueListenable<VoiceCallPhase>? phaseListenable;
  final ValueListenable<String>? captionListenable;
  final ValueChanged<String>? onUtterance;
  final VoidCallback? onInterrupt;
  final VoidCallback? onHangUp;
  final VoiceTtsService? tts;

  @override
  State<VoiceCallScreen> createState() => _VoiceCallScreenState();
}

class _VoiceCallScreenState extends State<VoiceCallScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  late VoiceCallPhase _phase;
  late bool _muted;
  StreamSubscription<VoicePartial>? _partialSub;
  VoiceVadController? _vad;

  VoiceTtsService get _tts => widget.tts ?? VoiceTtsService.shared;

  @override
  void initState() {
    super.initState();
    _phase = widget.phaseListenable?.value ?? widget.initialPhase;
    _muted = _phase == VoiceCallPhase.muted;
    widget.phaseListenable?.addListener(_onExternalPhase);
    if (widget.onUtterance != null) {
      _vad = VoiceVadController(
        onUtteranceComplete: (text) {
          if (!mounted || _muted) return;
          setState(() => _phase = VoiceCallPhase.thinking);
          widget.onUtterance!(text);
        },
      );
      _partialSub = AgentBridge.voicePartials.listen((partial) {
        if (!mounted || _muted) return;
        final t = partial.text.trim();
        if (t.isEmpty) return;
        if (partial.isFinal) {
          _vad?.cancel();
          setState(() => _phase = VoiceCallPhase.thinking);
          widget.onUtterance!(t);
        } else {
          _vad?.onPartial(t);
        }
      });
    }
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  void _onExternalPhase() {
    if (!mounted || _muted) return;
    final next = widget.phaseListenable?.value;
    if (next != null && next != _phase) {
      setState(() => _phase = next);
    }
  }

  @override
  void dispose() {
    _partialSub?.cancel();
    _vad?.dispose();
    widget.phaseListenable?.removeListener(_onExternalPhase);
    _pulse.dispose();
    super.dispose();
  }

  String _phaseLabel() => switch (_phase) {
        VoiceCallPhase.listening => tr('聆听中'),
        VoiceCallPhase.thinking => tr('思考中'),
        VoiceCallPhase.speaking => tr('说话中'),
        VoiceCallPhase.muted => tr('已静音'),
      };

  Future<void> _toggleMute() async {
    setState(() {
      _muted = !_muted;
      _phase = _muted ? VoiceCallPhase.muted : VoiceCallPhase.listening;
    });
    if (_muted) {
      await _tts.stop();
    }
  }

  Future<void> _interrupt() async {
    await _tts.stop();
    widget.onInterrupt?.call();
    if (!mounted) return;
    setState(() => _phase = _muted ? VoiceCallPhase.muted : VoiceCallPhase.listening);
  }

  Future<void> _hangUp() async {
    await _tts.stop();
    widget.onHangUp?.call();
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = Hue.of(context);
    return Scaffold(
      backgroundColor: h.bg,
      appBar: AppBar(
        backgroundColor: h.bg,
        elevation: 0,
        leading: IconButton(
          icon: Icon(AppIcons.back, color: h.text),
          onPressed: _hangUp,
        ),
        title: Text(
          tr('通话模式'),
          style: TextStyle(
            fontSize: kTitleSize,
            fontWeight: FontWeight.w600,
            color: h.text,
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            const Spacer(),
            AnimatedBuilder(
              animation: _pulse,
              builder: (_, _) {
                final scale = _phase == VoiceCallPhase.muted
                    ? 1.0
                    : 0.92 + (_pulse.value * 0.14);
                return Transform.scale(
                  scale: scale,
                  child: Container(
                    width: 148,
                    height: 148,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _phase == VoiceCallPhase.speaking
                          ? h.text
                          : h.surfaceAlt,
                      border: Border.all(
                        color: _phase == VoiceCallPhase.muted
                            ? h.border
                            : h.text.withValues(alpha: 0.25),
                        width: 2,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      _phase == VoiceCallPhase.muted
                          ? CupertinoIcons.mic_slash_fill
                          : _phase == VoiceCallPhase.speaking
                              ? CupertinoIcons.waveform
                              : CupertinoIcons.mic_fill,
                      size: 48,
                      color: _phase == VoiceCallPhase.speaking ? h.bg : h.text,
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: HSpace.xl),
            Text(
              _phaseLabel(),
              style: TextStyle(
                fontSize: kTitleSize,
                fontWeight: FontWeight.w600,
                color: h.text,
              ),
            ),
            const SizedBox(height: HSpace.lg),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: HSpace.xl),
              child: widget.captionListenable == null
                  ? Text(
                      widget.caption,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: kBodySize, color: h.textDim),
                    )
                  : ValueListenableBuilder<String>(
                      valueListenable: widget.captionListenable!,
                      builder: (_, text, _) => Text(
                        text,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: kBodySize, color: h.textDim),
                      ),
                    ),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                HSpace.xl,
                HSpace.lg,
                HSpace.xl,
                HSpace.xxl,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _CallButton(
                    icon: _muted
                        ? CupertinoIcons.mic_slash_fill
                        : CupertinoIcons.mic_fill,
                    bg: _muted ? h.text : h.surfaceAlt,
                    fg: _muted ? h.bg : h.text,
                    onTap: _toggleMute,
                  ),
                  _CallButton(
                    icon: CupertinoIcons.stop_fill,
                    bg: h.surfaceAlt,
                    fg: h.text,
                    onTap: _interrupt,
                  ),
                  _CallButton(
                    icon: CupertinoIcons.phone_down_fill,
                    bg: HColors.error,
                    fg: Colors.white,
                    onTap: _hangUp,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CallButton extends StatelessWidget {
  const _CallButton({
    required this.icon,
    required this.bg,
    required this.fg,
    required this.onTap,
  });

  final IconData icon;
  final Color bg;
  final Color fg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      borderRadius: BorderRadius.circular(999),
      child: Material(
        color: bg,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 64,
            height: 64,
            child: Icon(icon, size: 26, color: fg),
          ),
        ),
      ),
    );
  }
}
