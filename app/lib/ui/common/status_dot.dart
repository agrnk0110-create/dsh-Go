// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../desktop/platform.dart';
import '../../performance/refresh_rate.dart';
import '../theme/motion.dart';
import '../theme/semantic_colors.dart';

/// 状态语义。业务层把自己的枚举(引擎状态、远程连接状态)映射到这里。
enum StatusTone {
  /// 运行中 / 已连接。
  ok,

  /// 启动中 / 连接中 / 安装中(会呼吸)。
  busy,

  /// 降级、需要注意。
  warn,

  /// 失败 / 已崩溃。
  error,

  /// 已停止 / 未连接。
  idle,
}

/// 状态圆点。[StatusTone.busy] 时缓慢呼吸(透明度 1 ↔ 0.35)。
///
/// [alwaysBreathe] 可让任意 tone 也呼吸(连接灯)。[breatheStep] 用定时步进
/// 代替逐帧动画,常驻呼吸也只重绘这颗点。
///
/// 颜色**不是唯一信号**:旁边总要配文字("运行中"/"已停止"),
/// 色弱用户和读屏都靠文字。
class StatusDot extends StatefulWidget {
  const StatusDot({
    super.key,
    required this.tone,
    this.size = 8,
    this.animateColor = false,
    this.alwaysBreathe = false,
    this.breatheHalfPeriod = const Duration(milliseconds: 1200),
    this.breatheMinOpacity = 0.35,
    this.breatheStep,
    this.breatheInLightMode = false,
    this.breatheFor,
  });

  final StatusTone tone;
  final double size;

  /// Smoothly glides the dot colour on tone changes (used by [AnimatedStatusDot]).
  final bool animateColor;

  /// Breathe in every tone, not only [StatusTone.busy]. The chat header uses
  /// this for its connection light: green when connected, yellow when not.
  final bool alwaysBreathe;

  /// With [alwaysBreathe], breathe only this long after the dot appears or
  /// its tone changes, then rest. The header's connection light uses it so a
  /// healthy screen is not repainted at 60fps forever just to say "connected".
  final Duration? breatheFor;

  /// Half of the breathing cycle when the dot pulses.
  final Duration breatheHalfPeriod;

  /// Lowest opacity of the breath; the peak is always fully opaque.
  final double breatheMinOpacity;

  /// When set, the breath steps once per interval instead of every vsync.
  /// The header's connection light steps at 10 Hz so a permanent breath
  /// repaints the dot ten times a second rather than sixty or a hundred-twenty.
  final Duration? breatheStep;

  /// Keep breathing when only the in-app light mode turned animations off
  /// (`MediaQuery.disableAnimations`). The header connection light is a status
  /// signal and its stepped breath costs ten timer ticks a second, so the
  /// light mode keeps it; the system reduce-motion setting still stops it.
  final bool breatheInLightMode;

  static Color colorFor(BuildContext context, StatusTone tone) {
    final colors = DshColors.of(context);
    return switch (tone) {
      StatusTone.ok => colors.success,
      StatusTone.busy => Theme.of(context).colorScheme.primary,
      StatusTone.warn => colors.warning,
      StatusTone.error => colors.danger,
      StatusTone.idle => Theme.of(context).colorScheme.outline,
    };
  }

  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  AnimationController? _pulse;
  _SteppedPulseAnimation? _steppedPulse;
  Animation<double>? _opacity;
  double _pulseFloor = 0.35;
  final _passive = PassiveMotionHandle();
  bool _appVisible = true;
  Timer? _breatheWindow;
  var _windowOpen = true;

  static bool _isVisibleState(AppLifecycleState? state) => switch (state) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    _appVisible = _isVisibleState(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
    _openBreatheWindow();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = _isVisibleState(state);
    if (_appVisible == visible) return;
    _appVisible = visible;
    if (mounted) _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(StatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tone != widget.tone ||
        oldWidget.alwaysBreathe != widget.alwaysBreathe ||
        oldWidget.breatheFor != widget.breatheFor) {
      _openBreatheWindow();
    }
    _sync();
  }

  void _openBreatheWindow() {
    _breatheWindow?.cancel();
    _breatheWindow = null;
    _windowOpen = true;
    final window = widget.breatheFor;
    if (!widget.alwaysBreathe || window == null) return;
    _breatheWindow = Timer(window, () {
      _breatheWindow = null;
      _windowOpen = false;
      if (mounted) _sync();
    });
  }

