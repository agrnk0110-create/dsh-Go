// 模型在跑时，贴屏幕四边的一圈「双彗星巡边」流光（2026-12-26 选定的 02）。
//
// Two arcs chase the same way around the display: pink→orange (5.2 s) and
// blue→violet (7 s), each with a soft bloom, over a faint static base ring.
// Only the edge is painted; the layer never samples what is under it. The
// light tier (the default) steps at 20 Hz instead of following vsync.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../performance/performance_state.dart';
import '../../state/agent_backend_state.dart';
import '../../state/chat_state.dart';
import '../../state/sessions_state.dart' show currentSessionProvider;

/// The edge glow while the model is working in the conversation on screen.
///
/// Sits over the home shell's Stack and never takes a gesture.
class RunningAurora extends ConsumerWidget {
  const RunningAurora({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final external = ref.watch(activeAgentBackendProvider) != null;
    final sessionId = external ? null : ref.watch(currentSessionProvider);
    final active = external
        ? ref.watch(agentChatProvider.select((s) => s.running))
        : sessionId != null && ref.watch(chatProvider(sessionId).select((s) => s.running));
    final perf = ref.watch(performanceDefaultsProvider.select((p) => (p.lightweight, p.reduceMotion)));
    return _AuroraLayer(active: active, lightweight: perf.$1, reduceMotion: perf.$2);
  }
}

class _AuroraLayer extends StatefulWidget {
  const _AuroraLayer({required this.active, required this.lightweight, required this.reduceMotion});

  final bool active;
  final bool lightweight;
  final bool reduceMotion;

  @override
  State<_AuroraLayer> createState() => _AuroraLayerState();
}

/// Fades with [active]; only runs while this subtree, the app and the turn
/// are all visible.
///
/// The light tier is the default and its 界面动效 switch starts off, so
/// [reduceMotion] there is not "no motion at all": the tier steps at 20 Hz.
/// Only the system's reduced-motion setting, or turning animations off in
/// the full tier, leaves the still frame.
class _AuroraLayerState extends State<_AuroraLayer> with TickerProviderStateMixin, WidgetsBindingObserver {
  static const Duration _fadeIn = Duration(milliseconds: 200);
  static const Duration _fadeOut = Duration(milliseconds: 250);
  static const Duration _step = Duration(milliseconds: 50);
  static const double _stepSeconds = 0.05;

  final ValueNotifier<double> _seconds = ValueNotifier<double>(0);
  late final AnimationController _fade;

  Ticker? _ticker;
  Timer? _timer;
  bool _want = false;
  bool _stepped = true;
  bool _systemReduced = false;
  bool _appVisible = true;
  bool _tickersOn = true;

  bool get _still => _systemReduced || (widget.reduceMotion && !widget.lightweight);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _systemReduced = WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    _appVisible = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _fade = AnimationController(vsync: this)..addStatusListener(_onFadeStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickersOn = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didUpdateWidget(covariant _AuroraLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasStill = _still;
    _sync();
    if (_want && _still != wasStill) _applyStill();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = state == AppLifecycleState.resumed;
    if (visible == _appVisible) return;
    _appVisible = visible;
    _sync();
  }

  @override
  void didChangeAccessibilityFeatures() {
    final reduced = WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    if (reduced == _systemReduced) return;
    final wasStill = _still;
    _systemReduced = reduced;
    if (_want && _still != wasStill) _applyStill();
  }

  void _sync() {
    final want = widget.active && _appVisible && _tickersOn;
    if (!want) {
      if (_want) {
        _want = false;
        _leave();
      }
      return;
    }
    if (_want) {
      if (_stepped != widget.lightweight) {
        _stepped = widget.lightweight;
        _restartClock();
      }
      return;
    }
    _want = true;
    _stepped = widget.lightweight;
    _seconds.value = 0;
    _startClock();
    if (_still) {
      _fade.value = 1;
    } else {
      _fade.animateTo(1, duration: _fadeIn, curve: Curves.easeOutCubic);
    }
  }

  void _leave() {
    // No one can see the fade while the app or the route is hidden.
    if (!_appVisible || !_tickersOn || _still) {
      _stopClock();
      _fade.value = 0;
      return;
    }
    _fade.animateTo(0, duration: _fadeOut, curve: Curves.easeInCubic);
  }

  void _applyStill() {
    if (_still) {
      _stopClock();
      _seconds.value = 0;
      _fade.value = 1;
    } else {
      _startClock();
      if (_fade.value < 1) _fade.animateTo(1, duration: _fadeIn, curve: Curves.easeOutCubic);
    }
  }

  void _onFadeStatus(AnimationStatus status) {
    // animateTo(0) ends as completed, not dismissed (the controller only uses
    // dismissed when it reversed); both endings mean the fade is over.
    if (status != AnimationStatus.forward && status != AnimationStatus.reverse && !_want) _stopClock();
  }

  void _restartClock() {
    _stopClock();
    _seconds.value = 0;
    _startClock();
  }

  void _startClock() {
    _stopClock();
    if (_still) return;
    if (_stepped) {
      _timer = Timer.periodic(_step, (_) => _seconds.value += _stepSeconds);
    } else {
      (_ticker ??= createTicker(
        (elapsed) => _seconds.value = elapsed.inMicroseconds / Duration.microsecondsPerSecond,
      )).start();
    }
  }

  void _stopClock() {
    _ticker?.stop();
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.dispose();
    _timer?.cancel();
    _fade.dispose();
    _seconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          key: const ValueKey('running-aurora'),
          painter: RunningAuroraPainter(seconds: _seconds, fade: _fade),
        ),
      ),
    );
  }
}

