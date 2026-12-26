// A message's moment: its time, shown when the message is tapped, and the
// soft light behind a prompt the chat just jumped to.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../common/expand_reveal.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'message_actions.dart';

/// One quiet line under a message, for when it was sent (or answered, and by
/// which model). Hidden while reading; the message's tap opens it, the next
/// tap or a tap on another message folds it. [open] holds the one message
/// whose line shows.
///
/// When [copyText] is given, the same tap that shows the time also brings up
/// the message's copy key at the end of that line. It shares the stamp's
/// lifetime rather than keeping a second "revealed" bit around.
class MessageStampLine extends StatelessWidget {
  const MessageStampLine({
    super.key,
    required this.id,
    required this.open,
    required this.label,
    this.end = false,
    this.copyText,
  });

  final String id;
  final ValueNotifier<String?> open;

  /// Read when the line opens: 「今天」 is still today then, however long the
  /// message has been on screen.
  final String Function() label;

  /// Under a sent bubble: the line ends 8 in from its straight edge, like the
  /// sending line it replaces.
  final bool end;

  /// What the copy key copies, read at tap time. Null keeps the time-only line.
  final String Function()? copyText;

  @override
  Widget build(BuildContext context) {
    final style = AppType.tabular(
      Theme.of(context).textTheme.labelSmall!.copyWith(color: DshColors.of(context).textTertiary),
    );
    final copy = copyText;
    return ValueListenableBuilder<String?>(
      valueListenable: open,
      builder: (context, shown, _) => ExpandReveal(
        open: shown == id,
        duration: AppMotion.standard,
        curve: AppMotion.std,
        child: Padding(
          padding: EdgeInsetsDirectional.only(top: 4, end: end ? 8 : 0),
          child: Row(
            mainAxisAlignment: end ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              Flexible(
                child: Text(label(), style: style, textAlign: end ? TextAlign.end : TextAlign.start),
              ),
              if (copy != null) _StampCopyKey(text: copy),
            ],
          ),
        ),
      ),
    );
  }
}

/// The copy key at the tail of a message's time line. One tap copies the
/// whole message; the glyph turns into a tick for a moment, then comes back.
/// Nothing here is on screen until the time is (see [MessageStampLine]).
class _StampCopyKey extends StatefulWidget {
  const _StampCopyKey({required this.text});

  final String Function() text;

  @override
  State<_StampCopyKey> createState() => _StampCopyKeyState();
}

class _StampCopyKeyState extends State<_StampCopyKey> {
  static const _copiedFor = Duration(milliseconds: 1400);
  static const _idleLight = Color(0xFFBDC8DF);
  static const _pressedLight = Color(0xFF8B9CC0);

  bool _copied = false;
  Timer? _copiedReset;

  @override
  void dispose() {
    _copiedReset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await copyMessage(context, widget.text(), toast: false);
    if (!mounted) return;
    setState(() => _copied = true);
    _copiedReset?.cancel();
    _copiedReset = Timer(_copiedFor, () {
      _copiedReset = null;
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final idle = brightness == Brightness.dark ? Theme.of(context).colorScheme.outline : _idleLight;
    final pressed = brightness == Brightness.dark ? Theme.of(context).colorScheme.onSurfaceVariant : _pressedLight;
    final copied = DshColors.of(context).success;
    final l10n = context.l10n;
    final style =
        IconButton.styleFrom(
          minimumSize: const Size.square(44),
          maximumSize: const Size.square(44),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: idle,
          iconSize: 18,
          splashFactory: NoSplash.splashFactory,
          overlayColor: Colors.transparent,
        ).copyWith(
          foregroundColor: WidgetStateProperty.resolveWith<Color>(
            (states) => states.contains(WidgetState.pressed) ? pressed : (_copied ? copied : idle),
          ),
        );
    return IconButton(
      key: const ValueKey('stamp-copy'),
      tooltip: _copied ? l10n.commonCopied : l10n.commonCopy,
      onPressed: _copy,
      style: style,
      icon: Icon(_copied ? AppIcons.done : AppIcons.copy, key: ValueKey(_copied)),
    );
  }
}

/// The prompt the chat just jumped to: a band of the theme's colour comes up
/// behind it, stays a moment and fades, so the eye finds where it landed.
/// Plays when [glow] turns to [id]; nothing with animations off.
class LandingGlow extends StatefulWidget {
  const LandingGlow({super.key, required this.id, required this.glow, required this.child});

  final String id;
  final ValueNotifier<String?> glow;
  final Widget child;

  @override
  State<LandingGlow> createState() => _LandingGlowState();
}

class _LandingGlowState extends State<LandingGlow> with SingleTickerProviderStateMixin {
  static const _length = Duration(milliseconds: 1600);

  late final _controller = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    widget.glow.addListener(_onGlow);
  }

  @override
  void didUpdateWidget(LandingGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.glow != widget.glow) {
      oldWidget.glow.removeListener(_onGlow);
      widget.glow.addListener(_onGlow);
    }
  }

  @override
  void dispose() {
    widget.glow.removeListener(_onGlow);
    _controller.dispose();
    super.dispose();
  }

  void _onGlow() {
    if (widget.glow.value != widget.id) return;
    final length = AppMotion.of(context, _length);
    if (length == Duration.zero) return;
    _controller
      ..duration = length
      ..forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final strength = Theme.of(context).brightness == Brightness.dark ? 0.18 : 0.12;
    // Painted behind the message, not around it in the tree: the message keeps
    // its element whether or not it glows, and only this row repaints.
    return CustomPaint(
      painter: _GlowPainter(_controller, scheme.primary.withValues(alpha: strength)),
      child: widget.child,
    );
  }
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.progress, this.color) : super(repaint: progress);

  final AnimationController progress;
  final Color color;

  /// Up fast, held while the eye arrives, then a long ease away.
  static double _envelope(double t) {
    if (t < 0.12) return Curves.easeOut.transform(t / 0.12);
    if (t < 0.42) return 1;
    return 1 - Curves.easeInOutCubic.transform((t - 0.42) / 0.58);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (!progress.isAnimating) return;
    final strength = _envelope(progress.value);
    if (strength <= 0) return;
    // Into the gutter at the sides and a little into the gaps above and below.
    final band = RRect.fromRectAndRadius((Offset.zero & size).inflate(8), const Radius.circular(18));
    canvas.drawRRect(band, Paint()..color = color.withValues(alpha: color.a * strength));
  }

  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_GlowPainter old) => old.color != color || old.progress != progress;
}