  void _sync() {
    final tickersEnabled = TickerMode.valuesOf(context).enabled;
    final reduced = widget.breatheInLightMode
        ? WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations
        : AppMotion.reduced(context);
    final shouldPulse = (widget.tone == StatusTone.busy || (widget.alwaysBreathe && _windowOpen)) && !reduced;
    // A permanent breath must not schedule a frame per vsync: on desktop Skia
    // that is a full-window swapchain present, on phones a needless wake-up.
    // Step the opacity on a timer instead; desktop busy dots keep their 15 Hz.
    final step = widget.breatheStep ?? (isDesktop ? const Duration(milliseconds: 66) : null);
    if (shouldPulse && step != null) {
      final pulse = _steppedPulse ??= _SteppedPulseAnimation();
      pulse.configure(step: step, halfPeriod: widget.breatheHalfPeriod, minOpacity: widget.breatheMinOpacity);
      _opacity = pulse;
      if (tickersEnabled && _appVisible) {
        pulse.start();
      } else {
        pulse.stop();
      }
      _passive.setActive(false);
    } else if (shouldPulse) {
      _steppedPulse?.stop();
      final pulse = _pulse ??= AnimationController(vsync: this, duration: widget.breatheHalfPeriod);
      final periodChanged = pulse.duration != widget.breatheHalfPeriod;
      if (periodChanged) pulse.duration = widget.breatheHalfPeriod;
      if (_opacity == null || identical(_opacity, _steppedPulse) || _pulseFloor != widget.breatheMinOpacity) {
        _opacity = pulse.drive(
          Tween(begin: 1.0, end: widget.breatheMinOpacity).chain(CurveTween(curve: AppMotion.std)),
        );
        _pulseFloor = widget.breatheMinOpacity;
      }
      if (!pulse.isAnimating || periodChanged) pulse.repeat(reverse: true);
      _passive.setActive(tickersEnabled);
    } else {
      _steppedPulse?.stop();
      if (_pulse case final pulse?) {
        pulse
          ..stop()
          ..value = 0;
      }
      _passive.setActive(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _breatheWindow?.cancel();
    _passive.dispose();
    _steppedPulse?.dispose();
    _pulse?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = StatusDot.colorFor(context, widget.tone);
    Widget dotFor(Color? c) {
      final circle = DecoratedBox(
        decoration: ShapeDecoration(color: c, shape: const CircleBorder()),
        child: SizedBox.square(dimension: widget.size),
      );
      final opacity = _opacity;
      return opacity == null ? circle : RepaintBoundary(child: FadeTransition(opacity: opacity, child: circle));
    }

    if (!widget.animateColor) return dotFor(color);
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color),
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.std,
      builder: (context, c, _) => dotFor(c),
    );
  }
}

/// Low-frequency smooth breathing [Animation] driven by a [Timer] instead of
/// vsync, for dots that must stay alive without holding a ticker: the header
/// connection light (10 Hz) and desktop [StatusDot]s (15 Hz, avoiding a
/// full-window swapchain present per vsync).
class _SteppedPulseAnimation extends Animation<double>
    with AnimationEagerListenerMixin, AnimationLocalListenersMixin, AnimationLocalStatusListenersMixin {
  Timer? _timer;
  double _phase = 0;
  Duration _step = const Duration(milliseconds: 66);
  Duration _halfPeriod = const Duration(milliseconds: 1200);
  double _minOpacity = 0.35;

  @override
  double get value {
    final t = _phase <= 1.0 ? _phase : 2.0 - _phase;
    return 1.0 + (_minOpacity - 1.0) * AppMotion.std.transform(t.clamp(0.0, 1.0));
  }

  @override
  AnimationStatus get status =>
      _timer == null ? AnimationStatus.dismissed : (_phase <= 1.0 ? AnimationStatus.forward : AnimationStatus.reverse);

  /// Takes new breath settings; a running pulse restarts from full brightness.
  void configure({required Duration step, required Duration halfPeriod, required double minOpacity}) {
    if (_step == step && _halfPeriod == halfPeriod && _minOpacity == minOpacity) return;
    _step = step;
    _halfPeriod = halfPeriod;
    _minOpacity = minOpacity;
    if (_timer != null) {
      _timer!.cancel();
      _timer = null;
      _phase = 0;
      notifyListeners();
    }
  }

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(_step, (_) {
      _phase = (_phase + _step.inMicroseconds / _halfPeriod.inMicroseconds) % 2.0;
      notifyListeners();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    if (_phase != 0) {
      _phase = 0;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    clearListeners();
    clearStatusListeners();
    super.dispose();
  }
}