/// The 02 palette: a static white/blue base, a pink→orange arc and a
/// blue→violet arc. Both arcs fade in at 16°, peak at 42° and are gone at 66°.
const List<double> _arcStops = <double>[0, 16 / 360, 42 / 360, 66 / 360, 1];
const List<Color> _pink = <Color>[
  Color(0x00FF8CB4),
  Color(0xFFFF8FB4),
  Color(0xFFFFB177),
  Color(0x00FFD07C),
  Color(0x00FF8CB4),
];
const List<Color> _blue = <Color>[
  Color(0x0078C8FF),
  Color(0xFF78CCFF),
  Color(0xFF9B8CFF),
  Color(0x00A48CFF),
  Color(0x0078C8FF),
];
const List<double> _baseStops = <double>[0, .25, .5, .75, 1];
const List<Color> _base = <Color>[
  Color(0xFFFFFFFF),
  Color(0xFFCFDEFC),
  Color(0xFFFFFFFF),
  Color(0xFFD7E3FB),
  Color(0xFFFFFFFF),
];

/// Paints the edge glow over the whole layer; transparent while faded out.
class RunningAuroraPainter extends CustomPainter {
  RunningAuroraPainter({required this.seconds, required this.fade})
      : super(repaint: Listenable.merge(<Listenable>[seconds, fade]));

  /// Seconds since the glow lit up; the two arcs are functions of it.
  final ValueListenable<double> seconds;

  /// 0..1 envelope: the layer is invisible at 0, fully lit at 1.
  final Animation<double> fade;

  static const double _corner = 30;
  static const double _baseWidth = 1.5;
  static const double _arcWidth = 2.5;
  static const double _bloomWidth = 11;
  static const double _bloomSigma = 5.5;
  static const double _pinkPeriod = 5.2;
  static const double _bluePeriod = 7;
  static const double _blueOffset = 190 * math.pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    final envelope = fade.value;
    if (envelope <= 0 || size.isEmpty) return;
    final t = seconds.value;
    final pinkTurn = GradientRotation(t * 2 * math.pi / _pinkPeriod - math.pi / 2);
    final blueTurn = GradientRotation(t * 2 * math.pi / _bluePeriod + _blueOffset - math.pi / 2);

    // Same stacking as the design: base, blooms, then the two crisp arcs.
    _ring(canvas, size, _baseWidth, _base, _baseStops, const GradientRotation(-math.pi / 2), envelope * .75);
    _ring(canvas, size, _bloomWidth, _pink, _arcStops, pinkTurn, envelope * .38, sigma: _bloomSigma);
    _ring(canvas, size, _bloomWidth, _blue, _arcStops, blueTurn, envelope * .38, sigma: _bloomSigma);
    _ring(canvas, size, _arcWidth, _pink, _arcStops, pinkTurn, envelope);
    _ring(canvas, size, _arcWidth, _blue, _arcStops, blueTurn, envelope);
  }

  void _ring(
    Canvas canvas,
    Size size,
    double width,
    List<Color> colors,
    List<double> stops,
    GradientTransform turn,
    double alpha, {
    double sigma = 0,
  }) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..isAntiAlias = true
      ..shader = SweepGradient(
        colors: <Color>[for (final c in colors) c.withValues(alpha: c.a * alpha)],
        stops: stops,
        transform: turn,
      ).createShader(rect);
    if (sigma > 0) paint.maskFilter = MaskFilter.blur(BlurStyle.normal, sigma);
    final band = RRect.fromRectAndRadius(
      rect.deflate(width / 2),
      Radius.circular(math.max(0, _corner - width / 2)),
    );
    canvas.drawRRect(band, paint);
  }

  @override
  bool shouldRepaint(covariant RunningAuroraPainter oldDelegate) =>
      oldDelegate.seconds != seconds || oldDelegate.fade != fade;
}
